//! Operational endpoints: JSON `/health` and token-protected `/stats`.
//!
//! `/health` keeps returning 200 (the Docker healthcheck's `curl -sf` only
//! inspects the status code); the body is now a JSON snapshot.
//! `/stats` is enabled only when `RELAY_STATS_TOKEN` is set — requests must
//! present it via `Authorization: Bearer <t>` or `?t=<t>`.

use axum::Json;
use axum::extract::State;
use axum::http::{HeaderMap, StatusCode};
use serde::Serialize;

use crate::AppState;

#[derive(Serialize)]
pub struct PeerStat {
    /// Peer id, truncated for display.
    pub peer: String,
    pub conns: usize,
}

#[derive(Serialize)]
pub struct Stats {
    pub status: &'static str,
    pub version: &'static str,
    pub uptime_secs: u64,
    /// Live WebSocket connections (registry senders).
    pub conns: usize,
    /// Distinct peer_ids with at least one live connection.
    pub peers: usize,
    /// (peer_id, room_id) keys with at least one live connection.
    pub rooms: usize,
    pub queue_full_evictions: u64,
    pub write_deadline_stalls: u64,
    /// Live outbound queue depth across all connections (gauge).
    pub queued_frames: u64,
    /// Top connected peers, descending by conns.
    pub peers_detail: Vec<PeerStat>,
}

fn extract_token(headers: &HeaderMap, query: &Option<String>) -> Option<String> {
    if let Some(t) = headers
        .get("authorization")
        .and_then(|v| v.to_str().ok())
        .and_then(|s| s.strip_prefix("Bearer "))
        .map(str::trim)
        .filter(|t| !t.is_empty())
    {
        return Some(t.to_string());
    }
    let qs = query.as_ref()?;
    qs.split('&').find_map(|kv| {
        let (k, v) = kv.split_once('=')?;
        if k == "t" && !v.is_empty() {
            Some(v.to_string())
        } else {
            None
        }
    })
}

/// `GET /stats` — token-protected operational snapshot.
/// Returns 404 when `RELAY_STATS_TOKEN` is unset (feature disabled).
pub async fn get_stats(
    State(state): State<AppState>,
    headers: HeaderMap,
    axum::extract::RawQuery(raw): axum::extract::RawQuery,
) -> Result<Json<Stats>, StatusCode> {
    let want = match std::env::var("RELAY_STATS_TOKEN") {
        Ok(t) if !t.trim().is_empty() => t,
        _ => return Err(StatusCode::NOT_FOUND),
    };
    match extract_token(&headers, &raw) {
        Some(t) if t == want => {}
        _ => return Err(StatusCode::UNAUTHORIZED),
    }
    let (queue_full_evictions, write_deadline_stalls) = state.metrics.backpressure_snapshot();
    Ok(Json(Stats {
        status: "ok",
        version: env!("CARGO_PKG_VERSION"),
        uptime_secs: state.started_at.elapsed().as_secs(),
        conns: state.registry.online_count(),
        peers: state.registry.online_peers(),
        rooms: state.registry.active_rooms(),
        queue_full_evictions,
        write_deadline_stalls,
        queued_frames: state.metrics.queued_frames(),
        peers_detail: state
            .registry
            .peer_detail(8)
            .into_iter()
            .map(|(p, c)| PeerStat {
                peer: p.chars().take(12).collect(),
                conns: c,
            })
            .collect(),
    }))
}

/// `GET /health` — JSON body; still 200 while the service is up.
pub async fn health_json(State(state): State<AppState>) -> Json<serde_json::Value> {
    Json(serde_json::json!({
        "status": "ok",
        "version": env!("CARGO_PKG_VERSION"),
        "git_commit": crate::GIT_COMMIT,
        "uptime_secs": state.started_at.elapsed().as_secs(),
        "conns": state.registry.online_count(),
        "peers": state.registry.online_peers(),
        "rooms": state.registry.active_rooms(),
    }))
}
