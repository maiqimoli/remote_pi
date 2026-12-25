//! Plan/36 — Central de push (FCM via service account).
//! Mirrors the protocol consumed by relay/src/push/mod.rs (dispatch_notify):
//! POST /push with Bearer api_key, PUSH_ALLOWLIST validation, ephemeral
//! rate limits, and FCM HTTP v1 send.

use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr};
use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use axum::{
    extract::{ConnectInfo, State},
    http::{HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::post, Json, Router,
};
use base64::{engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD}, Engine as _};
use ring::{
    rand::SystemRandom,
    signature::{RsaKeyPair, RSA_PKCS1_SHA256},
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::sync::Arc;

const RATE_WINDOW: Duration = Duration::from_secs(60);
const DEFAULT_TOKEN_RATE: u32 = 60;

#[derive(Debug, Clone, Deserialize)]
pub struct AllowEntry {
    pub label: String,
    pub api_key: String,
    pub ip_or_cidr: String,
    #[serde(default)]
    pub rate_limit: Option<u32>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct ServiceAccount {
    pub client_email: String,
    pub private_key_pem: String,
    pub token_uri: String,
}

#[derive(Debug, Deserialize)]
pub struct PushRequest {
    pub fcm_token: String,
    #[serde(default)]
    pub owner_bucket: Option<String>,
    #[serde(default)]
    pub payload_opaco: Option<Value>,
}

#[derive(Debug, Serialize)]
pub struct PushResponse {
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    pub stale: bool,
}

pub struct PushState {
    pub allowlist: Vec<AllowEntry>,
    pub sa: Option<ServiceAccount>,
    pub project_id: Option<String>,
    token_cache: Mutex<Option<(String, Instant)>>,
    api_counts: Mutex<HashMap<String, (u32, Instant)>>,
    token_counts: Mutex<HashMap<String, (u32, Instant)>>,
}

impl PushState {
    pub fn from_env() -> Self {
        let allowlist: Vec<AllowEntry> = std::env::var("PUSH_ALLOWLIST")
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default();
        let sa = std::env::var("GOOGLE_APPLICATION_CREDENTIALS")
            .ok()
            .and_then(|p| std::fs::read_to_string(p).ok())
            .and_then(|j| serde_json::from_str::<ServiceAccount>(&j).ok());
        let project_id =
            std::env::var("FCM_PROJECT_ID").ok().filter(|s| !s.trim().is_empty());
        PushState {
            allowlist,
            sa,
            project_id,
            token_cache: Mutex::new(None),
            api_counts: Mutex::new(HashMap::new()),
            token_counts: Mutex::new(HashMap::new()),
        }
    }

    pub fn notify_enabled(&self) -> bool {
        self.sa.is_some() && self.project_id.is_some()
    }

    fn rate_check(counts: &Mutex<HashMap<String, (u32, Instant)>>, key: &str, limit: u32) -> bool {
        let mut c = counts.lock().unwrap();
        let now = Instant::now();
        let entry = c.entry(key.to_string()).or_insert((0, now));
        if now.duration_since(entry.1) >= RATE_WINDOW {
            *entry = (0, now);
        }
        if entry.0 >= limit {
            return false;
        }
        entry.0 += 1;
        true
    }

    fn ip_matches(rule: &str, ip: IpAddr) -> bool {
        let rule = rule.trim();
        if rule == "*" {
            return true;
        }
        if let Some((net, bits)) = rule.split_once('/') {
            let Ok(prefix) = bits.parse::<u32>() else { return false };
            let Ok(net) = net.parse::<IpAddr>() else { return false };
            return match (net, ip) {
                (IpAddr::V4(n), IpAddr::V4(i)) => {
                    if prefix == 0 { return true; }
                    prefix <= 32 && (u32::from(n) >> (32 - prefix)) == (u32::from(i) >> (32 - prefix))
                }
                (IpAddr::V6(n), IpAddr::V6(i)) => {
                    if prefix == 0 { return true; }
                    prefix <= 128 && (u128::from(n) >> (128 - prefix)) == (u128::from(i) >> (128 - prefix))
                }
                _ => false,
            };
        }
        match rule.parse::<IpAddr>() {
            Ok(r) => r == ip,
            Err(_) => false,
        }
    }
}

fn pem_to_der(pem: &str) -> Result<Vec<u8>, String> {
    let body: String = pem
        .lines()
        .filter(|l| !l.starts_with("-----"))
        .collect::<Vec<_>>()
        .join("");
    STANDARD.decode(body.trim()).map_err(|e| format!("bad pem: {e}"))
}

fn sign_jwt(sa: &ServiceAccount, now: u64) -> Result<String, String> {
    let header = json!({"alg": "RS256", "typ": "JWT"});
    let claims = json!({
        "iss": sa.client_email,
        "scope": "https://www.googleapis.com/auth/firebase.messaging",
        "aud": sa.token_uri,
        "iat": now,
        "exp": now + 3600,
    });
    let h = URL_SAFE_NO_PAD.encode(header.to_string());
    let c = URL_SAFE_NO_PAD.encode(claims.to_string());
    let msg = format!("{h}.{c}");
    let der = pem_to_der(&sa.private_key_pem)?;
    let keypair = RsaKeyPair::from_pkcs8(&der).map_err(|e| format!("bad service account key: {e}"))?;
    let mut sig = vec![0u8; keypair.public().modulus_len()];
    let rng = SystemRandom::new();
    keypair
        .sign(&RSA_PKCS1_SHA256, &rng, msg.as_bytes(), &mut sig)
        .map_err(|_| "jwt sign failed".to_string())?;
    Ok(format!("{msg}.{}", URL_SAFE_NO_PAD.encode(sig)))
}

async fn access_token(state: &PushState, sa: &ServiceAccount) -> Result<String, String> {
    if let Ok(g) = state.token_cache.lock() {
        if let Some((tok, exp)) = g.as_ref() {
            if Instant::now() < *exp {
                return Ok(tok.clone());
            }
        }
    }
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|e| e.to_string())?
        .as_secs();
    let jwt = sign_jwt(sa, now)?;
    let resp = reqwest::Client::new()
        .post(&sa.token_uri)
        .form(&[
            ("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"),
            ("assertion", &jwt),
        ])
        .send()
        .await
        .map_err(|e| format!("oauth http error: {e}"))?;
    let status = resp.status();
    let v: Value = resp.json().await.map_err(|e| format!("oauth bad json: {e}"))?;
    if !status.is_success() {
        return Err(format!("oauth exchange failed: {status} {v}"));
    }
    let tok = v["access_token"]
        .as_str()
        .ok_or("oauth response missing access_token")?
        .to_string();
    let expires_in = v["expires_in"].as_u64().unwrap_or(3600);
    if let Ok(mut g) = state.token_cache.lock() {
        *g = Some((tok.clone(), Instant::now() + Duration::from_secs(expires_in.saturating_sub(60))));
    }
    Ok(tok)
}

/// Notification tray text per notify_event kind. The relay forwards kinds
/// opaquely, so unknown kinds fall back to a generic line.
fn notification_body(kind: &str) -> &'static str {
    match kind {
        "turn_error" => "一次执行失败了，点开查看",
        "confirm" => "Pi 需要你的确认",
        "peer_offline" => "设备已离线",
        "end_turn" => "会话有新回复",
        _ => "有新的会话事件",
    }
}

fn bad_gateway(msg: &str) -> (StatusCode, PushResponse) {
    (
        StatusCode::BAD_GATEWAY,
        PushResponse { ok: false, error: Some(msg.to_string()), stale: false },
    )
}

pub async fn send_fcm(state: &PushState, req: &PushRequest) -> Result<(), (StatusCode, PushResponse)> {
    let sa = state.sa.as_ref().ok_or_else(|| {
        (StatusCode::SERVICE_UNAVAILABLE, PushResponse { ok: false, error: Some("push central not configured (GOOGLE_APPLICATION_CREDENTIALS)".into()), stale: false })
    })?;
    let project = state.project_id.as_ref().ok_or_else(|| {
        (StatusCode::SERVICE_UNAVAILABLE, PushResponse { ok: false, error: Some("FCM_PROJECT_ID not configured".into()), stale: false })
    })?;
    let token = access_token(state, sa).await.map_err(|e| bad_gateway(&e))?;
    let payload = req.payload_opaco.as_ref();
    let room_id = payload
        .and_then(|v| v.get("room_id"))
        .and_then(|v| v.as_str())
        .unwrap_or("");
    let kind = payload
        .and_then(|v| v.get("kind"))
        .and_then(|v| v.as_str())
        .unwrap_or("end_turn");
    let body = json!({
        "message": {
            "token": req.fcm_token,
            "notification": {"title": "Remote Pi", "body": notification_body(kind)},
            "data": { "room_id": room_id, "kind": kind },
        }
    });
    let resp = reqwest::Client::new()
        .post(format!("https://fcm.googleapis.com/v1/projects/{project}/messages:send"))
        .bearer_auth(&token)
        .json(&body)
        .send()
        .await
        .map_err(|e| bad_gateway(&format!("fcm http error: {e}")))?;
    let status = resp.status();
    let v: Value = resp.json().await.unwrap_or(Value::Null);
    if status.is_success() {
        return Ok(());
    }
    let err_str = v
        .get("error")
        .and_then(|e| e.get("message"))
        .and_then(|m| m.as_str())
        .unwrap_or("")
        .to_string();
    let stale = err_str.contains("UNREGISTERED") || err_str.contains("NOT_FOUND");
    Err((status, PushResponse { ok: false, error: Some(err_str), stale }))
}

pub async fn handle_push(
    State(state): State<Arc<PushState>>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    Json(req): Json<PushRequest>,
) -> Response {
    let fail = |status: StatusCode, msg: &str| {
        (status, Json(PushResponse { ok: false, error: Some(msg.to_string()), stale: false }))
            .into_response()
    };
    let Some(key) = headers
        .get("authorization")
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))
    else {
        return fail(StatusCode::UNAUTHORIZED, "missing bearer token");
    };
    let Some(entry) = state.allowlist.iter().find(|e| e.api_key == key) else {
        return fail(StatusCode::FORBIDDEN, "api key not in allowlist");
    };
    if !PushState::ip_matches(&entry.ip_or_cidr, addr.ip()) {
        return fail(StatusCode::FORBIDDEN, "source ip not allowed");
    }
    if let Some(limit) = entry.rate_limit {
        if !PushState::rate_check(&state.api_counts, key, limit) {
            return fail(StatusCode::TOO_MANY_REQUESTS, "api key rate limited");
        }
    }
    if !PushState::rate_check(&state.token_counts, &req.fcm_token, DEFAULT_TOKEN_RATE) {
        return fail(StatusCode::TOO_MANY_REQUESTS, "fcm token rate limited");
    }
    match send_fcm(&state, &req).await {
        Ok(()) => (StatusCode::OK, Json(PushResponse { ok: true, error: None, stale: false }))
            .into_response(),
        Err((status, resp)) => (status, Json(resp)).into_response(),
    }
}

pub fn router(state: Arc<PushState>) -> Router {
    Router::new().route("/push", post(handle_push)).with_state(state)
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::body::Body;
    use axum::http::Request;
    use tower::ServiceExt;

    fn entry(key: &str, ip: &str, rate: Option<u32>) -> AllowEntry {
        AllowEntry {
            label: "t".into(),
            api_key: key.into(),
            ip_or_cidr: ip.into(),
            rate_limit: rate,
        }
    }

    fn bare_state(allow: Vec<AllowEntry>) -> PushState {
        PushState {
            allowlist: allow,
            sa: None,
            project_id: None,
            token_cache: Mutex::new(None),
            api_counts: Mutex::new(HashMap::new()),
            token_counts: Mutex::new(HashMap::new()),
        }
    }

    fn req(auth: Option<&str>, src: SocketAddr, body: &str) -> Request<Body> {
        let mut b = Request::builder().method("POST").uri("/push").header("content-type", "application/json").extension(axum::extract::ConnectInfo(src));
        if let Some(a) = auth {
            b = b.header("authorization", a);
        }
        b.body(Body::from(body.to_string())).unwrap()
    }

    #[test]
    fn notification_body_maps_known_kinds_and_falls_back() {
        assert_eq!(notification_body("end_turn"), "会话有新回复");
        assert_eq!(notification_body("turn_error"), "一次执行失败了，点开查看");
        assert_eq!(notification_body("confirm"), "Pi 需要你的确认");
        assert_eq!(notification_body("peer_offline"), "设备已离线");
        assert_eq!(notification_body("something_new"), "有新的会话事件");
    }

    #[test]
    fn ip_matches_exact_cidr_and_star() {
        let ip: IpAddr = "192.168.1.5".parse().unwrap();
        assert!(PushState::ip_matches("192.168.1.5", ip));
        assert!(!PushState::ip_matches("192.168.1.6", ip));
        assert!(PushState::ip_matches("192.168.1.0/24", ip));
        assert!(!PushState::ip_matches("192.168.2.0/24", ip));
        let v6: IpAddr = "2001:db8::1".parse().unwrap();
        assert!(PushState::ip_matches("2001:db8::/32", v6));
        assert!(!PushState::ip_matches("2001:db9::/32", v6));
        assert!(PushState::ip_matches("*", ip));
    }

    #[test]
    fn rate_check_enforces_limit() {
        let m: Mutex<HashMap<String, (u32, Instant)>> = Mutex::new(HashMap::new());
        assert!(PushState::rate_check(&m, "a", 2));
        assert!(PushState::rate_check(&m, "a", 2));
        assert!(!PushState::rate_check(&m, "a", 2));
        assert!(PushState::rate_check(&m, "b", 2));
    }

    #[tokio::test]
    async fn send_fcm_unconfigured_is_503() {
        let st = bare_state(vec![]);
        let r = PushRequest { fcm_token: "tok".into(), owner_bucket: None, payload_opaco: None };
        let (status, resp) = send_fcm(&st, &r).await.unwrap_err();
        assert_eq!(status, StatusCode::SERVICE_UNAVAILABLE);
        assert!(!resp.ok);
    }

    #[tokio::test]
    async fn handler_auth_gates() {
        let st = Arc::new(bare_state(vec![entry("k", "10.0.0.0/8", None)]));
        let app = router(st);
        let src = SocketAddr::from(([10, 0, 0, 1], 40000));
        // missing bearer -> 401
        let r = app.clone().oneshot(req(None, src, r#"{"fcm_token":"t"}"#)).await.unwrap();
        assert_eq!(r.status(), StatusCode::UNAUTHORIZED);
        // wrong key -> 403
        let r = app.clone().oneshot(req(Some("Bearer nope"), src, r#"{"fcm_token":"t"}"#)).await.unwrap();
        assert_eq!(r.status(), StatusCode::FORBIDDEN);
        // right key, wrong ip -> 403
        let bad_src = SocketAddr::from(([192, 168, 0, 1], 40000));
        let r = app.clone().oneshot(req(Some("Bearer k"), bad_src, r#"{"fcm_token":"t"}"#)).await.unwrap();
        assert_eq!(r.status(), StatusCode::FORBIDDEN);
        // right key + ip -> auth passed, unconfigured send -> 503
        let r = app.oneshot(req(Some("Bearer k"), src, r#"{"fcm_token":"t"}"#)).await.unwrap();
        assert_eq!(r.status(), StatusCode::SERVICE_UNAVAILABLE);
    }

    #[tokio::test]
    async fn handler_api_rate_limit() {
        let st = Arc::new(bare_state(vec![entry("k", "10.0.0.0/8", Some(2))]));
        let app = router(st);
        let src = SocketAddr::from(([10, 0, 0, 1], 40000));
        for i in 0..2 {
            let r = app.clone().oneshot(req(Some("Bearer k"), src, format!(r#"{{"fcm_token":"t{i}"}}"#).as_str())).await.unwrap();
            assert_eq!(r.status(), StatusCode::SERVICE_UNAVAILABLE, "call {i} should pass auth");
        }
        let r = app.oneshot(req(Some("Bearer k"), src, r#"{"fcm_token":"t9"}"#)).await.unwrap();
        assert_eq!(r.status(), StatusCode::TOO_MANY_REQUESTS);
    }
}
