import { describe, expect, it, vi } from "vitest";
import { PolicyConfirmer } from "./confirmation.js";

function makeResponse(id: string, confirmed?: boolean, cancelled?: true) {
  return { type: "extension_ui_response" as const, id, confirmed, cancelled };
}

describe("PolicyConfirmer", () => {
  it("resolves true when the app confirms the matching id", async () => {
    const c = new PolicyConfirmer();
    const sent: unknown[] = [];
    c.setBroadcast((m) => void sent.push(m));
    const p = c.request({ title: "t", message: "m", timeoutMs: 1000 });
    const frame = sent[0] as { id: string };
    expect(frame.id).toContain("policy-confirm-");
    expect(c.handleResponse(makeResponse(frame.id, true))).toBe(true);
    await expect(p).resolves.toBe(true);
  });

  it("resolves false on cancel", async () => {
    const c = new PolicyConfirmer();
    c.setBroadcast(() => {});
    const p = c.request({ title: "t", message: "m", timeoutMs: 1000 });
    const cAny = c as unknown as { pending: Map<string, unknown> };
    const firstId = cAny.pending.keys().next().value as string;
    c.handleResponse(makeResponse(firstId, undefined, true));
    await expect(p).resolves.toBe(false);
  });

  it("resolves false on timeout (default-deny)", async () => {
    vi.useFakeTimers();
    const c = new PolicyConfirmer();
    c.setBroadcast(() => {});
    const p = c.request({ title: "t", message: "m", timeoutMs: 50 });
    vi.advanceTimersByTime(60);
    await expect(p).resolves.toBe(false);
    vi.useRealTimers();
  });

  it("denies without an app: no broadcast fn -> false immediately", async () => {
    const c = new PolicyConfirmer();
    await expect(c.request({ title: "t", message: "m" })).resolves.toBe(false);
  });

  it("ignores unknown ids and non-response frames", () => {
    const c = new PolicyConfirmer();
    expect(c.handleResponse(makeResponse("nope", true))).toBe(false);
    expect(c.handleResponse({ type: "extension_ui_response", id: "x" })).toBe(false);
  });

  it("dispose resolves parked confirms false", async () => {
    const c = new PolicyConfirmer();
    c.setBroadcast(() => {});
    const p = c.request({ title: "t", message: "m", timeoutMs: 5000 });
    c.dispose();
    await expect(p).resolves.toBe(false);
  });

  it("broadcast throwing still resolves false, never leaks the timer", async () => {
    const c = new PolicyConfirmer();
    c.setBroadcast(() => {
      throw new Error("no app");
    });
    await expect(c.request({ title: "t", message: "m", timeoutMs: 5000 })).resolves.toBe(false);
    expect(c.hasPending).toBe(false);
  });
});