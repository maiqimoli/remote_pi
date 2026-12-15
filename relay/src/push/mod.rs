//! Push notification center (plan/36-push-notifications).
//!
//! POST /push accepts a push request from a relay-side notify_event and
//! delivers it to a device via FCM. The center enforces:
//! - allowlist: only device ids in the allowlist are addressable;
//! - rate-limit: per-device sliding window, rejects with 429;
//! - FCM sending: real sending behind env config (PUSH_ENABLED), otherwise
//!   a no-op log path so the endpoint stays exercisable in dev.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Instant;

use axum::extract::State;
use axum::http::StatusCode;
use axum::Json;
use serde::Deserialize;
use serde::Serialize;
use serde_json::json;

/// Sliding-window rate-limit entry: list of recent accept timestamps.
#[derive(Default)]
struct RateBucket {
    hits: Vec<Instant>,
}

/// Shared push state.
#[derive(Default)]
pub struct PushState {
    allowlist: Arc<Mutex<Vec<String>>>,
    buckets: Arc<Mutex<HashMap<String, RateBucket>>>,
}

impl PushState {
    pub fn new(allowlist: Vec<String>) -> Self {
        Self {
            allowlist: Arc::new(Mutex::new(allowlist)),
            buckets: Arc::new(Mutex::new(HashMap::new())),
        }
    }
}

#[derive(Deserialize)]
pub struct PushRequest {
    pub device_id: String,
    pub title: String,
    pub body: String,
    /// Optional data payload forwarded to the app (e.g. session id).
    #[serde(default)]
    pub data: Option<serde_json::Value>,
}

#[derive(Serialize)]
pub struct PushResponse {
    pub ok: bool,
    pub reason: String,
}

/// Per-device rate limit: `max_hits` acceptances within `window`.
const RATE_MAX_HITS: usize = 5;
const RATE_WINDOW: std::time::Duration = std::time::Duration::from_secs(60);

fn is_allowed(state: &PushState, device_id: &str) -> bool {
    state
        .allowlist
        .lock()
        .map(|l| l.iter().any(|id| id == device_id))
        .unwrap_or(false)
}

fn rate_ok(state: &PushState, device_id: &str) -> bool {
    let mut buckets = match state.buckets.lock() {
        Ok(b) => b,
        Err(_) => return false,
    };
    let bucket = buckets.entry(device_id.to_string()).or_default();
    let now = Instant::now();
    bucket.hits.retain(|t| now.duration_since(*t) < RATE_WINDOW);
    if bucket.hits.len() >= RATE_MAX_HITS {
        return false;
    }
    bucket.hits.push(now);
    true
}

/// FCM delivery. Real sending is gated by env config; absent config is a
/// no-op so dev/test can exercise the endpoint.
async fn send_fcm(req: &PushRequest) -> Result<(), String> {
    if std::env::var("PUSH_ENABLED").map(|v| v == "1" || v == "true").unwrap_or(false) {
        let fcm_key = std::env::var("FCM_API_KEY")
            .map_err(|_| "PUSH_ENABLED is on but FCM_API_KEY is missing".to_string())?;
        let url = format!(
            "https://fcm.googleapis.com/v1/projects/{}/messages:send", // FCM v1 path
            std::env::var("FCM_PROJECT_ID").unwrap_or_default()
        );
        let payload = json!({
            "message": {
                "token": req.device_id,
                "notification": {
                    "title": req.title,
                    "body": req.body,
                },
                "data": req.data,
            }
        });
        let resp = reqwest::Client::new()
            .post(url)
            .bearer_auth(fcm_key)
            .json(&payload)
            .send()
            .await
            .map_err(|e| format!("fcm http error: {e}"))?;
        let status = resp.status();
        if !status.is_success() {
            return Err(format!("fcm rejected: {status}"));
        }
        tracing::info!(device = %req.device_id, "push delivered via fcm_v1");
    } else {
        tracing::info!(device = %req.device_id, "push no-op (PUSH_ENABLED unset)");
    }
    Ok(())
}

/// POST /push — main entry.
pub async fn post_push(
    State(state): State<Arc<PushState>>,
    Json(req): Json<PushRequest>,
) -> (StatusCode, Json<PushResponse>) {
    let device_id = req.device_id.trim().to_string();
    if device_id.is_empty() || req.title.trim().is_empty() {
        return (StatusCode::BAD_REQUEST, Json(PushResponse {
            ok: false,
            reason: "device_id and title are required".into(),
        }));
    }
    if !is_allowed(&state, &device_id) {
        return (StatusCode::FORBIDDEN, Json(PushResponse {
            ok: false,
            reason: "device not in allowlist".into(),
        }));
    }
    if !rate_ok(&state, &device_id) {
        return (StatusCode::TOO_MANY_REQUESTS, Json(PushResponse {
            ok: false,
            reason: "device rate limit exceeded".into(),
        }));
    }
    match send_fcm(&req).await {
        Ok(()) => (StatusCode::OK, Json(PushResponse {
            ok: true,
            reason: "accepted".into(),
        })),
        Err(e) => (StatusCode::BAD_GATEWAY, Json(PushResponse {
            ok: false,
            reason: e,
        })),
    }
}
