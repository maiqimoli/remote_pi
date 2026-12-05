/**
 * Relay reconnect schedule. Pure (no timers, no module state) so the ladder
 * and its jitter are unit-testable — see relay_backoff.test.ts.
 *
 * Ladder: 1s, 2s, 5s, 10s, 30s, then stays at 60s. The previous 30s cap plus
 * one Relay client per Pi process meant a laptop with ~6 Pi processes dialed
 * an unreachable relay in lockstep (2026-12-05: 9,378 failed dials in 75 min
 * while the relay's IPv6 prefix had changed).
 */
export const RECONNECT_BACKOFFS_MS: readonly number[] = [
  1_000, 2_000, 5_000, 10_000, 30_000, 60_000,
];

/**
 * ±20% jitter. Several Pi processes share one relay; without jitter their
 * capped timers align and every process dials in the same millisecond burst.
 */
export const RECONNECT_JITTER_RATIO = 0.2;

/**
 * A (re)connect only counts as stable — and resets the ladder — after the
 * WebSocket stayed up this long. A relay that accepts the WebSocket and drops
 * it right away would otherwise restart the ladder at 1s on every drop.
 * Comfortably above the relay's ~25s WS ping interval.
 */
export const RELAY_STABLE_MS = 30_000;

/** Ladder step for a 0-based attempt count, clamped to the last entry. */
export function reconnectBaseDelayMs(attempt: number): number {
  // NaN falls back to the first step; +Infinity clamps to the last one.
  const idx = Math.min(Math.max(Math.trunc(attempt) || 0, 0), RECONNECT_BACKOFFS_MS.length - 1);
  return RECONNECT_BACKOFFS_MS[idx]!;
}

/**
 * `reconnectBaseDelayMs(attempt)` with ±RECONNECT_JITTER_RATIO jitter.
 * `rand` must return a value in [0, 1) like `Math.random`; 0.5 is the
 * unjittered midpoint.
 */
export function reconnectDelayMs(
  attempt: number,
  rand: () => number = Math.random,
): number {
  const base = reconnectBaseDelayMs(attempt);
  return Math.round(base * (1 + RECONNECT_JITTER_RATIO * (rand() * 2 - 1)));
}
