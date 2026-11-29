import { afterEach, describe, expect, test, vi } from "vitest";
import { EventEmitter } from "node:events";
import { createConnection, createServer, type Socket } from "node:net";
import { SessionPeer, MeshBackpressureError } from "./peer.js";
import { envelope, parse, serialize } from "./envelope.js";

const CAP_BYTES = 4 * 1024 * 1024;
const DRAIN_TIMEOUT_MS = 10_000;

class FakeSocket extends EventEmitter {
  destroyed = false;
  writableLength = 0;
  writeResult = true;
  writeError: Error | null = null;
  written: string[] = [];
  writtenBytes = 0;
  write(data: string | Uint8Array): boolean {
    if (this.writeError) throw this.writeError;
    const frame = typeof data === "string" ? data : Buffer.from(data).toString("utf8");
    this.written.push(frame);
    this.writtenBytes += Buffer.byteLength(frame, "utf8");
    return this.writeResult;
  }
  destroy(): this {
    this.destroyed = true;
    this.emit("close");
    return this;
  }
}

// Construct real peers, injecting only the transport: no private-property
// intersection, prototype-only pseudo-instance, or direct _writeEnvelope call.
function peerWithSocket(sock: FakeSocket | Socket): SessionPeer {
  const peer = new SessionPeer({ sockPath: "/unused-plan89-test", name: "tester#1" });
  Reflect.set(peer, "socket", sock);
  return peer;
}

function slotCount(peer: SessionPeer, key: "ackPending" | "pending"): number {
  const value: unknown = Reflect.get(peer, key);
  if (!(value instanceof Map)) throw new Error(`missing ${key} map`);
  return value.size;
}

function receive(peer: SessionPeer, frame: string): void {
  const handler: unknown = Reflect.get(peer, "_onData");
  if (typeof handler !== "function") throw new Error("missing inbound handler");
  Reflect.apply(handler, peer, [frame]);
}

function waitListeners(sock: EventEmitter): number[] {
  return ["drain", "error", "close"].map((event) => sock.listenerCount(event));
}

function expectClean(sock: FakeSocket): void {
  expect(waitListeners(sock)).toEqual([0, 0, 0]);
  expect(vi.getTimerCount()).toBe(0);
}

describe("SessionPeer outbound backpressure", () => {
  afterEach(() => {
    vi.useRealTimers();
  });

  test("rejects above the 4 MiB cap without writing", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writableLength = CAP_BYTES + 1;
    await expect(peerWithSocket(sock).send("colleague", "hello")).rejects.toBeInstanceOf(MeshBackpressureError);
    expect(sock.written).toHaveLength(0);
    expectClean(sock);
  });

  test("accepts one frame exactly at the cap, measuring UTF8 bytes without a body cap", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writableLength = CAP_BYTES;
    const body = "🙂漢".repeat(CAP_BYTES / 4);
    await expect(peerWithSocket(sock).send("colleague", body)).resolves.toBeUndefined();
    expect(sock.written).toHaveLength(1);
    expect(parse(sock.written[0]).body).toBe(body);
    expect(sock.writtenBytes).toBe(Buffer.byteLength(sock.written[0], "utf8"));
    expect(sock.writtenBytes).toBeGreaterThan(CAP_BYTES);
    expect(sock.writtenBytes).toBeGreaterThan(sock.written[0].length);
    expectClean(sock);
  });

  test("resolves immediately when write returns true", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    await expect(peerWithSocket(sock).send("colleague", { hello: "world" })).resolves.toBeUndefined();
    expect(sock.written).toHaveLength(1);
    expectClean(sock);
  });

  test("resolves on drain and permits another send after cleanup", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writeResult = false;
    const peer = peerWithSocket(sock);
    const sent = peer.send("colleague", "first");
    let settled = false;
    void sent.then(() => { settled = true; });
    await Promise.resolve();
    expect(settled).toBe(false);
    expect(waitListeners(sock)).toEqual([1, 1, 1]);
    expect(vi.getTimerCount()).toBe(1);
    sock.emit("drain");
    await expect(sent).resolves.toBeUndefined();
    expectClean(sock);
    sock.writeResult = true;
    await peer.send("colleague", "second");
    expect(sock.written).toHaveLength(2);
  });

  test("only one drain wait per socket: concurrent sends fail without writes, listeners or timers", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writeResult = false;
    const peer = peerWithSocket(sock);
    const first = peer.send("colleague", "first");
    const firstAssertion = expect(first).resolves.toBeUndefined();
    const refused = Array.from({ length: 20 }, () => expect(peer.send("colleague", "refused")).rejects.toBeInstanceOf(MeshBackpressureError));
    // Capture before emitting drain, including transient resources.
    const writes = sock.written.length;
    const listeners = waitListeners(sock);
    const timers = vi.getTimerCount();
    sock.emit("drain");
    await Promise.all([firstAssertion, ...refused]);
    expect(writes).toBe(1);
    expect(listeners).toEqual([1, 1, 1]);
    expect(timers).toBe(1);
    expectClean(sock);
  });

  test("sendWithAck refuses while draining and removes its existing correlation timer", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writeResult = false;
    const peer = peerWithSocket(sock);
    const first = peer.send("colleague", "first");
    const result = await peer.sendWithAck("colleague", "refused");
    const writes = sock.written.length;
    const listeners = waitListeners(sock);
    const timers = vi.getTimerCount();
    const slots = slotCount(peer, "ackPending");
    sock.emit("drain");
    await first;
    expect(result.status).toBe("timeout");
    expect(writes).toBe(1);
    expect(listeners).toEqual([1, 1, 1]);
    expect(timers).toBe(1);
    expect(slots).toBe(0);
    expectClean(sock);
  });

  test("request refusal clears the reply correlation slot and timer", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writeResult = false;
    const peer = peerWithSocket(sock);
    const first = peer.send("colleague", "first");
    const refusal = expect(peer.request("broker", { type: "list_peers" }, 2_000)).rejects.toBeInstanceOf(MeshBackpressureError);
    sock.emit("drain");
    await Promise.all([first, refusal]);
    expect(sock.written).toHaveLength(1);
    expect(slotCount(peer, "pending")).toBe(0);
    expectClean(sock);
  });

  test.each(["error", "close"])("%s rejects the waiter, removes all owned resources and unlocks admission", async (event) => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writeResult = false;
    const peer = peerWithSocket(sock);
    const assertion = expect(peer.send("colleague", "first")).rejects.toBeInstanceOf(MeshBackpressureError);
    sock.emit(event, new Error("test socket failure"));
    await assertion;
    expectClean(sock);
    sock.writeResult = true;
    await peer.send("colleague", "second");
    expect(sock.written).toHaveLength(2);
  });

  test("10s timeout rejects, cleans up and permits a later send without retrying the first", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writeResult = false;
    const peer = peerWithSocket(sock);
    const assertion = expect(peer.send("colleague", "first")).rejects.toThrow("no drain within 10000ms");
    await vi.advanceTimersByTimeAsync(DRAIN_TIMEOUT_MS - 1);
    expect(waitListeners(sock)).toEqual([1, 1, 1]);
    await vi.advanceTimersByTimeAsync(1);
    await assertion;
    expectClean(sock);
    expect(sock.written).toHaveLength(1);
    sock.writeResult = true;
    await peer.send("colleague", "second");
    expect(sock.written).toHaveLength(2);
  });

  test("cap refusal maps sendWithAck to timeout immediately with no pending slot", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writableLength = CAP_BYTES + 1;
    const peer = peerWithSocket(sock);
    await expect(peer.sendWithAck("colleague", "hello")).resolves.toMatchObject({ status: "timeout" });
    expect(sock.written).toHaveLength(0);
    expect(slotCount(peer, "ackPending")).toBe(0);
    expectClean(sock);
  });

  test("replacement socket has independent admission; old drain cannot unlock the new socket", async () => {
    vi.useFakeTimers();
    const oldSock = new FakeSocket();
    oldSock.writeResult = false;
    const peer = peerWithSocket(oldSock);
    const oldSend = peer.send("colleague", "old");
    const newSock = new FakeSocket();
    newSock.writeResult = false;
    Reflect.set(peer, "socket", newSock);
    const newSend = peer.send("colleague", "new");
    oldSock.emit("drain");
    await oldSend;
    const refusal = expect(peer.send("colleague", "refused")).rejects.toBeInstanceOf(MeshBackpressureError);
    newSock.emit("drain");
    await Promise.all([newSend, refusal]);
    expect(newSock.written).toHaveLength(1);
    expectClean(oldSock);
    expectClean(newSock);
  });

  test("a socket shared by two peers still has only one drain waiter", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writeResult = false;
    const first = peerWithSocket(sock).send("colleague", "first");
    const refusal = expect(peerWithSocket(sock).send("colleague", "refused")).rejects.toBeInstanceOf(MeshBackpressureError);
    sock.emit("drain");
    await Promise.all([first, refusal]);
    expect(sock.written).toHaveLength(1);
    expectClean(sock);
  });

  test.each(["serialize", "write"])("synchronous %s exception leaves no admission state or wait resources", async (kind) => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    const peer = peerWithSocket(sock);
    const cycle: { self?: unknown } = {};
    cycle.self = cycle;
    if (kind === "write") sock.writeError = new Error("synchronous write failure");
    await expect(peer.send("colleague", kind === "serialize" ? cycle : "hello")).rejects.toThrow();
    expect(sock.written).toHaveLength(0);
    expectClean(sock);
    sock.writeError = null;
    await peer.send("colleague", "recovered");
    expect(sock.written).toHaveLength(1);
  });

  test("intentional leave rejects a draining send without removing permanent socket listeners", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writeResult = false;
    const permanentError = vi.fn();
    const permanentClose = vi.fn();
    sock.on("error", permanentError);
    sock.on("close", permanentClose);
    const peer = peerWithSocket(sock);
    const assertion = expect(peer.send("colleague", "hello")).rejects.toBeInstanceOf(MeshBackpressureError);
    await peer.leave();
    await assertion;
    expect(waitListeners(sock)).toEqual([0, 1, 1]);
    expect(sock.listeners("error")).toEqual([permanentError]);
    expect(sock.listeners("close")).toEqual([permanentClose]);
    expect(permanentClose).toHaveBeenCalledOnce();
    expect(vi.getTimerCount()).toBe(0);
  });

  test("ACK received before drain settles immediately and later failure cannot change it", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writeResult = false;
    const peer = peerWithSocket(sock);
    const ack = peer.sendWithAck("colleague", "hello");
    const id = parse(sock.written[0]).id;
    receive(peer, serialize(envelope("broker", "tester#1", { type: "ack", status: "received", target: "colleague" }, id)));
    await expect(ack).resolves.toMatchObject({ status: "received", id });
    expect(slotCount(peer, "ackPending")).toBe(0);
    expect(vi.getTimerCount()).toBe(1);
    sock.emit("error", new Error("late failure"));
    await Promise.resolve();
    await expect(ack).resolves.toMatchObject({ status: "received", id });
    expect(slotCount(peer, "ackPending")).toBe(0);
    expectClean(sock);
  });

  test("reply received before drain settles request and later timeout does not recreate its slot", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writeResult = false;
    const peer = peerWithSocket(sock);
    const reply = peer.request("colleague", "question");
    const id = parse(sock.written[0]).id;
    receive(peer, serialize(envelope("colleague", "tester#1", "answer", id)));
    await expect(reply).resolves.toMatchObject({ re: id, body: "answer" });
    expect(slotCount(peer, "pending")).toBe(0);
    expect(vi.getTimerCount()).toBe(1);
    await vi.advanceTimersByTimeAsync(DRAIN_TIMEOUT_MS);
    await expect(reply).resolves.toMatchObject({ body: "answer" });
    expect(slotCount(peer, "pending")).toBe(0);
    expectClean(sock);
  });

  test("ACK deadline stays at 5s while the single drain wait lasts at most 10s", async () => {
    vi.useFakeTimers();
    const sock = new FakeSocket();
    sock.writeResult = false;
    const peer = peerWithSocket(sock);
    const ack = peer.sendWithAck("colleague", "hello");
    const assertion = expect(ack).resolves.toMatchObject({ status: "timeout" });
    expect(vi.getTimerCount()).toBe(2);
    await vi.advanceTimersByTimeAsync(5_000);
    await assertion;
    expect(slotCount(peer, "ackPending")).toBe(0);
    expect(vi.getTimerCount()).toBe(1);
    expect(waitListeners(sock)).toEqual([1, 1, 1]);
    await vi.advanceTimersByTimeAsync(5_000);
    await expect(ack).resolves.toMatchObject({ status: "timeout" });
    expect(slotCount(peer, "ackPending")).toBe(0);
    expect(sock.written).toHaveLength(1);
    expectClean(sock);
  });

  test("real Node socket write(false) to a paused local reader uses one waiter and cleans on drain", async () => {
    let accepted: Socket | undefined;
    const server = createServer((socket) => {
      accepted = socket;
      socket.pause();
    });
    let client: Socket | undefined;
    try {
      await new Promise<void>((resolve, reject) => {
        server.once("error", reject);
        server.listen(0, "127.0.0.1", resolve);
      });
      const address = server.address();
      if (!address || typeof address === "string") throw new Error("missing local address");
      client = createConnection({ host: "127.0.0.1", port: address.port });
      await new Promise<void>((resolve, reject) => {
        client!.once("connect", resolve);
        client!.once("error", reject);
      });
      expect(accepted?.isPaused()).toBe(true);
      const peer = peerWithSocket(client);
      const before = waitListeners(client);
      const writes = vi.spyOn(client, "write");
      // Exceed the local kernel send buffer as well as the high-water mark.
      const sent = peer.send("colleague", "漢🙂".repeat(2 * 1024 * 1024));
      const sentAssertion = expect(sent).resolves.toBeUndefined();
      const refused = expect(peer.send("colleague", "refused")).rejects.toBeInstanceOf(MeshBackpressureError);
      const during = waitListeners(client);
      accepted!.resume();
      await Promise.all([sentAssertion, refused]);
      expect(writes).toHaveBeenCalledOnce();
      expect(writes.mock.results[0]).toMatchObject({ type: "return", value: false });
      expect(during).toEqual(before.map((count) => count + 1));
      expect(waitListeners(client)).toEqual(before);
      writes.mockRestore();
    } finally {
      client?.destroy();
      accepted?.destroy();
      await new Promise<void>((resolve) => server.close(() => resolve()));
    }
  }, 15_000);
});
