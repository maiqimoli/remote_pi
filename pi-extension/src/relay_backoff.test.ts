import { describe, expect, test } from "vitest";
import {
  RECONNECT_BACKOFFS_MS,
  RECONNECT_JITTER_RATIO,
  RELAY_STABLE_MS,
  reconnectBaseDelayMs,
  reconnectDelayMs,
} from "./relay_backoff.js";

describe("reconnectBaseDelayMs", () => {
  test("walks the ladder 1s, 2s, 5s, 10s, 30s, 60s", () => {
    expect([...RECONNECT_BACKOFFS_MS]).toEqual([1_000, 2_000, 5_000, 10_000, 30_000, 60_000]);
    expect(RECONNECT_BACKOFFS_MS.map((_, attempt) => reconnectBaseDelayMs(attempt)))
      .toEqual([...RECONNECT_BACKOFFS_MS]);
  });

  test("stays capped at the last step", () => {
    expect(reconnectBaseDelayMs(RECONNECT_BACKOFFS_MS.length)).toBe(60_000);
    expect(reconnectBaseDelayMs(1_000)).toBe(60_000);
  });

  test("negative and non-finite attempts clamp to the first step; fractions truncate", () => {
    expect(reconnectBaseDelayMs(-1)).toBe(1_000);
    expect(reconnectBaseDelayMs(Number.NaN)).toBe(1_000);
    expect(reconnectBaseDelayMs(Number.POSITIVE_INFINITY)).toBe(60_000);
    expect(reconnectBaseDelayMs(2.9)).toBe(5_000);
  });
});

describe("reconnectDelayMs", () => {
  test("midpoint rand leaves the base delay untouched", () => {
    for (let attempt = 0; attempt <= RECONNECT_BACKOFFS_MS.length; attempt += 1) {
      expect(reconnectDelayMs(attempt, () => 0.5)).toBe(reconnectBaseDelayMs(attempt));
    }
  });

  test("jitter is bounded to ±RECONNECT_JITTER_RATIO around the base", () => {
    const bases = [1_000, 60_000];
    for (const base of bases) {
      const lo = reconnectDelayMs(RECONNECT_BACKOFFS_MS.indexOf(base), () => 0);
      const hi = reconnectDelayMs(RECONNECT_BACKOFFS_MS.indexOf(base), () => 1 - Number.EPSILON);
      expect(lo).toBe(Math.round(base * (1 - RECONNECT_JITTER_RATIO)));
      expect(hi).toBe(Math.round(base * (1 + RECONNECT_JITTER_RATIO)));
      for (let i = 0; i < 200; i += 1) {
        const d = reconnectDelayMs(RECONNECT_BACKOFFS_MS.indexOf(base), Math.random);
        expect(d).toBeGreaterThanOrEqual(lo);
        expect(d).toBeLessThanOrEqual(hi);
      }
    }
  });

  test("stable window is longer than the relay's 25s ping interval", () => {
    expect(RELAY_STABLE_MS).toBeGreaterThan(25_000);
  });
});
