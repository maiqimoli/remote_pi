/**
 * Wire protocol types — RE-EXPORT SHIM.
 *
 * The single source of truth is @remote-pi/protocol (packages/protocol/):
 * zod schemas from which every wire type is inferred, plus JSON Schema
 * codegen for the Rust relay and the Flutter app (`pnpm gen:schema`).
 * This shim keeps all existing `./types.js` import sites compiling.
 *
 * Add new frames ONLY in packages/protocol/src/index.ts.
 */
export * from "@remote-pi/protocol";
