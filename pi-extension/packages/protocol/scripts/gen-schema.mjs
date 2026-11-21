#!/usr/bin/env node
/**
 * Emits canonical JSON Schema for the remote-pi wire protocol from the zod
 * schemas. Output: schema/remote-pi-protocol.schema.json — consumed by the
 * Rust relay (typify/schemars codegen) and the Flutter app (manual mapping
 * or json_serializable helpers). Run via `pnpm gen:schema` (builds dist first).
 */
import { writeFileSync, mkdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { z } from "zod";
import {
  PROTOCOL_SCHEMA_VERSION,
  ClientMessageSchema,
  ServerMessageSchema,
  MeshEnvelopeWireSchema,
  MeshHeaderWireSchema,
  MeshMemberWireSchema,
  RelayControlMessageSchema,
} from "../dist/index.js";

const here = dirname(fileURLToPath(import.meta.url));
const outDir = join(here, "..", "schema");
mkdirSync(outDir, { recursive: true });

const defs = {};
for (const [name, schema] of [
  ["ClientMessage", ClientMessageSchema],
  ["ServerMessage", ServerMessageSchema],
  ["MeshMemberWire", MeshMemberWireSchema],
  ["MeshHeaderWire", MeshHeaderWireSchema],
  ["MeshEnvelopeWire", MeshEnvelopeWireSchema],
  ["RelayControlMessage", RelayControlMessageSchema],
]) {
  defs[name] = z.toJSONSchema(schema, { io: "input" });
}

const doc = {
  $schema: "https://json-schema.org/draft/2020-12/schema",
  $id: "https://remote-pi.dev/schemas/remote-pi-protocol.schema.json",
  title: "remote-pi wire protocol",
  description:
    "Generated from @remote-pi/protocol zod schemas — DO NOT EDIT BY HAND.\n" +
    "Regenerate with `pnpm --filter @remote-pi/protocol gen:schema`.",
  protocol_schema_version: PROTOCOL_SCHEMA_VERSION,
  $defs: defs,
};

const outFile = join(outDir, "remote-pi-protocol.schema.json");
writeFileSync(outFile, JSON.stringify(doc, null, 2) + "\n");
console.log(`wrote ${outFile}`);
console.log(
  `client frames: ${ClientMessageSchema.options.length}, server frames: ${ServerMessageSchema.options.length}`,
);
