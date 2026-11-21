import { describe, expect, it } from "vitest";
import {
  CLIENT_MESSAGE_TYPES,
  PROTOCOL_SCHEMA_VERSION,
  SERVER_MESSAGE_TYPES,
  ClientMessageSchema,
  ServerMessageSchema,
} from "../src/index.js";

describe("@remote-pi/protocol", () => {
  it("accepts a plain user_message client frame", () => {
    const msg = { type: "user_message", id: "m1", text: "hello" };
    const parsed = ClientMessageSchema.parse(msg);
    expect(parsed.text).toBe("hello");
  });

  it("accepts user_message with images and optional schema_version", () => {
    const msg = {
      type: "user_message",
      id: "m2",
      text: "look",
      schema_version: PROTOCOL_SCHEMA_VERSION,
      images: [{ data: "aGVsbG8=", mime: "image/jpeg" }],
    };
    expect(ClientMessageSchema.parse(msg).images).toHaveLength(1);
  });

  it("routes a rich pi-ask extension_ui_response (envelope only, no discriminator)", () => {
    const msg = {
      type: "extension_ui_response",
      id: "r1",
      ask: {
        flow_id: "f1",
        kind: "answer",
        answers: { q1: { values: ["yes"], note: "ok" } },
      },
    };
    const parsed = ClientMessageSchema.parse(msg);
    expect(parsed.ask.kind).toBe("answer");
  });

  it("parses every previously-whitelisted server type", () => {
    for (const t of [
      "pair_ok", "pair_error", "user_input", "queued_message_state",
      "agent_chunk", "agent_done", "agent_message", "tool_request",
      "tool_result", "error", "cancelled", "pong", "bye",
      "session_history", "extension_ui_request",
    ]) {
      expect(SERVER_MESSAGE_TYPES).toContain(t);
    }
  });

  it("includes the six frame types the old codec whitelist dropped", () => {
    for (const t of ["user_message", "steer_consumed", "compaction", "action_ok", "action_error", "models_list"]) {
      expect(SERVER_MESSAGE_TYPES).toContain(t);
    }
  });


  it("keeps client and server registries disjoint where the protocol demands it", () => {
    // pair_request only exists client-side; pair_ok only server-side.
    expect(CLIENT_MESSAGE_TYPES).toContain("pair_request");
    expect(SERVER_MESSAGE_TYPES).not.toContain("pair_request");
    expect(SERVER_MESSAGE_TYPES).toContain("pair_ok");
    expect(CLIENT_MESSAGE_TYPES).not.toContain("pair_ok");
  });
});
