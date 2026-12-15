import { beforeEach, describe, expect, test, vi } from "vitest";
import type { Mock } from "vitest";

// Replace the supervisor client so no UDS/IPC is touched. SupervisorOfflineError
// must be a real class so `instanceof` inside _cmdSend still works.
vi.mock("./daemon/client.js", () => {
  class SupervisorOfflineError extends Error {
    constructor(message: string) {
      super(message);
      this.name = "SupervisorOfflineError";
    }
  }
  return {
    callSupervisor: vi.fn(),
    supervisorOnline: vi.fn(),
    SupervisorOfflineError,
  };
});

import { callSupervisor, SupervisorOfflineError } from "./daemon/client.js";
import { _cmdSend } from "./index.js";

const callSupervisorMock = callSupervisor as unknown as Mock;

function makeCtx() {
  return { ui: { notify: vi.fn() } };
}

describe("_cmdSend (plan/26)", () => {
  beforeEach(() => {
    callSupervisorMock.mockReset();
  });

  test("empty arg shows usage and never calls the supervisor", async () => {
    const ctx = makeCtx();
    await _cmdSend("", ctx);
    expect(ctx.ui.notify).toHaveBeenCalledTimes(1);
    expect(ctx.ui.notify).toHaveBeenCalledWith(
      expect.stringContaining("Usage: /remote-pi send"),
      "warning",
    );
    expect(callSupervisorMock).not.toHaveBeenCalled();
  });

  test("non-hex id shows the detailed usage hint", async () => {
    const ctx = makeCtx();
    await _cmdSend("xyz hello world", ctx);
    expect(ctx.ui.notify).toHaveBeenCalledWith(
      expect.stringContaining("id must be 8 hex chars"),
      "warning",
    );
    expect(callSupervisorMock).not.toHaveBeenCalled();
  });

  test("missing prompt shows the detailed usage hint", async () => {
    const ctx = makeCtx();
    await _cmdSend("a1b2c3d4", ctx);
    expect(ctx.ui.notify).toHaveBeenCalledWith(
      expect.stringContaining("prompt is required"),
      "warning",
    );
    expect(callSupervisorMock).not.toHaveBeenCalled();
  });

  test("valid call forwards op=send and reports delivery yes", async () => {
    const ctx = makeCtx();
    callSupervisorMock.mockResolvedValueOnce({ delivered: true });
    await _cmdSend("a1b2c3d4 do the thing", ctx);
    expect(callSupervisorMock).toHaveBeenCalledTimes(1);
    expect(callSupervisorMock).toHaveBeenCalledWith({
      op: "send",
      id: "a1b2c3d4",
      text: "do the thing",
    });
    expect(ctx.ui.notify).toHaveBeenCalledWith(
      "[remote-pi] Prompt delivered to daemon a1b2c3d4: yes",
      "info",
    );
  });

  test("delivered=false is reported as no", async () => {
    const ctx = makeCtx();
    callSupervisorMock.mockResolvedValueOnce({ delivered: false });
    await _cmdSend("a1b2c3d4 hi", ctx);
    expect(ctx.ui.notify).toHaveBeenCalledWith(
      "[remote-pi] Prompt delivered to daemon a1b2c3d4: no",
      "info",
    );
  });

  test("supervisor offline falls back to the offline hint", async () => {
    const ctx = makeCtx();
    callSupervisorMock.mockRejectedValueOnce(
      new SupervisorOfflineError("supervisor not running"),
    );
    await _cmdSend("a1b2c3d4 hi", ctx);
    expect(ctx.ui.notify).toHaveBeenCalledWith(
      "[remote-pi] supervisor not running",
      "warning",
    );
  });

  test("other supervisor errors surface as send failed", async () => {
    const ctx = makeCtx();
    callSupervisorMock.mockRejectedValueOnce(
      new Error("daemon a1b2c3d4 not running"),
    );
    await _cmdSend("a1b2c3d4 hi", ctx);
    expect(ctx.ui.notify).toHaveBeenCalledWith(
      "[remote-pi] send failed: Error: daemon a1b2c3d4 not running",
      "error",
    );
  });
});
