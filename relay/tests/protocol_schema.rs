//! plan/14: Rust mirror of tools/protocol-contract-check.mjs.
//!
//! Every contract fixture line (.orchestration/contracts/fixtures/*.jsonl)
//! must deserialize into the typified type of every schema family whose
//! registry declares its `type` — the same direction-from-registry rule the
//! TS gate uses, so `user_message` (declared on both sides) must parse as
//! both ClientMessage and ServerMessage. A schema regen that drops a field
//! or a hand edit that breaks the wire shape fails here before it ships.

use serde_json::Value;
use std::collections::BTreeMap;
use std::fs;
use std::path::PathBuf;

include!(concat!(env!("OUT_DIR"), "/protocol_schema.rs"));

fn schema_path() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../pi-extension/packages/protocol/schema/remote-pi-protocol.schema.json")
}

fn fixture_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../.orchestration/contracts/fixtures")
}

/// Family name -> set of `type` consts declared by its anyOf registry.
/// Derived from the schema at runtime, never hardcoded, so the gate can't
/// silently drift from the registries.
fn family_registries() -> BTreeMap<String, Vec<String>> {
    let raw = fs::read_to_string(schema_path()).expect("protocol schema must exist");
    let schema: Value = serde_json::from_str(&raw).expect("schema must be valid JSON");
    let defs = schema
        .get("$defs")
        .and_then(|d| d.as_object())
        .expect("schema must carry $defs");
    let mut out = BTreeMap::new();
    for (name, def) in defs {
        let Some(variants) = def.get("anyOf").and_then(|a| a.as_array()) else {
            continue;
        };
        let mut consts = Vec::new();
        for v in variants {
            if let Some(c) = v
                .get("properties")
                .and_then(|p| p.get("type"))
                .and_then(|t| t.get("const"))
                .and_then(|c| c.as_str())
            {
                consts.push(c.to_string());
            }
        }
        if !consts.is_empty() {
            out.insert(name.clone(), consts);
        }
    }
    out
}

fn fixture_files() -> Vec<PathBuf> {
    let dir = fixture_dir();
    let mut files: Vec<PathBuf> = fs::read_dir(&dir)
        .unwrap_or_else(|e| panic!("fixture dir missing at {}: {e}", dir.display()))
        .filter_map(|e| e.ok())
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|x| x == "jsonl"))
        .collect();
    files.sort();
    assert!(!files.is_empty(), "no fixture files found");
    files
}

#[test]
fn every_fixture_line_matches_the_schema() {
    let registries = family_registries();

    for file in fixture_files() {
        let content = fs::read_to_string(&file).unwrap();
        for (lineno, line) in content.lines().enumerate() {
            let line = line.trim();
            if line.is_empty() {
                continue;
            }
            let frame: Value = serde_json::from_str(line)
                .unwrap_or_else(|e| panic!("{}:{} not JSON: {e}", file.display(), lineno + 1));
            let frame_type = frame
                .get("type")
                .and_then(|t| t.as_str())
                .unwrap_or_else(|| panic!("{}:{} has no type", file.display(), lineno + 1));

            let mut declared_by = Vec::new();
            for (family, consts) in &registries {
                if consts.iter().any(|c| c == frame_type) {
                    declared_by.push(family.as_str());
                }
            }
            assert!(
                !declared_by.is_empty(),
                "{}:{} type {frame_type:?} is in no schema registry — regenerate the schema",
                file.display(),
                lineno + 1
            );

            for family in declared_by {
                let ok = match family {
                    "ClientMessage" => serde_json::from_str::<ClientMessage>(line).is_ok(),
                    "ServerMessage" => serde_json::from_str::<ServerMessage>(line).is_ok(),
                    "RelayControlMessage" => {
                        serde_json::from_str::<RelayControlMessage>(line).is_ok()
                    }
                    other => panic!("registry {other:?} has no generated union — extend the match"),
                };
                assert!(
                    ok,
                    "{}:{} does not satisfy schema family {family} (type {frame_type:?})",
                    file.display(),
                    lineno + 1
                );
            }
        }
    }
}

#[test]
fn schema_registries_cover_the_control_plane() {
    let registries = family_registries();
    // The control-plane family must exist and carry the presence/rooms
    // frames the relay actually consumes — the frames that previously lived
    // only as hand structs (plan/14 P1.5).
    let rcm = registries
        .get("RelayControlMessage")
        .unwrap_or_else(|| panic!("schema lost the RelayControlMessage registry"));
    for expected in [
        "subscribe_presence",
        "peer_online",
        "rooms",
        "room_announced",
    ] {
        assert!(
            rcm.iter().any(|c| c == expected),
            "RelayControlMessage registry is missing {expected:?}"
        );
    }
}
