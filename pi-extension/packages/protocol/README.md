# @remote-pi/protocol

Single source of truth for the remote-pi wire protocol. Every frame that
crosses a transport — the relay WebSocket, the local UDS broker, the cockpit
pipe — is declared here **once**, as a zod schema.

- TypeScript types: inferred from the schemas (`z.infer`), no hand-written
duplicates. The pi-extension's `src/protocol/types.ts` is a re-export shim.
- JSON Schema for the Rust relay and the Flutter app: generated under
`schema/remote-pi-protocol.schema.json`.

## Commands

```sh
pnpm build        # tsc → dist/
pnpm test         # vitest
pnpm gen:schema   # build + emit schema/remote-pi-protocol.schema.json
```

## Rules

1. **Add new frames only here.** Bump `PROTOCOL_SCHEMA_VERSION` for
wire-visible changes.
2. **Never make a formerly-optional field required** — old peers in the mesh
do not upgrade atomically.
3. Frame-level fields are snake_case. The pi-ask `ask` envelope is the one
casing exception (camelCase, mirrors pi-ask verbatim).
4. Receivers must tolerate unknown fields (zod strips them) and unknown
`ErrorCode` strings.
5. `schema_version` is optional on every top-level frame; senders may omit
it, receivers must accept it being absent.

## Consumers

| Consumer | How |
|---|---|
| pi-extension | `workspace:*` dependency; types via `src/protocol/types.ts` shim |
| relay (Rust) | `schema/remote-pi-protocol.schema.json` → typify/schemars codegen |
| app (Flutter) | same JSON Schema → manual mapping or json_serializable helpers |
| cockpit | imports the TS package directly |
