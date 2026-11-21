#!/usr/bin/env node
/**
 * AGENTS.md is the single source for repository-wide agent guidance.
 * This script regenerates CLAUDE.md from it (same content + a generated
 * banner) so the two can never drift.
 *
 *   node scripts/sync-agents.mjs          # (re)generate CLAUDE.md
 *   node scripts/sync-agents.mjs --check  # exit 1 if out of sync (CI gate)
 */
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const agentsPath = join(root, "AGENTS.md");
const claudePath = join(root, "CLAUDE.md");

const banner =
  "<!-- GENERATED FILE — DO NOT EDIT. Source of truth: AGENTS.md. " +
  "Regenerate with `node scripts/sync-agents.mjs`. -->\n\n";

const source = readFileSync(agentsPath, "utf8");
const expected = banner + source;

const check = process.argv.includes("--check");
if (check) {
  let current = "";
  try {
    current = readFileSync(claudePath, "utf8");
  } catch {
    console.error("CLAUDE.md is missing. Run: node scripts/sync-agents.mjs");
    process.exit(1);
  }
  if (current !== expected) {
    console.error("CLAUDE.md is out of sync with AGENTS.md.");
    console.error("Fix: edit AGENTS.md, then run `node scripts/sync-agents.mjs`.");
    process.exit(1);
  }
  console.log("CLAUDE.md is in sync with AGENTS.md.");
  process.exit(0);
}

writeFileSync(claudePath, expected);
console.log(`wrote ${claudePath} from AGENTS.md (${source.length} bytes)`);
