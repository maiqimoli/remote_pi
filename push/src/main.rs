use std::sync::Arc;

use push_central::{router, PushState};

#[tokio::main]
async fn main() {
    let state = Arc::new(PushState::from_env());
    let port: u16 = std::env::var("PORT")
        .ok()
        .and_then(|p| p.parse().ok())
        .unwrap_or(8080);
    let app = router(Arc::clone(&state));
    let listener = tokio::net::TcpListener::bind(format!("0.0.0.0:{port}"))
        .await
        .expect("bind failed");
    println!("push-central listening on :{port}, notify_enabled={}", state.notify_enabled());
    axum::serve(
        listener,
        app.into_make_service_with_connect_info::<std::net::SocketAddr>(),
    )
    .await
    .expect("server error");
}
