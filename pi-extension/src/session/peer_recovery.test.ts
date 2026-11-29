import { afterEach, describe, expect, test, vi } from "vitest";
import { Socket } from "node:net";
import { SessionPeer } from "./peer.js";

vi.mock("node:timers/promises", () => ({
  setTimeout: (ms: number, _value: unknown, options?: { signal?: AbortSignal }) =>
    new Promise<void>((resolve, reject) => {
      const signal = options?.signal;
      const abort = () => { clearTimeout(timer); reject(signal?.reason); };
      const timer = setTimeout(() => { signal?.removeEventListener("abort", abort); resolve(); }, ms);
      signal?.addEventListener("abort", abort, { once: true });
      if (signal?.aborted) abort();
    }),
}));

// Exercise the lifecycle seam without connecting to any running mesh.
type Lifecycle = {
  socket: Socket | null;
  _onSocketClose(sock: Socket): Promise<void>;
  _wireSocket(sock: Socket): void;
  _joinOrLead(): Promise<string>;
  _registerOver(sock: Socket, signal: AbortSignal): Promise<string>;
  _preAckListener: ((raw: unknown) => void) | null;
};
const lifecycle = (peer: SessionPeer) => peer as unknown as Lifecycle;
afterEach(() => { vi.restoreAllMocks(); vi.useRealTimers(); });

describe("SessionPeer cancellable recovery", () => {
  test("two transient election failures recover on the third attempt exactly once", async () => {
    vi.useFakeTimers();
    const peer = new SessionPeer({ sockPath: "unused", name: "alice" });
    const sock = new Socket();
    lifecycle(peer).socket = sock;
    const recovered = vi.fn();
    peer.onReconnect(recovered);
    const join = vi.spyOn(lifecycle(peer), "_joinOrLead")
      .mockRejectedValueOnce(new Error("transient election failure 1"))
      .mockRejectedValueOnce(new Error("transient election failure 2"))
      .mockImplementation(async () => {
        lifecycle(peer).socket = new Socket();
        return "alice";
      });
    const recovery = lifecycle(peer)._onSocketClose(sock);
    try {
      await vi.advanceTimersByTimeAsync(3000);
      expect(join).toHaveBeenCalledTimes(3);
      expect(recovered).toHaveBeenCalledTimes(1);
      await recovery;
    } finally { await peer.leave(); sock.destroy(); }
  });

  test("concurrent closes share one recovery and stale closes do not rejoin", async () => {
    vi.useFakeTimers();
    const peer = new SessionPeer({ sockPath: "unused", name: "alice" });
    const old = new Socket();
    const replacement = new Socket();
    lifecycle(peer).socket = old;
    const join = vi.spyOn(lifecycle(peer), "_joinOrLead").mockImplementation(async () => {
      lifecycle(peer).socket = replacement;
      return "alice";
    });
    const hook = vi.fn(); peer.onReconnect(hook);
    const first = lifecycle(peer)._onSocketClose(old);
    const second = lifecycle(peer)._onSocketClose(old);
    await vi.advanceTimersByTimeAsync(500);
    await Promise.all([first, second, lifecycle(peer)._onSocketClose(old)]);
    expect(join).toHaveBeenCalledTimes(1);
    expect(hook).toHaveBeenCalledTimes(1);
    await peer.leave(); old.destroy();
    expect(vi.getTimerCount()).toBe(0);
  });

  test("leave cancels backoff immediately with no subsequent join", async () => {
    vi.useFakeTimers();
    const peer = new SessionPeer({ sockPath: "unused", name: "alice" });
    const sock = new Socket(); lifecycle(peer).socket = sock;
    const join = vi.spyOn(lifecycle(peer), "_joinOrLead");
    const recovery = lifecycle(peer)._onSocketClose(sock);
    await peer.leave(); await recovery;
    await vi.advanceTimersByTimeAsync(5000);
    expect(join).not.toHaveBeenCalled();
    expect(vi.getTimerCount()).toBe(0);
    expect(lifecycle(peer).socket).toBeNull();
  });

  test("a replacement socket during backoff suppresses stale recovery", async () => {
    vi.useFakeTimers();
    const peer = new SessionPeer({ sockPath: "unused", name: "alice" });
    const old = new Socket(); lifecycle(peer).socket = old;
    const join = vi.spyOn(lifecycle(peer), "_joinOrLead");
    const hook = vi.fn(); peer.onReconnect(hook);
    const recovery = lifecycle(peer)._onSocketClose(old);
    lifecycle(peer)._wireSocket(new Socket());
    await recovery;
    expect(vi.getTimerCount()).toBe(0);
    await vi.advanceTimersByTimeAsync(500);
    await recovery;
    expect(join).not.toHaveBeenCalled(); expect(hook).not.toHaveBeenCalled();
    await peer.leave(); old.destroy();
    expect(vi.getTimerCount()).toBe(0);
  });

  test("rename during backoff cancels recovery and rejoins only once", async () => {
    vi.useFakeTimers();
    const peer = new SessionPeer({ sockPath: "unused", name: "alice" });
    const old = new Socket(); lifecycle(peer).socket = old;
    const hook = vi.fn(); peer.onReconnect(hook);
    const join = vi.spyOn(lifecycle(peer), "_joinOrLead").mockImplementation(async () => {
      lifecycle(peer)._wireSocket(new Socket()); return "bob";
    });
    const recovery = lifecycle(peer)._onSocketClose(old);
    expect(await peer.rename("bob")).toBe("bob");
    await recovery; await vi.advanceTimersByTimeAsync(3000);
    expect(join).toHaveBeenCalledTimes(1); expect(hook).not.toHaveBeenCalled();
    expect(peer.name()).toBe("bob");
    await peer.leave(); expect(vi.getTimerCount()).toBe(0);
  });

  test("exponential recovery backoff includes bounded jitter and caps at 2000ms", async () => {
    vi.useFakeTimers(); vi.spyOn(Math, "random").mockReturnValue(1);
    vi.spyOn(console, "warn").mockImplementation(() => {});
    const peer = new SessionPeer({ sockPath: "unused", name: "alice" });
    const sock = new Socket(); lifecycle(peer).socket = sock;
    const times: number[] = [];
    vi.spyOn(lifecycle(peer), "_joinOrLead").mockImplementation(async () => {
      times.push(Date.now()); throw new Error("transient");
    });
    const start = Date.now(); const recovery = lifecycle(peer)._onSocketClose(sock);
    await vi.advanceTimersByTimeAsync(7200);
    expect(times.map((time, i) => time - (i === 0 ? start : times[i - 1]!)))
      .toEqual([120, 220, 420, 820, 1620, 2000, 2000]);
    await peer.leave(); await recovery; expect(vi.getTimerCount()).toBe(0);
  });

  test.each(["timeout", "close", "abort"])("hung registration cleans up on %s", async (cause) => {
    vi.useFakeTimers();
    const peer = new SessionPeer({ sockPath: "unused", name: "alice" });
    const sock = new Socket(); lifecycle(peer).socket = sock;
    vi.spyOn(sock, "write").mockReturnValue(true);
    const controller = new AbortController();
    const registering = lifecycle(peer)._registerOver(sock, controller.signal);
    const rejected = expect(registering).rejects.toThrow(
      cause === "timeout" ? "register_ack timeout" : cause === "close"
        ? "socket closed before register_ack" : "registration cancelled");
    if (cause === "timeout") await vi.advanceTimersByTimeAsync(5000);
    else if (cause === "close") sock.emit("close");
    else controller.abort();
    await rejected;
    expect(lifecycle(peer)._preAckListener).toBeNull();
    expect(sock.destroyed).toBe(true);
    expect(sock.listenerCount("close")).toBe(0);
    await peer.leave();
    expect(vi.getTimerCount()).toBe(0);
  });
});
