#!/usr/bin/env node
/**
 * protocol-contract-check — validate every contract fixture against the
 * generated JSON Schema (@remote-pi/protocol).
 *
 * Zero dependencies. Run from the repo root:
 *
 *   node tools/protocol-contract-check.mjs
 *
 * Fixtures: .orchestration/contracts/fixtures/*.jsonl (one JSON frame per
 * line). Direction is derived from the frame's `type` against the schema's
 * own registries, so a frame valid on either side passes — this is exactly
 * the user_message shape-collision documented in codec.test.ts.
 *
 * CI gate: exit 0 only when every fixture line validates. A protocol edit
 * that stops matching the schema (or a schema regen that drops a field the
 * fixtures rely on) fails here before it reaches the relay or the apps.
 */

import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const schemaPath = join(
  root,
  "pi-extension/packages/protocol/schema/remote-pi-protocol.schema.json",
);
const fixtureDir = join(root, ".orchestration/contracts/fixtures");

const doc = JSON.parse(readFileSync(schemaPath, "utf8"));
const defs = doc.$defs;

// ── Minimal JSON Schema (subset emitted by zod v4) ──────────────────────────

function resolveRef(node) {
  if (typeof node === "boolean") return node;
  const ref = node.$ref;
  if (!ref) return node;
  const name = ref.replace(/^#\/\$defs\//, "");
  const target = defs[name];
  if (target === undefined) throw new Error(`unknown $ref ${ref}`);
  return target;
}

function validate(value, schema, path, errors, seen = new Set()) {
  schema = resolveRef(schema);
  if (schema === true) return;
  if (schema === false) {
    errors.push(`${path}: schema forbids this value`);
    return;
  }
  if (typeof schema !== "object") return;

  // $defs-hopping guard against pathological recursive schemas.
  if (schema.$ref) {
    const key = schema.$ref + "|" + path;
    if (seen.has(key)) return;
    seen.add(key);
  }

  if (schema.anyOf || schema.oneOf) {
    const branches = schema.anyOf ?? schema.oneOf;
    const perBranch = branches.map((branch) => {
      const branchErrors = [];
      validate(value, branch, path, branchErrors, seen);
      return branchErrors;
    });
    if (perBranch.some((e) => e.length === 0)) return;
    errors.push(`${path}: matches no variant (${perBranch.map((e, i) => `variant ${i}: ${e[0] ?? "ok"}`).join(" | ")})`);
    return;
  }
  if (schema.allOf) {
    for (const branch of schema.allOf) validate(value, branch, path, errors, seen);
  }

  if (schema.type) {
    const types = Array.isArray(schema.type) ? schema.type : [schema.type];
    if (value === null && !types.includes("null")) {
      errors.push(`${path}: null not allowed`);
      return;
    }
    const actual = jsonType(value);
    // JSON Schema: "integer" is a subset of "number".
    const okType =
      value === null ||
      types.includes(actual) ||
      (actual === "integer" && types.includes("number"));
    if (value !== null && !okType) {
      errors.push(`${path}: expected ${types.join("|")}, got ${actual}`);
      return;
    }
  }

  if (schema.enum && !schema.enum.some((v) => JSON.stringify(v) === JSON.stringify(value))) {
    errors.push(`${path}: ${JSON.stringify(value)} not in enum`);
    return;
  }
  if (schema.const !== undefined && JSON.stringify(value) !== JSON.stringify(schema.const)) {
    errors.push(`${path}: const mismatch`);
    return;
  }

  if (Array.isArray(value) && schema.items) {
    value.forEach((item, i) => validate(item, schema.items, `${path}[${i}]`, errors, seen));
  }

  if (value && typeof value === "object" && !Array.isArray(value) && Array.isArray(schema.required)) {
    for (const key of schema.required) {
      if (value[key] === undefined) errors.push(`${path}.${key}: required but missing`);
    }
  }

  if (value && typeof value === "object" && !Array.isArray(value) && schema.properties) {
    for (const key of Object.keys(schema.properties)) {
      if (value[key] !== undefined) {
        validate(value[key], schema.properties[key], `${path}.${key}`, errors, seen);
      }
    }
  }
}

function jsonType(v) {
  if (v === null) return "null";
  if (Array.isArray(v)) return "array";
  const t = typeof v;
  if (t === "number") return Number.isInteger(v) ? "integer" : "number";
  return t;
}

// ── Frame registries, derived from the schema itself ───────────────────────

function frameTypes(defName) {
  const def = defs[defName];
  const branches = def.anyOf ?? def.oneOf;
  const out = new Set();
  for (const branch of branches) {
    const t = resolveRef(branch).properties?.type;
    const target = resolveRef(t);
    for (const v of target.enum ?? (target.const ? [target.const] : [])) out.add(v);
  }
  return out;
}

const SERVER_TYPES = frameTypes("ServerMessage");
const CLIENT_TYPES = frameTypes("ClientMessage");
const RELAY_TYPES = frameTypes("RelayControlMessage");
if (SERVER_TYPES.size === 0 || CLIENT_TYPES.size === 0 || RELAY_TYPES.size === 0) {
  console.error("schema registries came back empty — schema format changed?");
  process.exit(2);
}

// ── Run ──────────────────────────────────────────────────────────────────────

const files = readdirSync(fixtureDir).filter((f) => f.endsWith(".jsonl")).sort();
let lines = 0;
const failures = [];

for (const file of files) {
  const rows = readFileSync(join(fixtureDir, file), "utf8").split("\n").filter(Boolean);
  rows.forEach((lineText, i) => {
    lines += 1;
    let obj;
    try {
      obj = JSON.parse(lineText);
    } catch {
      failures.push(`${file}:${i + 1}: not JSON`);
      return;
    }
    const t = obj?.type;
    const sides = [
      [CLIENT_TYPES.has(t), defs.ClientMessage, "client"],
      [SERVER_TYPES.has(t), defs.ServerMessage, "server"],
      [RELAY_TYPES.has(t), defs.RelayControlMessage, "relay"],
    ].filter(([has]) => has);
    if (sides.length === 0) {
      failures.push(`${file}:${i + 1}: type '${t}' exists in neither schema registry`);
      return;
    }
    const errors = [];
    for (const [, def, label] of sides) {
      const sideErrors = [];
      validate(obj, def, label, sideErrors);
      if (sideErrors.length === 0) {
        errors.length = 0;
        break;
      }
      errors.push(`${label}: ${sideErrors[0] ?? "ok"}`);
    }
    if (errors.length > 0) {
      failures.push(`${file}:${i + 1}: ${errors.slice(0, 3).join("; ")}`);
    }
  });
}

if (failures.length > 0) {
  console.error(`CONTRACT CHECK FAILED — ${failures.length} of ${lines} fixture lines invalid:\n`);
  for (const f of failures) console.error("  " + f);
  process.exit(1);
}
console.log(`contract check ok: ${files.length} fixture files, ${lines} lines all validate against the schema (protocol_schema_version ${doc.protocol_schema_version}).`);
