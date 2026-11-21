import { MeshHeaderWireSchema } from "@remote-pi/protocol";
import { ed25519Verify } from "../pairing/crypto.js";
import {
  canonicalizeEd25519PublicKey,
  decodeEd25519PublicKey,
} from "./encoding.js";
import type { MeshEnvelope, MeshHeader, MeshMember } from "./types.js";

/**
 * Verifies the Ed25519 signature on a mesh envelope and decodes the blob
 * into a typed `MeshHeader`.
 *
 * Structural validation is delegated to `MeshHeaderWireSchema` from
 * @remote-pi/protocol — the single wire definition (same rules the relay
 * and the app implement). This file keeps only what the schema cannot do:
 * signature math, byte-length checks and the camelCase projection.
 *
 * The verification key is extracted *from the blob* (`owner_pk` field) —
 * the caller MUST then check that `sha256(header.ownerPk)` matches the
 * URL hash they queried with. Otherwise a malicious relay could serve a
 * valid-but-different-owner blob at our hash slot.
 *
 * Throws on:
 *   - JSON parse failure
 *   - Schema violations (missing/wrong-type fields — message carries the
 *     issue path, e.g. `mesh: members[1].remote_epk invalid (...)`)
 *   - `owner_pk` not 32 bytes
 *   - Signature mismatch
 */
export async function verifyEnvelope(env: MeshEnvelope): Promise<MeshHeader> {
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder().decode(env.blob));
  } catch {
    throw new Error("mesh: blob is not valid JSON");
  }
  if (!parsed || typeof parsed !== "object") {
    throw new Error("mesh: blob is not a JSON object");
  }

  const wire = MeshHeaderWireSchema.safeParse(parsed);
  if (!wire.success) {
    const issue = wire.error.issues[0];
    const path = issue.path
      .map((p) => (typeof p === "number" ? `[${p}]` : String(p)))
      .join("");
    throw new Error(`mesh: ${path || "blob"} invalid (${issue.message})`);
  }

  const ownerPk = decodeEd25519PublicKey(wire.data.owner_pk, "owner_pk");
  if (!ed25519Verify(ownerPk, env.blob, env.sig)) {
    throw new Error("mesh: signature verification failed");
  }

  const members: MeshMember[] = wire.data.members.map((member, index) => ({
    remoteEpk: canonicalizeEd25519PublicKey(
      member.remote_epk,
      `members[${index}].remote_epk`,
    ),
    relayUrl: member.relay_url,
    pairedAt: member.paired_at,
    ...(member.nickname != null ? { nickname: member.nickname } : {}),
  }));

  return {
    version: wire.data.version,
    issuedAt: wire.data.issued_at,
    ownerPk,
    members,
  };
}
