import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import { MeshPolicy, defaultPolicyPath, loadPolicy, resetPolicyCache, type PolicyConfig } from "./policy.js";
import { appendPolicyAudit, redactBody } from "./audit.js";
import { readFileSync } from "node:fs";

const allowAll = new MeshPolicy({ default: "allow" });
const denyBroadcast = new MeshPolicy({ rules: [{ to: "broadcast", decision: "deny" }] });

describe("MeshPolicy", () => {
  it("allows everything when unconfigured", () => {
    expect(allowAll.check("anything@x").decision).toBe("allow");
  });

  it("first matching rule wins", () => {
    const p = new MeshPolicy({
      rules: [
        { to: "broadcast", decision: "deny" },
        { to: "*", decision: "allow" },
      ],
      default: "deny",
    });
    expect(p.check("broadcast").decision).toBe("deny");
    expect(p.check("a@b").decision).toBe("allow");
  });

  it("falls back to the configured default", () => {
    const p = new MeshPolicy({ default: "deny" });
    expect(p.check("nobody@x").decision).toBe("deny");
  });

  it("matches on actor when given", () => {
    const p = new MeshPolicy({ rules: [{ from: "rogue", decision: "deny" }] });
    expect(p.check("a@b", "rogue").decision).toBe("deny");
    expect(p.check("a@b", "nice").decision).toBe("allow");
  });
});

describe("loadPolicy", () => {
  const dir = mkdtempSync(join(tmpdir(), "rp-policy-"));
  const cfgPath = join(dir, "policy.json");

  afterEach(() => resetPolicyCache());

  it("reads REMOTE_PI_POLICY_PATH when set", () => {
    writeFileSync(cfgPath, JSON.stringify({ default: "deny" } satisfies PolicyConfig));
    const p = loadPolicy(cfgPath);
    expect(p?.check("x@y").decision).toBe("deny");
  });

  it("returns null when the file is absent", () => {
    expect(loadPolicy(join(dir, "missing.json"))).toBeNull();
  });

  it("returns null on malformed config (fail open, log-only)", () => {
    writeFileSync(cfgPath, "{ not json");
    expect(loadPolicy(cfgPath)).toBeNull();
  });

  it("defaultPolicyPath lands in the local session dir", () => {
    expect(defaultPolicyPath()).toContain("local");
    expect(defaultPolicyPath().endsWith("policy.json")).toBe(true);
  });

});

describe("redactBody + audit", () => {
  it("redacts sensitive keys recursively", () => {
    const out = redactBody({ token: "abc", nested: { apiKey: "k", note: "fine" } });
    expect(out).toContain("[redacted]");
    expect(out).not.toContain("abc");
    expect(out).toContain("fine");
  });

  it("clamps long strings", () => {
    expect(redactBody("x".repeat(500)).length).toBeLessThan(260);
  });

  it("writes NDJSON and never throws on a bad path", async () => {
    const file = join(dir2(), "audit.jsonl");
    await appendPolicyAudit(file, {
      kind: "mesh_send",
      actor: "a",
      to: "b",
      verdict: { decision: "allow", reason: "test" },
      body: { token: "zzz", text: "hello" },
    });
    const line = JSON.parse(readFileSync(file, "utf8").trim());
    expect(line.decision).toBe("allow");
    expect(line.body_summary).toContain("[redacted]");
    // mkdir fails fast under a regular file (ENOTDIR) — still resolves.
    const blocker = join(dir2(), "blocker");
    writeFileSync(blocker, "x");
    await expect(appendPolicyAudit(join(blocker, "x", "audit.jsonl"), {
      kind: "denied", actor: "a", to: "b", verdict: { decision: "deny", reason: "r" },
    })).resolves.toBeUndefined();
  });

  function dir2(): string {
    return mkdtempSync(join(tmpdir(), "rp-audit-"));
  }
});
