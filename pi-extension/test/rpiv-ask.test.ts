/**
 * LOCAL PATCH v2 — @juicesharp/rpiv-ask-user-question adapter tests.
 *
 * This machine runs rpiv's ask_user (contract `rpiv:ask-user:*`) rather than
 * (only) @eko24ive/pi-ask. These tests pin the adapter surface:
 *   - prompt  → rich `extension_ui_request` (full ask envelope, positional ids)
 *   - respond → `rpiv:ask-user:answer` with positional question/option indexes
 *   - answer-result / blocked → flow resolution + warning notifies
 * and guard the regression risk that rpiv routing hijacks the pi-ask contract.
 */
import { describe, expect, test, vi } from "vitest";
import { EventEmitter } from "node:events";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import {
  createExtensionUiBridge,
  type ExtensionUiResponseWire,
} from "../src/extension_ui_bridge.js";

// ── Harness ───────────────────────────────────────────────────────────────────

function makeBridge() {
  const bus = new EventEmitter();
  const pi = {
    events: {
      on: (event: string, handler: (...args: unknown[]) => void) => {
        bus.on(event, handler);
        return () => bus.off(event, handler);
      },
      emit: (event: string, payload?: unknown) => bus.emit(event, payload),
    },
  } as unknown as ExtensionAPI;
  const broadcasts: Array<Record<string, unknown>> = [];
  const bridge = createExtensionUiBridge(pi, (msg) =>
    broadcasts.push(msg as unknown as Record<string, unknown>),
  );
  if (!bridge) throw new Error("bridge creation failed");
  const emissions: Array<Record<string, unknown>> = [];
  bus.on("rpiv:ask-user:answer", (p) => emissions.push(p as Record<string, unknown>));
  const submits: Array<Record<string, unknown>> = [];
  bus.on("@eko24ive/pi-ask:submit", (p) => submits.push(p as Record<string, unknown>));

  /** Fire an rpiv prompt with the given raw questions. */
  const prompt = (questions: unknown[], toolCallId = "flow-1") =>
    bus.emit("rpiv:ask-user:prompt", { toolCallId, questions });

  const lastRequest = () =>
    broadcasts.at(-1) as unknown as {
      type: string;
      id: string;
      method: string;
      title?: string;
      options?: string[];
      ask?: {
        flow_id: string;
        questions: Array<{
          id: string;
          type: string;
          prompt?: string;
          label?: string;
          options: Array<{
            value: string;
            label: string;
            description?: string;
            preview?: string;
          }>;
        }>;
      };
    };

  return { bridge, bus, broadcasts, emissions, submits, prompt, lastRequest };
}

// Reuse the app's response wire shape for the rich path.
const richResponse = (
  flowId: string,
  answers: Record<string, { values?: string[]; customText?: string }>,
): ExtensionUiResponseWire =>
  ({
    type: "extension_ui_response",
    id: flowId,
    ask: { flow_id: flowId, kind: "answer", mode: "submit", answers },
  }) as unknown as ExtensionUiResponseWire;

const QUESTIONS = [
  {
    header: "部署方式",
    question: "选择部署方式",
    multiSelect: false,
    options: [
      { label: "本地", description: "直接跑在本机" },
      { label: "容器", preview: "docker compose up" },
    ],
  },
  {
    question: "启用哪些组件？",
    multiSelect: true,
    options: [{ label: "A" }, { label: "B" }, { label: "C" }],
  },
];

// ── Tests ─────────────────────────────────────────────────────────────────────

describe("rpiv ask adapter (LOCAL PATCH v2)", () => {
  test("prompt broadcasts a rich select request with full ask envelope", () => {
    const t = makeBridge();
    t.prompt(QUESTIONS);
    const req = t.lastRequest();
    expect(req.type).toBe("extension_ui_request");
    expect(req.method).toBe("select");
    expect(req.title).toBe("部署方式");
    expect(req.options).toEqual(["本地", "容器"]);
    expect(req.ask?.flow_id).toBe("flow-1");
    expect(req.ask?.questions[0]).toMatchObject({
      id: "0",
      type: "single",
      label: "部署方式",
      prompt: "选择部署方式",
    });
    expect(req.ask?.questions[0].options[0]).toEqual({
      value: "本地",
      label: "本地",
      description: "直接跑在本机",
    });
    expect(req.ask?.questions[0].options[1].preview).toBe("docker compose up");
    expect(req.ask?.questions[1]).toMatchObject({ id: "1", type: "multi" });
  });

  test("prompt without options degrades to an input request", () => {
    const t = makeBridge();
    t.prompt([{ question: "请输入名称" }]);
    const req = t.lastRequest();
    expect(req.method).toBe("input");
    expect(req.ask?.questions[0].id).toBe("0");
  });

  test("pendingRequests replays the same rich envelope for rpiv flows", () => {
    const t = makeBridge();
    t.prompt(QUESTIONS);
    t.broadcasts.length = 0;
    const replayed = t.bridge.pendingRequests();
    expect(replayed).toHaveLength(1);
    expect(replayed[0]).toMatchObject({ type: "extension_ui_request", id: "flow-1" });
  });

  test("rich record answer maps labels to positional option indexes", () => {
    const t = makeBridge();
    t.prompt(QUESTIONS);
    t.bridge.respond(richResponse("flow-1", { "0": { values: ["容器"] }, "1": { values: ["A", "C"] } }));
    expect(t.emissions).toHaveLength(1);
    expect(t.emissions[0]).toMatchObject({ toolCallId: "flow-1", requestId: "flow-1" });
    expect(t.emissions[0].answers).toEqual([
      { questionIndex: 0, optionIndexes: [1] },
      { questionIndex: 1, optionIndexes: [0, 2] },
    ]);
  });

  test("customText maps to text on the matching question", () => {
    const t = makeBridge();
    t.prompt(QUESTIONS);
    t.bridge.respond(richResponse("flow-1", { "0": { customText: "先用本地再说" } }));
    expect(t.emissions[0].answers).toEqual([
      { questionIndex: 0, text: "先用本地再说" },
    ]);
  });

  test("unmatched value degrades to that question's custom text", () => {
    const t = makeBridge();
    t.prompt(QUESTIONS);
    t.bridge.respond(richResponse("flow-1", { "0": { values: ["不存在"] } }));
    expect(t.emissions[0].answers).toEqual([
      { questionIndex: 0, text: "不存在" },
    ]);
  });

  test("unanswered questions are omitted; empty answer warns instead of emitting", () => {
    const t = makeBridge();
    t.prompt(QUESTIONS);
    t.bridge.respond(richResponse("flow-1", {}));
    expect(t.emissions).toHaveLength(0);
    const warn = t.broadcasts.at(-1) as { method: string; message: string; notify_type?: string };
    expect(warn.method).toBe("notify");
    expect(warn.message).toContain("empty");
    expect(warn.notify_type).toBe("warning");
  });

  test("cancel emits the rpiv cancel contract", () => {
    const t = makeBridge();
    t.prompt(QUESTIONS);
    t.bridge.respond({
      type: "extension_ui_response",
      id: "flow-1",
      ask: { flow_id: "flow-1", kind: "cancel" },
    } as unknown as ExtensionUiResponseWire);
    expect(t.emissions[0]).toMatchObject({ toolCallId: "flow-1", cancel: true });
  });

  test("degraded (strict-client) answer maps the chosen label back to an index", () => {
    const t = makeBridge();
    t.prompt(QUESTIONS);
    t.bridge.respond({
      type: "extension_ui_response",
      id: "flow-1",
      value: "本地",
    } as unknown as ExtensionUiResponseWire);
    expect(t.emissions[0].answers).toEqual([{ questionIndex: 0, optionIndexes: [0] }]);
  });

  test("answer-result ok resolves the flow with a dismiss notify", () => {
    const t = makeBridge();
    t.prompt(QUESTIONS);
    t.broadcasts.length = 0;
    t.bus.emit("rpiv:ask-user:answer-result", { toolCallId: "flow-1", ok: true });
    const notify = t.broadcasts.at(-1) as { method: string; message: string };
    expect(notify.message).toBe("Clarification resolved.");
    expect(t.bridge.pendingRequests()).toHaveLength(0);
  });

  test("answer-result rejection surfaces a correlated warning notify", () => {
    const t = makeBridge();
    t.prompt(QUESTIONS);
    t.broadcasts.length = 0;
    t.bus.emit("rpiv:ask-user:answer-result", {
      toolCallId: "flow-1",
      ok: false,
      reason: "missing question 2",
    });
    const warn = t.broadcasts.at(-1) as { message: string; notify_type?: string };
    expect(warn.message).toContain("missing question 2");
    expect(warn.notify_type).toBe("warning");
  });

  test("blocked (wait ended without bridge answer) closes the flow", () => {
    const t = makeBridge();
    t.prompt(QUESTIONS);
    t.bus.emit("rpiv:ask-user:blocked", { toolCallId: "flow-1", active: false });
    expect(t.bridge.pendingRequests()).toHaveLength(0);
  });

  test("pi-ask flows still route to the pi-ask submit contract", () => {
    const t = makeBridge();
    t.bus.emit("@eko24ive/pi-ask:started", {
      version: 1,
      flowId: "piask-1",
      toolCallId: "tc-1",
      source: "tool",
      title: "pi-ask flow",
      questions: [
        {
          id: "q1",
          prompt: "选一个",
          type: "single",
          options: [{ value: "v1", label: "第一项" }],
        },
      ],
    });
    t.bridge.respond(richResponse("piask-1", { q1: { values: ["v1"] } }));
    expect(t.submits).toHaveLength(1);
    expect(t.emissions).toHaveLength(0);
  });

  test("dispose unsubscribes the rpiv listeners", () => {
    const t = makeBridge();
    t.bridge.dispose();
    t.prompt(QUESTIONS);
    expect(t.broadcasts).toHaveLength(0);
  });
});
