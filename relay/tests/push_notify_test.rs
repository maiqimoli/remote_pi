mod common;

use common::{connect_and_auth_with_key, start_relay_with_push};
use ed25519_dalek::SigningKey;
use futures_util::SinkExt;
use serde_json::json;
use std::sync::atomic::Ordering;
use tokio::time::Duration;
use tokio_tungstenite::tungstenite::Message;

/// plan/36: `notify_event` must reach central using each subscriber's
/// pair_id (the device peer_id), not the Pi peer_id that emitted the event.
/// Without the subscribers_of fix, `tokens_for(pi_peer)` finds nothing and
/// the central receiver sees zero hits.
#[tokio::test]
async fn notify_event_routes_to_subscribers() {
    use base64::{Engine as _, engine::general_purpose::STANDARD as B64};

    // Device token is keyed by the device's own peer_id (pair_id).
    let dev_sk = SigningKey::generate(&mut rand::thread_rng());
    let dev_peer = B64.encode(dev_sk.verifying_key().to_bytes());

    let (port, hits) = start_relay_with_push(vec![(dev_peer.as_str(), "dev1", "tok")], "k".into()).await;

    // Device connects and subscribes to the Pi's rooms.
    let (mut dev_ws, _) = connect_and_auth_with_key(port, &dev_sk).await;

    // Pi connects and emits notify_event.
    let pi_sk = SigningKey::generate(&mut rand::thread_rng());
    let (mut pi_ws, pi_peer) = connect_and_auth_with_key(port, &pi_sk).await;

    dev_ws
        .send(Message::text(json!({"type": "subscribe_rooms", "peers": [pi_peer]}).to_string()))
        .await
        .unwrap();
    tokio::time::sleep(Duration::from_millis(50)).await;

    pi_ws
        .send(Message::text(json!({"type": "notify_event", "room_id": "r1", "kind": "end_turn"}).to_string()))
        .await
        .unwrap();

    for _ in 0..50 {
        if hits.load(Ordering::SeqCst) > 0 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    assert_eq!(
        hits.load(Ordering::SeqCst), 1,
        "central must be hit via subscriber pair_id, not Pi peer_id"
    );
}
