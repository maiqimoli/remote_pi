import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import { createRequire } from "node:module";
import {
  MeshPolicy,
  currentDeviceRules,
  defaultPolicyPath,
  loadPolicy,
  resetPolicyCache,
  setDeviceRoleOnDisk,
  type PolicyConfig,
} from "./policy.js";

const require_ = createRequire(import.meta.url);
import { appendPolicyAudit, redactBody } from "./audit.js";
import { readFileSync } from "node:fs";

const allowAll = new MeshPolicy({ default: "allow" });

 describe("device tiers (item 9)", () => {
  it("absent devices -> full for everyone", () => {
    expect(allowAll.deviceRole("any-device")).toBe("full");
  });

  it("first matching device entry wins; * matches any", () => {
    const p = new MeshPolicy({
      devices: [
        { id: "dev-1", role: "readonly" },
        { id: "dev-2", role: "chat" },
        { id: "*", role: "tools" },
      ],
    });
    expect(p.deviceRole("dev-1")).toBe("readonly");
    expect(p.deviceRole("dev-2")).toBe("chat");
    expect(p.deviceRole("unknown")).toBe("tools");
  });

  it("rejects invalid device entries (via loadPolicy, like production)", () => {
    const { mkdtempSync, writeFileSync, rmSync } = require_("node:fs");
    const dir = mkdtempSync(join(tmpdir(), "rp-policy-"));
    try {
      const cfg = join(dir, "policy.json");
      writeFileSync(cfg, JSON.stringify({ devices: [{ id: "", role: "chat" }] }));
      expect(loadPolicy(cfg)).toBeNull();
      resetPolicyCache();
      writeFileSync(cfg, JSON.stringify({ devices: [{ id: "x", role: "admin" }] }));
      expect(loadPolicy(cfg)).toBeNull();
      resetPolicyCache();
      writeFileSync(cfg, JSON.stringify({ devices: [{ id: "x", role: "readonly" }] }));
      expect(loadPolicy(cfg)?.deviceRole("x")).toBe("readonly");
    } finally {
      rmSync(dir, { recursive: true, force: true });
      resetPolicyCache();
    }
  });
});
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

  it("cross_pc=true matches only colonized addresses (plan/14)", () => {
    const p = new MeshPolicy({ rules: [{ cross_pc: true, decision: "confirm" }] });
    expect(p.check("192.168.31.11:repo@claude").decision).toBe("confirm");
    expect(p.check("repo@claude").decision).toBe("allow");
  });

  it("cross_pc=false matches only local addresses", () => {
    const p = new MeshPolicy({ rules: [{ cross_pc: false, decision: "deny" }] });
    expect(p.check("repo@claude").decision).toBe("deny");
    expect(p.check("pc:repo@claude").decision).toBe("allow");
  });

  it("data_sources matches bodies carrying images (plan/14)", () => {
    const p = new MeshPolicy({ rules: [{ data_sources: ["images"], decision: "deny" }] });
    const body = { text: "look", images: [{ data: "AA==", mime: "image/png" }] };
    expect(p.check("a@b", "", { body }).decision).toBe("deny");
    expect(p.check("a@b", "", { body: { text: "plain" } }).decision).toBe("allow");
    expect(p.check("a@b", "", { body: { images: [] } }).decision).toBe("allow");
  });

  it("confirm decision surfaces in verdicts (plan/14)", () => {
    const p = new MeshPolicy({ rules: [{ to: "broadcast", decision: "confirm" }] });
    expect(p.check("broadcast").decision).toBe("confirm");
  });

  it("rejects malformed v2 rule fields at the config boundary", () => {
    // Validation lives in parseConfig (the JSON boundary); MeshPolicy trusts
    // typed input. Exercise it through loadPolicy like production does.
    const { mkdtempSync, writeFileSync, rmSync } = require_("node:fs");
    const { tmpdir } = require_("node:os");
    const { join } = require_("node:path");
    const dir = mkdtempSync(join(tmpdir(), "rp-policy-v2-"));
    const cfg = join(dir, "policy.json");
    try {
      writeFileSync(cfg, JSON.stringify({ rules: [{ decision: "maybe" }] }));
      expect(loadPolicy(cfg)).toBeNull();
      resetPolicyCache();
      writeFileSync(cfg, JSON.stringify({ rules: [{ decision: "deny", data_sources: "images" }] }));
      expect(loadPolicy(cfg)).toBeNull();
      resetPolicyCache();
      writeFileSync(cfg, JSON.stringify({ rules: [{ decision: "confirm", data_sources: ["images"] }] }));
      expect(loadPolicy(cfg)?.check("a@b", "", { body: { images: [{ data: "x", mime: "m" }] } }).decision).toBe("confirm");
      resetPolicyCache();
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("device policy on disk (item 9)", () => {
  it("creates the file, updates in place, and feeds the cache reset", () => {
    const dir = mkdtempSync(join(tmpdir(), "rp-devpol-"));
    const prev = process.env["REMOTE_PI_POLICY_PATH"];
    process.env["REMOTE_PI_POLICY_PATH"] = join(dir, "policy.json");
    try {
      expect(currentDeviceRules()).toEqual([]);
      let devices = setDeviceRoleOnDisk("dev-A", "readonly");
      expect(devices).toEqual([{ id: "dev-A", role: "readonly" }]);
      expect(loadPolicy()?.deviceRole("dev-A")).toBe("readonly");
      resetPolicyCache();
      devices = setDeviceRoleOnDisk("dev-A", "full");
      expect(devices).toEqual([{ id: "dev-A", role: "full" }]);
      expect(currentDeviceRules()).toEqual([{ id: "dev-A", role: "full" }]);
      // wildcard entry — the quick-actions approval-policy row
      setDeviceRoleOnDisk("*", "chat");
      expect(loadPolicy()?.deviceRole("anything")).toBe("chat");
      // exact entry (dev-A) still wins over the wildcard
      expect(loadPolicy()?.deviceRole("dev-A")).toBe("full");
    } finally {
      if (prev === undefined) delete process.env["REMOTE_PI_POLICY_PATH"];
      else process.env["REMOTE_PI_POLICY_PATH"] = prev;
      rmSync(dir, { recursive: true, force: true });
      resetPolicyCache();
    }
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

  it("confirm_timeout_ms: default 120s, custom honored, invalid rejected", () => {
    expect(new MeshPolicy({}).confirmTimeoutMs()).toBe(120_000);
    expect(new MeshPolicy({ confirm_timeout_ms: 15_000 }).confirmTimeoutMs()).toBe(15_000);
    const dir = mkdtempSync(join(tmpdir(), "rp-policy-t-"));
    const cfg = join(dir, "policy.json");
    try {
      writeFileSync(cfg, JSON.stringify({ confirm_timeout_ms: 0 }));
      expect(loadPolicy(cfg)).toBeNull();
      resetPolicyCache();
      writeFileSync(cfg, JSON.stringify({ confirm_timeout_ms: 30_000 }));
      expect(loadPolicy(cfg)?.confirmTimeoutMs()).toBe(30_000);
      resetPolicyCache();
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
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
