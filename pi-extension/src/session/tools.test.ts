import { afterAll, describe, expect, test, vi } from "vitest";
import { registerAgentTools, type QuotaReadout } from "./tools.js";
import { MeshTransportError, type SessionPeer, type AckResult } from "./peer.js";
import type { ToolDefinition } from "@earendil-works/pi-coding-agent";
import { resetPolicyCache } from "../policy/policy.js";

// Policy gate: tests must not depend on the host policy file. Point the
// loader at a path that never exists, then drop the cache — the gate is
// exercised separately in policy.test.ts.
const REAL_POLICY_ENV = process.env["REMOTE_PI_POLICY_PATH"];
process.env["REMOTE_PI_POLICY_PATH"] = "/nonexistent/remote-pi-test-policy.json";
resetPolicyCache();
afterAll(() => {
  if (REAL_POLICY_ENV === undefined) delete process.env["REMOTE_PI_POLICY_PATH"];
  else process.env["REMOTE_PI_POLICY_PATH"] = REAL_POLICY_ENV;
  resetPolicyCache();
});

// Captures tools registered via pi.registerTool so we can invoke them directly.
function makeMockPi() {
  const tools = new Map<string, ToolDefinition>();
  const pi = {
    registerTool(t: ToolDefinition) {
      tools.set(t.name, t);
    },
  };
  return { pi: pi as unknown as Parameters<typeof registerAgentTools>[0], tools };
}

function makeMockPeer(
  overrides: Partial<{
    name?: string;
    send: unknown;
    sendWithAck: unknown;
    request: unknown;
  }> = {},
) {
  const myName = overrides.name ?? "orq";
  const { name: _name, ...rest } = overrides;
  return {
    name: () => myName,
    address: () => myName,  // plan/38: tests treat address == name (no cwd)
    send: vi.fn().mockResolvedValue(undefined),
    sendWithAck: vi.fn().mockResolvedValue(
      { status: "received", id: "uuid-out", target: "backend" } satisfies AckResult,
    ),
    request: vi.fn().mockResolvedValue({
      from: "backend", to: "orq", id: "uuid-reply", re: "uuid-orig",
      body: { ok: true, text: "pong" },
    }),
    ...rest,
  } as unknown as SessionPeer;
}

const TOOL_CALL_ID = "tc_test";

describe("agent_send tool (ACK protocol)", () => {
  test("unicast idle peer → calls sendWithAck, returns status=received", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer();
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_send")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: { task: "ping" } },
      undefined, undefined, {} as never,
    );

    expect(peer.sendWithAck).toHaveBeenCalledWith("backend", { task: "ping" }, null, 5_000);
    expect(result.details).toMatchObject({ status: "received", ok: true, target: "backend" });
  });

  test("plan/34: defensive legacy busy reports the dropped delivery and recovery", async () => {
    // The current broker no longer emits `busy`. A stale leader that still
    // returns it dropped the message, so report non-delivery and the required
    // restart/resend recovery rather than treating it as ordinary backpressure.
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer({
      sendWithAck: vi.fn().mockResolvedValue(
        { status: "busy", id: "uuid-out", target: "backend" } satisfies AckResult,
      ),
    });
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_send")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: { x: 1 } },
      undefined, undefined, {} as never,
    );

    const text = (result.content[0] as { type: "text"; text: string }).text;
    expect(text).toMatch(/not delivered/i);
    expect(text).toMatch(/out-of-date/i);
    expect(text).toMatch(/restart/i);
    expect(text).toMatch(/resend/i);
  });

  test("unicast denied peer → status=denied, ok=false", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer({
      sendWithAck: vi.fn().mockResolvedValue(
        { status: "denied", id: "uuid-out", target: "backend" } satisfies AckResult,
      ),
    });
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_send")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: { x: 1 } },
      undefined, undefined, {} as never,
    );

    expect(result.details).toMatchObject({ status: "denied", ok: false });
  });

  test("true-silence timeout stays reasonless", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer({
      sendWithAck: vi.fn().mockResolvedValue(
        { status: "timeout", id: "uuid-out" } satisfies AckResult,
      ),
    });
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_send")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: { x: 1 } },
      undefined, undefined, {} as never,
    );

    expect(result.details).toEqual({ status: "timeout", ok: false,
      message_id: "uuid-out", ack_elapsed_ms: expect.any(Number) });
    expect((result.content[0] as { text: string }).text).toContain("delivery unknown");
  });

  test.each([
    {
      label: "offline",
      ack: {
        status: "timeout",
        id: "uuid-out",
        error: "transport_error: offline",
        reason: "offline",
      } satisfies AckResult,
    },
    {
      label: "not_authorized",
      ack: {
        status: "denied",
        id: "uuid-out",
        error: "transport_error: not_authorized",
        reason: "not_authorized",
      } satisfies AckResult,
    },
    {
      label: "bad_envelope",
      ack: {
        status: "denied",
        id: "uuid-out",
        error: "transport_error: bad_envelope",
        reason: "bad_envelope",
      } satisfies AckResult,
    },
  ])("transport error $label preserves the full ACK reason", async ({ ack }) => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer({
      sendWithAck: vi.fn().mockResolvedValue(ack),
    });
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_send")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: { x: 1 } },
      undefined, undefined, {} as never,
    );
    const text = (result.content[0] as { type: "text"; text: string }).text;

    expect(result.details).toEqual({
      status: ack.status,
      ok: false,
      error: ack.error,
      reason: ack.reason,
      message_id: ack.id,
      ack_elapsed_ms: expect.any(Number),
    });
    expect(text).toContain(ack.error);
    if (ack.reason === "offline") {
      expect(text).toMatch(/timeout/i);
      expect(text).toMatch(/relay/i);
      expect(text).toMatch(/offline/i);
    } else {
      expect(text).toMatch(/do not|don't/i);
      expect(text).toMatch(/blindly/i);
      expect(text).toMatch(/retry/i);
    }
  });

  test("forwards `re` for replies (correlation field)", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer();
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_send")!;

    await tool.execute(
      TOOL_CALL_ID,
      { to: "frontend", body: { answer: "pong" }, re: "01976000-0000-7000-8000-000000000000" },
      undefined, undefined, {} as never,
    );

    expect(peer.sendWithAck).toHaveBeenCalledWith(
      "frontend",
      { answer: "pong" },
      "01976000-0000-7000-8000-000000000000",
      5_000,
    );
  });

  test("broadcast → fire-and-forget, status=sent, uses peer.send not sendWithAck", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer();
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_send")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "broadcast", body: { announce: "wave-2-started" } },
      undefined, undefined, {} as never,
    );

    expect(peer.send).toHaveBeenCalledWith("broadcast", { announce: "wave-2-started" }, null);
    expect(peer.sendWithAck).not.toHaveBeenCalled();
    expect(result.details).toMatchObject({ status: "sent", ok: true });
  });

  test("not in a session → status=refused", async () => {
    const { pi, tools } = makeMockPi();
    registerAgentTools(pi, () => null);
    const tool = tools.get("agent_send")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: "hi" },
      undefined, undefined, {} as never,
    );

    expect(result.details).toMatchObject({
      status: "refused",
      ok: false,
      error: expect.stringContaining("Not in a session"),
    });
  });

  test("body as string passes through intact", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer();
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_send")!;

    await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: "plain string body" },
      undefined, undefined, {} as never,
    );
    expect(peer.sendWithAck).toHaveBeenCalledWith("backend", "plain string body", null, 5_000);
  });

  test("nested body object passes through intact", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer();
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_send")!;

    const nested = { a: { b: { c: [1, 2, { d: "x" }] } }, e: null };
    await tool.execute(
      TOOL_CALL_ID,
      { to: "fanout-target", body: nested },
      undefined, undefined, {} as never,
    );
    expect(peer.sendWithAck).toHaveBeenCalledWith("fanout-target", nested, null, 5_000);
  });

  test("self-send refused early → sendWithAck not called", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer({ name: "orq" });
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_send")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "orq", body: { x: 1 } },
      undefined, undefined, {} as never,
    );

    expect(peer.sendWithAck).not.toHaveBeenCalled();
    expect(result.details).toMatchObject({
      status: "refused",
      ok: false,
      error: expect.stringContaining("cannot agent_send to yourself"),
    });
  });
});

describe("list_peers tool", () => {
  function makeListPeersPeer(
    peers: string[],
    overrides: { name?: string; request?: unknown } = {},
  ) {
    const myName = overrides.name ?? "orq";
    return {
      name: () => myName,
      address: () => myName,  // plan/38: tests treat address == name (no cwd)
      send: vi.fn(),
      sendWithAck: vi.fn(),
      request: overrides.request ?? vi.fn().mockResolvedValue({
        from: "broker", to: myName, id: "uuid-reply", re: "uuid-orig",
        body: { type: "list_peers_reply", peers },
      }),
    } as unknown as SessionPeer;
  }

  test("returns locals + cross-PC entries, excludes self", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeListPeersPeer(["orq", "backend", "casa:agent-1"]);
    registerAgentTools(pi, () => peer);
    const tool = tools.get("list_peers")!;

    const result = await tool.execute(TOOL_CALL_ID, {}, undefined, undefined, {} as never);

    expect(peer.request).toHaveBeenCalledWith("broker", { type: "list_peers" }, 2_000);
    expect(result.details).toEqual({ peers: ["backend", "casa:agent-1"] });
    expect((result.content[0] as { type: "text"; text: string }).text).toBe(
      "backend\ncasa:agent-1",
    );
  });

  test("empty inventory → (no peers) text", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeListPeersPeer(["orq"]);  // only self
    registerAgentTools(pi, () => peer);
    const tool = tools.get("list_peers")!;

    const result = await tool.execute(TOOL_CALL_ID, {}, undefined, undefined, {} as never);
    expect(result.details).toEqual({ peers: [] });
    expect((result.content[0] as { type: "text"; text: string }).text).toBe("(no peers)");
  });

  test("not in session → empty peers + NOT_IN_SESSION text", async () => {
    const { pi, tools } = makeMockPi();
    registerAgentTools(pi, () => null);
    const tool = tools.get("list_peers")!;

    const result = await tool.execute(TOOL_CALL_ID, {}, undefined, undefined, {} as never);
    expect(result.details).toEqual({ peers: [] });
    expect((result.content[0] as { type: "text"; text: string }).text).toContain("Not in a session");
  });

  test("broker request throws → structured error, peers=[]", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeListPeersPeer([], {
      request: vi.fn().mockRejectedValue(new Error("request to broker timed out")),
    });
    registerAgentTools(pi, () => peer);
    const tool = tools.get("list_peers")!;

    const result = await tool.execute(TOOL_CALL_ID, {}, undefined, undefined, {} as never);
    expect(result.details).toEqual({ peers: [] });
    expect((result.content[0] as { type: "text"; text: string }).text).toContain("list_peers failed");
  });
});

describe("agent_request tool (deprecated, still functional)", () => {
  test("legacy: calls SessionPeer.request → returns reply.body via details", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer();
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_request")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: { q: "?" } },
      undefined, undefined, {} as never,
    );

    expect(peer.request).toHaveBeenCalledWith("backend", { q: "?" }, 30_000);
    expect(result.details).toEqual({ ok: true, text: "pong" });
  });

  test("custom timeout_ms is honored", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer();
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_request")!;

    await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: { q: "?" }, timeout_ms: 5_000 },
      undefined, undefined, {} as never,
    );
    expect(peer.request).toHaveBeenCalledWith("backend", { q: "?" }, 5_000);
  });

  test("not in a session → structured error", async () => {
    const { pi, tools } = makeMockPi();
    registerAgentTools(pi, () => null);
    const tool = tools.get("agent_request")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: "x" },
      undefined, undefined, {} as never,
    );
    expect(result.details).toMatchObject({
      error: expect.stringContaining("Not in a session"),
    });
  });

  test("SessionPeer.request throws (timeout) → structured error", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer({
      request: vi.fn().mockRejectedValue(new Error("request to backend timed out after 5000ms")),
    });
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_request")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: { q: "?" }, timeout_ms: 5_000 },
      undefined, undefined, {} as never,
    );
    expect(result.details).toMatchObject({
      error: expect.stringContaining("timed out"),
    });
  });

  test("MeshTransportError exposes the named reason in structured error and content", async () => {
    const correlationId = "01976000-0000-7000-8000-000000000000";
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer({
      request: vi.fn().mockRejectedValue(
        new MeshTransportError("not_authorized", correlationId),
      ),
    });
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_request")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "backend", body: { q: "?" } },
      undefined, undefined, {} as never,
    );
    const text = (result.content[0] as { type: "text"; text: string }).text;

    expect(result.details).toEqual({
      error: "transport_error: not_authorized",
    });
    expect(text).toContain("transport_error: not_authorized");
  });

  test("self-request refused early → request not called", async () => {
    const { pi, tools } = makeMockPi();
    const peer = makeMockPeer({ name: "orq" });
    registerAgentTools(pi, () => peer);
    const tool = tools.get("agent_request")!;

    const result = await tool.execute(
      TOOL_CALL_ID,
      { to: "orq", body: { x: 1 } },
      undefined, undefined, {} as never,
    );

    expect(peer.request).not.toHaveBeenCalled();
    expect(result.details).toMatchObject({
      error: expect.stringContaining("cannot agent_request to yourself"),
    });
  });
});

describe("remote_quota tool (plan/76)", () => {
  const readout = (over: Partial<QuotaReadout> = {}): QuotaReadout => ({
    last: { remaining: 350_000_000, total: 500_000_000, unit: "tokens", window: "month", updated_at: 1_795_400_000 },
    configured: true,
    samples: [
      { ts: 1_795_399_000_000, remaining: 360_000_000, total: 500_000_000, window: "month" },
      { ts: 1_795_400_000_000, remaining: 350_000_000, total: 500_000_000, window: "month" },
    ],
    historyPath: "/home/u/.pi/remote/quota-history.jsonl",
    ...over,
  });

  test("published snapshot → amount, percent, as-of and history footer", async () => {
    const { pi, tools } = makeMockPi();
    registerAgentTools(pi, () => null, async () => readout());
    const tool = tools.get("remote_quota")!;

    const result = await tool.execute(TOOL_CALL_ID, {}, undefined, undefined, {} as never);
    const text = (result.content[0] as { type: "text"; text: string }).text;

    expect(text).toContain("remaining: 350000000 of 500000000 tokens per month");
    expect(text).toContain("used: 30%  (remaining 70%)");
    expect(text).toContain("as of: ");
    expect(text).toContain("recent samples (2, oldest→newest)");
    expect(result.details).toMatchObject({
      configured: true, remaining: 350_000_000, total: 500_000_000,
      unit: "tokens", window: "month", samples: 2,
    });
  });

  test("history argument is clamped to 1..50 before reaching the getter", async () => {
    const { pi, tools } = makeMockPi();
    const getQuota = vi.fn(async (_n: number) => readout());
    registerAgentTools(pi, () => null, getQuota);
    const tool = tools.get("remote_quota")!;

    await tool.execute(TOOL_CALL_ID, { history: 999 }, undefined, undefined, {} as never);
    await tool.execute(TOOL_CALL_ID, { history: -3 }, undefined, undefined, {} as never);
    await tool.execute(TOOL_CALL_ID, {}, undefined, undefined, {} as never);

    expect(getQuota.mock.calls.map((c) => c[0])).toEqual([50, 1, 10]);
  });

  test("no publisher yet → explicit not-fetched wording, not a crash", async () => {
    const { pi, tools } = makeMockPi();
    registerAgentTools(pi, () => null, async () => readout({ last: null, samples: [] }));
    const tool = tools.get("remote_quota")!;

    const result = await tool.execute(TOOL_CALL_ID, {}, undefined, undefined, {} as never);
    const text = (result.content[0] as { type: "text"; text: string }).text;

    expect(text).toContain("not fetched yet");
    expect(result.details).toMatchObject({ configured: true, samples: 0 });
  });

  test("unconfigured build → setup instructions, no getter needed", async () => {
    const { pi, tools } = makeMockPi();
    registerAgentTools(pi, () => null);
    const tool = tools.get("remote_quota")!;

    const result = await tool.execute(TOOL_CALL_ID, {}, undefined, undefined, {} as never);
    const text = (result.content[0] as { type: "text"; text: string }).text;

    expect(text).toBe("Quota visibility is not enabled in this build.");
    expect(result.details).toEqual({ configured: false, samples: 0 });
  });

  test("empty config → the same setup hint /remote-pi quota prints", async () => {
    const { pi, tools } = makeMockPi();
    registerAgentTools(pi, () => null, async () => readout({ last: null, samples: [], configured: false }));
    const tool = tools.get("remote_quota")!;

    const result = await tool.execute(TOOL_CALL_ID, {}, undefined, undefined, {} as never);
    const text = (result.content[0] as { type: "text"; text: string }).text;

    expect(text).toContain("Quota visibility is not configured");
    expect(text).toContain("REMOTE_PI_QUOTA_CMD");
  });

  test("trend buckets are rendered with the span they imply", async () => {
    const { pi, tools } = makeMockPi();
    registerAgentTools(pi, () => null, async () => readout({
      last: { remaining: 350_000_000, total: 500_000_000, unit: "tokens", window: "month", trend: { span: 3600, pct: [100, 85, 70.3] } },
    }));
    const tool = tools.get("remote_quota")!;

    const result = await tool.execute(TOOL_CALL_ID, {}, undefined, undefined, {} as never);
    const text = (result.content[0] as { type: "text"; text: string }).text;

    expect(text).toContain("trend: 100→70.3% over ~3h (3 buckets)");
  });

  test("getter throwing → structured error, tool stays callable", async () => {
    const { pi, tools } = makeMockPi();
    registerAgentTools(pi, () => null, async () => { throw new Error("history unreadable"); });
    const tool = tools.get("remote_quota")!;

    const result = await tool.execute(TOOL_CALL_ID, {}, undefined, undefined, {} as never);
    const text = (result.content[0] as { type: "text"; text: string }).text;

    expect(text).toBe("remote_quota failed: history unreadable");
    expect(result.details).toEqual({ configured: true, samples: 0, error: "history unreadable" });
  });
});

