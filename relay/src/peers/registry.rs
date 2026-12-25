use std::collections::HashMap;
use std::sync::{
    Arc, Mutex,
    atomic::{AtomicU64, Ordering},
};
use std::time::{SystemTime, UNIX_EPOCH};

use axum::extract::ws::Message;
use tokio::sync::mpsc;
use tokio::sync::mpsc::error::TrySendError;
use tracing::warn;

use crate::metrics::FirehoseMetrics;
use crate::presence::PresenceManager;
use crate::rooms::{RoomManager, RoomMeta, RoomMetaPatch};

type RoomKey = (String, String); // (peer_id, room_id)
/// Frames one connection may have waiting in its outbound queue before the
/// relay stops buffering for it. The queue only backs up while that peer's
/// socket write is stuck, and a stuck write is already reaped by the write
/// deadline in the peer handler; this cap is the backstop against floods. It
/// is sized above what a streaming session produces during one stall window
/// (~100 frames/s for 10 s), so a slow-but-alive peer is the deadline's call
/// and the cap only trips on true floods. Count-bounded, not byte-bounded:
/// worst case is `cap × largest frame`.
pub(crate) const OUTBOUND_QUEUE_CAP: usize = 1024;

type ConnEntry = (u64, RoomMeta, mpsc::Sender<Message>);

/// A sender whose receiver is already gone, so every `try_send` fails Closed.
fn closed_sender() -> mpsc::Sender<Message> {
    let (tx, rx) = mpsc::channel(1);
    drop(rx);
    tx
}

/// Enqueues one frame for a connection without ever blocking the caller.
/// The relay forwards rather than buffers: a full queue means that peer
/// stopped draining, so it is evicted instead of silently losing frames.
/// Eviction swaps in a closed sender and leaves the entry in place; that
/// connection's routing task drains, sees the channel closed and leaves
/// through `unregister`, which is what keeps `room_ended` / `peer_offline`
/// firing exactly as for any other disconnect.
fn enqueue(
    metrics: &FirehoseMetrics,
    conn_id: u64,
    tx: &mut mpsc::Sender<Message>,
    msg: &Message,
) -> bool {
    match tx.try_send(msg.clone()) {
        Ok(()) => {
            metrics.inc_queued();
            true
        }
        Err(TrySendError::Full(_)) => {
            warn!(
                conn_id,
                cap = OUTBOUND_QUEUE_CAP,
                "outbound queue full, closing slow connection"
            );
            metrics.inc_queue_full_eviction();
            *tx = closed_sender();
            false
        }
        Err(TrySendError::Closed(_)) => false,
    }
}

/// Maps `(peer_id, room_id)` pairs to a *list* of live connections.
///
/// Plan 23 (Wave 2C) relaxed the "one connection per (peer, room)" invariant:
/// the registry now accepts N simultaneous connections at the same key —
/// representing N devices of the same human Owner (shared Ed25519 key
/// sincronizada via iCloud Keychain / Block Store). Each device authenticates
/// independently via challenge-response, so admission is still controlled by
/// possession of the private key.
///
/// When another peer forwards a message to `(owner_pk, room_id)`, every live
/// conn in the corresponding `Vec` receives a copy. The originating connection
/// skips itself via `from_conn_id`, so a multi-device app sees outgoing
/// messages only on the device that sent them.
///
/// Lifecycle events:
/// - `room_announced` fires once, when the *first* conn opens a room.
/// - `room_ended` fires once, when the *last* conn at a room disconnects.
/// - `peer_online` fires only on a real **offline → online** transition: when
///   the peer had **zero** live conns immediately before this register. A
///   second/third conn from the same peer is silently absorbed (no extra
///   `peer_online` for subscribers). The historic "ALWAYS fires" defense
///   against zombie conns was retired here because (a) clients now dedupe
///   client-side anyway and (b) it was generating a firehose of identical
///   frames whenever multiple Owner devices reconnected.
///
///   Zombie reasoning: if a phantom conn is still in the map, `was_offline ==
///   false` and we skip the emit — subscribers already think the peer is
///   online (which is still effectively true at the public protocol level).
///   When the zombie is finally cleaned, `unregister` only fires
///   `peer_offline` if the **whole** peer is gone — never wrongly while a
///   real conn is alive.
/// - `peer_offline` fires only when the peer transitions from N → 0 total
///   connections (asymmetric still: online and offline both gated by real
///   state changes, but the offline edge is the authoritative one).
#[derive(Debug)]
pub struct PeerRegistry {
    next_conn: AtomicU64,
    senders: Mutex<HashMap<RoomKey, Vec<ConnEntry>>>,
    presence: Arc<PresenceManager>,
    rooms: Arc<RoomManager>,
    metrics: Arc<FirehoseMetrics>,
}

impl PeerRegistry {
    pub fn new(
        presence: Arc<PresenceManager>,
        rooms: Arc<RoomManager>,
        metrics: Arc<FirehoseMetrics>,
    ) -> Self {
        Self {
            next_conn: AtomicU64::new(0),
            senders: Mutex::new(HashMap::new()),
            presence,
            rooms,
            metrics,
        }
    }

    /// Registers a new connection at `(peer_id, room_meta.room_id)`.
    ///
    /// Multiple connections may coexist at the same key — each gets a unique
    /// `conn_id`. `room_announced` fires only on the **first** conn at the
    /// room (to avoid spamming metadata churn). `peer_online` fires only
    /// when `was_offline_before == true` — i.e. on a real offline→online
    /// transition, not on every register. See struct-level docs.
    pub async fn register(
        &self,
        peer_id: String,
        room_meta: RoomMeta,
        tx: mpsc::Sender<Message>,
        lan_addr: Option<String>,
    ) -> u64 {
        let room_id = room_meta.room_id.clone();
        let key = (peer_id.clone(), room_id.clone());

        let conn_id = self.next_conn.fetch_add(1, Ordering::Relaxed);

        // Advertise (or clear) the peer's LAN listener before the online
        // transition fires, so peer_online carries a fresh address.
        self.presence.set_lan_addr(&peer_id, lan_addr).await;

        // Compute both flags **before** the insert so they reflect the prior
        // state of the registry.
        let (was_offline_before, is_first_in_room) = {
            let mut lock = self.senders.lock().unwrap();
            let was_offline_before = !lock.keys().any(|(p, _)| p == &peer_id);
            let is_first_in_room = !lock.contains_key(&key);
            lock.entry(key)
                .or_default()
                .push((conn_id, room_meta.clone(), tx));
            (was_offline_before, is_first_in_room)
        };

        // room_announced fires once per (peer, room) lifecycle.
        if is_first_in_room {
            let room_subs = self.rooms.subscribers_of(&peer_id).await;
            if !room_subs.is_empty() {
                let mut announced =
                    serde_json::to_value(&room_meta).expect("RoomMeta serialization is infallible");
                announced["type"] = "room_announced".into();
                announced["peer"] = peer_id.as_str().into();
                let msg = announced.to_string();
                for sub in &room_subs {
                    self.forward_to_all_rooms_of(sub, Message::Text(msg.clone()));
                }
            }
        }

        // peer_online fires only on a real offline → online transition.
        // Re-registers from a peer that already had a live conn produce no
        // new push to subscribers — they already think it's online.
        let pres_subs = self.presence.subscribers_of(&peer_id).await;
        let sub_count = pres_subs.len() as u64;
        if sub_count > 0 {
            if was_offline_before {
                let mut msg = serde_json::json!({"type": "peer_online", "peer": peer_id});
                if let Some(addr) = self.presence.lan_addr_of(&peer_id).await {
                    msg["lan_addr"] = addr.into();
                }
                let msg = msg.to_string();
                for sub in pres_subs {
                    self.forward_to_all_rooms_of(&sub, Message::Text(msg.clone()));
                }
                self.metrics.inc_peer_online_emitted(sub_count);
            } else {
                self.metrics.inc_peer_online_suppressed(sub_count);
            }
        }

        conn_id
    }

    /// Immediately pushes a `peer_online` to `subscriber` for every peer in
    /// `peers` that is currently online. Called by the handler right after
    /// `subscribe_presence` to bridge the gap when a peer subscribed *after*
    /// its target was already connected.
    pub fn backfill_presence(&self, subscriber: &str, peers: &[String]) {
        for peer in peers {
            if self.is_online(peer) {
                let msg = serde_json::json!({"type": "peer_online", "peer": peer}).to_string();
                self.forward_to_all_rooms_of(subscriber, Message::Text(msg));
            }
        }
    }

    /// Removes the connection identified by `conn_id` from the `Vec` at
    /// `(peer_id, room_id)`. When the `Vec` empties, the entry is removed and
    /// `room_ended` is broadcast; when the peer has no remaining rooms,
    /// `peer_offline` is also broadcast.
    ///
    /// Stale `conn_id`s (already removed, or never registered there) are no-ops.
    pub async fn unregister(&self, peer_id: &str, room_id: &str, conn_id: u64) {
        let now_ms = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis() as i64;

        let (room_emptied, peer_offlined) = {
            let mut lock = self.senders.lock().unwrap();
            let key = (peer_id.to_string(), room_id.to_string());
            let mut room_emptied = false;
            if let Some(v) = lock.get_mut(&key) {
                let before = v.len();
                v.retain(|(cid, _, _)| *cid != conn_id);
                let removed_something = v.len() != before;
                if v.is_empty() {
                    lock.remove(&key);
                    room_emptied = removed_something;
                }
            }
            let peer_offlined = room_emptied && !lock.keys().any(|(p, _)| p == peer_id);
            (room_emptied, peer_offlined)
        };

        if room_emptied {
            let room_subs = self.rooms.subscribers_of(peer_id).await;
            if !room_subs.is_empty() {
                let msg = serde_json::json!({
                    "type": "room_ended",
                    "peer": peer_id,
                    "room_id": room_id,
                    "since_ts": now_ms,
                })
                .to_string();
                for sub in &room_subs {
                    self.forward_to_all_rooms_of(sub, Message::Text(msg.clone()));
                }
            }
        }

        if peer_offlined {
            let pres_subs = self.presence.subscribers_of(peer_id).await;
            if !pres_subs.is_empty() {
                let msg = serde_json::json!({
                    "type": "peer_offline",
                    "peer": peer_id,
                    "since_ts": now_ms,
                })
                .to_string();
                for sub in pres_subs {
                    self.forward_to_all_rooms_of(&sub, Message::Text(msg.clone()));
                }
            }
            self.presence.record_offline(peer_id, now_ms).await;
            self.presence.unsubscribe_all(peer_id).await;
        }
    }

    /// Returns `true` if `peer_id` has at least one live connection.
    pub fn is_online(&self, peer_id: &str) -> bool {
        let lock = self.senders.lock().unwrap();
        lock.keys().any(|(p, _)| p == peer_id)
    }

    /// Returns one `RoomMeta` per distinct room of `peer_id`.
    /// Multiple conns at the same room collapse to a single entry (using
    /// the most recently registered meta for stability).
    pub fn rooms_of(&self, peer_id: &str) -> Vec<RoomMeta> {
        let lock = self.senders.lock().unwrap();
        let mut by_room: HashMap<String, RoomMeta> = HashMap::new();
        for ((p, _), v) in lock.iter() {
            if p == peer_id
                && let Some((_, meta, _)) = v.last()
            {
                by_room.insert(meta.room_id.clone(), meta.clone());
            }
        }
        by_room.into_values().collect()
    }

    /// Broadcasts `msg` to every live connection at `(dest_peer, dest_room)`
    /// **except** the one whose conn_id equals `from_conn_id` (skip-sender).
    ///
    /// Returns `true` if at least one recipient received the message.
    /// Pass any `from_conn_id` that is not part of the destination `Vec`
    /// (e.g. the sender's own conn_id from another room) to deliver to all.
    /// Never inspects message content.
    pub fn forward(
        &self,
        dest_peer: &str,
        dest_room: &str,
        msg: Message,
        from_conn_id: u64,
    ) -> bool {
        let mut lock = self.senders.lock().unwrap();
        let key = (dest_peer.to_string(), dest_room.to_string());
        let Some(v) = lock.get_mut(&key) else {
            return false;
        };
        let mut delivered = false;
        for (cid, _, tx) in v.iter_mut() {
            if *cid == from_conn_id {
                continue;
            }
            if enqueue(&self.metrics, *cid, tx, &msg) {
                delivered = true;
            }
        }
        delivered
    }

    /// Applies `patch` to every live conn at `(peer_id, room_id)` and
    /// broadcasts `room_meta_updated` to room subscribers. Returns `false`
    /// when no entries exist for the pair (so the handler can log and drop).
    ///
    /// Patch semantics: only fields explicitly present in `patch` are written
    /// (see [`RoomMetaPatch`]). The broadcast carries the **post-patch**
    /// full state of the mutable fields — subscribers replace their cached
    /// `meta` wholesale instead of merging field-by-field. Nullable fields
    /// that are `None` after the patch are omitted, except explicit clears of
    /// `quota`, `run_mode`, and `supervised`, which are sent as `null`.
    /// The non-nullable `working` bool is always present in the broadcast.
    ///
    /// An empty patch (no fields present) still returns `true` if the
    /// `(peer, room)` pair exists, but skips the broadcast — nothing changed.
    pub async fn update_room_meta(
        &self,
        peer_id: &str,
        room_id: &str,
        patch: RoomMetaPatch,
    ) -> bool {
        let (
            current_model,
            current_thinking,
            current_working,
            current_quota,
            current_run_mode,
            current_supervised,
        ) = {
            let mut lock = self.senders.lock().unwrap();
            let key = (peer_id.to_string(), room_id.to_string());
            match lock.get_mut(&key) {
                Some(v) if !v.is_empty() => {
                    for (_, meta, _) in v.iter_mut() {
                        if let Some(ref m) = patch.model {
                            meta.model = m.clone();
                        }
                        if let Some(ref t) = patch.thinking {
                            meta.thinking = t.clone();
                        }
                        if let Some(w) = patch.working {
                            meta.working = w;
                        }
                        if let Some(ref q) = patch.quota {
                            meta.quota = q.clone();
                        }
                        if let Some(ref m) = patch.run_mode {
                            meta.run_mode = m.clone();
                        }
                        if let Some(ref s) = patch.supervised {
                            meta.supervised = *s;
                        }
                    }
                    // All conns at this key carry the same post-patch state
                    // now; read the first as the canonical snapshot.
                    let head = v.first().expect("v is non-empty");
                    (
                        head.1.model.clone(),
                        head.1.thinking.clone(),
                        head.1.working,
                        head.1.quota.clone(),
                        head.1.run_mode.clone(),
                        head.1.supervised,
                    )
                }
                _ => return false,
            }
        };

        // Empty patch → state didn't change, suppress broadcast.
        if patch.is_empty() {
            return true;
        }

        let room_subs = self.rooms.subscribers_of(peer_id).await;
        if !room_subs.is_empty() {
            let mut meta_obj = serde_json::Map::new();
            if let Some(m) = &current_model {
                meta_obj.insert("model".to_string(), serde_json::Value::String(m.clone()));
            }
            if let Some(t) = &current_thinking {
                meta_obj.insert("thinking".to_string(), serde_json::Value::String(t.clone()));
            }
            // `working` is always present (non-nullable bool), so it always
            // rides along in the broadcast — subscribers can rely on it.
            meta_obj.insert(
                "working".to_string(),
                serde_json::Value::Bool(current_working),
            );
            match (current_run_mode, &patch.run_mode) {
                (Some(m), _) => {
                    meta_obj.insert("run_mode".to_string(), serde_json::Value::String(m));
                }
                (None, Some(None)) => {
                    meta_obj.insert("run_mode".to_string(), serde_json::Value::Null);
                }
                (None, _) => {}
            }
            match (current_supervised, &patch.supervised) {
                (Some(s), _) => {
                    meta_obj.insert("supervised".to_string(), serde_json::Value::Bool(s));
                }
                (None, Some(None)) => {
                    meta_obj.insert("supervised".to_string(), serde_json::Value::Null);
                }
                (None, _) => {}
            }
            match (&current_quota, &patch.quota) {
                (Some(q), _) => {
                    if let Ok(v) = serde_json::to_value(q) {
                        meta_obj.insert("quota".to_string(), v);
                    }
                }
                // Explicit clear: emit null so subscribers drop the tile.
                (None, Some(_)) => {
                    meta_obj.insert("quota".to_string(), serde_json::Value::Null);
                }
                (None, None) => {}
            }
            let msg = serde_json::json!({
                "type": "room_meta_updated",
                "peer": peer_id,
                "room_id": room_id,
                "meta": serde_json::Value::Object(meta_obj),
            })
            .to_string();
            for sub in &room_subs {
                self.forward_to_all_rooms_of(sub, Message::Text(msg.clone()));
            }
        }

        true
    }

    /// Sends `msg` to every live connection of `peer_id` across all rooms.
    /// Used for control-frame pushes (`peer_online`/`peer_offline`,
    /// `room_announced`/`room_ended`, `room_meta_updated`) where the
    /// subscriber's room isn't known in advance.
    fn forward_to_all_rooms_of(&self, peer_id: &str, msg: Message) {
        let mut lock = self.senders.lock().unwrap();
        for ((p, _), v) in lock.iter_mut() {
            if p == peer_id {
                for (cid, _, tx) in v.iter_mut() {
                    enqueue(&self.metrics, *cid, tx, &msg);
                }
            }
        }
    }

    /// Sends `msg` to every live connection of `peer_id`, regardless of room.
    /// Returns `true` iff at least one recipient successfully accepted it.
    /// Used by `pi_envelope` cross-PC forwarding (plan 25) where the relay
    /// has Pi-B's pubkey but not its room_id.
    /// Total live WebSocket connections across all (peer_id, room_id) keys.
    pub fn online_count(&self) -> usize {
        self.senders.lock().unwrap().values().map(Vec::len).sum()
    }

    /// Distinct peer_ids with at least one live connection.
    pub fn online_peers(&self) -> usize {
        self.senders
            .lock()
            .unwrap()
            .keys()
            .map(|k| k.0.clone())
            .collect::<std::collections::HashSet<_>>()
            .len()
    }

    /// Per-peer live connection counts, descending, capped at cap.
    pub fn peer_detail(&self, cap: usize) -> Vec<(String, usize)> {
        let lock = self.senders.lock().unwrap();
        let mut m: std::collections::HashMap<&str, usize> = std::collections::HashMap::new();
        for (k, v) in lock.iter() {
            if !v.is_empty() {
                *m.entry(k.0.as_str()).or_insert(0) += v.len();
            }
        }
        let mut out: Vec<(String, usize)> =
            m.into_iter().map(|(p, c)| (p.to_string(), c)).collect();
        out.sort_by_key(|p| std::cmp::Reverse(p.1));
        out.truncate(cap);
        out
    }

    /// (peer_id, room_id) keys with at least one live connection.
    pub fn active_rooms(&self) -> usize {
        self.senders
            .lock()
            .unwrap()
            .values()
            .filter(|v| !v.is_empty())
            .count()
    }

    /// Graceful-shutdown broadcast: best-effort delivery of a control frame
    /// to every live connection (plan/127 R4). Clients treat it as
    /// "relay is going away — rotate to the next candidate immediately".
    pub fn broadcast_shutdown(&self) -> usize {
        let msg = Message::Text(serde_json::json!({
            "type": "server_shutdown",
            "relay": crate::GIT_COMMIT,
        }).to_string());
        let mut lock = self.senders.lock().unwrap();
        let mut delivered = 0usize;
        for v in lock.values_mut() {
            for (cid, _, tx) in v.iter_mut() {
                if enqueue(&self.metrics, *cid, tx, &msg) {
                    delivered += 1;
                }
            }
        }
        delivered
    }

    pub fn forward_to_peer(&self, peer_id: &str, msg: Message) -> bool {
        let mut lock = self.senders.lock().unwrap();
        let mut delivered = false;
        for ((p, _), v) in lock.iter_mut() {
            if p == peer_id {
                for (cid, _, tx) in v.iter_mut() {
                    if enqueue(&self.metrics, *cid, tx, &msg) {
                        delivered = true;
                    }
                }
            }
        }
        delivered
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::presence::PresenceManager;
    use crate::rooms::{QuotaInfo, RoomManager, RoomMeta};

    fn make_meta(room_id: &str) -> RoomMeta {
        RoomMeta {
            room_id: room_id.into(),
            name: None,
            cwd: None,
            model: None,
            instance: None,
            thinking: None,
            working: false,
            quota: None,
            run_mode: None,
            supervised: None,
            started_at: 0,
        }
    }

    fn make_registry() -> PeerRegistry {
        let presence = Arc::new(PresenceManager::new());
        let rooms = Arc::new(RoomManager::new());
        let metrics = Arc::new(FirehoseMetrics::new());
        PeerRegistry::new(presence, rooms, metrics)
    }

    /// Sentinel `from_conn_id` for "no real sender to skip" — guaranteed not
    /// to collide with any conn_id allocated by the registry in tests.
    const EXTERNAL: u64 = u64::MAX;

    #[tokio::test]
    async fn broadcast_shutdown_reaches_all_conns_and_counts_work() {
        let reg = make_registry();
        let (tx_a, mut rx_a) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let (tx_b, mut rx_b) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);

        let _ca = reg
            .register("peer_a".to_string(), make_meta("main"), tx_a, None)
            .await;
        let _cb = reg
            .register("peer_b".to_string(), make_meta("main"), tx_b, None)
            .await;

        assert_eq!(reg.online_count(), 2);
        assert_eq!(reg.online_peers(), 2);
        // active_rooms counts (peer, room) keys — same room_id from two peers
        // is two keys (matches the /stats "rooms" semantics).
        assert_eq!(reg.active_rooms(), 2);

        let delivered = reg.broadcast_shutdown();
        assert_eq!(delivered, 2);

        let frame_a = rx_a.recv().await.expect("peer_a frame");
        let frame_b = rx_b.recv().await.expect("peer_b frame");
        for frame in [frame_a, frame_b] {
            let text = frame.into_text().expect("text frame");
            let v: serde_json::Value = serde_json::from_str(&text).expect("json frame");
            assert_eq!(v["type"], "server_shutdown");
        }
    }

    #[tokio::test]
    async fn two_rooms_same_peer_both_accepted() {
        let reg = make_registry();
        let peer = "peer_a".to_string();

        let (tx_main, mut rx_main) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let (tx_work, mut rx_work) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);

        let conn_main = reg
            .register(peer.clone(), make_meta("main"), tx_main, None)
            .await;
        let conn_work = reg
            .register(peer.clone(), make_meta("work"), tx_work, None)
            .await;

        assert_ne!(conn_main, conn_work);

        assert!(reg.forward(&peer, "main", Message::Text("to_main".into()), EXTERNAL));
        assert_eq!(rx_main.try_recv().unwrap().to_text().unwrap(), "to_main");

        assert!(reg.forward(&peer, "work", Message::Text("to_work".into()), EXTERNAL));
        assert_eq!(rx_work.try_recv().unwrap().to_text().unwrap(), "to_work");

        reg.unregister(&peer, "work", conn_work).await;
        assert!(!reg.forward(&peer, "work", Message::Text("gone".into()), EXTERNAL));
        assert!(reg.forward(&peer, "main", Message::Text("still_there".into()), EXTERNAL));
        let _ = rx_main.try_recv();
    }

    /// Two conns at the same (peer, room) now coexist. `forward` with the first
    /// conn's id as `from_conn_id` delivers only to the second (skip-sender).
    #[tokio::test]
    async fn duplicate_room_accepted_and_broadcast() {
        let reg = make_registry();
        let peer = "peer_a".to_string();

        let (tx1, mut rx1) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let (tx2, mut rx2) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);

        let conn1 = reg
            .register(peer.clone(), make_meta("main"), tx1, None)
            .await;
        let conn2 = reg
            .register(peer.clone(), make_meta("main"), tx2, None)
            .await;
        assert_ne!(conn1, conn2);

        // Send "from" conn1 → only conn2 receives.
        assert!(reg.forward(&peer, "main", Message::Text("hi".into()), conn1));
        assert!(rx1.try_recv().is_err(), "sender must not echo");
        assert_eq!(rx2.try_recv().unwrap().to_text().unwrap(), "hi");

        // Send "from" conn2 → only conn1 receives.
        assert!(reg.forward(&peer, "main", Message::Text("hi2".into()), conn2));
        assert_eq!(rx1.try_recv().unwrap().to_text().unwrap(), "hi2");
        assert!(rx2.try_recv().is_err());
    }

    /// Three conns at same (peer, room); one disconnects; remaining two keep
    /// receiving broadcasts from external senders.
    #[tokio::test]
    async fn three_conns_one_disconnects_broadcast_continues() {
        let reg = make_registry();
        let peer = "peer_a".to_string();

        let (tx1, mut rx1) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let (tx2, mut rx2) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let (tx3, mut rx3) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);

        let _conn1 = reg
            .register(peer.clone(), make_meta("main"), tx1, None)
            .await;
        let conn2 = reg
            .register(peer.clone(), make_meta("main"), tx2, None)
            .await;
        let _conn3 = reg
            .register(peer.clone(), make_meta("main"), tx3, None)
            .await;

        reg.unregister(&peer, "main", conn2).await;

        assert!(reg.forward(&peer, "main", Message::Text("ping".into()), EXTERNAL));
        assert_eq!(rx1.try_recv().unwrap().to_text().unwrap(), "ping");
        assert!(
            rx2.try_recv().is_err(),
            "disconnected conn must not receive"
        );
        assert_eq!(rx3.try_recv().unwrap().to_text().unwrap(), "ping");
    }

    /// `from_conn_id` outside the destination Vec → all conns at that pair
    /// receive. Models the common "another peer sends to (owner_pk, main)" case.
    #[tokio::test]
    async fn forward_with_unknown_from_conn_id_reaches_all() {
        let reg = make_registry();
        let peer = "peer_a".to_string();

        let (tx1, mut rx1) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let (tx2, mut rx2) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);

        let _ = reg
            .register(peer.clone(), make_meta("main"), tx1, None)
            .await;
        let _ = reg
            .register(peer.clone(), make_meta("main"), tx2, None)
            .await;

        assert!(reg.forward(&peer, "main", Message::Text("from_pi".into()), EXTERNAL));
        assert_eq!(rx1.try_recv().unwrap().to_text().unwrap(), "from_pi");
        assert_eq!(rx2.try_recv().unwrap().to_text().unwrap(), "from_pi");
    }

    /// Single-conn case: skip-sender with own id → nobody receives.
    /// External sender → that single conn receives.
    #[tokio::test]
    async fn single_conn_skip_sender() {
        let reg = make_registry();
        let peer = "peer_a".to_string();

        let (tx, mut rx) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let conn = reg
            .register(peer.clone(), make_meta("main"), tx, None)
            .await;

        assert!(!reg.forward(&peer, "main", Message::Text("echo".into()), conn));
        assert!(rx.try_recv().is_err());

        assert!(reg.forward(&peer, "main", Message::Text("hi".into()), EXTERNAL));
        assert_eq!(rx.try_recv().unwrap().to_text().unwrap(), "hi");
    }

    /// Re-calling `unregister` with a stale `conn_id` does not affect any
    /// other live conn at the same key.
    #[tokio::test]
    async fn stale_unregister_is_noop() {
        let reg = make_registry();
        let peer = "peer_a".to_string();

        let (tx_a, _) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let (tx_b, mut rx_b) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);

        let conn_a = reg
            .register(peer.clone(), make_meta("main"), tx_a, None)
            .await;
        reg.unregister(&peer, "main", conn_a).await;
        let conn_b = reg
            .register(peer.clone(), make_meta("main"), tx_b, None)
            .await;

        // Stale unregister of conn_a is a no-op.
        reg.unregister(&peer, "main", conn_a).await;
        assert!(reg.forward(&peer, "main", Message::Text("alive".into()), EXTERNAL));
        assert_eq!(rx_b.try_recv().unwrap().to_text().unwrap(), "alive");

        // Correct unregister removes the last conn → entry gone.
        reg.unregister(&peer, "main", conn_b).await;
        assert!(!reg.forward(&peer, "main", Message::Text("gone".into()), EXTERNAL));
    }

    /// First register from an offline peer with a presence subscriber must
    /// emit one `peer_online`; a second register from the **same** peer (no
    /// real transition) must NOT emit again and must bump the suppressed
    /// counter instead.
    #[tokio::test]
    async fn peer_online_fires_only_on_real_transition() {
        let presence = Arc::new(PresenceManager::new());
        let rooms = Arc::new(RoomManager::new());
        let metrics = Arc::new(FirehoseMetrics::new());
        let reg = PeerRegistry::new(presence.clone(), rooms, metrics.clone());

        let pi = "pi".to_string();
        let app = "app".to_string();

        // App is online and subscribes to Pi's presence.
        let (tx_app, mut rx_app) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let _ = reg
            .register(app.clone(), make_meta("main"), tx_app, None)
            .await;
        presence.subscribe(app.clone(), vec![pi.clone()]).await;

        // First Pi conn → real offline→online → app receives peer_online.
        let (tx_pi_1, _) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let _ = reg
            .register(pi.clone(), make_meta("main"), tx_pi_1, None)
            .await;
        let m1 = rx_app.try_recv().unwrap();
        let v1: serde_json::Value = serde_json::from_str(m1.to_text().unwrap()).unwrap();
        assert_eq!(v1["type"], "peer_online");
        assert_eq!(v1["peer"], pi.clone());

        // Second conn from the same Pi (no transition) → no extra peer_online.
        let (tx_pi_2, _) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let _ = reg
            .register(pi.clone(), make_meta("work"), tx_pi_2, None)
            .await;
        assert!(
            rx_app.try_recv().is_err(),
            "second register at already-online peer must NOT emit peer_online"
        );

        // Metrics: 1 emitted, 1 suppressed (each over 1 subscriber).
        let [emitted, suppressed, ..] = metrics.snapshot();
        assert_eq!(emitted, 1, "snapshot: {:?}", metrics.snapshot());
        assert_eq!(suppressed, 1, "snapshot: {:?}", metrics.snapshot());
    }

    /// Helper: a Pi with one `main` room plus an `app` subscribed to that
    /// peer's room events. Returns the registry, the shared `rooms` handle,
    /// the peer ids, and the app's receiver (drained of any backfill).
    async fn meta_fixture() -> (PeerRegistry, String, mpsc::Receiver<Message>) {
        let presence = Arc::new(PresenceManager::new());
        let rooms = Arc::new(RoomManager::new());
        let metrics = Arc::new(FirehoseMetrics::new());
        let reg = PeerRegistry::new(presence, rooms.clone(), metrics);

        let pi = "pi".to_string();
        let app = "app".to_string();

        // Pi registers first, *before* the app subscribes — so the app gets no
        // `room_announced` backfill and its channel only carries the
        // `room_meta_updated` pushes the tests assert on.
        let (tx_pi, _rx_pi) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let _ = reg
            .register(pi.clone(), make_meta("main"), tx_pi, None)
            .await;

        let (tx_app, rx_app) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let _ = reg
            .register(app.clone(), make_meta("main"), tx_app, None)
            .await;
        rooms.subscribe(app.clone(), vec![pi.clone()]).await;

        (reg, pi, rx_app)
    }

    fn recv_meta(rx: &mut mpsc::Receiver<Message>) -> serde_json::Value {
        let msg = rx
            .try_recv()
            .expect("subscriber must receive room_meta_updated");
        let v: serde_json::Value = serde_json::from_str(msg.to_text().unwrap()).unwrap();
        assert_eq!(v["type"], "room_meta_updated");
        v
    }

    /// `working: true` patch broadcasts the post-patch state to subscribers.
    #[tokio::test]
    async fn working_true_patch_broadcasts_true() {
        let (reg, pi, mut rx_app) = meta_fixture().await;

        let patch = RoomMetaPatch {
            working: Some(true),
            ..Default::default()
        };
        assert!(reg.update_room_meta(&pi, "main", patch).await);

        let v = recv_meta(&mut rx_app);
        assert_eq!(v["peer"], pi);
        assert_eq!(v["room_id"], "main");
        assert_eq!(v["meta"]["working"], true);
    }

    /// `working: false` patch is a real (non-empty) patch and broadcasts
    /// `working: false` — flipping a previously-true room back off.
    #[tokio::test]
    async fn working_false_patch_broadcasts_false() {
        let (reg, pi, mut rx_app) = meta_fixture().await;

        // Turn it on, then off.
        let _ = reg
            .update_room_meta(
                &pi,
                "main",
                RoomMetaPatch {
                    working: Some(true),
                    ..Default::default()
                },
            )
            .await;
        let _ = recv_meta(&mut rx_app); // drain the `true` broadcast

        assert!(
            reg.update_room_meta(
                &pi,
                "main",
                RoomMetaPatch {
                    working: Some(false),
                    ..Default::default()
                },
            )
            .await
        );

        let v = recv_meta(&mut rx_app);
        assert_eq!(v["meta"]["working"], false);
    }

    /// A patch that omits `working` (e.g. a model-only update) must NOT zero a
    /// previously-set `working: true` — merge-patch absence leaves it intact,
    /// and the broadcast re-carries the preserved value.
    #[tokio::test]
    async fn working_absent_patch_does_not_zero() {
        let (reg, pi, mut rx_app) = meta_fixture().await;

        let _ = reg
            .update_room_meta(
                &pi,
                "main",
                RoomMetaPatch {
                    working: Some(true),
                    ..Default::default()
                },
            )
            .await;
        let _ = recv_meta(&mut rx_app); // drain the `true` broadcast

        // Model-only patch: `working` is absent → must be left untouched.
        assert!(
            reg.update_room_meta(
                &pi,
                "main",
                RoomMetaPatch {
                    model: Some(Some("opus".into())),
                    ..Default::default()
                },
            )
            .await
        );

        let v = recv_meta(&mut rx_app);
        assert_eq!(v["meta"]["model"], "opus");
        assert_eq!(
            v["meta"]["working"], true,
            "absent `working` in a patch must not clear it"
        );
    }

    /// plan/73 — quota patch wholesale-replaces the snapshot and rides
    /// the `room_meta_updated` broadcast; a later patch that omits quota
    /// keeps the last known snapshot in the broadcast.
    #[tokio::test]
    async fn quota_patch_broadcasts_and_replaces() {
        let (reg, pi, mut rx_app) = meta_fixture().await;

        let q1 = QuotaInfo {
            remaining: Some(360_000_000.0),
            total: Some(500_000_000.0),
            unit: Some("tokens".into()),
            window: Some("month".into()),
            updated_at: Some(1_764_000_000),
            trend: None,
        };
        let patch = RoomMetaPatch {
            quota: Some(Some(q1.clone())),
            ..Default::default()
        };
        assert!(reg.update_room_meta(&pi, "main", patch).await);
        let v = recv_meta(&mut rx_app);
        assert_eq!(v["meta"]["quota"]["remaining"], 360_000_000.0);
        assert_eq!(v["meta"]["quota"]["window"], "month");

        // Wholesale replace (not field-merge) on a second snapshot.
        let q2 = QuotaInfo {
            remaining: Some(359_000_000.0),
            updated_at: Some(1_764_000_100),
            ..q1
        };
        let _ = reg
            .update_room_meta(
                &pi,
                "main",
                RoomMetaPatch {
                    quota: Some(Some(q2)),
                    ..Default::default()
                },
            )
            .await;
        let v = recv_meta(&mut rx_app);
        assert_eq!(v["meta"]["quota"]["remaining"], 359_000_000.0);
        assert_eq!(v["meta"]["quota"]["updated_at"], 1_764_000_100);

        // Quota-absent patch still broadcasts the last known snapshot.
        let _ = reg
            .update_room_meta(
                &pi,
                "main",
                RoomMetaPatch {
                    working: Some(true),
                    ..Default::default()
                },
            )
            .await;
        let v = recv_meta(&mut rx_app);
        assert_eq!(v["meta"]["working"], true);
        assert_eq!(v["meta"]["quota"]["remaining"], 359_000_000.0);
    }

    /// plan/73 null-clear: `quota: null` drops the stored snapshot and the
    /// next broadcast carries `"quota": null` so the app tile can clear.
    /// A later patch that omits quota keeps it cleared (key omitted).
    #[tokio::test]
    async fn quota_null_clears_and_broadcasts_null() {
        let (reg, pi, mut rx_app) = meta_fixture().await;

        let q1 = QuotaInfo {
            remaining: Some(1.0),
            total: Some(2.0),
            unit: Some("tokens".into()),
            window: Some("month".into()),
            updated_at: Some(1),
            trend: None,
        };
        let _ = reg
            .update_room_meta(
                &pi,
                "main",
                RoomMetaPatch {
                    quota: Some(Some(q1)),
                    ..Default::default()
                },
            )
            .await;
        let v = recv_meta(&mut rx_app);
        assert_eq!(v["meta"]["quota"]["remaining"], 1.0);

        let _ = reg
            .update_room_meta(
                &pi,
                "main",
                RoomMetaPatch {
                    quota: Some(None),
                    ..Default::default()
                },
            )
            .await;
        let v = recv_meta(&mut rx_app);
        assert!(v["meta"].get("quota").is_some());
        assert!(v["meta"]["quota"].is_null());

        let _ = reg
            .update_room_meta(
                &pi,
                "main",
                RoomMetaPatch {
                    working: Some(false),
                    ..Default::default()
                },
            )
            .await;
        let v = recv_meta(&mut rx_app);
        assert!(v["meta"].get("quota").is_none());
    }

    fn text(s: &str) -> Message {
        Message::Text(s.to_string())
    }

    #[tokio::test]
    async fn queue_full_evicts_only_that_conn_and_leaves_offline_to_unregister() {
        let reg = make_registry();
        let slow = "slow".to_string();
        let healthy = "healthy".to_string();
        let (tx_slow, mut rx_slow) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let (tx_ok, _rx_ok) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        let slow_conn = reg
            .register(slow.clone(), make_meta("main"), tx_slow, None)
            .await;
        let _ = reg
            .register(healthy.clone(), make_meta("main"), tx_ok, None)
            .await;

        // The slow conn never drains: the cap-th frame still fits, the next
        // one evicts it and nothing is accepted afterwards.
        for i in 0..OUTBOUND_QUEUE_CAP {
            assert!(reg.forward_to_peer(&slow, text(&i.to_string())));
        }
        assert!(!reg.forward_to_peer(&slow, text("overflow")));
        assert!(!reg.forward_to_peer(&slow, text("after eviction")));

        // Every other connection keeps working.
        assert!(reg.forward_to_peer(&healthy, text("still fine")));

        // Neither a zombie nor a silent drop: the entry stays so that the
        // routing task's own `unregister` still runs the offline transition.
        assert!(reg.is_online(&slow));
        for i in 0..OUTBOUND_QUEUE_CAP {
            match rx_slow.recv().await {
                Some(Message::Text(t)) => assert_eq!(t, i.to_string()),
                other => panic!("expected frame {i} in order, got {other:?}"),
            }
        }
        assert!(rx_slow.recv().await.is_none());
        reg.unregister(&slow, "main", slow_conn).await;
        assert!(!reg.is_online(&slow));
        assert!(reg.is_online(&healthy));
    }

    #[tokio::test]
    async fn queue_full_eviction_increments_the_backpressure_counter() {
        let metrics = Arc::new(FirehoseMetrics::new());
        let reg = PeerRegistry::new(
            Arc::new(PresenceManager::new()),
            Arc::new(RoomManager::new()),
            metrics.clone(),
        );
        let slow = "slow".to_string();
        let (tx_slow, _rx_slow) = mpsc::channel::<Message>(OUTBOUND_QUEUE_CAP);
        reg.register(slow.clone(), make_meta("main"), tx_slow, None)
            .await;

        for i in 0..OUTBOUND_QUEUE_CAP {
            assert!(reg.forward_to_peer(&slow, text(&i.to_string())));
        }
        assert!(!reg.forward_to_peer(&slow, text("overflow")));
        assert_eq!(metrics.backpressure_snapshot(), (1, 0));
    }
}
