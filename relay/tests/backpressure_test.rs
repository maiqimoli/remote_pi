//! Slow-consumer backpressure. A peer that stops reading must be
//! disconnected by the relay instead of pinning its routing task and
//! buffering for it without bound, while the rest of the room keeps working.

mod common;

use std::time::Duration;

use common::{WsStream, connect_and_auth, start_relay};
use futures_util::{SinkExt, StreamExt};
use serde_json::{Value, json};
use tokio_tungstenite::tungstenite::Message;

/// Enough 2 KiB frames to overflow any realistic socket buffer (≈ 40 MiB),
/// so the relay has to decide what to do with what the peer is not reading.
const FLOOD_FRAMES: usize = 20_000;
const FLOOD_CT_BYTES: usize = 2 * 1024;

/// Serializes tests that mutate process-global env (RELAY_STATS_TOKEN).
static ENV_LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
/// Generous upper bound for the relay to notice and reap a stalled peer.
const REAP_WITHIN: Duration = Duration::from_secs(30);

fn ct(n: usize) -> String {
    "A".repeat(n)
}

async fn send_json(ws: &mut WsStream, v: Value) {
    ws.send(Message::text(v.to_string())).await.unwrap();
}

async fn subscribe(ws: &mut WsStream, peer: &str) {
    send_json(ws, json!({"type": "subscribe_rooms", "peers": [peer]})).await;
}

/// Reads the next frame as JSON; `None` if nothing arrives within `within`
/// or the stream closes.
async fn next_json(ws: &mut WsStream, within: Duration) -> Option<Value> {
    let msg = tokio::time::timeout(within, ws.next()).await.ok()??;
    let msg = msg.ok()?;
    let text = msg.to_text().expect("text frame");
    Some(serde_json::from_str(text).unwrap())
}

/// Reads frames until one satisfies `pred`, failing the test if none arrives
/// within `within` (frames pushed before it, e.g. room snapshots, are skipped).
async fn await_json(ws: &mut WsStream, within: Duration, pred: impl Fn(&Value) -> bool) -> Value {
    let deadline = tokio::time::Instant::now() + within;
    loop {
        let left = deadline.saturating_duration_since(tokio::time::Instant::now());
        let v = next_json(ws, left)
            .await
            .expect("relay did not send the expected frame in time");
        if pred(&v) {
            return v;
        }
    }
}

#[tokio::test]
async fn stalled_peer_is_evicted_and_the_room_keeps_working() {
    let port = start_relay().await;
    let (mut healthy, healthy_pk) = connect_and_auth(port).await; // never written to
    let (mut stalled, stalled_pk) = connect_and_auth(port).await; // never reads
    let (mut observer, _) = connect_and_auth(port).await;
    let (mut flooder, flooder_pk) = connect_and_auth(port).await;
    subscribe(&mut observer, &stalled_pk).await;

    let frame = json!({"peer": stalled_pk, "ct": ct(FLOOD_CT_BYTES)}).to_string();
    for _ in 0..FLOOD_FRAMES {
        flooder.send(Message::text(frame.clone())).await.unwrap();
    }

    // The stalled peer is disconnected and its subscribers are told.
    let ended = await_json(&mut observer, REAP_WITHIN, |v| v["type"] == "room_ended").await;
    assert_eq!(ended["peer"], json!(stalled_pk));

    // Everyone else is untouched and still routable, end to end.
    send_json(
        &mut observer,
        json!({"type": "rooms_check", "peers": [healthy_pk]}),
    )
    .await;
    let rooms = await_json(&mut observer, REAP_WITHIN, |v| v["type"] == "rooms").await;
    assert_eq!(rooms["peer"], json!(healthy_pk));
    assert!(!rooms["rooms"].as_array().unwrap().is_empty());

    send_json(&mut flooder, json!({"peer": healthy_pk, "ct": ct(16)})).await;
    let got = await_json(&mut healthy, REAP_WITHIN, |_| true).await;
    assert_eq!(got["peer"], json!(flooder_pk));
    assert_eq!(got["ct"], json!(ct(16)));

    // The stalled socket is really closed, not just deregistered: whatever
    // backlog the kernel already holds is followed by close / EOF / reset.
    loop {
        let next = tokio::time::timeout(REAP_WITHIN, stalled.next()).await;
        match next {
            Ok(Some(Ok(Message::Text(_)))) | Ok(Some(Ok(Message::Binary(_)))) => continue,
            other => {
                assert!(
                    matches!(
                        other,
                        Err(_) | Ok(None) | Ok(Some(Err(_))) | Ok(Some(Ok(Message::Close(_))))
                    ),
                    "stalled peer socket must be closed, got {other:?}"
                );
                break;
            }
        }
    }
}

#[tokio::test]
async fn write_to_a_stalled_socket_is_bounded_by_the_write_deadline() {
    let port = start_relay().await;
    let (_stalled, stalled_pk) = connect_and_auth(port).await; // never reads
    let (mut observer, _) = connect_and_auth(port).await;
    let (mut flooder, _) = connect_and_auth(port).await;
    subscribe(&mut observer, &stalled_pk).await;

    // 600 frames stay far below the outbound queue cap, so the queue never
    // overflows (≈ 47 MiB still outgrows the socket buffers): only the write
    // deadline can reap this peer.
    let frame = json!({"peer": stalled_pk, "ct": ct(80 * 1024)}).to_string();
    for _ in 0..600 {
        flooder.send(Message::text(frame.clone())).await.unwrap();
    }

    let ended = await_json(&mut observer, REAP_WITHIN, |v| v["type"] == "room_ended").await;
    assert_eq!(ended["peer"], json!(stalled_pk));
}

/// Causal control: the flood is ordinary, deliverable traffic. A peer that
/// keeps reading receives all of it, so the failures of the stalled cases are
/// about the consumer that stopped reading, not about the frames.
#[tokio::test]
async fn a_peer_that_reads_gets_the_whole_flood() {
    let port = start_relay().await;
    let (mut reader, reader_pk) = connect_and_auth(port).await;
    let (flooder, flooder_pk) = connect_and_auth(port).await;
    let frames = 300;
    let frame = json!({"peer": reader_pk, "ct": ct(FLOOD_CT_BYTES)}).to_string();
    tokio::spawn(async move {
        let mut flooder = flooder;
        for _ in 0..frames {
            flooder.send(Message::text(frame.clone())).await.unwrap();
        }
    });

    let deadline = tokio::time::Instant::now() + REAP_WITHIN;
    let mut got = 0;
    while got < frames {
        let left = deadline.saturating_duration_since(tokio::time::Instant::now());
        let v = next_json(&mut reader, left)
            .await
            .unwrap_or_else(|| panic!("flood stalled after {got}/{frames} frames"));
        if v.get("ct").is_none() {
            continue;
        }
        assert_eq!(v["peer"], json!(flooder_pk));
        assert_eq!(v["ct"], json!(ct(FLOOD_CT_BYTES)));
        got += 1;
    }
}

#[tokio::test]
async fn stats_exposes_backpressure_counters() {
    let _env_guard = ENV_LOCK.lock().await;
    // Single-threaded test setup, before any relay task could read the env.
    unsafe {
        std::env::set_var("RELAY_STATS_TOKEN", "plan86-stats-token");
    }
    let port = start_relay().await;

    let stats = |port: u16| async move {
        reqwest::Client::new()
            .get(format!("http://127.0.0.1:{port}/stats"))
            .bearer_auth("plan86-stats-token")
            .send()
            .await
            .expect("GET /stats")
            .error_for_status()
            .expect("/stats must answer 200")
            .json::<Value>()
            .await
            .expect("stats json")
    };

    let before = stats(port).await;
    let q0 = before["queue_full_evictions"]
        .as_u64()
        .expect("queue_full_evictions must be a u64 in /stats");
    let w0 = before["write_deadline_stalls"]
        .as_u64()
        .expect("write_deadline_stalls must be a u64 in /stats");

    // Phase 1: outbound-queue overflow (2 KiB x 20k) raises the eviction
    // counter, exactly like the eviction test above.
    let (mut stalled1, s1) = connect_and_auth(port).await; // never reads
    let (mut observer, _) = connect_and_auth(port).await;
    let (mut flooder, _) = connect_and_auth(port).await;
    subscribe(&mut observer, &s1).await;
    let frame = json!({"peer": s1, "ct": ct(FLOOD_CT_BYTES)}).to_string();
    for _ in 0..FLOOD_FRAMES {
        flooder.send(Message::text(frame.clone())).await.unwrap();
    }
    let _ended = await_json(&mut observer, REAP_WITHIN, |v| v["type"] == "room_ended").await;

    // Phase 2: a write-deadline stall (80 KiB x 600, far below the queue cap
    // but past every socket buffer) raises the stall counter.
    let (mut stalled2, s2) = connect_and_auth(port).await; // never reads
    subscribe(&mut observer, &s2).await;
    let big = json!({"peer": s2, "ct": ct(80 * 1024)}).to_string();
    for _ in 0..600 {
        flooder.send(Message::text(big.clone())).await.unwrap();
    }
    let _ended = await_json(&mut observer, REAP_WITHIN, |v| v["type"] == "room_ended").await;

    let after = stats(port).await;
    let q1 = after["queue_full_evictions"]
        .as_u64()
        .expect("queue field after");
    let w1 = after["write_deadline_stalls"]
        .as_u64()
        .expect("stall field after");
    assert!(q1 > q0, "queue_full_evictions must rise: {q0} -> {q1}");
    assert!(w1 > w0, "write_deadline_stalls must rise: {w0} -> {w1}");
    let _ = stalled1.next().await;
    let _ = stalled2.next().await;
}

#[tokio::test]
async fn stats_queue_depth_gauge_returns_to_zero_after_healthy_consumption() {
    let _env_guard = ENV_LOCK.lock().await;
    // Single-threaded test setup, before any relay task could read the env.
    unsafe {
        std::env::set_var("RELAY_STATS_TOKEN", "plan87-stats-token");
    }
    let port = start_relay().await;

    let stats = |port: u16| async move {
        reqwest::Client::new()
            .get(format!("http://127.0.0.1:{port}/stats"))
            .bearer_auth("plan87-stats-token")
            .send()
            .await
            .expect("GET /stats")
            .error_for_status()
            .expect("/stats must answer 200")
            .json::<Value>()
            .await
            .expect("stats json")
    };

    let before = stats(port).await;
    assert_eq!(before["queued_frames"].as_u64(), Some(0), "基线水位应为 0");

    let (mut sender, _) = connect_and_auth(port).await;
    let (mut reader, reader_pk) = connect_and_auth(port).await;

    let frame = json!({"peer": reader_pk, "ct": ct(1024)}).to_string();
    for _ in 0..100 {
        sender.send(Message::text(frame.clone())).await.unwrap();
    }

    // 读者收完全部 100 帧（与 a_peer_that_reads_gets_the_whole_flood 相同断言形状）。
    let deadline = tokio::time::Instant::now() + REAP_WITHIN;
    let mut got = 0;
    while got < 100 {
        let left = deadline.saturating_duration_since(tokio::time::Instant::now());
        let v = next_json(&mut reader, left)
            .await
            .unwrap_or_else(|| panic!("healthy consumption stalled at {got}/100"));
        if v.get("ct").is_none() {
            continue;
        }
        got += 1;
    }
    assert_eq!(got, 100);
    drop(sender);
    drop(reader);

    // 水位归零：每帧 recv 递减 + 连接任务退出 flush 残余。
    let zero_by = tokio::time::Instant::now() + std::time::Duration::from_secs(5);
    loop {
        let now = stats(port).await;
        if now["queued_frames"].as_u64() == Some(0) {
            break;
        }
        assert!(
            tokio::time::Instant::now() < zero_by,
            "消费完成后水位未归零: {now}"
        );
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    }
}
