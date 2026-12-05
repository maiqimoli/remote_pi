import { describe, expect, it } from "vitest";
import { classifyRelayPath, relayPathLabel, v6PrefixForTest } from "./relay_path.js";

describe("classifyRelayPath", () => {
  const HOME = [v6PrefixForTest("2408:8215:501b:1510:a52")];

  it("tunnel hostname wins regardless of address", () => {
    expect(classifyRelayPath("https://relay-tunnel.clawedu.xin:8443", "104.21.40.28")).toBe("tunnel");
    expect(classifyRelayPath("https://relay-tunnel.clawedu.xin:8443", null)).toBe("tunnel");
  });

  it("private v4 → lan", () => {
    expect(classifyRelayPath("https://relay.clawedu.xin:8443", "192.168.31.11")).toBe("lan");
    expect(classifyRelayPath("https://relay.clawedu.xin:8443", "10.1.2.3")).toBe("lan");
    expect(classifyRelayPath("https://relay.clawedu.xin:8443", "172.16.0.9")).toBe("lan");
  });

  it("public v4 → wan-v6 (defensive: not a designed path)", () => {
    expect(classifyRelayPath("https://relay.clawedu.xin:8443", "104.21.40.28")).toBe("wan-v6");
  });

  it("v6 on-link (own /64) → lan, bracketed form accepted", () => {
    expect(classifyRelayPath("https://relay.clawedu.xin:8443", "2408:8215:501b:1510::11", HOME)).toBe("lan");
    expect(classifyRelayPath("https://relay.clawedu.xin:8443", "[2408:8215:501b:1510::11]", HOME)).toBe("lan");
  });

  it("v6 outside own prefixes → wan-v6", () => {
    expect(classifyRelayPath("https://relay.clawedu.xin:8443", "2408:8215:501b:13c0::11", HOME)).toBe("wan-v6");
    expect(classifyRelayPath("https://relay.clawedu.xin:8443", "2001:db8::1", HOME)).toBe("wan-v6");
  });

  it("link-local / ULA v6 → lan", () => {
    expect(classifyRelayPath("https://relay.clawedu.xin:8443", "fe80::a639:b3ff:fe73:e3d8", [])).toBe("lan");
    expect(classifyRelayPath("https://relay.clawedu.xin:8443", "fd00::11", [])).toBe("lan");
  });

  it("no address → wan-v6 (primary-path default)", () => {
    expect(classifyRelayPath("https://relay.clawedu.xin:8443", null)).toBe("wan-v6");
  });

  it("labels (L / N / T — no W, same alphabet as the app)", () => {
    expect(relayPathLabel("lan")).toBe("L");
    expect(relayPathLabel("wan-v6")).toBe("N");
    expect(relayPathLabel("tunnel")).toBe("T");
  });
});
