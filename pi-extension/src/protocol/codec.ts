import {
  CLIENT_MESSAGE_TYPES,
  SERVER_MESSAGE_TYPES,
  ClientMessageSchema,
  ServerMessageSchema,
} from "@remote-pi/protocol";
import type { ClientMessage, ServerMessage } from "./types.js";

// Derived from the zod schema (packages/protocol) — never hand-maintained.
// Previously this whitelist omitted user_message, steer_consumed,
// compaction, action_ok, action_error and models_list, so a daemon-side
// decodeServer() would have thrown unsupported_type on perfectly valid
// frames. The schema is now the single source.
const SERVER_TYPES = new Set<string>(SERVER_MESSAGE_TYPES);
const CLIENT_TYPES = new Set<string>(CLIENT_MESSAGE_TYPES);

export class DecodeError extends Error {
  constructor(
    public readonly code: "invalid_message" | "unsupported_type",
    message: string,
  ) {
    super(message);
    this.name = "DecodeError";
  }
}

function formatIssues(error: { issues: { path: PropertyKey[]; message: string }[] }): string {
  return error.issues
    .slice(0, 3)
    .map((i) => `${i.path.map(String).join(".")}: ${i.message}`)
    .join("; ");
}

export function encodeClient(msg: ClientMessage): string {
  return JSON.stringify(msg) + "\n";
}

export function decodeServer(line: string): ServerMessage {
  let obj: unknown;
  try {
    obj = JSON.parse(line.trim());
  } catch (e) {
    throw new DecodeError("invalid_message", `not JSON: ${(e as Error).message}`);
  }
  if (
    !obj ||
    typeof obj !== "object" ||
    typeof (obj as Record<string, unknown>).type !== "string"
  ) {
    throw new DecodeError("invalid_message", "missing 'type'");
  }
  const t = (obj as Record<string, unknown>).type as string;
  if (!SERVER_TYPES.has(t)) {
    throw new DecodeError("unsupported_type", `unknown type: ${t}`);
  }
  const parsed = ServerMessageSchema.safeParse(obj);
  if (!parsed.success) {
    throw new DecodeError(
      "invalid_message",
      `schema mismatch for '${t}': ${formatIssues(parsed.error)}`,
    );
  }
  return parsed.data as ServerMessage;
}

/** Mirror of decodeServer for the pi→client direction (daemon/cockpit side). */
export function decodeClient(line: string): ClientMessage {
  let obj: unknown;
  try {
    obj = JSON.parse(line.trim());
  } catch (e) {
    throw new DecodeError("invalid_message", `not JSON: ${(e as Error).message}`);
  }
  if (
    !obj ||
    typeof obj !== "object" ||
    typeof (obj as Record<string, unknown>).type !== "string"
  ) {
    throw new DecodeError("invalid_message", "missing 'type'");
  }
  const t = (obj as Record<string, unknown>).type as string;
  if (!CLIENT_TYPES.has(t)) {
    throw new DecodeError("unsupported_type", `unknown type: ${t}`);
  }
  const parsed = ClientMessageSchema.safeParse(obj);
  if (!parsed.success) {
    throw new DecodeError(
      "invalid_message",
      `schema mismatch for '${t}': ${formatIssues(parsed.error)}`,
    );
  }
  return parsed.data as ClientMessage;
}
