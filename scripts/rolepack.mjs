#!/usr/bin/env node
/**
 * rolepack — signed role packages for the remote-pi mesh.
 *
 * A role package (`.rp-role`) is a directory:
 *
 *   role.json          { id, name, version, description, permissions[] }
 *   skills/<id>/SKILL.md   one folder per skill
 *   manifest.json      generated: file hashes (path -> sha256)
 *   signature.json     generated: Ed25519 detached signature over the
 *                      canonical manifest { alg, key, signed_at, sig }
 *
 * Commands:
 *   node scripts/rolepack.mjs keygen --out key.pem         # Ed25519 private key (PEM)
 *   node scripts/rolepack.mjs sign <dir> --key key.pem     # write manifest.json + signature.json
 *   node scripts/rolepack.mjs verify <dir> --key pub.pem   # exit 0 when hashes + signature hold
 *   node scripts/rolepack.mjs fingerprint <dir>            # print the content fingerprint
 *   node scripts/rolepack.mjs selftest                     # end-to-end pack/sign/verify/tamper
 *
 * Design notes:
 *  - Zero dependencies (node:crypto only), matching the pibot-roles model:
 *    official releases are signed by maintainers; anything else still
 *    imports but shows as unverified with its permissions listed.
 *  - The manifest canonicalization is the same rule the mesh uses
 *    (sorted keys, no whitespace), so Rust/Dart verifiers can share it.
 *  - history.json (version -> fingerprint map) is how an importer tells an
 *    untouched official role from one the user edited afterwards.
 */

import {
  createHash,
  createPrivateKey,
  createPublicKey,
  generateKeyPairSync,
  sign as cryptoSign,
  verify as cryptoVerify,
} from "node:crypto";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  rmSync,
  readFileSync,
  readdirSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { basename, join, relative, sep } from "node:path";
import { tmpdir } from "node:os";

// ── Canonical JSON (sorted keys, no whitespace — mesh-compatible) ────────────

function canonicalize(value) {
  if (value === null) return "null";
  const t = typeof value;
  if (t === "boolean" || t === "number") return JSON.stringify(value);
  if (t === "string") return JSON.stringify(value);
  if (Array.isArray(value)) return "[" + value.map(canonicalize).join(",") + "]";
  if (t === "object") {
    const keys = Object.keys(value).filter((k) => value[k] !== undefined).sort();
    return "{" + keys.map((k) => JSON.stringify(k) + ":" + canonicalize(value[k])).join(",") + "}";
  }
  throw new Error(`canonicalize: unsupported value at ${t}`);
}

function sha256(data) {
  return createHash("sha256").update(data).digest("hex");
}

// ── File tree ────────────────────────────────────────────────────────────────

const SKIP = new Set(["manifest.json", "signature.json"]);

function collectFiles(dir, base = dir, out = []) {
  for (const entry of readdirSync(dir).sort()) {
    const full = join(dir, entry);
    if (SKIP.has(basename(full))) continue;
    const st = statSync(full);
    if (st.isDirectory()) collectFiles(full, base, out);
    else out.push(relative(base, full).split(sep).join("/"));
  }
  return out;
}

function buildManifest(dir) {
  const roleRaw = readFileSync(join(dir, "role.json"), "utf8");
  const role = JSON.parse(roleRaw);
  if (!role.id || !role.name || !role.version) {
    throw new Error("role.json needs id, name and version");
  }
  const files = {};
  for (const rel of collectFiles(dir)) {
    files[rel] = sha256(readFileSync(join(dir, rel)));
  }
  return { role, files };
}

// ── Commands ─────────────────────────────────────────────────────────────────

function cmdKeygen(args) {
  const out = flagValue(args, "--out") ?? "role-key.pem";
  const { publicKey, privateKey } = generateKeyPairSync("ed25519");
  writeFileSync(out, privateKey.export({ type: "pkcs8", format: "pem" }));
  const pub = out.replace(/\.pem$/, "") + ".pub.pem";
  writeFileSync(pub, publicKey.export({ type: "spki", format: "pem" }));
  console.log(`private key -> ${out}\npublic key  -> ${pub}`);
}

function cmdSign(args) {
  const dir = positional(args, 0);
  const keyFile = flagValue(args, "--key") ?? "role-key.pem";
  const manifest = buildManifest(dir);
  const blob = Buffer.from(canonicalize(manifest), "utf8");
  const priv = createPrivateKey(readFileSync(keyFile, "utf8"));
  const sig = cryptoSign(null, blob, priv);
  const pub = createPublicKey(priv).export({ type: "spki", format: "der" });
  writeFileSync(join(dir, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n");
  writeFileSync(
    join(dir, "signature.json"),
    JSON.stringify(
      {
        alg: "ed25519",
        key: pub.toString("base64"),
        signed_at: new Date().toISOString(),
        sig: sig.toString("base64"),
      },
      null,
      2,
    ) + "\n",
  );
  console.log(`signed ${Object.keys(manifest.files).length} files, fingerprint ${sha256(blob).slice(0, 16)}`);
}

function verifyDir(dir, keyFile) {
  const sig = JSON.parse(readFileSync(join(dir, "signature.json"), "utf8"));
  if (sig.alg !== "ed25519") throw new Error(`unsupported alg ${sig.alg}`);
  const manifest = buildManifest(dir); // recomputes every file hash
  const blob = Buffer.from(canonicalize(manifest), "utf8");
  const key = keyFile
    ? createPublicKey(readFileSync(keyFile, "utf8"))
    : createPublicKey({ key: Buffer.from(sig.key, "base64"), format: "der", type: "spki" });
  const ok = cryptoVerify(null, blob, key, Buffer.from(sig.sig, "base64"));
  return { ok, fingerprint: sha256(blob) };
}

function cmdVerify(args) {
  const dir = positional(args, 0);
  const keyFile = flagValue(args, "--key");
  const { ok, fingerprint } = verifyDir(dir, keyFile);
  if (!ok) {
    console.error("VERIFY FAILED — content does not match the signature");
    process.exit(1);
  }
  console.log(`verified ok, fingerprint ${fingerprint.slice(0, 16)}`);
}

function cmdFingerprint(args) {
  const dir = positional(args, 0);
  const manifest = buildManifest(dir);
  console.log(sha256(Buffer.from(canonicalize(manifest), "utf8")));
}

// ── Selftest: pack -> sign -> verify -> tamper must fail ────────────────────

function cmdSelftest() {
  const dir = mkdtempSync(join(tmpdir(), "rp-role-"));
  try {
    const role = join(dir, "writer");
    mkdirSync(join(role, "skills", "draft"), { recursive: true });
    writeFileSync(join(role, "role.json"), JSON.stringify({
      id: "writer", name: "Writer", version: 1,
      description: "Drafts and edits documents",
      permissions: ["read:workspace", "write:workspace"],
    }, null, 2) + "\n");
    writeFileSync(join(role, "skills", "draft", "SKILL.md"), "# Drafting\n\nWrite clearly.\n");

    const key = join(dir, "k.pem");
    cmdKeygen(["--out", key]);
    cmdSign([role, "--key", key]);
    const { ok, fingerprint } = verifyDir(role, undefined);
    if (!ok) throw new Error("selftest: verify failed on a freshly signed package");

    // Tamper: flip one skill byte -> signature must break.
    writeFileSync(join(role, "skills", "draft", "SKILL.md"), "# Drafting\n\nWrite UNCLEARLY.\n");
    const tampered = verifyDir(role, undefined);
    if (tampered.ok || tampered.fingerprint === fingerprint) {
      throw new Error("selftest: tampered package still verified");
    }

    // Key pinning: signing with key A, verifying against key B must fail.
    const role2 = join(dir, "writer2");
    mkdirSync(role2, { recursive: true });
    writeFileSync(join(role2, "role.json"), readFileSync(join(role, "role.json"), "utf8"));
    // restore content and re-sign with a second key, then verify against first
    writeFileSync(join(role, "skills", "draft", "SKILL.md"), "# Drafting\n\nWrite clearly.\n");
    cmdSign([role, "--key", key]);
    cmdKeygen(["--out", join(dir, "other.pem")]);
    const otherPub = join(dir, "other.pub.pem");
    const wrongKey = verifyDir(role, otherPub);
    if (wrongKey.ok) throw new Error("selftest: signature verified under the wrong key");

    console.log("selftest passed: sign -> verify ok; tamper -> fail; wrong key -> fail");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

// ── CLI plumbing ─────────────────────────────────────────────────────────────

function positional(args, i) {
  const p = args.filter((a) => !a.startsWith("--"));
  if (!p[i]) throw new Error(`missing positional argument #${i + 1}`);
  return p[i];
}

function flagValue(args, flag) {
  const i = args.indexOf(flag);
  return i >= 0 ? args[i + 1] : undefined;
}

const [cmd, ...rest] = process.argv.slice(2);
const handlers = { keygen: cmdKeygen, sign: cmdSign, verify: cmdVerify, fingerprint: cmdFingerprint, selftest: cmdSelftest };
if (!cmd || !handlers[cmd]) {
  console.error("usage: rolepack.mjs <keygen|sign|verify|fingerprint|selftest> [...]");
  process.exit(2);
}
handlers[cmd](rest);
