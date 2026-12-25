//! Push notification central (plan/36-push-notifications, step 1).
//!
//! `POST /push` accepts push requests from an allowlisted relay caller and
//! delivers them via FCM HTTP v1 using a Google service account (OAuth2 JWT
//! bearer flow, cached access token).
//!
//! Spec (plan/36):
//! - body `{ fcm_token, owner_bucket, payload_opaco }`
//! - header `Authorization: Bearer <api_key>`
//! - allowlist entries `{ label, api_key, ip_or_cidr, rate_limit }` via env `PUSH_ALLOWLIST` (JSON array)
//! - rate-limit per api_key (caller ceiling) + per fcm_token (anti-spam), ephemeral in-memory
//! - env: `PUSH_ALLOWLIST`, `GOOGLE_APPLICATION_CREDENTIALS`, `FCM_PROJECT_ID`
//! - FCM errors `UNREGISTERED` / `NOT_FOUND` are reported back (`stale: true`) so the relay can GC the token

use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use axum::extract::{ConnectInfo, State};
use axum::http::{HeaderMap, StatusCode};
use axum::Json;
use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine as _;
use ring::rand::SystemRandom;
use ring::signature::{RsaKeyPair, RSA_PKCS1_SHA256};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

pub mod tokens;
use tokens::DeviceTokenStore;

/// One allowlist entry from `PUSH_ALLOWLIST` (JSON array).
#[derive(Clone, Deserialize)]
pub struct AllowEntry {
    pub label: String,
    pub api_key: String,
    #[serde(default)]
    pub ip_or_cidr: Option<String>,
    /// Requests per minute allowed for this caller (default 60).
    #[serde(default)]
    pub rate_limit: Option<usize>,
}

/// Google service account credentials (from `GOOGLE_APPLICATION_CREDENTIALS`).
struct ServiceAccount {
    client_email: String,
    private_key_pem: String,
    token_uri: String,
}

/// Shared push state.
pub struct PushState {
    allowlist: Vec<AllowEntry>,
    caller_hits: Mutex<HashMap<String, Vec<Instant>>>,
    token_hits: Mutex<HashMap<String, Vec<Instant>>>,
    sa: Option<ServiceAccount>,
    project_id: Option<String>,
    token_cache: Mutex<Option<(String, Instant)>>,
    /// Device token store (relay migration 002).
    tokens: Option<Arc<DeviceTokenStore>>,
    /// Relay→central push path config (plan/36 step 3).
    central_url: Option<String>,
    central_key: Option<String>,
    /// Max notify pushes per owner key per minute (0 = unlimited).
    owner_rate: usize,
    /// Owner keys that must never receive push.
    owner_block: Vec<String>,
    owner_hits: Mutex<HashMap<String, Vec<Instant>>>,
}

impl PushState {
    /// Build with an explicit allowlist (tests / programmatic use).
    pub fn with_allowlist(allowlist: Vec<AllowEntry>) -> Self {
        Self {
            allowlist,
            caller_hits: Mutex::new(HashMap::new()),
            token_hits: Mutex::new(HashMap::new()),
            sa: None,
            project_id: None,
            token_cache: Mutex::new(None),
            tokens: None,
            central_url: None,
            central_key: None,
            owner_rate: 0,
            owner_block: Vec::new(),
            owner_hits: Mutex::new(HashMap::new()),
        }
    }

    /// Configure the relay→central push path (plan/36 step 3).
    pub fn with_central(
        mut self,
        url: Option<String>,
        key: Option<String>,
        owner_rate: usize,
        owner_block: Vec<String>,
    ) -> Self {
        self.central_url = url.filter(|s| !s.trim().is_empty());
        self.central_key = key.filter(|s| !s.trim().is_empty());
        self.owner_rate = owner_rate;
        self.owner_block = owner_block;
        self
    }

    /// Push dispatch is active only when both URL and API key are set.
    pub fn notify_enabled(&self) -> bool {
        self.central_url.is_some() && self.central_key.is_some()
    }

    pub fn is_blocked(&self, owner: &str) -> bool {
        self.owner_block.iter().any(|b| b == owner)
    }

    /// Per-owner rate gate (owner_rate requests per minute; 0 = unlimited).
    pub fn allow_owner(&self, owner: &str) -> bool {
        if self.owner_rate == 0 {
            return true;
        }
        rate_check(&self.owner_hits, owner, self.owner_rate, RATE_WINDOW)
    }

    pub fn tokens_for(&self, pair_id: &str) -> Result<Vec<tokens::DeviceToken>, String> {
        let store = self.tokens.as_ref().ok_or("device token store not configured")?;
        store.list_for_pair(pair_id).map_err(|e| e.to_string())
    }

    pub fn gc_token(&self, fcm_token: &str) {
        if let Some(store) = self.tokens.as_ref() {
            if let Err(e) = store.delete_token(fcm_token) {
                tracing::warn!(error = %e, "device token GC failed");
            }
        }
    }

    /// Dispatch a `notify_event` push to every registered device of `owner`.
    /// Non-blocking: each token is sent in its own spawned task. No-op when
    /// push is not configured (no URL/key), owner is blocked, or rate-limited.
    pub async fn dispatch_notify(self: &Arc<Self>, owner: &str, room_id: &str, kind: &str) {
        if !self.notify_enabled() {
            return;
        }
        if self.is_blocked(owner) {
            return;
        }
        if !self.allow_owner(owner) {
            tracing::debug!(owner = %owner, "notify_event throttled by owner rate limit");
            return;
        }
        let tokens = match self.tokens_for(owner) {
            Ok(t) => t,
            Err(e) => {
                tracing::warn!(error = %e, "notify_event: token lookup failed");
                return;
            }
        };
        let Some(url) = self.central_url.clone() else { return };
        let Some(key) = self.central_key.clone() else { return };
        for tok in tokens {
            let state = Arc::clone(self);
            let url = url.clone();
            let key = key.clone();
            let owner = owner.to_string();
            let room_id = room_id.to_string();
            let kind = kind.to_string();
            tokio::spawn(async move {
                let body = json!({
                    "fcm_token": tok.fcm_token,
                    "owner_bucket": owner,
                    "payload_opaco": { "room_id": room_id, "kind": kind },
                });
                match reqwest::Client::new()
                    .post(&url)
                    .bearer_auth(&key)
                    .json(&body)
                    .send()
                    .await
                {
                    Ok(resp) => {
                        let status = resp.status();
                        let v: Value = resp.json().await.unwrap_or(Value::Null);
                        if v.get("stale").and_then(|s| s.as_bool()).unwrap_or(false) {
                            state.gc_token(&tok.fcm_token);
                        } else if !status.is_success() {
                            tracing::warn!(status = %status, "central push request failed");
                        }
                    }
                    Err(e) => tracing::warn!(error = %e, "central push request error"),
                }
            });
        }
    }

    /// Attach the device token store (opened by main on the mesh DB).
    pub fn with_tokens(mut self, store: Arc<DeviceTokenStore>) -> Self {
        self.tokens = Some(store);
        self
    }

    /// UPSERT a device push token (control frame `register_push_token`).
    pub fn upsert_token(
        &self,
        pair_id: &str,
        device_id: &str,
        fcm_token: &str,
        platform: &str,
        updated_at: i64,
    ) -> Result<(), String> {
        let store = self.tokens.as_ref().ok_or("device token store not configured")?;
        store
            .upsert(pair_id, device_id, fcm_token, platform, updated_at)
            .map_err(|e| e.to_string())
    }

    /// Build from environment (`PUSH_ALLOWLIST`, `GOOGLE_APPLICATION_CREDENTIALS`,
    /// `FCM_PROJECT_ID`). Missing config degrades gracefully: requests fail with
    /// 503 instead of panicking.
    pub fn from_env() -> Self {
        let allowlist: Vec<AllowEntry> = std::env::var("PUSH_ALLOWLIST")
            .ok()
            .and_then(|raw| serde_json::from_str::<Vec<AllowEntry>>(&raw).ok())
            .unwrap_or_default();

        let sa = std::env::var("GOOGLE_APPLICATION_CREDENTIALS")
            .ok()
            .and_then(|path| std::fs::read_to_string(path).ok())
            .and_then(|raw| serde_json::from_str::<Value>(&raw).ok())
            .and_then(|v| {
                Some(ServiceAccount {
                    client_email: v["client_email"].as_str()?.to_string(),
                    private_key_pem: v["private_key"].as_str()?.to_string(),
                    token_uri: v["token_uri"]
                        .as_str()
                        .unwrap_or("https://oauth2.googleapis.com/token")
                        .to_string(),
                })
            });

        let project_id = std::env::var("FCM_PROJECT_ID").ok().filter(|s| !s.is_empty());

        Self {
            allowlist,
            caller_hits: Mutex::new(HashMap::new()),
            token_hits: Mutex::new(HashMap::new()),
            sa,
            project_id,
            token_cache: Mutex::new(None),
            tokens: None,
            central_url: std::env::var("REMOTEPI_PUSH_URL").ok().filter(|s| !s.trim().is_empty()),
            central_key: std::env::var("REMOTEPI_PUSH_API_KEY").ok().filter(|s| !s.trim().is_empty()),
            owner_rate: std::env::var("REMOTEPI_PUSH_OWNER_RATE")
                .ok()
                .and_then(|v| v.parse().ok())
                .unwrap_or(0),
            owner_block: std::env::var("REMOTEPI_PUSH_OWNER_BLOCK")
                .ok()
                .map(|v| v.split(',').map(|s| s.trim().to_string()).filter(|s| !s.is_empty()).collect())
                .unwrap_or_default(),
            owner_hits: Mutex::new(HashMap::new()),
        }
    }
}

#[derive(Deserialize)]
pub struct PushRequest {
    pub fcm_token: String,
    #[serde(default)]
    pub owner_bucket: Option<String>,
    /// Opaque payload forwarded to the app as FCM `data`.
    #[serde(default)]
    pub payload_opaco: Option<Value>,
}

#[derive(Serialize)]
pub struct PushResponse {
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    /// `true` when FCM reports the token is dead (UNREGISTERED / NOT_FOUND):
    /// the relay should GC it.
    pub stale: bool,
}

const RATE_WINDOW: Duration = Duration::from_secs(60);
const DEFAULT_CALLER_RATE: usize = 60;
const TOKEN_RATE_MAX: usize = 20;

fn rate_check(
    map: &Mutex<HashMap<String, Vec<Instant>>>,
    key: &str,
    max: usize,
    window: Duration,
) -> bool {
    let mut g = match map.lock() {
        Ok(g) => g,
        Err(_) => return false,
    };
    let v = g.entry(key.to_string()).or_default();
    let now = Instant::now();
    v.retain(|t| now.duration_since(*t) < window);
    if v.len() >= max {
        return false;
    }
    v.push(now);
    true
}

/// Exact IP or CIDR match (IPv4 + IPv6).
fn ip_matches(rule: &str, ip: IpAddr) -> bool {
    let rule = rule.trim();
    if let Some((net, bits)) = rule.split_once('/') {
        let bits: u32 = match bits.parse() {
            Ok(b) => b,
            Err(_) => return false,
        };
        match (net.parse::<IpAddr>(), ip) {
            (Ok(IpAddr::V4(n)), IpAddr::V4(a)) => {
                let b = bits.min(32);
                (u32::from(n) >> (32 - b)) == (u32::from(a) >> (32 - b))
            }
            (Ok(IpAddr::V6(n)), IpAddr::V6(a)) => {
                let b = bits.min(128);
                (u128::from(n) >> (128 - b)) == (u128::from(a) >> (128 - b))
            }
            _ => false,
        }
    } else {
        rule.parse::<IpAddr>().map(|n| n == ip).unwrap_or(false)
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

async fn access_token(state: &PushState) -> Result<String, String> {
    if let Ok(g) = state.token_cache.lock() {
        if let Some((tok, exp)) = g.as_ref() {
            if Instant::now() < *exp {
                return Ok(tok.clone());
            }
        }
    }
    let sa = state.sa.as_ref().ok_or("push central not configured (GOOGLE_APPLICATION_CREDENTIALS)")?;
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|e| e.to_string())?
        .as_secs();
    let jwt = sign_jwt(sa, now)?;
    let client = reqwest::Client::new();
    let resp = send_retry(|| {
        client.post(&sa.token_uri).form(&[
            ("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"),
            ("assertion", &jwt),
        ])
    })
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
    let exp = Instant::now() + Duration::from_secs(expires_in.saturating_sub(60));
    if let Ok(mut g) = state.token_cache.lock() {
        *g = Some((tok.clone(), exp));
    }
    Ok(tok)
}

/// Send a request built by `mk`, retrying transport errors and 5xx
/// responses up to 3 attempts (300ms/600ms backoff). Google's OAuth/FCM
/// endpoints are occasionally unreachable for a few seconds; without this
/// a single transient TLS error silently drops the notification.
async fn send_retry(
    mut mk: impl FnMut() -> reqwest::RequestBuilder,
) -> Result<reqwest::Response, reqwest::Error> {
    let mut attempt = 0u32;
    loop {
        attempt += 1;
        match mk().send().await {
            Ok(resp) => {
                if resp.status().is_server_error() && attempt < 3 {
                    tokio::time::sleep(Duration::from_millis(300 * attempt as u64)).await;
                    continue;
                }
                return Ok(resp);
            }
            Err(e) => {
                if attempt >= 3 {
                    return Err(e);
                }
                tokio::time::sleep(Duration::from_millis(300 * attempt as u64)).await;
            }
        }
    }
}

/// Convert the opaque payload into FCM `data` (string map).
/// Tray text per notify_event kind (plan/127 增强跟进). dispatch_notify
/// sends kinds opaquely; unknown kinds fall back to a generic line.
fn notification_body(kind: &str) -> &'static str {
    match kind {
        "end_turn" => "会话有新回复",
        "turn_error" => "一次执行失败了，点开查看",
        "confirm" => "Pi 需要你的确认",
        "peer_offline" => "设备已离线",
        _ => "有新的会话事件",
    }
}

fn data_map(payload: &Option<Value>) -> serde_json::Map<String, Value> {
    let mut out = serde_json::Map::new();
    if let Some(Value::Object(m)) = payload {
        for (k, v) in m {
            let s = match v {
                Value::String(s) => s.clone(),
                Value::Null => continue,
                other => other.to_string(),
            };
            out.insert(k.clone(), Value::String(s));
        }
    }
    out
}

async fn send_fcm(
    state: &PushState,
    req: &PushRequest,
) -> Result<(), (StatusCode, PushResponse)> {
    let sa = state.sa.as_ref().ok_or_else(|| {
        (
            StatusCode::SERVICE_UNAVAILABLE,
            PushResponse {
                ok: false,
                error: Some("push central not configured".into()),
                stale: false,
            },
        )
    })?;
    let _ = sa;
    let project = state.project_id.as_ref().ok_or_else(|| {
        (
            StatusCode::SERVICE_UNAVAILABLE,
            PushResponse {
                ok: false,
                error: Some("FCM_PROJECT_ID not configured".into()),
                stale: false,
            },
        )
    })?;
    let token = access_token(state).await.map_err(|e| {
        (
            StatusCode::BAD_GATEWAY,
            PushResponse {
                ok: false,
                error: Some(e),
                stale: false,
            },
        )
    })?;

    let mut data = data_map(&req.payload_opaco);
    if let Some(bucket) = &req.owner_bucket {
        data.entry("owner_bucket".to_string())
            .or_insert_with(|| Value::String(bucket.clone()));
    }
    // Notification body: explicit "body" in the opaque payload wins;
    // otherwise map the event kind (end_turn/turn_error/confirm/peer_offline)
    // to a localized tray line. Unknown kinds fall back to a generic text.
    let body_text = req
        .payload_opaco
        .as_ref()
        .and_then(|p| p.get("body"))
        .and_then(|b| b.as_str())
        .map(str::to_string)
        .unwrap_or_else(|| {
            let kind = req
                .payload_opaco
                .as_ref()
                .and_then(|p| p.get("kind"))
                .and_then(|k| k.as_str())
                .unwrap_or("end_turn");
            notification_body(kind).to_string()
        });
    let payload = json!({
        "message": {
            "token": req.fcm_token,
            "notification": {
                "title": std::env::var("PUSH_TITLE").unwrap_or_else(|_| "Remote Pi".to_string()),
                "body": body_text,
            },
            "data": data,
        }
    });

    let url = format!("https://fcm.googleapis.com/v1/projects/{project}/messages:send");
    let client = reqwest::Client::new();
    let resp = send_retry(|| client.post(&url).bearer_auth(&token).json(&payload))
        .await
        .map_err(|e| {
            (
                StatusCode::BAD_GATEWAY,
                PushResponse {
                    ok: false,
                    error: Some(format!("fcm http error: {e}")),
                    stale: false,
                },
            )
        })?;

    let status = resp.status();
    if status.is_success() {
        return Ok(());
    }
    let v: Value = resp.json().await.unwrap_or(Value::Null);
    let err_text = v["error"]["message"]
        .as_str()
        .unwrap_or("fcm error")
        .to_string();
    let stale = is_stale_token_error(&v);
    Err((
        if stale { StatusCode::OK } else { StatusCode::BAD_GATEWAY },
        PushResponse {
            ok: false,
            error: Some(err_text),
            stale,
        },
    ))
}

fn is_stale_token_error(v: &Value) -> bool {
    if let Some(details) = v["error"]["details"].as_array() {
        for d in details {
            if d["errorCode"].as_str() == Some("UNREGISTERED") {
                return true;
            }
        }
    }
    let status = v["error"]["status"].as_str().unwrap_or("");
    if status == "NOT_FOUND" || status == "UNREGISTERED" {
        return true;
    }
    let msg = v["error"]["message"].as_str().unwrap_or("");
    msg.contains("UNREGISTERED") || msg.contains("Requested entity was not found")
}

/// POST /push — main entry.
pub async fn post_push(
    State(state): State<Arc<PushState>>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    Json(req): Json<PushRequest>,
) -> (StatusCode, Json<PushResponse>) {
    let bearer = headers
        .get("authorization")
        .and_then(|h| h.to_str().ok())
        .and_then(|s| s.strip_prefix("Bearer "))
        .map(|s| s.trim().to_string());
    let Some(api_key) = bearer else {
        return (
            StatusCode::FORBIDDEN,
            Json(PushResponse {
                ok: false,
                error: Some("missing bearer api_key".into()),
                stale: false,
            }),
        );
    };
    let Some(entry) = state.allowlist.iter().find(|e| e.api_key == api_key) else {
        return (
            StatusCode::FORBIDDEN,
            Json(PushResponse {
                ok: false,
                error: Some("api_key not in allowlist".into()),
                stale: false,
            }),
        );
    };
    if let Some(rule) = &entry.ip_or_cidr {
        if !rule.trim().is_empty() && !ip_matches(rule, peer.ip()) {
            return (
                StatusCode::FORBIDDEN,
                Json(PushResponse {
                    ok: false,
                    error: Some("source ip not allowed".into()),
                    stale: false,
                }),
            );
        }
    }
    if req.fcm_token.trim().is_empty() {
        return (
            StatusCode::BAD_REQUEST,
            Json(PushResponse {
                ok: false,
                error: Some("fcm_token is required".into()),
                stale: false,
            }),
        );
    }

    let caller_max = entry.rate_limit.unwrap_or(DEFAULT_CALLER_RATE);
    if !rate_check(&state.caller_hits, &entry.label, caller_max, RATE_WINDOW) {
        return (
            StatusCode::TOO_MANY_REQUESTS,
            Json(PushResponse {
                ok: false,
                error: Some("caller rate limit exceeded".into()),
                stale: false,
            }),
        );
    }
    if !rate_check(&state.token_hits, &req.fcm_token, TOKEN_RATE_MAX, RATE_WINDOW) {
        return (
            StatusCode::TOO_MANY_REQUESTS,
            Json(PushResponse {
                ok: false,
                error: Some("token rate limit exceeded".into()),
                stale: false,
            }),
        );
    }

    match send_fcm(&state, &req).await {
        Ok(()) => (
            StatusCode::OK,
            Json(PushResponse {
                ok: true,
                error: None,
                stale: false,
            }),
        ),
        Err((status, resp)) => (status, Json(resp)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::http::HeaderValue;

    fn state_with(entry: AllowEntry) -> Arc<PushState> {
        Arc::new(PushState::with_allowlist(vec![entry]))
    }

    fn entry(rate_limit: Option<usize>) -> AllowEntry {
        AllowEntry {
            label: "relay-test".into(),
            api_key: "secret-key".into(),
            ip_or_cidr: None,
            rate_limit,
        }
    }

    fn req() -> PushRequest {
        PushRequest {
            fcm_token: "tok-1".into(),
            owner_bucket: None,
            payload_opaco: None,
        }
    }

    fn headers(bearer: Option<&str>) -> HeaderMap {
        let mut h = HeaderMap::new();
        if let Some(b) = bearer {
            h.insert("authorization", HeaderValue::from_str(&format!("Bearer {b}")).unwrap());
        }
        h
    }

    fn peer() -> ConnectInfo<SocketAddr> {
        ConnectInfo(SocketAddr::from(([127, 0, 0, 1], 12345)))
    }

    #[tokio::test]
    async fn missing_api_key_is_403() {
        let st = state_with(entry(None));
        let (code, _) = post_push(State(st), peer(), headers(None), Json(req())).await;
        assert_eq!(code, StatusCode::FORBIDDEN);
    }

    #[tokio::test]
    async fn wrong_api_key_is_403() {
        let st = state_with(entry(None));
        let (code, _) = post_push(State(st), peer(), headers(Some("nope")), Json(req())).await;
        assert_eq!(code, StatusCode::FORBIDDEN);
    }

    #[tokio::test]
    async fn ip_not_allowed_is_403() {
        let mut e = entry(None);
        e.ip_or_cidr = Some("10.0.0.0/8".into());
        let st = state_with(e);
        let (code, _) = post_push(State(st), peer(), headers(Some("secret-key")), Json(req())).await;
        assert_eq!(code, StatusCode::FORBIDDEN);
    }

    #[tokio::test]
    async fn flood_hits_rate_limit() {
        let st = state_with(entry(Some(2)));
        // First two pass auth+rate and fail on missing FCM config (503).
        for _ in 0..2 {
            let (code, _) = post_push(State(st.clone()), peer(), headers(Some("secret-key")), Json(req())).await;
            assert_eq!(code, StatusCode::SERVICE_UNAVAILABLE);
        }
        let (code, _) = post_push(State(st), peer(), headers(Some("secret-key")), Json(req())).await;
        assert_eq!(code, StatusCode::TOO_MANY_REQUESTS);
    }

    #[tokio::test]
    async fn empty_token_is_400() {
        let st = state_with(entry(None));
        let bad = PushRequest { fcm_token: " ".into(), owner_bucket: None, payload_opaco: None };
        let (code, _) = post_push(State(st), peer(), headers(Some("secret-key")), Json(bad)).await;
        assert_eq!(code, StatusCode::BAD_REQUEST);
    }

    #[test]
    fn notification_body_maps_kinds() {
        assert_eq!(notification_body("end_turn"), "会话有新回复");
        assert_eq!(notification_body("turn_error"), "一次执行失败了，点开查看");
        assert_eq!(notification_body("confirm"), "Pi 需要你的确认");
        assert_eq!(notification_body("peer_offline"), "设备已离线");
        assert_eq!(notification_body("whatever"), "有新的会话事件");
    }

    #[test]
    fn ip_matches_cidr_and_exact() {
        assert!(ip_matches("127.0.0.1", IpAddr::V4([127, 0, 0, 1].into())));
        assert!(!ip_matches("127.0.0.2", IpAddr::V4([127, 0, 0, 1].into())));
        assert!(ip_matches("127.0.0.0/8", IpAddr::V4([127, 1, 2, 3].into())));
        assert!(!ip_matches("10.0.0.0/8", IpAddr::V4([127, 1, 2, 3].into())));
        assert!(ip_matches("2001:db8::/32", IpAddr::V6("2001:db8::1".parse().unwrap())));
    }

    #[test]
    fn stale_token_detection() {
        let unreg = json!({"error": {"details": [{"errorCode": "UNREGISTERED"}], "message": "x"}});
        assert!(is_stale_token_error(&unreg));
        let nf = json!({"error": {"status": "NOT_FOUND"}});
        assert!(is_stale_token_error(&nf));
        let other = json!({"error": {"status": "INTERNAL"}});
        assert!(!is_stale_token_error(&other));
    }
    #[test]
    fn owner_rate_isolated_per_owner() {
        let st = Arc::new(PushState::with_allowlist(vec![]).with_central(
            Some("http://x".into()),
            Some("k".into()),
            2,
            vec![],
        ));
        assert!(st.allow_owner("a"));
        assert!(st.allow_owner("a"));
        assert!(!st.allow_owner("a"));
        assert!(st.allow_owner("b"));
    }

    #[test]
    fn blocklist_blocks_owner() {
        let st = PushState::with_allowlist(vec![]).with_central(None, None, 0, vec!["bad".into()]);
        assert!(st.is_blocked("bad"));
        assert!(!st.is_blocked("good"));
    }

    #[tokio::test]
    async fn notify_disabled_without_config_is_noop() {
        let store = Arc::new(DeviceTokenStore::open_in_memory().unwrap());
        store.upsert("owner1", "dev1", "tok", "ios", 1).unwrap();
        let st = Arc::new(PushState::with_allowlist(vec![]).with_tokens(store.clone()));
        assert!(!st.notify_enabled());
        st.dispatch_notify("owner1", "room1", "end_turn").await;
        tokio::time::sleep(Duration::from_millis(50)).await;
        assert_eq!(store.count().unwrap(), 1);
    }

    #[tokio::test]
    async fn notify_event_dispatches_and_gcs_stale_token() {
        use axum::routing::post;
        use axum::Router;
        use std::sync::atomic::{AtomicUsize, Ordering};

        let hits = Arc::new(AtomicUsize::new(0));
        let hits2 = hits.clone();
        let app = Router::new().route(
            "/push",
            post(move |Json(_v): Json<Value>| {
                let hits = hits2.clone();
                async move {
                    hits.fetch_add(1, Ordering::SeqCst);
                    Json(json!({"ok": false, "stale": true, "error": "UNREGISTERED"}))
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });

        let store = Arc::new(DeviceTokenStore::open_in_memory().unwrap());
        store.upsert("owner1", "dev1", "dead-token", "ios", 1).unwrap();
        let st = Arc::new(
            PushState::with_allowlist(vec![])
                .with_tokens(store.clone())
                .with_central(Some(format!("http://{addr}/push")), Some("k".into()), 0, vec![]),
        );
        assert!(st.notify_enabled());
        st.dispatch_notify("owner1", "room1", "end_turn").await;
        for _ in 0..50 {
            if hits.load(Ordering::SeqCst) > 0 && store.count().unwrap() == 0 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        assert_eq!(hits.load(Ordering::SeqCst), 1);
        assert_eq!(store.count().unwrap(), 0, "stale token must be GCed");
    }

    #[tokio::test]
    async fn blocked_or_throttled_owner_does_not_dispatch() {
        use axum::routing::post;
        use axum::Router;
        use std::sync::atomic::{AtomicUsize, Ordering};

        let hits = Arc::new(AtomicUsize::new(0));
        let hits2 = hits.clone();
        let app = Router::new().route(
            "/push",
            post(move || {
                let hits = hits2.clone();
                async move {
                    hits.fetch_add(1, Ordering::SeqCst);
                    Json(json!({"ok": true, "stale": false}))
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });

        let store = Arc::new(DeviceTokenStore::open_in_memory().unwrap());
        store.upsert("bad-owner", "dev1", "t1", "ios", 1).unwrap();
        store.upsert("good-owner", "dev1", "t2", "ios", 1).unwrap();
        let st = Arc::new(
            PushState::with_allowlist(vec![])
                .with_tokens(store.clone())
                .with_central(
                    Some(format!("http://{addr}/push")),
                    Some("k".into()),
                    1,
                    vec!["bad-owner".into()],
                ),
        );
        st.dispatch_notify("bad-owner", "r", "end_turn").await;
        st.dispatch_notify("good-owner", "r", "end_turn").await;
        st.dispatch_notify("good-owner", "r", "end_turn").await; // throttled
        tokio::time::sleep(Duration::from_millis(200)).await;
        assert_eq!(hits.load(Ordering::SeqCst), 1, "only good-owner first notify");
    }

    #[tokio::test]
    async fn dispatch_notify_uses_pair_id_not_owner_name() {
        use axum::routing::post;
        use axum::Router;
        use std::sync::atomic::{AtomicUsize, Ordering};

        let hits = Arc::new(AtomicUsize::new(0));
        let hits2 = hits.clone();
        let app = Router::new().route(
            "/push",
            post(move |Json(v): Json<Value>| {
                let hits = hits2.clone();
                async move {
                    hits.fetch_add(1, Ordering::SeqCst);
                    assert_eq!(v["owner_bucket"], "device-pair-id");
                    Json(json!({"ok": true, "stale": false}))
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });

        let store = Arc::new(DeviceTokenStore::open_in_memory().unwrap());
        store.upsert("device-pair-id", "dev1", "tok", "ios", 1).unwrap();
        let st = Arc::new(
            PushState::with_allowlist(vec![])
                .with_tokens(store.clone())
                .with_central(Some(format!("http://{addr}/push")), Some("k".into()), 0, vec![]),
        );
        st.dispatch_notify("device-pair-id", "room1", "end_turn").await;
        for _ in 0..50 {
            if hits.load(Ordering::SeqCst) > 0 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        assert_eq!(hits.load(Ordering::SeqCst), 1);
    }

    #[tokio::test]
    async fn send_retry_retries_5xx_then_succeeds() {
        use axum::routing::post;
        use axum::Router;
        use std::sync::atomic::{AtomicUsize, Ordering};

        let hits = Arc::new(AtomicUsize::new(0));
        let hits2 = hits.clone();
        let app = Router::new().route(
            "/t",
            post(move || {
                let h = hits2.clone();
                async move {
                    let n = h.fetch_add(1, Ordering::SeqCst);
                    if n < 2 {
                        (StatusCode::INTERNAL_SERVER_ERROR, "boom")
                    } else {
                        (StatusCode::OK, "ok")
                    }
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });

        let client = reqwest::Client::new();
        let resp = send_retry(|| client.post(format!("http://{addr}/t")))
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(hits.load(Ordering::SeqCst), 3);
    }

    #[tokio::test]
    async fn send_retry_does_not_retry_4xx() {
        use axum::routing::post;
        use axum::Router;
        use std::sync::atomic::{AtomicUsize, Ordering};

        let hits = Arc::new(AtomicUsize::new(0));
        let hits2 = hits.clone();
        let app = Router::new().route(
            "/t",
            post(move || {
                let h = hits2.clone();
                async move {
                    h.fetch_add(1, Ordering::SeqCst);
                    (StatusCode::BAD_REQUEST, "nope")
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });

        let client = reqwest::Client::new();
        let resp = send_retry(|| client.post(format!("http://{addr}/t")))
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::BAD_REQUEST);
        assert_eq!(hits.load(Ordering::SeqCst), 1);
    }
}
