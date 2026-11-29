import { describe, expect, test } from "vitest";
import { mkdtempSync } from "node:fs";
import { setTimeout as wait } from "node:timers/promises";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import { ipcAddress } from "./ipc.js";
import { SessionPeer } from "./peer.js";

// plan/85 — interactive sessions may take over their (cwd, name) mesh identity
// (`register_takeover`, default false; REMOTE_PI_DAEMON=1 keeps the old
// always-take-over behavior). The evicted party must degrade gracefully: its
// failover recovery re-registers WITHOUT takeover, so it lands on `<base>#2`
// instead of evicting the new holder back (which would ping-pong forever).

function uniqueSock(): string {
  const dir = mkdtempSync(join(tmpdir(), "pi-takeover-"));
  return ipcAddress(`takeover-${basename(dir)}`, join(dir, "broker.sock"));
}

async function makePeerCwd(
  sockPath: string,
  name: string,
  cwd: string,
  takeoverExisting = false,
): Promise<SessionPeer> {
  const peer = new SessionPeer({ sockPath, name, cwd, takeoverExisting, defaultTimeoutMs: 3000 });
  await peer.start();
  return peer;
}

/** True once `predicate` held on 6 consecutive samples 250ms apart (~1.5s of
 *  sustained stability) before `deadlineMs`. An eviction victim recovers via
 *  the failover loop (FAILOVER_RETRY_MS=100 + jitter), so the settled state
 *  must persist — a flapping takeover pair never sustains it. */
async function settlesOn(predicate: () => boolean, deadlineMs = 9000): Promise<boolean> {
  const deadline = Date.now() + deadlineMs;
  let streak = 0;
  while (Date.now() < deadline) {
    if (predicate()) {
      streak += 1;
      if (streak >= 6) return true;
    } else {
      streak = 0;
    }
    await wait(250);
  }
  return false;
}

async function assertBidirectional(a: SessionPeer, b: SessionPeer): Promise<void> {
  let gotAtA = 0;
  let gotAtB = 0;
  const offA = a.onMessage((env) => {
    if ((env.body as { ping?: number } | null)?.ping !== undefined) gotAtA += 1;
  });
  const offB = b.onMessage((env) => {
    if ((env.body as { ping?: number } | null)?.ping !== undefined) gotAtB += 1;
  });
  await a.send(b.address(), { ping: 1 });
  await b.send(a.address(), { ping: 2 });
  await wait(400);
  offA();
  offB();
  expect(gotAtB).toBeGreaterThanOrEqual(1);
  expect(gotAtA).toBeGreaterThanOrEqual(1);
}

describe("plan/85 — interactive takeover of the (cwd, name) mesh identity", () => {
  test("takeover evicts the incumbent; incumbent recovers as #2; both bidirectionally reachable", async () => {
    const sock = uniqueSock();
    const incumbent = await makePeerCwd(sock, "backend", "/a/backend");
    const newcomer = await makePeerCwd(sock, "backend", "/a/backend", true);
    expect(newcomer.name()).toBe("backend");
    expect(newcomer.address()).toBe("/a/backend@backend");

    expect(await settlesOn(() => incumbent.name() === "backend#2")).toBe(true);
    await assertBidirectional(incumbent, newcomer);

    await incumbent.leave();
    await newcomer.leave();
  }, 15000);

  test("evicted takeover-capable session (daemon path) recovers as #2 without re-evicting", async () => {
    const sock = uniqueSock();
    // Daemon first (REMOTE_PI_DAEMON=1 ⇒ takeoverExisting), then an interactive
    // session that opted in via register_takeover ⇒ evicts the daemon.
    const daemon = await makePeerCwd(sock, "backend", "/a/backend", true);
    const interactive = await makePeerCwd(sock, "backend", "/a/backend", true);
    expect(interactive.name()).toBe("backend");

    // Without the recovery gate the daemon's failover re-register carries
    // takeover again and the pair evicts each other forever — never sustains.
    // With the gate the daemon lands on #2 and stays there.
    expect(await settlesOn(
      () => daemon.name() === "backend#2" && interactive.name() === "backend",
    )).toBe(true);
    await assertBidirectional(daemon, interactive);

    await daemon.leave();
    await interactive.leave();
  }, 15000);

  test("takeover is scoped to (cwd, name) — same-named peers in other cwds are untouched", async () => {
    const sock = uniqueSock();
    const other = await makePeerCwd(sock, "backend", "/b/backend");
    const incumbent = await makePeerCwd(sock, "backend", "/a/backend");
    const newcomer = await makePeerCwd(sock, "backend", "/a/backend", true);

    expect(newcomer.address()).toBe("/a/backend@backend");
    expect(await settlesOn(() => incumbent.name() === "backend#2")).toBe(true);
    expect(other.name()).toBe("backend");
    expect(other.address()).toBe("/b/backend@backend");

    await other.leave();
    await incumbent.leave();
    await newcomer.leave();
  }, 15000);
});
