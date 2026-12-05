import { afterEach, describe, expect, test } from "vitest";
import { mkdtempSync, mkdirSync, rmSync, writeFileSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  clearRelayState,
  readRelayOnline,
  readRelayState,
  relayStateDir,
  relayStatePath,
  writeRelayOnline,
  writeViewers,
  writeWorking,
} from "./relay_state.js";

let dir: string | undefined;

afterEach(() => {
  if (dir) { rmSync(dir, { recursive: true, force: true }); dir = undefined; }
  delete process.env["REMOTE_PI_HOME"];
});

function useHome(): void {
  dir = mkdtempSync(join(tmpdir(), "relay-state-"));
  process.env["REMOTE_PI_HOME"] = dir;
}

describe("relay_state", () => {
  test("round-trips an online state for the matching pid", () => {
    useHome();
    writeRelayOnline("abcd1234", 4242, true);
    expect(readRelayOnline("abcd1234", 4242)).toBe(true);
    expect(existsSync(relayStatePath("abcd1234"))).toBe(true);
  });

  test("round-trips an offline state", () => {
    useHome();
    writeRelayOnline("abcd1234", 4242, false);
    expect(readRelayOnline("abcd1234", 4242)).toBe(false);
  });

  test("rejects a stale file from a previous child incarnation", () => {
    useHome();
    writeRelayOnline("abcd1234", 4242, true);
    expect(readRelayOnline("abcd1234", 99)).toBeUndefined();
  });

  test("returns undefined for missing or garbage files", () => {
    useHome();
    expect(readRelayOnline("abcd1234", 1)).toBeUndefined();
    mkdirSync(relayStateDir(), { recursive: true });
    writeFileSync(relayStatePath("abcd1234"), "not json");
    expect(readRelayOnline("abcd1234", 1)).toBeUndefined();
  });

  test("clear removes the state file", () => {
    useHome();
    writeRelayOnline("abcd1234", 4242, true);
    clearRelayState("abcd1234");
    expect(existsSync(relayStatePath("abcd1234"))).toBe(false);
  });

  test("working and viewers patch the file without losing relay_online", () => {
    useHome();
    writeRelayOnline("abcd1234", 4242, true);
    writeWorking("abcd1234", 4242, true);
    writeViewers("abcd1234", 4242, 2);
    const rs = readRelayState("abcd1234", 4242);
    expect(rs?.relayOnline).toBe(true);
    expect(rs?.working).toBe(true);
    expect(rs?.viewers).toBe(2);
  });

  test("patching keeps prior fields only for the same pid", () => {
    useHome();
    writeRelayOnline("abcd1234", 4242, true);
    // A previous incarnation's leftover file must not leak into the new pid.
    writeWorking("abcd1234", 99, true);
    const rs = readRelayState("abcd1234", 99);
    expect(rs?.relayOnline).toBeUndefined();
    expect(rs?.working).toBe(true);
  });

  test("readRelayState rejects garbage and out-of-range viewers", () => {
    useHome();
    mkdirSync(relayStateDir(), { recursive: true });
    writeFileSync(relayStatePath("abcd1234"), JSON.stringify({ pid: 1, viewers: -3 }));
    const rs = readRelayState("abcd1234", 1);
    expect(rs?.viewers).toBeUndefined();
    expect(readRelayState("abcd1234", 2)).toBeUndefined();
  });
});
