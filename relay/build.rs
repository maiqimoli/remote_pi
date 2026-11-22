//! plan/14: codegen gate — turns the generated protocol JSON Schema (the
//! single wire definition shared with the TS side) into Rust types via
//! typify, so tests/protocol_schema.rs can hold the relay to the same
//! contract tools/protocol-contract-check.mjs enforces on the TS side.
//!
//! Re-runs whenever the schema file changes; fails the build if the schema
//! is missing or not typify-compatible.

use std::env;
use std::fs;
use std::path::PathBuf;

fn main() {
    let manifest = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let schema_path = manifest
        .join("..")
        .join("pi-extension/packages/protocol/schema/remote-pi-protocol.schema.json");
    println!("cargo:rerun-if-changed={}", schema_path.display());

    let raw = fs::read_to_string(&schema_path).unwrap_or_else(|e| {
        panic!(
            "protocol schema missing at {}: {e} — run \"pnpm --filter @remote-pi/protocol gen:schema\" first",
            schema_path.display()
        )
    });
    let schema: schemars::schema::RootSchema = serde_json::from_str(&raw)
        .unwrap_or_else(|e| panic!("protocol schema is not valid JSON: {e}"));

    let settings = typify::TypeSpaceSettings::default();
    let mut space = typify::TypeSpace::new(&settings);
    space
        .add_root_schema(schema)
        .unwrap_or_else(|e| panic!("schema not typify-compatible: {e}"));
    let tokens = space.to_stream().unwrap();

    let out_dir = PathBuf::from(env::var("OUT_DIR").unwrap());
    fs::write(out_dir.join("protocol_schema.rs"), tokens.to_string()).unwrap();
}
