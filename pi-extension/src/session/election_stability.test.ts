import { afterEach, describe, expect, test, vi } from "vitest";
import { fork, spawn, type ChildProcess } from "node:child_process";
import { randomUUID } from "node:crypto";
import { Server, Socket } from "node:net";
import { fileURLToPath } from "node:url";
import { once } from "node:events";
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, rmdirSync, symlinkSync, unlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { joinOrLead, tryConnect, type ElectionResult } from "./leader_election.js";
import { acquireElectionLock } from "./election_lock.js";

const dirs: string[] = [];
const children: ChildProcess[] = [];
const results: ElectionResult[] = [];
function socketPath(): string {
  const dir = mkdtempSync(join(tmpdir(), "pi-plan80-election-"));
  dirs.push(dir);
  return join(dir, "broker.sock");
}
async function stop(child: ChildProcess): Promise<void> {
  if (child.exitCode !== null || child.signalCode !== null) return;
  const closed = once(child, "close");
  child.kill("SIGKILL");
  await closed;
}
async function orphan(path: string): Promise<void> {
  const child = spawn(process.execPath, ["-e",
    `require('net').createServer().listen(${JSON.stringify(path)},()=>console.log('ready'));setInterval(()=>{},1000)`],
  { stdio: ["ignore", "pipe", "pipe"] });
  children.push(child);
  await once(child.stdout!, "data");
  await stop(child);
  expect(existsSync(path)).toBe(true);
}
type Receipt = { event: string; pid: number; role?: string; name?: string; address?: string; peers?: string[]; error?: string };
type Fixture = { child: ChildProcess; next: (event: string) => Promise<Receipt>; command: (command: string) => void };
async function fixture(mode: string, path: string, extra = ""): Promise<Fixture> {
  const child = fork(fileURLToPath(new URL("./__fixtures__/election_contender.ts", import.meta.url)),
    [mode, path, extra], { execArgv: ["--import", "tsx"], stdio: ["pipe", "pipe", "pipe", "ipc"] });
  children.push(child);
  const queue: Receipt[] = [];
  const waits: Array<{ event: string; resolve: (r: Receipt) => void; reject: (e: Error) => void; timer: ReturnType<typeof setTimeout> }> = [];
  let stderr = "";
  child.stderr!.on("data", (chunk: Buffer) => { stderr += chunk.toString(); });
  const fail = (error: Error) => { for (const w of waits.splice(0)) { clearTimeout(w.timer); w.reject(error); } };
  child.on("error", fail);
  child.on("close", () => fail(new Error(`fixture exited: ${stderr}`)));
  child.on("message", (input: unknown) => {
    const r = input as Receipt;
    const index = waits.findIndex(w => w.event === r.event);
    if (index >= 0) {
      const w = waits.splice(index, 1)[0]!; clearTimeout(w.timer); w.resolve(r);
    } else if (r.event === "error" && waits.length) {
      fail(new Error(r.error));
    } else { queue.push(r); }
  });
  const f: Fixture = { child, command: command => { child.send({ command }); }, next: event => {
    const index = queue.findIndex(r => r.event === event || r.event === "error");
    if (index >= 0) {
      const r = queue.splice(index, 1)[0]!;
      return r.event === "error" && event !== "error" ? Promise.reject(new Error(r.error)) : Promise.resolve(r);
    }
    return new Promise((resolve, reject) => {
      const w = { event, resolve, reject, timer: setTimeout(() => {
        const index = waits.indexOf(w); if (index >= 0) waits.splice(index, 1);
        reject(new Error(`fixture ${event} timeout: ${stderr}`));
      }, 8_000) };
      waits.push(w);
    });
  } };
  await f.next("ready");
  return f;
}
const lockPath = (path: string) => `${path}.election-lock`;
const marker = (path: string) => readdirSync(lockPath(path))[0]!;
async function left(f: Fixture): Promise<void> { f.command("leave"); await f.next("left"); }

afterEach(async () => {
  vi.restoreAllMocks();
  for (const r of results) if (r.role === "follower") r.socket.destroy();
  await Promise.all(results.splice(0).map(r => r.role === "leader"
    ? new Promise<void>(resolve => r.server.close(() => resolve())) : Promise.resolve()));
  await Promise.all(children.splice(0).map(stop));
  for (const dir of dirs.splice(0)) rmSync(dir, { recursive: true, force: true });
});

describe.skipIf(process.platform === "win32")("plan/80 ownership-safe Unix socket election", () => {
  test("16 concurrent contenders recover a real orphan socket with exactly one live leader", async () => {
    const path = socketPath();
    await orphan(path);
    const elected = await Promise.all(Array.from({ length: 16 }, () => joinOrLead(path)));
    results.push(...elected);
    const leaders = elected.filter(r => r.role === "leader");
    const followers = elected.filter(r => r.role === "follower");
    console.log("PLAN80_ORPHAN_ELECTION", JSON.stringify({ contenders: elected.length,
      leaders: leaders.length, followers: followers.length }));
    expect(leaders).toHaveLength(1);
    expect(followers).toHaveLength(15);
    const probe = await tryConnect(path);
    expect(probe).not.toBeNull();
    probe?.destroy();
    expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock"]);
  }, 10_000);

  test.each(["lock", "lock-bound"])("16 real processes converge on one roster after SIGKILL of %s owner", async mode => {
    const path = socketPath();
    if (mode === "lock") await orphan(path);
    const owner = await fixture(mode, path);
    owner.command("start"); await owner.next("locked");
    if (mode === "lock-bound") await owner.next("bound");
    await stop(owner.child);
    expect(existsSync(lockPath(path))).toBe(true);
    expect(lstatSync(path).isSocket()).toBe(true);
    expect(await tryConnect(path)).toBeNull();
    const contenders = await Promise.all(Array.from({ length: 16 }, (_, i) => fixture("peer", path, `peer-${i}`)));
    contenders.forEach(f => f.command("start"));
    const started = await Promise.all(contenders.map(f => f.next("started")));
    const leaders = started.filter(r => r.role === "leader");
    console.log("PLAN80_PROCESS_ELECTION", JSON.stringify({ contenders: started.length,
      pids: started.map(r => r.pid), leaders: leaders.length, followers: started.length - leaders.length }));
    expect(new Set(started.map(r => r.pid)).size).toBe(16);
    expect(leaders).toHaveLength(1);
    expect(started.map(r => r.name).sort()).toEqual(Array.from({ length: 16 }, (_, i) => `peer-${i}`).sort());
    const addresses = started.map(r => r.address).sort();
    expect(new Set(addresses).size).toBe(16);
    contenders.forEach(f => f.command("snapshot"));
    const snapshots = await Promise.all(contenders.map(f => f.next("snapshot")));
    for (const s of snapshots) expect(s.peers?.sort()).toEqual(addresses);
    expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock"]);
    await Promise.all(contenders.filter((_, i) => started[i]!.role === "follower").map(left));
    await left(contenders[started.findIndex(r => r.role === "leader")]!);
    expect(readdirSync(dirs.at(-1)!)).toEqual([]);
  }, 25_000);

  test("crashed private candidates and an empty published lock are reaped without leftovers", async () => {
    const path = socketPath(); await orphan(path);
    const pid = children.at(-1)!.pid!;
    for (const populated of [false, true]) {
      const token = `owner-${pid}-${randomUUID()}`;
      const candidate = `${lockPath(path)}.${token}`;
      mkdirSync(candidate);
      if (populated) writeFileSync(join(candidate, token), "");
    }
    mkdirSync(lockPath(path)); // crash after exact marker deletion, before rmdir
    const release = await acquireElectionLock(path);
    try { expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock", "broker.sock.election-lock"]); }
    finally { release(); }
    expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock"]);
  });

  test("pre-abort and cancellation while waiting preserve the live owner and remove private candidate", async () => {
    const path = socketPath();
    const release = await acquireElectionLock(path);
    const owner = marker(path);
    try {
      const pre = new AbortController(); pre.abort(new Error("pre-aborted"));
      await expect(acquireElectionLock(path, pre.signal)).rejects.toThrow("pre-aborted");
      const c = new AbortController();
      const waiting = acquireElectionLock(path, c.signal);
      const rejected = expect(waiting).rejects.toThrow();
      c.abort(new Error("wait cancelled")); await rejected;
      expect(readdirSync(lockPath(path))).toEqual([owner]);
      expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock.election-lock"]);
    } finally { release(); }
    expect(readdirSync(dirs.at(-1)!)).toEqual([]);
  });

  test("live owner is never stolen by age: waiting times out after the bounded 5s deadline", async () => {
    const path = socketPath(); const release = await acquireElectionLock(path);
    const owner = marker(path);
    try {
      await expect(acquireElectionLock(path)).rejects.toThrow("election lock timed out");
      expect(readdirSync(lockPath(path))).toEqual([owner]);
      expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock.election-lock"]);
    } finally { release(); }
  }, 8_000);

  test("old owner's FIRST delayed release cannot remove a successor's unique marker/directory", async () => {
    const path = socketPath(); const oldRelease = await acquireElectionLock(path);
    const oldMarker = marker(path);
    // Complete an intervening cleanup before invoking the old release closure.
    unlinkSync(join(lockPath(path), oldMarker)); rmdirSync(lockPath(path));
    const newRelease = await acquireElectionLock(path);
    const newMarker = marker(path);
    try {
      expect(newMarker).not.toBe(oldMarker);
      oldRelease(); oldRelease();
      expect(readdirSync(lockPath(path))).toEqual([newMarker]);
    } finally { newRelease(); }
    expect(readdirSync(dirs.at(-1)!)).toEqual([]);
  });

  test("a paused real-process stale reaper cannot delete a successor after read-to-unlink handoff", async () => {
    const path = socketPath(); await orphan(path);
    const deadToken = `owner-${children.at(-1)!.pid!}-${randomUUID()}`;
    mkdirSync(lockPath(path)); writeFileSync(join(lockPath(path), deadToken), "");
    const reaper = await fixture("reap", path, deadToken);
    reaper.command("start"); await reaper.next("before-stale-unlink");
    const release = await acquireElectionLock(path);
    const successor = marker(path);
    try {
      reaper.child.stdin!.write("x");
      await reaper.next("after-stale-unlink");
      expect(readdirSync(lockPath(path))).toEqual([successor]);
      reaper.command("abort"); await reaper.next("error");
      expect(readdirSync(lockPath(path))).toEqual([successor]);
      expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock", "broker.sock.election-lock"]);
    } finally { release(); }
    await left(reaper);
  }, 15_000);

  test("cancellation during the owned re-probe releases ownership without touching the orphan", async () => {
    const path = socketPath(); await orphan(path);
    const inode = lstatSync(path).ino;
    const c = new AbortController(); let probes = 0;
    const connect = Socket.prototype.connect;
    const spy = vi.spyOn(Socket.prototype, "connect").mockImplementation(function (this: Socket, ...args) {
      if (++probes === 2) { queueMicrotask(() => c.abort(new Error("owned probe cancelled"))); return this; }
      return Reflect.apply(connect, this, args) as Socket;
    });
    await expect(joinOrLead(path, c.signal)).rejects.toThrow("owned probe cancelled");
    spy.mockRestore();
    expect(lstatSync(path).ino).toBe(inode);
    expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock"]);
    results.push(await joinOrLead(path));
    expect(results.at(-1)!.role).toBe("leader");
  });

  test("an ambiguous owned probe timeout never unlinks a live listener", async () => {
    const path = socketPath(); const leader = await joinOrLead(path); results.push(leader);
    const inode = lstatSync(path).ino;
    let probes = 0; const connect = Socket.prototype.connect;
    const spy = vi.spyOn(Socket.prototype, "connect").mockImplementation(function (this: Socket, ...args) {
      if (++probes === 1) {
        queueMicrotask(() => this.emit("error", Object.assign(new Error("transient probe refusal"), { code: "ECONNREFUSED" })));
        return this;
      }
      if (probes === 2) return this; // 500ms deadline, not evidence of a dead peer
      return Reflect.apply(connect, this, args) as Socket;
    });
    const follower = await joinOrLead(path); results.push(follower); spy.mockRestore();
    expect(follower.role).toBe("follower");
    expect(lstatSync(path).ino).toBe(inode);
    expect(leader.role === "leader" && leader.server.listening).toBe(true);
    expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock"]);
  });

  test("owning bind cancellation awaits close cleanup before a successor can bind", async () => {
    const path = socketPath(); const c = new AbortController();
    const listen = Server.prototype.listen; const close = Server.prototype.close;
    let finishClose: (() => void) | undefined;
    let closed!: () => void; const closeReady = new Promise<void>(resolve => { closed = resolve; });
    const closeSpy = vi.spyOn(Server.prototype, "close").mockImplementation(function (this: Server, callback?) {
      return close.call(this, error => { if (callback) { finishClose = () => callback(error); closed(); } });
    });
    const listenSpy = vi.spyOn(Server.prototype, "listen").mockImplementation(function (this: Server, ...args) {
      const r = Reflect.apply(listen, this, args) as Server;
      c.abort(new Error("owned bind cancelled")); return r;
    });
    const rejected = expect(joinOrLead(path, c.signal)).rejects.toThrow("owned bind cancelled");
    try {
      await closeReady;
      const owner = marker(path);
      listenSpy.mockRestore(); closeSpy.mockRestore();
      let settled = false;
      const successor = joinOrLead(path).then(r => { settled = true; results.push(r); return r; });
      await new Promise<void>(resolve => setImmediate(resolve));
      expect(settled).toBe(false);
      expect(readdirSync(lockPath(path))).toEqual([owner]);
      finishClose!(); await rejected;
      const r = await successor;
      expect(r.role).toBe("leader");
      expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock"]);
    } finally { finishClose?.(); listenSpy.mockRestore(); closeSpy.mockRestore(); }
  });

  test("pending bind deadline closes before release; a late callback cannot unlink its successor", async () => {
    const path = socketPath(); const listen = Server.prototype.listen;
    let first: Server | undefined; let late: (() => void) | undefined;
    const spy = vi.spyOn(Server.prototype, "listen").mockImplementation(function (this: Server, ...args) {
      if (!first) {
        first = this;
        const callback = args.at(-1);
        if (typeof callback === "function") late = () => callback();
        return Reflect.apply(listen, this, [args[0], () => {}]) as Server;
      }
      return Reflect.apply(listen, this, args) as Server;
    });
    const elected = await joinOrLead(path); results.push(elected); spy.mockRestore();
    expect(elected.role).toBe("leader"); expect(first?.listening).toBe(false);
    const inode = lstatSync(path).ino;
    late!(); await new Promise<void>(resolve => setImmediate(resolve));
    await new Promise<void>(resolve => first!.close(() => resolve())); // delayed old close, too
    expect(lstatSync(path).ino).toBe(inode);
    const probe = await tryConnect(path); expect(probe).not.toBeNull(); probe?.destroy();
    expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock"]);
  });

  test.each(["socket", "lock"])("a regular file at the %s pathname is protected", async kind => {
    const path = socketPath(); const file = kind === "socket" ? path : lockPath(path);
    writeFileSync(file, "protected regular file");
    await expect(joinOrLead(path)).rejects.toThrow();
    expect(readFileSync(file, "utf8")).toBe("protected regular file");
    expect(readdirSync(dirs.at(-1)!)).toEqual([kind === "socket" ? "broker.sock" : "broker.sock.election-lock"]);
  }, 8_000);

  test("joinOrLead aborts while waiting on ownership without a late bind or private lock", async () => {
    const path = socketPath(); await orphan(path);
    const inode = lstatSync(path).ino;
    const release = await acquireElectionLock(path);
    const owner = marker(path);
    const c = new AbortController();
    const rejected = expect(joinOrLead(path, c.signal)).rejects.toMatchObject({ name: "AbortError" });
    try {
      await vi.waitFor(() => expect(readdirSync(dirs.at(-1)!)).toHaveLength(3), { timeout: 2_000 });
      c.abort(new Error("waiting election cancelled")); await rejected;
      expect(lstatSync(path).ino).toBe(inode);
      expect(readdirSync(lockPath(path))).toEqual([owner]);
      expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock", "broker.sock.election-lock"]);
    } finally { c.abort(); release(); }
    const successor = await joinOrLead(path); results.push(successor);
    expect(successor.role).toBe("leader");
    await new Promise<void>(resolve => setTimeout(resolve, 100));
    expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock"]);
  });

  test("permission denied during the owned re-probe never removes a live socket", async () => {
    const path = socketPath(); const leader = await joinOrLead(path); results.push(leader);
    const inode = lstatSync(path).ino;
    const connect = Socket.prototype.connect; let probes = 0;
    const spy = vi.spyOn(Socket.prototype, "connect").mockImplementation(function (this: Socket, ...args) {
      if (++probes <= 2) {
        const code = probes === 1 ? "ECONNREFUSED" : "EACCES";
        queueMicrotask(() => this.emit("error", Object.assign(new Error(code), { code })));
        return this;
      }
      return Reflect.apply(connect, this, args) as Socket;
    });
    try {
      const follower = await joinOrLead(path); results.push(follower);
      expect(follower.role).toBe("follower");
      expect(lstatSync(path).ino).toBe(inode);
      expect(leader.role === "leader" && leader.server.listening).toBe(true);
      expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock"]);
    } finally { spy.mockRestore(); }
  });

  test("PID permission denial is not evidence of a dead lock owner", async () => {
    const path = socketPath(); const release = await acquireElectionLock(path);
    const owner = marker(path); const c = new AbortController();
    const spy = vi.spyOn(process, "kill").mockImplementation(() => {
      throw Object.assign(new Error("owner access denied"), { code: "EPERM" });
    });
    const rejected = expect(acquireElectionLock(path, c.signal)).rejects.toMatchObject({ name: "AbortError" });
    try {
      await vi.waitFor(() => expect(spy).toHaveBeenCalled(), { timeout: 2_000 });
      c.abort(new Error("permission check cancelled")); await rejected;
      expect(readdirSync(lockPath(path))).toEqual([owner]);
      expect(readdirSync(dirs.at(-1)!)).toEqual(["broker.sock.election-lock"]);
    } finally { c.abort(); spy.mockRestore(); release(); }
  });

  test.each(["socket", "lock"])("a symlink at the %s pathname is protected", async kind => {
    const path = socketPath(); const target = join(dirs.at(-1)!, "protected");
    writeFileSync(target, "protected target");
    const link = kind === "socket" ? path : lockPath(path);
    symlinkSync(target, link);
    const inode = lstatSync(link).ino;
    await expect(joinOrLead(path)).rejects.toThrow();
    expect(lstatSync(link).isSymbolicLink()).toBe(true);
    expect(lstatSync(link).ino).toBe(inode);
    expect(readFileSync(target, "utf8")).toBe("protected target");
    expect(readdirSync(dirs.at(-1)!)).toEqual([kind === "socket" ? "broker.sock" : "broker.sock.election-lock", "protected"]);
  }, 8_000);

  test("dead-owner private candidate symlinks cannot cause target marker deletion", async () => {
    const path = socketPath(); await orphan(path);
    const token = `owner-${children.at(-1)!.pid!}-${randomUUID()}`;
    const target = join(dirs.at(-1)!, "protected"); mkdirSync(target);
    writeFileSync(join(target, token), "protected marker");
    const candidate = `${lockPath(path)}.${token}`; symlinkSync(target, candidate);
    const release = await acquireElectionLock(path); release();
    expect(lstatSync(candidate).isSymbolicLink()).toBe(true);
    expect(readFileSync(join(target, token), "utf8")).toBe("protected marker");
    expect(existsSync(lockPath(path))).toBe(false);
  });

  test("independent socket paths can be owned simultaneously, not a process-local/global mutex", async () => {
    const a = socketPath(); const b = socketPath();
    const releaseA = await acquireElectionLock(a);
    const releaseB = await acquireElectionLock(b);
    try { expect(existsSync(lockPath(a)) && existsSync(lockPath(b))).toBe(true); }
    finally { releaseB(); releaseA(); }
  });

});
