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

/// Short hash of HEAD, or None when git is unavailable / not a repo.
fn git_log_head() -> Option<String> {
    let out = std::process::Command::new("git")
        .args(["log", "-1", "--format=%h"])
        .output()
        .ok()?;
    out.status
        .success()
        .then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
        .filter(|s| !s.is_empty())
}

/// `git status --porcelain` limited to the relay crate (build scripts run
/// with the package root as cwd), so dirty files elsewhere in the repo don't
/// taint this build tag.
fn git_status_relay_crate() -> Option<String> {
    let out = std::process::Command::new("git")
        .args(["status", "--porcelain", "--", "."])
        .output()
        .ok()?;
    out.status
        .success()
        .then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
}

fn main() {
    println!("cargo:rerun-if-changed=build.rs");

    // Bake the git commit into the binary so /health can tell two builds of the
    // same Cargo version apart. Falls back to "unknown" when .git is absent
    // (CI source export, docker build without the repo, etc.).
    let commit = git_log_head()
        .map(|c| {
            // "-dirty" only when the relay crate itself has uncommitted
            // changes — the pathspec keeps unrelated dirty files (app/,
            // plans/) out of the tag.
            let dirty = git_status_relay_crate()
                .map(|o| !o.is_empty())
                .unwrap_or(false);
            if dirty { format!("{c}-dirty") } else { c }
        })
        .unwrap_or_else(|| "unknown".to_string());
    println!("cargo:rustc-env=RELAY_GIT_COMMIT={commit}");
    println!("cargo:rerun-if-env-changed=RELAY_GIT_COMMIT");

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
