import fs from "node:fs";
import { Socket, Server } from "node:net";
import { syncBuiltinESMExports } from "node:module";
import { join } from "node:path";
import { acquireCwdLock } from "../cwd_lock.js";

const [root, id, mode, name = "ownership"] = process.argv.slice(2);
process.env.REMOTE_PI_HOME = root;
const event = (value: string) => fs.appendFileSync(join(root, `${id}.events`), `${value}\n`);
const stop = (value: string) => { event(value); process.kill(process.pid, "SIGSTOP"); };
// The parent has its own watchdog and always resumes stopped children in finally.
const watchdog = setTimeout(() => process.exit(90), 20_000);
let paused = false;
const emit = Socket.prototype.emit;
Socket.prototype.emit = function (type: string | symbol, ...args: unknown[]): boolean {
  if (mode === "probe-timeout" && !paused && type === "error" && (args[0] as NodeJS.ErrnoException)?.code === "ECONNREFUSED") {
    paused = true;
    event("delayed-refused");
    // Delay delivery of the actual OS error, letting the real 500ms probe
    // timer settle first. No fabricated error or connection/bind result.
    setTimeout(() => emit.call(this, type, ...args), 800);
    return true;
  }
  const result = emit.call(this, type, ...args);
  if (mode === "probe" && !paused && type === "error" && (args[0] as NodeJS.ErrnoException)?.code === "ECONNREFUSED") {
    paused = true;
    // The REAL error listener has resolved its Promise; continuation cannot run yet.
    stop("refused-probe");
  }
  return result;
};
const rename = fs.renameSync;
let waiting = false;
fs.renameSync = function (from, to) {
  try {
    rename(from, to);
    if (mode === "guard" && String(to).endsWith(".election-lock")) stop("guard-owned");
  } catch (error) {
    if (!waiting && String(to).endsWith(".election-lock") && ["EEXIST", "ENOTEMPTY"].includes((error as NodeJS.ErrnoException).code ?? "")) {
      waiting = true;
      event("guard-wait");
    }
    throw error;
  }
};
syncBuiltinESMExports();
const serverEmit = Server.prototype.emit;
Server.prototype.emit = function (type: string | symbol, ...args: unknown[]): boolean {
  const result = serverEmit.call(this, type, ...args);
  if (mode === "bind" && !paused && type === "listening") { paused = true; stop("bound"); }
  return result;
};
event("ready");
process.on("message", async (message) => {
  if (message !== "start") return;
  try {
    const lock = await acquireCwdLock(join(root, "cwd"), name);
    event(lock.ok ? "ok" : "refused");
    process.on("message", (command) => {
      if (command === "release") { if (lock.ok) { lock.release(); lock.release(); } event("released"); }
    });
  } catch (error) { event(`error:${(error as NodeJS.ErrnoException).code ?? String(error)}`); }
});
process.on("disconnect", () => { clearTimeout(watchdog); process.exit(); });
