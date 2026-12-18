import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createInterface } from "node:readline";
import { once } from "node:events";
import { fileURLToPath } from "node:url";

// Only this in-memory registry is consulted. No Paseo executable or plugin discovery.
const registry = new Map([
  ["fixture", [process.execPath, fileURLToPath(new URL("./fixtures/acp-agent.mjs", import.meta.url))]],
]);
const negative = process.argv[2] === "--simulate-eof";
assert.deepEqual(process.argv.slice(2), negative ? ["--simulate-eof"] : []);

async function run() {
  const [command, ...args] = registry.get("fixture");
  const child = spawn(command, args, { cwd: process.env.HOME, stdio: ["pipe", "pipe", "inherit"] });
  const closed = once(child, "close");
  const timeout = setTimeout(() => child.kill("SIGKILL"), 10000);
  const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
  function send(message) {
    child.stdin.write(JSON.stringify({ jsonrpc: "2.0", ...message }) + "\n");
  }
  async function read() {
    const { done, value } = await lines.next();
    assert(!done, "fixture exited during active turn");
    const { jsonrpc, ...message } = JSON.parse(value);
    assert.equal(jsonrpc, "2.0");
    return message;
  }
  try {
    send({ id: 0, method: "initialize", params: { protocolVersion: 1, clientCapabilities: {} } });
    assert.deepEqual(await read(), { id: 0, result: { protocolVersion: 1, agentCapabilities: {} } });
    send({ id: 1, method: "session/new", params: { cwd: process.env.HOME, mcpServers: [] } });
    const session = await read();
    assert.equal(session.id, 1);
    const { sessionId } = session.result;
    assert(sessionId.startsWith(child.pid + "-"));
    const prompt = id => send({ id, method: "session/prompt", params: {
      sessionId, prompt: [{ type: "text", text: "test" }],
    } });
    const cancel = () => send({ method: "session/cancel", params: { sessionId } });
    async function chunk(turn, number, text) {
      assert.deepEqual(await read(), { method: "session/update", params: {
        sessionId, update: { sessionUpdate: "agent_message_chunk",
          content: { type: "text", text: sessionId + "/" + turn + " #" + number + " " + text + "\n" } },
      } });
    }
    async function release(turn) {
      send({ method: "_fixture/release", params: { turnId: sessionId + "/" + turn } });
      await chunk(turn, 2, "permission");
      const request = await read();
      assert.equal(request.method, "session/request_permission");
      assert.equal(request.params.sessionId, sessionId);
      assert.equal(request.params.toolCall.toolCallId, sessionId + "/" + turn);
      assert.deepEqual(request.params.options.map(o => o.kind), ["allow_once", "reject_once"]);
      assert.equal(typeof request.id, "string");
      return request.id;
    }
    const decide = (id, optionId) => send({ id, result: { outcome: { outcome: "selected", optionId } } });
    const finished = async (id, stopReason) => assert.deepEqual(await read(), { id, result: { stopReason } });

    prompt(2);
    await chunk(1, 1, "blocked");
    prompt(3);
    if (negative) {
      child.stdin.end();
      await closed;
    }
    const busy = await read();
    assert.equal(busy.id, 3);
    assert.equal(busy.error.code, -32000);
    if (negative) await read();
    const first = await release(1);
    decide(first, "allow");
    await chunk(1, 3, "allow decisions=1");
    await finished(2, "end_turn");

    prompt(4);
    await chunk(2, 1, "blocked");
    const second = await release(2);
    assert.notEqual(first, second);
    decide(first, "allow");
    cancel();
    await finished(4, "cancelled");

    prompt(5);
    await chunk(3, 1, "blocked");
    send({ method: "_fixture/release", params: { turnId: sessionId + "/2" } });
    cancel();
    await finished(5, "cancelled");

    prompt(6);
    await chunk(4, 1, "blocked");
    const fourth = await release(4);
    decide(second, "allow");
    decide(fourth, "reject");
    await chunk(4, 3, "reject decisions=2");
    await finished(6, "end_turn");
    child.stdin.end();
    assert.deepEqual(await closed, [0, null]);
    assert((await lines.next()).done);
  } finally {
    if (child.exitCode === null && child.signalCode === null) child.kill("SIGKILL");
    await closed;
    clearTimeout(timeout);
  }
}

await run();
console.log("PASS offline ACP fixture only. Desktop persistence and reconnect UNVERIFIED.");
