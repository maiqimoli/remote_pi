// Test-owned process fixture. Uses the actual election/SessionPeer modules,
// existing tsx loader and IPC; never points at a real mesh socket.
import fs from "node:fs";
import { syncBuiltinESMExports } from "node:module";
import { createServer, type Server } from "node:net";
import { once } from "node:events";
import { acquireElectionLock } from "../election_lock.js";
import { SessionPeer } from "../peer.js";

const [mode, sockPath, nameOrMarker] = process.argv.slice(2);
if (!sockPath) throw new Error("missing test socket path");
let peer: SessionPeer | undefined;
let release: (() => void) | undefined;
let server: Server | undefined;
let controller: AbortController | undefined;
let started = false;
const send = (message: object) => process.send?.({ pid: process.pid, ...message });

// Pause one stale reaper after reading the dead token, immediately before its
// exact-marker unlink. Parent can publish a successor before resuming it.
if (mode === "reap") {
  const unlink = fs.unlinkSync;
  let paused = false;
  fs.unlinkSync = path => {
    if (!paused && String(path).endsWith(`/${nameOrMarker}`)) {
      paused = true;
      send({ event: "before-stale-unlink" });
      fs.readSync(0, Buffer.alloc(1), 0, 1, null); // test-owned stdin barrier
      try { unlink(path); } finally { send({ event: "after-stale-unlink" }); }
    } else {
      unlink(path);
    }
  };
  syncBuiltinESMExports();
}

process.on("message", (input: unknown) => {
  const message = input as { command?: string };
  void (async () => {
    if (message.command === "start" && !started) {
      started = true;
      if (mode === "peer") {
        peer = new SessionPeer({ sockPath, name: nameOrMarker!, cwd: "/isolated-election" });
        await peer.start();
        send({ event: "started", role: peer.currentRole(), name: peer.name(), address: peer.address() });
      } else {
        controller = new AbortController();
        release = await acquireElectionLock(sockPath, controller.signal);
        send({ event: "locked" });
        if (mode === "lock-bound") {
          server = createServer();
          server.listen(sockPath);
          await once(server, "listening");
          send({ event: "bound" });
        }
      }
    } else if (message.command === "snapshot" && peer) {
      const reply = await peer.request("broker", { type: "list_peers" });
      send({ event: "snapshot", role: peer.currentRole(), name: peer.name(), address: peer.address(),
        peers: (reply.body as { peers: string[] }).peers });
    } else if (message.command === "abort") {
      controller?.abort(new Error("controlled child cancellation"));
    } else if (message.command === "leave") {
      await peer?.leave();
      if (server) await new Promise<void>(resolve => server!.close(() => resolve()));
      release?.();
      process.send?.({ pid: process.pid, event: "left" }, () => process.disconnect?.());
    }
  })().catch(error => send({ event: "error", error: String(error) }));
});
send({ event: "ready" });
