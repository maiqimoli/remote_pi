import { describe, expect, test } from "vitest";
import { fork, type ChildProcess } from "node:child_process";
import { chmodSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { setTimeout as delay } from "node:timers/promises";
import { acquireCwdLock, lockPathFor } from "./cwd_lock.js";

const fixture = fileURLToPath(new URL("./__fixtures__/cwd_contender.ts", import.meta.url));
const loader = fileURLToPath(new URL("../../node_modules/tsx/dist/loader.mjs", import.meta.url));
const posix = describe.skipIf(process.platform === "win32");
function events(root: string, id: string): string[] {
  try { return readFileSync(join(root, `${id}.events`), "utf8").trim().split("\n"); } catch { return []; }
}
async function until<T>(get: () => T | undefined, timeout = 8000): Promise<T> {
  const end = Date.now() + timeout;
  while (Date.now() < end) { const value = get(); if (value !== undefined) return value; await delay(10); }
  throw new Error("finite child event deadline exceeded");
}
async function live(path: string): Promise<boolean> {
  return new Promise((resolve) => {
    const socket = createConnection(path);
    const finish = (value: boolean) => { socket.destroy(); resolve(value); };
    socket.once("connect", () => finish(true)); socket.once("error", () => finish(false));
    socket.setTimeout(500, () => finish(false));
  });
}
async function isolated(run: (root: string, spawn: (id: string, mode?: string) => Promise<ChildProcess>) => Promise<void>) {
  const root = mkdtempSync("/tmp/rp81-"); mkdirSync(join(root, "cwd"));
  const previous = process.env.REMOTE_PI_HOME; process.env.REMOTE_PI_HOME = root;
  const children: ChildProcess[] = [];
  const spawn = async (id: string, mode = "plain") => {
    const child = fork(fixture, [root, id, mode], { execArgv: ["--import", loader], stdio: ["ignore", "ignore", "pipe", "ipc"] });
    children.push(child);
    await until(() => events(root, id).includes("ready") ? true : undefined);
    child.send("start"); return child;
  };
  try { await run(root, spawn); } finally {
    for (const child of children) { if (child.exitCode === null && child.signalCode === null) { child.kill("SIGCONT"); child.kill("SIGKILL"); } }
    await Promise.all(children.map(child => child.exitCode !== null || child.signalCode !== null ? Promise.resolve() : new Promise<void>(resolve => child.once("exit", () => resolve()))));
    if (previous === undefined) delete process.env.REMOTE_PI_HOME; else process.env.REMOTE_PI_HOME = previous;
    rmSync(root, { recursive: true, force: true });
  }
}
const saw = async (root: string, id: string, value: string) => until(() => events(root, id).includes(value) ? true : undefined);
const outcome = async (root: string, id: string) => until(() => events(root, id).find(value => value === "ok" || value === "refused" || value.startsWith("error:")));
async function kill(child: ChildProcess) {
  const exit = new Promise<void>(resolve => child.once("exit", () => resolve())); child.kill("SIGCONT"); child.kill("SIGKILL"); await exit;
}

posix("cwd cooperative POSIX ownership", () => {
  test("real orphan: fair real-probe/guard gates retain exactly one owner, repeated", async () => {
    for (let round = 0; round < 3; round++) await isolated(async (root, spawn) => {
      const path = lockPathFor(join(root, "cwd"), "ownership");
      const old = await spawn("old"); expect(await outcome(root, "old")).toBe("ok"); await kill(old);
      expect(existsSync(path)).toBe(true); expect(await live(path)).toBe(false);
      const a = await spawn("a", "probe"); await saw(root, "a", "refused-probe");
      const b = await spawn("b", "probe");
      // Baseline B completes a refused probe; repaired B waits on a REAL exclusive rename failure.
      const gate = await until(() => events(root, "b").find(value => value === "refused-probe" || value === "guard-wait"));
      a.kill("SIGCONT"); expect(await outcome(root, "a")).toBe("ok");
      const inodeA = lstatSync(path).ino;
      if (gate === "refused-probe") b.kill("SIGCONT");
      const resultB = await outcome(root, "b");
      const inodeB = lstatSync(path).ino;
      expect(await live(path)).toBe(true);
      a.send("release"); await saw(root, "a", "released");
      const successorSurvives = resultB === "ok" ? await live(path) : true;
      expect({ successes: 1 + Number(resultB === "ok"), sameInode: inodeA === inodeB, successorSurvives }).toEqual({ successes: 1, sameInode: true, successorSurvives: true });
      const c = await spawn("c"); expect(await outcome(root, "c")).toBe("ok");
      const contenders = await Promise.all(["d", "e", "f"].map(id => spawn(id)));
      expect(await Promise.all(["d", "e", "f"].map(id => outcome(root, id)))).toEqual(["refused", "refused", "refused"]);
      expect(contenders).toHaveLength(3); expect(await live(path)).toBe(true);
    });
  }, 60_000);

  test.each(["guard", "bind"])("crash during %s releases coordination and recovers", async mode => {
    await isolated(async (root, spawn) => {
      const owner = await spawn("owner", mode); await saw(root, "owner", mode === "guard" ? "guard-owned" : "bound");
      await kill(owner); const next = await spawn("next"); expect(await outcome(root, "next")).toBe("ok");
      expect(await live(lockPathFor(join(root, "cwd"), "ownership"))).toBe(true);
    });
  }, 15_000);

  test("release/reacquire concurrency and late close preserve successor; refusal frees guard", async () => {
    await isolated(async (root, spawn) => {
      const path = lockPathFor(join(root, "cwd"), "ownership");
      const owner = await spawn("owner"); expect(await outcome(root, "owner")).toBe("ok");
      owner.send("release");
      const next = await spawn("next"); expect(await outcome(root, "next")).toBe("ok");
      await saw(root, "owner", "released"); owner.send("release"); await delay(50);
      expect(await live(path)).toBe(true);
      const rejected = await spawn("rejected"); expect(await outcome(root, "rejected")).toBe("refused");
      expect(rejected.pid).toBeDefined(); expect(existsSync(`${path}.election-lock`)).toBe(false);
    });
  }, 15_000);

  test.skipIf(process.getuid?.() === 0)("real socket EACCES cannot steal a live owner's path", async () => {
    await isolated(async root => {
      const cwd = join(root, "cwd"); const path = lockPathFor(cwd, "ownership");
      const owner = await acquireCwdLock(cwd, "ownership"); expect(owner.ok).toBe(true);
      const inode = lstatSync(path).ino;
      try {
        chmodSync(path, 0);
        expect((await acquireCwdLock(cwd, "ownership")).ok).toBe(false);
        expect(lstatSync(path).ino).toBe(inode);
        expect(existsSync(`${path}.election-lock`)).toBe(false);
        chmodSync(path, 0o600); expect(await live(path)).toBe(true);
      } finally { if (existsSync(path)) chmodSync(path, 0o600); if (owner.ok) owner.release(); }
    });
  });

  test("real refused callback delayed beyond probe timer fails closed and frees guard", async () => {
    await isolated(async (root, spawn) => {
      const path = lockPathFor(join(root, "cwd"), "ownership");
      const old = await spawn("old"); expect(await outcome(root, "old")).toBe("ok"); await kill(old);
      const inode = lstatSync(path).ino;
      await spawn("slow", "probe-timeout"); await saw(root, "slow", "delayed-refused");
      expect(await outcome(root, "slow")).toBe("refused");
      expect(lstatSync(path).ino).toBe(inode);
      expect(existsSync(`${path}.election-lock`)).toBe(false);
      await spawn("next"); expect(await outcome(root, "next")).toBe("ok"); expect(await live(path)).toBe(true);
    });
  }, 15_000);

  test.each(["file", "symlink", "unknown owner", "guard timeout"])("%s fails closed without removing foreign objects", async kind => {
    await isolated(async (root) => {
      const cwd = join(root, "cwd"); const path = lockPathFor(cwd, "ownership"); mkdirSync(join(root, ".pi", "remote", "locks"), { recursive: true });
      if (kind === "file") writeFileSync(path, "foreign");
      if (kind === "symlink") { writeFileSync(join(root, "target"), "foreign"); symlinkSync(join(root, "target"), path); }
      if (kind === "unknown owner" || kind === "guard timeout") {
        mkdirSync(`${path}.election-lock`);
        writeFileSync(join(`${path}.election-lock`, kind === "unknown owner" ? "unknown-owner" : `owner-${process.pid}-00000000-0000-0000-0000-000000000000`), "foreign");
        await expect(acquireCwdLock(cwd, "ownership")).rejects.toThrow();
        expect(existsSync(`${path}.election-lock`)).toBe(true);
      } else {
        expect((await acquireCwdLock(cwd, "ownership")).ok).toBe(false);
        expect(lstatSync(path).isSymbolicLink()).toBe(kind === "symlink");
        expect(readFileSync(path, "utf8")).toBe("foreign");
        expect(existsSync(`${path}.election-lock`)).toBe(false);
        rmSync(path); const lock = await acquireCwdLock(cwd, "ownership"); expect(lock.ok).toBe(true); if (lock.ok) lock.release();
      }
    });
  }, 15_000);
});
