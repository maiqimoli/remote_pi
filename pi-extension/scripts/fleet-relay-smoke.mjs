#!/usr/bin/env node
/**
 * plan/123 fleet relay smoke — end-to-end over the REAL relay.
 *
 * Proves (no supervisord needed): FleetPeer joins fleet-<host>, an app-like
 * RelayClient discovers it via subscribe_rooms/room_announced, addresses a
 * fleet_request to (machinePubkey, fleet-room) and gets fleet_reply back.
 *
 * Usage: node scripts/fleet-relay-smoke.mjs   (from pi-extension/, uses dist/)
 */
import { FleetPeer } from "../dist/daemon/fleet_peer.js";
import { RelayClient } from "../dist/transport/relay_client.js";
import { generateEd25519Keypair } from "../dist/pairing/crypto.js";
import { resolveRelayUrl } from "../dist/config.js";

const relayUrl = resolveRelayUrl().url;
const machineKp = generateEd25519Keypair();
const appKp = generateEd25519Keypair();
const machinePeerId = Buffer.from(machineKp.publicKey).toString("base64");
const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64");

const fleet = new FleetPeer({
  relayUrl,
  keypair: machineKp,
  handleRequest: async (req) =>
    req?.op === "list"
      ? { ok: true, data: { daemons: [{ id: "smoke0001", name: "smoke", state: "stopped", cwd: "/tmp/smoke" }] } }
      : { ok: false, error: "unknown op " + req?.op },
  ownerPubkeys: async () => [Buffer.from(appKp.publicKey).toString("base64")],
  machineName: "smoke-" + process.pid,
  log: (l) => console.log("[fleet]", l),
});
await fleet.start();

const app = new RelayClient(relayUrl, appKp);
app.on("close", () => console.log("[app] closed"));
await app.connect();

app.sendControl({ type: "subscribe_rooms", peers: [machinePeerId] });
app.sendControl({ type: "rooms_check", peers: [machinePeerId] });

// Wait for the fleet room announcement (relay pushes room_announced on join).
const announced = await new Promise((resolve) => {
  const timer = setTimeout(() => resolve(null), 10_000);
  const h = (line) => {
    if (String(line).includes(`"room_id":"${fleet.roomId}"`)) { clearTimeout(timer); resolve(String(line)); }
  };
  app.on("message", h);
});
if (!announced) { console.error("FAIL: fleet room not announced within 10s"); app.close(); await fleet.stop(); process.exit(1); }
console.log("[app] room_announced OK");

// Addressed request → reply.
app.send(JSON.stringify({ peer: machinePeerId, room: fleet.roomId, ct: b64({ type: "fleet_request", req_id: "smoke-1", req: { op: "list" } }) }));
const reply = await new Promise((resolve) => {
  const timer = setTimeout(() => resolve(null), 10_000);
  const h = (line) => {
    try {
      const o = JSON.parse(String(line));
      if (o.peer === machinePeerId && typeof o.ct === "string") {
        const inner = JSON.parse(Buffer.from(o.ct, "base64").toString("utf8"));
        if (inner.type === "fleet_reply" && inner.req_id === "smoke-1") { clearTimeout(timer); resolve(inner); }
        if (inner.type === "fleet_error" && inner.req_id === "smoke-1") { clearTimeout(timer); resolve(inner); }
      }
    } catch { /* not an envelope for us */ }
  };
  app.on("message", h);
});

app.close();
await fleet.stop();

if (!reply || reply.type !== "fleet_reply" || reply.reply?.ok !== true) {
  console.error("FAIL: no/mismatched fleet_reply:", reply);
  process.exit(1);
}
console.log("SMOKE OK — fleet_reply:", JSON.stringify(reply.reply).slice(0, 200));
