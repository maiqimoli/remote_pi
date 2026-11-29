//! Lightweight in-process counters for "firehose dedup" observability
//! (no Prometheus dependency — just structured `tracing::info!` lines that
//! grep cleanly).
//!
//! Each counter pairs `emitted` (frames actually sent on the wire) with
//! `suppressed` (frames the relay decided not to send because the snapshot
//! was identical to the previous one, or because the peer transition wasn't
//! real). A periodic reporter task drains them every 10 s.

use std::sync::atomic::{AtomicU64, Ordering};

use tracing::info;

/// Duration of the firehose window in seconds. Single source of truth for
/// the reporter interval in `main.rs` and the per-second rates logged by
/// `report_and_reset`.
pub const FIREHOSE_WINDOW_SECS: u64 = 10;

#[derive(Debug, Default)]
pub struct FirehoseMetrics {
    /// `peer_online` frames actually forwarded to presence subscribers.
    peer_online_emitted: AtomicU64,
    /// `peer_online` frames the relay decided NOT to forward because the
    /// peer was already online (no real offline→online transition).
    peer_online_suppressed: AtomicU64,
    /// `presence` snapshot frames actually returned to a `presence_check`.
    presence_emitted: AtomicU64,
    /// `presence` snapshot frames suppressed because identical to the
    /// previous reply on the same WS conn.
    presence_suppressed: AtomicU64,
    /// `rooms` snapshot frames actually returned to a `rooms_check`.
    rooms_emitted: AtomicU64,
    /// `rooms` snapshot frames suppressed because identical to the
    /// previous reply on the same (WS conn, target_peer) pair.
    rooms_suppressed: AtomicU64,
    /// Outbound-queue overflow evictions (slow connection closed because its
    /// per-connection queue was full). Cumulative since process start; not
    /// part of the 10s firehose window.
    queue_full_evictions: AtomicU64,
    /// WebSocket writes that exceeded their backpressure deadline (the
    /// connection was then closed). Cumulative since process start.
    write_deadline_stalls: AtomicU64,
    /// Live outbound queue depth (gauge): incremented on successful enqueue,
    /// decremented on delivery, flushed at connection teardown. Not part of
    /// the 10s firehose window; /stats reads it directly.
    queued_frames: AtomicU64,
    /// Outbound-queue overflow evictions observed in the current firehose
    /// window (drained by `report_and_reset`).
    evictions_window: AtomicU64,
    /// Write-deadline stalls observed in the current firehose window
    /// (drained by `report_and_reset`).
    stalls_window: AtomicU64,
}

impl FirehoseMetrics {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn inc_peer_online_emitted(&self, n: u64) {
        self.peer_online_emitted.fetch_add(n, Ordering::Relaxed);
    }

    pub fn inc_peer_online_suppressed(&self, n: u64) {
        self.peer_online_suppressed.fetch_add(n, Ordering::Relaxed);
    }

    pub fn inc_presence_emitted(&self, n: u64) {
        self.presence_emitted.fetch_add(n, Ordering::Relaxed);
    }

    pub fn inc_presence_suppressed(&self, n: u64) {
        self.presence_suppressed.fetch_add(n, Ordering::Relaxed);
    }

    pub fn inc_rooms_emitted(&self, n: u64) {
        self.rooms_emitted.fetch_add(n, Ordering::Relaxed);
    }

    pub fn inc_rooms_suppressed(&self, n: u64) {
        self.rooms_suppressed.fetch_add(n, Ordering::Relaxed);
    }
    pub fn inc_queue_full_eviction(&self) {
        self.queue_full_evictions.fetch_add(1, Ordering::Relaxed);
        self.evictions_window.fetch_add(1, Ordering::Relaxed);
    }
    pub fn inc_write_deadline_stall(&self) {
        self.write_deadline_stalls.fetch_add(1, Ordering::Relaxed);
        self.stalls_window.fetch_add(1, Ordering::Relaxed);
    }
    /// Cumulative backpressure counters since process start. Deliberately NOT
    /// reset by `report_and_reset`: /stats reports since-start totals, and the
    /// per-event `warn!` logs already cover the 10s-window story.
    pub fn backpressure_snapshot(&self) -> (u64, u64) {
        (
            self.queue_full_evictions.load(Ordering::Relaxed),
            self.write_deadline_stalls.load(Ordering::Relaxed),
        )
    }

    /// Atomically drains every counter and, if anything happened in the
    /// window, emits a single structured `info!` line with the totals.
    /// Quiet windows are silent (no log spam when nothing's going on).
    /// One frame successfully entered a connection's outbound queue.
    pub fn inc_queued(&self) {
        self.queued_frames.fetch_add(1, Ordering::Relaxed);
    }

    /// One queued frame was delivered to the socket write path.
    pub fn dec_queued(&self) {
        let _ = self
            .queued_frames
            .try_update(Ordering::Relaxed, Ordering::Relaxed, |v| v.checked_sub(1));
    }

    /// Flush the undelivered backlog of a dying connection (saturating).
    pub fn sub_queued(&self, n: u64) {
        let _ = self
            .queued_frames
            .try_update(Ordering::Relaxed, Ordering::Relaxed, |v| {
                Some(v.saturating_sub(n))
            });
    }

    /// Current outbound queue depth across all live connections.
    pub fn queued_frames(&self) -> u64 {
        self.queued_frames.load(Ordering::Relaxed)
    }

    /// Windowed backpressure counters (pre-reset view; test-only).
    #[cfg(test)]
    pub fn backpressure_window(&self) -> (u64, u64) {
        (
            self.evictions_window.load(Ordering::Relaxed),
            self.stalls_window.load(Ordering::Relaxed),
        )
    }

    pub fn report_and_reset(&self) -> bool {
        let peer_online_emit = self.peer_online_emitted.swap(0, Ordering::Relaxed);
        let peer_online_supp = self.peer_online_suppressed.swap(0, Ordering::Relaxed);
        let presence_emit = self.presence_emitted.swap(0, Ordering::Relaxed);
        let presence_supp = self.presence_suppressed.swap(0, Ordering::Relaxed);
        let rooms_emit = self.rooms_emitted.swap(0, Ordering::Relaxed);
        let rooms_supp = self.rooms_suppressed.swap(0, Ordering::Relaxed);
        let evictions_window = self.evictions_window.swap(0, Ordering::Relaxed);
        let stalls_window = self.stalls_window.swap(0, Ordering::Relaxed);
        let total = peer_online_emit
            + peer_online_supp
            + presence_emit
            + presence_supp
            + rooms_emit
            + rooms_supp
            + evictions_window
            + stalls_window;
        if total == 0 {
            return false;
        }
        info!(
            target: "firehose",
            peer_online_emitted = peer_online_emit,
            peer_online_suppressed = peer_online_supp,
            presence_emitted = presence_emit,
            presence_suppressed = presence_supp,
            rooms_emitted = rooms_emit,
            rooms_suppressed = rooms_supp,
            evictions = evictions_window,
            evictions_per_sec = evictions_window as f64 / FIREHOSE_WINDOW_SECS as f64,
            stalls = stalls_window,
            stalls_per_sec = stalls_window as f64 / FIREHOSE_WINDOW_SECS as f64,
            "firehose 10s window"
        );
        true
    }

    #[cfg(test)]
    pub fn snapshot(&self) -> [u64; 6] {
        [
            self.peer_online_emitted.load(Ordering::Relaxed),
            self.peer_online_suppressed.load(Ordering::Relaxed),
            self.presence_emitted.load(Ordering::Relaxed),
            self.presence_suppressed.load(Ordering::Relaxed),
            self.rooms_emitted.load(Ordering::Relaxed),
            self.rooms_suppressed.load(Ordering::Relaxed),
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn backpressure_counters_are_cumulative_across_report_and_reset() {
        let m = FirehoseMetrics::new();
        assert_eq!(m.backpressure_snapshot(), (0, 0));

        m.inc_queue_full_eviction();
        m.inc_queue_full_eviction();
        m.inc_queue_full_eviction();
        m.inc_write_deadline_stall();
        m.inc_write_deadline_stall();
        assert_eq!(m.backpressure_snapshot(), (3, 2));

        // The 10s firehose window must not clear the since-start totals.
        m.report_and_reset();
        assert_eq!(m.backpressure_snapshot(), (3, 2));
    }
}

#[cfg(test)]
mod queue_depth_gauge_tests {
    use super::*;
    #[test]
    fn queue_depth_gauge_tracks_inc_dec_and_saturating_flush() {
        let m = FirehoseMetrics::new();
        assert_eq!(m.queued_frames(), 0);
        m.inc_queued();
        m.inc_queued();
        m.inc_queued();
        assert_eq!(m.queued_frames(), 3);
        m.dec_queued();
        assert_eq!(m.queued_frames(), 2);
        m.sub_queued(5);
        assert_eq!(m.queued_frames(), 0, "flush 残余饱和到 0，不下溢");
        m.dec_queued();
        assert_eq!(m.queued_frames(), 0, "空 gauge 递减不下溢");
    }

    #[test]
    fn backpressure_window_counters_increment_alongside_cumulative() {
        let m = FirehoseMetrics::new();
        m.inc_queue_full_eviction();
        m.inc_queue_full_eviction();
        m.inc_write_deadline_stall();
        assert_eq!(m.backpressure_window(), (2, 1));
        assert_eq!(m.backpressure_snapshot(), (2, 1));
    }

    #[test]
    fn report_resets_window_counters_but_keeps_cumulative() {
        let m = FirehoseMetrics::new();
        m.inc_queue_full_eviction();
        m.inc_write_deadline_stall();
        assert!(m.report_and_reset());
        assert_eq!(m.backpressure_window(), (0, 0));
        assert_eq!(m.backpressure_snapshot(), (1, 1));
    }

    #[test]
    fn quiet_window_reports_false_until_backpressure_happens() {
        let m = FirehoseMetrics::new();
        assert!(!m.report_and_reset());
        m.inc_queue_full_eviction();
        assert!(m.report_and_reset());
        assert!(!m.report_and_reset());
    }
}
