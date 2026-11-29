import { afterAll, afterEach, describe, expect, test, vi } from "vitest";
import { performance } from "node:perf_hooks";
import type { ExtensionAPI, ToolDefinition } from "@earendil-works/pi-coding-agent";
import { registerAgentTools } from "./tools.js";
import type { SessionPeer } from "./peer.js";
import { resetPolicyCache } from "../policy/policy.js";

const policy = process.env["REMOTE_PI_POLICY_PATH"];
process.env["REMOTE_PI_POLICY_PATH"] = "/nonexistent/plan80-policy.json";
resetPolicyCache();
afterEach(() => { vi.restoreAllMocks(); });
// Module-local policy setup is isolated in the Vitest worker, like tools.test.ts.
afterAll(() => {
  if (policy === undefined) delete process.env["REMOTE_PI_POLICY_PATH"];
  else process.env["REMOTE_PI_POLICY_PATH"] = policy;
  resetPolicyCache();
});
function tool(name: string, body: unknown = {}, sendWithAck = vi.fn().mockResolvedValue({
  id: "opaque-envelope-id", status: "received", target: "target",
})) {
  const registered = new Map<string, ToolDefinition>();
  const peer = {
    name: () => "self-name",
    address: () => "opaque:self@key:with@punctuation",
    request: vi.fn().mockResolvedValue({ body }),
    sendWithAck,
    send: vi.fn().mockResolvedValue(undefined),
  } as unknown as SessionPeer;
  registerAgentTools({ registerTool: (t: ToolDefinition) => registered.set(t.name, t) } as unknown as ExtensionAPI, () => peer);
  return { run: (params: unknown) => registered.get(name)!.execute("tc", params, undefined, undefined, {} as never), peer };
}

describe("plan/80 correlated ACK feedback", () => {
  test("message_id comes from AckResult.id, monotonic ACK time excludes other work, re stays separate", async () => {
    const { run, peer } = tool("agent_send");
    const clock = vi.spyOn(performance, "now").mockReturnValueOnce(10).mockReturnValueOnce(22);
    const result = await run({ to: "target", body: "x", re: "incoming-id" });
    expect(result.details).toMatchObject({ status: "received", ok: true, message_id: "opaque-envelope-id", ack_elapsed_ms: 12 });
    expect(peer.sendWithAck).toHaveBeenCalledWith("target", "x", "incoming-id", 5000);
    expect(clock).toHaveBeenCalledTimes(2);
    const text = (result.content[0] as { text: string }).text;
    expect(text).toContain("Delivered/enqueued");
    expect(text).toContain("not a processing or completion confirmation");
    expect(text).toContain("re=opaque-envelope-id");
    expect(text).toContain("re=incoming-id");
  });

  test("legacy busy retains correlation but does not retransmit", async () => {
    const send = vi.fn().mockResolvedValue({ status: "busy", id: "legacy-id", target: "target" });
    const { run } = tool("agent_send", {}, send);
    const result = await run({ to: "target", body: "x" });
    expect(result.details).toMatchObject({ status: "busy", ok: false, message_id: "legacy-id" });
    expect(send).toHaveBeenCalledTimes(1);
  });

  test("broadcast has no fabricated message correlation or ACK duration", async () => {
    const { run } = tool("agent_send");
    const result = await run({ to: "broadcast", body: "x" });
    expect(result.details).toEqual({ status: "sent", ok: true });
  });
});

describe("plan/80 optional structured peer discovery", () => {
  const self = { address: "opaque:self@key:with@punctuation", cwd: "/self", name: "self-name" };
  const remote = { address: "opaque@key:NOT-an-identity", cwd: "/other/path", name: "name-is-metadata", pc: "host-metadata" };
  const names = [self.address, remote.address, "self-name"];

  test("default stays string-only even with a modern broker", async () => {
    const { run } = tool("list_peers", { peers: names, peers_detailed: [self, remote] });
    const result = await run({});
    expect(result.details).toEqual({ peers: [remote.address, "self-name"] });
  });

  test("detailed mode echoes existing fields, filters self by address only and strips invented fields", async () => {
    const { run } = tool("list_peers", { peers: names, peers_detailed: [self, { ...remote, role: "invented", working: true }] });
    const result = await run({ detailed: true });
    expect(result.details).toEqual({ peers: [remote.address, "self-name"], peers_detailed: [remote] });
    expect(JSON.parse((result.content[0] as { text: string }).text)).toEqual([remote]);
  });

  test.each([undefined, null, "malformed", {}])("legacy/invalid structured field %s falls back without address parsing", async (field) => {
    const { run } = tool("list_peers", { peers: names, peers_detailed: field });
    expect((await run({ detailed: true })).details).toEqual({ peers: [remote.address, "self-name"] });
  });

  test("malformed detailed entries and pc metadata are discarded without breaking valid entries", async () => {
    const invalid = [null, 42, {}, { ...remote, address: 12 }, { ...remote, address: "" },
      { ...remote, cwd: [] }, { ...remote, name: null }, { ...remote, pc: {} }, { ...remote, pc: null },
      { ...remote, pc: "" }, { ...remote, pc: "x".repeat(257) }, { ...remote, name: "x".repeat(257) },
      { ...remote, address: "bad\naddress" }];
    const { run } = tool("list_peers", { peers: names, peers_detailed: [...invalid, self, remote] });
    expect((await run({ detailed: true })).details).toEqual({ peers: [remote.address, "self-name"], peers_detailed: [remote] });
  });
});
