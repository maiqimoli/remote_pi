//! relay binary — binds the unified WS + HTTP router.
//!
//! Bind address resolution (plan/75):
//!   1. `REMOTEPI_RELAY_BIND` (explicit host:port, wins over everything)
//!   2. `[::]:<port>` — dual-stack. On Linux `net.ipv6.bindv6only=0` (the
//!      default) this accepts both IPv4 and IPv6 clients, so a phone on the
//!      same IPv6 /64 can reach a self-hosted relay without adb reverse.
//!   3. `0.0.0.0:<port>` — fallback when the host has no IPv6 stack.
use std::net::SocketAddr;
use std::sync::Arc;

use anyhow::Context;
use tokio::net::TcpListener;
use tracing::{info, warn};

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt::init();

    let port: u16 = std::env::var("REMOTEPI_RELAY_PORT")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(3000);

    // Read (and memoize) the outer-envelope size ceiling once at startup, then
    // log the effective value so ops can confirm RELAY_MAX_CT_MIB took effect.
    let max_ct_bytes = relay::protocol::outer::max_ct_bytes();
    info!(max_ct_bytes, "outer envelope size limit");

    // Default puts the SQLite file (and any transient -journal) under data/,
    // so bare-metal `cargo run` doesn't litter the project root.
    let db_path =
        std::env::var("REMOTEPI_MESH_DB_PATH").unwrap_or_else(|_| "data/mesh.db".to_string());

    let mesh = Arc::new(
        relay::MeshStore::open(&db_path)
            .with_context(|| format!("failed to open mesh DB at {db_path}"))?,
    );
    info!("mesh storage opened at {db_path}");

    let presence = Arc::new(relay::PresenceManager::new());
    let rooms = Arc::new(relay::RoomManager::new());
    let metrics = Arc::new(relay::FirehoseMetrics::new());
    let registry = Arc::new(relay::PeerRegistry::new(
        presence.clone(),
        rooms.clone(),
        metrics.clone(),
    ));
    let mesh_auth = Arc::new(relay::MeshAuthCache::new());

    // Background reporter: drain firehose counters every 10 s and emit a
    // single structured log line. Quiet windows are silent.
    let metrics_for_reporter = metrics.clone();
    tokio::spawn(async move {
        let mut interval = tokio::time::interval(std::time::Duration::from_secs(
            relay::metrics::FIREHOSE_WINDOW_SECS,
        ));
        interval.tick().await; // first tick is immediate; skip it
        loop {
            interval.tick().await;
            metrics_for_reporter.report_and_reset();
        }
    });

    let token_store = std::sync::Arc::new(
        relay::push::tokens::DeviceTokenStore::open(&db_path)
            .with_context(|| format!("failed to open device token store at {db_path}"))?,
    );
    let registry_for_shutdown = registry.clone();
    let state = relay::AppState {
        started_at: std::time::Instant::now(),
        push: std::sync::Arc::new(relay::push::PushState::from_env().with_tokens(token_store)),
        registry,
        presence,
        rooms,
        mesh,
        mesh_auth,
        metrics,
    };
    let app = relay::build_router(state);

    let listener = bind_listener(port).await?;
    let addr = listener
        .local_addr()
        .map(|a| a.to_string())
        .unwrap_or_else(|_| format!("?:{port}"));
    info!("relay listening on {addr} (WebSocket + /health + /mesh)");

    axum::serve(
        listener,
        app.into_make_service_with_connect_info::<SocketAddr>(),
    )
    .with_graceful_shutdown(shutdown_signal(registry_for_shutdown))
    .await
    .context("axum::serve failed")?;

    Ok(())
}

/// Resolves to the first of SIGINT / SIGTERM / SIGHUP (a `docker stop` sends
/// SIGTERM, so the server gets to finish in-flight frames instead of being
/// killed after the 10s grace period).
#[cfg(unix)]
async fn shutdown_signal(registry: std::sync::Arc<relay::PeerRegistry>) {
    use tokio::signal::unix::{SignalKind, signal};
    let mut sigint = signal(SignalKind::interrupt()).expect("failed to install SIGINT handler");
    let mut sigterm = signal(SignalKind::terminate()).expect("failed to install SIGTERM handler");
    let mut sighup = signal(SignalKind::hangup()).expect("failed to install SIGHUP handler");
    tokio::select! {
        _ = sigint.recv() => info!("SIGINT received, shutting down"),
        _ = sigterm.recv() => info!("SIGTERM received, shutting down"),
        _ = sighup.recv() => info!("SIGHUP received, shutting down"),
    }
    // plan/127 R4: tell every live client the relay is going away so they
    // rotate to their next candidate immediately instead of waiting for the
    // TCP reset (docker stop grace is 10s — don't rely on it).
    let n = registry.broadcast_shutdown();
    info!(recipients = n, "server_shutdown broadcast");
    // Give the WS writer a moment to flush, then hard-exit: graceful shutdown
    // would otherwise wait on live WebSocket conns that never end on their own.
    tokio::time::sleep(std::time::Duration::from_millis(500)).await;
    info!("relay exiting");
}

#[cfg(not(unix))]
async fn shutdown_signal() {
    tokio::signal::ctrl_c()
        .await
        .expect("failed to install ctrl_c handler");
    info!("ctrl_c received, shutting down");
}

/// Resolves the bind address and opens the listener.
///
/// Explicit `REMOTEPI_RELAY_BIND` is authoritative (no fallback — a typo must
/// fail loudly). Otherwise prefer dual-stack `[::]` and degrade to `0.0.0.0`
/// when the host has no usable IPv6, so an IPv4-only box keeps working.
async fn bind_listener(port: u16) -> anyhow::Result<TcpListener> {
    if let Ok(explicit) = std::env::var("REMOTEPI_RELAY_BIND") {
        let listener = TcpListener::bind(&explicit)
            .await
            .with_context(|| format!("failed to bind REMOTEPI_RELAY_BIND={explicit}"))?;
        return Ok(listener);
    }

    let dual = format!("[::]:{port}");
    match TcpListener::bind(&dual).await {
        Ok(listener) => Ok(listener),
        Err(e) => {
            let v4 = format!("0.0.0.0:{port}");
            warn!(err = %e, addr = %dual, "IPv6 bind failed, falling back to IPv4-only {v4}");
            TcpListener::bind(&v4)
                .await
                .with_context(|| format!("failed to bind {v4}"))
        }
    }
}
