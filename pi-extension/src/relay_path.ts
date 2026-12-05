/**
 * Relay network-path classification (plan/126 — three-line relay).
 *
 * One entry hostname (`relay.clawedu.xin`) serves both LAN (A record →
 * 192.168.31.11 via split-horizon DNS, or AAAA → the home PD prefix which is
 * on-link when at home) and WAN IPv6 direct (the same AAAA from anywhere
 * outside). A separate `relay-tunnel` hostname fronts the Cloudflare tunnel.
 *
 * The client can tell which path a connection actually used from just the
 * URL host plus the OS-level remote address of the established socket —
 * no server cooperation needed, so the same logic ports 1:1 to the Flutter
 * app and cockpit:
 *
 *   - tunnel hostname                    → "tunnel" (label "T")
 *   - private/link-local/local-scope v4  → "lan"    (label "L")
 *   - v6 in one of our own global /64s   → "lan"    (label "L", on-link)
 *   - everything else                    → "wan-v6" (label "N")
 */
import * as os from "node:os";

export type RelayPath = "lan" | "wan-v6" | "tunnel";

/**
 * Display labels — one alphabet with the Flutter app (operator decision
 * 2026-12-05): L = LAN, N = NET (WAN IPv6 direct; never "W"), T = Cloudflare
 * tunnel. Data ids ("lan"/"wan-v6"/"tunnel") stay stable — only the label
 * changed.
 */
export function relayPathLabel(path: RelayPath): string {
  switch (path) {
    case "lan":
      return "L";
    case "wan-v6":
      return "N";
    case "tunnel":
      return "T";
  }
}

/** Zero-compress an IPv6 address into 8 fixed hextets. */
function expandV6(addr: string): string {
  const [head, tail = ""] = addr.includes("::") ? addr.split("::") : [addr, ""];
  const headParts = head ? head.split(":") : [];
  const tailParts = tail ? tail.split(":") : [];
  const mid = new Array<string>(Math.max(0, 8 - headParts.length - tailParts.length)).fill("0");
  return [...headParts, ...mid, ...tailParts].map((p) => p.padStart(4, "0")).join(":");
}

/** The /64 prefix of an IPv6 address, as the first four expanded hextets. */
function v6Prefix(addr: string): string {
  return expandV6(addr.toLowerCase()).slice(0, 20); // 4 hextets × 5 chars ("xxxx:" each)
}

/** Test hook for `v6Prefix`. */
export const v6PrefixForTest = v6Prefix;

/** Collect the /64 prefixes of this host's own global IPv6 addresses. */
export function localV6Prefixes(): string[] {
  const prefixes: string[] = [];
  for (const ifaces of Object.values(os.networkInterfaces())) {
    for (const iface of ifaces ?? []) {
      if (iface.internal || iface.family !== "IPv6") continue;
      const addr = iface.address.toLowerCase();
      if (addr.startsWith("fe80:") || /^f[cd]/.test(addr)) continue;
      const prefix = v6Prefix(addr);
      if (!prefixes.includes(prefix)) prefixes.push(prefix);
    }
  }
  return prefixes;
}

function isPrivateV4(addr: string): boolean {
  const m = addr.match(/^(\d+)\.(\d+)\.(\d+)\.(\d+)$/);
  if (!m) return false;
  const [a, b] = [Number(m[1]), Number(m[2])];
  return (
    a === 10 ||
    a === 127 ||
    (a === 192 && b === 168) ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 169 && b === 254)
  );
}

/**
 * Classify the path a relay connection is using. `remoteAddr` is the socket's
 * remote address (IPv6 may arrive bracketed; both forms are accepted). Without
 * an address the conservative answer is "wan-v6" — the v6 direct path is the
 * primary design.
 */
export function classifyRelayPath(url: string, remoteAddr: string | null, prefixes?: string[]): RelayPath {
  try {
    const labels = new URL(url).hostname.toLowerCase().split(".");
    // "relay-tunnel.example.com" — the marker lives inside a label, not as one.
    if (labels.some((label) => label.includes("tunnel"))) return "tunnel";
  } catch {
    // not parseable as a URL — fall through to address heuristics
  }
  if (!remoteAddr) return "wan-v6";
  const addr = remoteAddr.replace(/^\[/, "").replace(/\]$/, "").toLowerCase();
  if (addr.includes(":")) {
    if (addr.startsWith("fe80:") || /^f[cd]/.test(addr)) return "lan";
    return (prefixes ?? localV6Prefixes()).includes(v6Prefix(addr)) ? "lan" : "wan-v6";
  }
  return isPrivateV4(addr) ? "lan" : "wan-v6";
}
