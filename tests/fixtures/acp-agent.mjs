// One session per process. A test driver releases a blocked turn via stdio.
// No tools are run, even when the client grants permission.
import { existsSync, writeFileSync } from "node:fs";
import { randomUUID } from "node:crypto";
import { createInterface } from "node:readline";

const sessionId = process.pid + "-" + randomUUID();
const options = [
  { optionId: "allow", name: "Allow once", kind: "allow_once" },
  { optionId: "reject", name: "Reject once", kind: "reject_once" },
];
// A guest client has no access to the daemon-owned child's stdin.
const gate = process.argv[2] === "--gate" && process.argv[3];
function marker(event) {
  return gate + "/" + sessionId + "-" + sequence + "." + event;
}
let initialized = false;
let opened = false;
let turn;
let sequence = 0;
let decisions = 0;

function send(message) {
  process.stdout.write(JSON.stringify({ jsonrpc: "2.0", ...message }) + "\n");
}
function chunk(number, text) {
  send({ method: "session/update", params: {
    sessionId, update: { sessionUpdate: "agent_message_chunk",
      content: { type: "text", text: turn.id + " #" + number + " " + text + "\n" } },
  } });
}
function finish(stopReason) {
  clearInterval(turn.timer);
  if (gate) writeFileSync(marker(stopReason), String(decisions), { flag: "wx" });
  send({ id: turn.prompt, result: { stopReason } });
  turn = undefined;
}

function receive({ id, method, params, result, error }) {
  function fail(message, code = -32000) {
    if (id !== undefined) send({ id, error: { code, message } });
  }
  if (method === undefined) {
    // Late responses, including a duplicate during the next turn, have no effect.
    if (!turn?.permission || id !== turn.permission) return;
    const choice = result?.outcome;
    if (error || choice?.outcome === "cancelled") return finish("cancelled");
    if (choice?.outcome !== "selected" || !options.some(o => o.optionId === choice.optionId)) return;
    chunk(3, choice.optionId + " decisions=" + ++decisions);
    return finish("end_turn");
  }
  if (method === "initialize") {
    if (initialized || params?.protocolVersion !== 1) return fail("Expected one ACP v1 handshake");
    initialized = true;
    return send({ id, result: { protocolVersion: 1, agentCapabilities: {} } });
  }
  if (method === "session/new") {
    if (!initialized || opened) return fail("Expected one session after initialization");
    opened = true;
    return send({ id, result: { sessionId } });
  }
  if (method === "_fixture/release") {
    if (!turn || turn.permission || params?.turnId !== turn.id) return;
    clearInterval(turn.timer);
    turn.permission = "permission-" + turn.id;
    chunk(2, "permission");
    return send({ id: turn.permission, method: "session/request_permission", params: {
      sessionId, options, toolCall: { toolCallId: turn.id, title: "Complete fixture turn" },
    } });
  }
  if (!opened || params?.sessionId !== sessionId) return fail("Unknown session");
  if (method === "session/prompt") {
    if (turn) return fail("Turn in progress");
    turn = { id: sessionId + "/" + ++sequence, prompt: id };
    if (gate) {
      turn.timer = setInterval(() => {
        if (existsSync(marker("release"))) {
          receive({ method: "_fixture/release", params: { turnId: turn.id } });
        }
      }, 100);
      turn.timer.unref();
    }
    return chunk(1, "blocked");
  }
  if (method === "session/cancel") {
    if (turn) finish("cancelled");
    return;
  }
  fail("Unknown method", -32601);
}

for await (const line of createInterface({ input: process.stdin })) {
  receive(JSON.parse(line));
}
