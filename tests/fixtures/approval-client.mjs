// One process per connection, inside the disposable guest's daemon sandbox.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath, pathToFileURL } from "node:url";

const phase = process.argv[2];
const home = process.env.HOME;
const socket = home + "/probe.sock";
const cwd = home + "/workspace";
const provider = "approval-fixture";
const state = home + "/approval.json";
const read = path => JSON.parse(readFileSync(path, "utf8"));
const save = data => writeFileSync(state, JSON.stringify(data));
let step = "setup";
const deadline = setTimeout(() => {
  console.error("Approval probe timed out during " + step);
  process.exit(1);
}, 90000);
deadline.unref();

function init() {
  const path = home + "/data/config.json";
  const config = read(path);
  assert.equal(config.daemon.listen, socket);
  assert.equal(config.daemon.relay.enabled, false);
  assert.equal(config.agents, undefined);
  mkdirSync(cwd);
  const fixture = fileURLToPath(new URL("./acp-agent.mjs", import.meta.url));
  config.agents = { providers: {
    [provider]: { extends: "acp", label: "Approval fixture",
      command: [process.execPath, fixture, "--gate", home],
      options: { auto_accept: false } },
  } };
  writeFileSync(path, JSON.stringify(config));
}

async function probe(client) {
  const server = client.getLastServerInfoMessage().serverId;
  const { default: activity } = await import(pathToFileURL(dirname(process.execPath) +
    "/app/dist/daemon/update-idle.cjs"));
  const idle = () => activity.check({ desktopManaged: true, serverId: server, listen: socket }, () => null);
  assert.ok(server);
  let id, session, request;
  async function snapshot() {
    const { agent } = await client.fetchAgent(id);
    assert.equal(agent.id, id);
    assert.equal(agent.provider, provider);
    assert.notEqual(agent.status, "error");
    return agent;
  }
  async function stream() {
    const { entries } = await client.fetchAgentTimeline(id);
    return entries.filter(e => e.item.type === "assistant_message").map(e => e.item.text).join("");
  }
  async function until(label, test) {
    step = label;
    for (;;) {
      const result = await test();
      if (result) return result;
      await delay(150);
    }
  }
  function release(n) {
    writeFileSync(home + "/" + session + "-" + n + ".release", "", { flag: "wx" });
  }
  async function pending(n) {
    const agent = await snapshot();
    assert.equal(agent.status, "running");
    if (!agent.pendingPermissions.length) return;
    assert.equal(agent.pendingPermissions.length, 1);
    const permission = agent.pendingPermissions[0];
    assert.ok(permission.id);
    assert.equal(permission.metadata.toolCallId, session + "/" + n);
    assert.ok(permission.actions.some(a => a.id === "allow" && a.behavior === "allow"));
    if (!(await stream()).includes(session + "/" + n + " #2 permission")) return;
    return permission.id;
  }
  async function finished(n, reason) {
    await until("idle after " + reason, async () => {
      const agent = await snapshot();
      return agent.status === "idle" && !agent.pendingPermissions.length;
    });
    assert.equal(read(home + "/" + session + "-" + n + "." + reason), 1);
  }

  if (phase === "blocked") {
    step = "provider discovery";
    const { entries } = await client.getProvidersSnapshot({ cwd });
    const entry = entries.find(item => item.provider === provider);
    assert.ok(entry, "Missing approval fixture");
    console.log("Approval fixture discovery", entry.status, entry.enabled);
    assert.equal(entry.enabled, true);
    if (entry.status !== "ready") {
      step = "provider refresh";
      await client.refreshProvidersSnapshot({ cwd, providers: [provider] });
      await until("provider ready", async () => {
        const snapshot = await client.getProvidersSnapshot({ cwd });
        const current = snapshot.entries.find(item => item.provider === provider);
        if (current.status === "error" || current.status === "unavailable")
          throw new Error(current.error || current.status);
        return current.status === "ready";
      });
    }
    step = "agent creation";
    ({ id } = await client.createAgent({ provider, cwd, initialPrompt: "First fixture turn" }));
    const match = await until("first streamed chunk", async () =>
      (await stream()).match(/(([1-9]\d*)-[a-f0-9-]{36})\/1 #1 blocked/));
    session = match[1];
    writeFileSync(home + "/fixture.pid", match[2] + "\n", { flag: "wx" });
    const agent = await snapshot();
    assert.equal(agent.status, "running");
    assert.deepEqual(agent.pendingPermissions, []);
    assert.equal(await idle(), false);
    return save({ server, id, session });
  }

  step = "reconnect";
  const saved = read(state);
  assert.equal(saved.server, server);
  ({ id, session, request } = saved);
  assert.ok((await stream()).includes(session + "/1 #1 blocked"));
  if (phase === "pending") {
    assert.equal(request, undefined);
    assert.deepEqual((await snapshot()).pendingPermissions, []);
    release(1);
    request = await until("first permission", () => pending(1));
    return save({ server, id, session, request });
  }
  assert.ok(request);
  assert.equal(await pending(1), request);
  assert.equal(await idle(), false);
  if (phase === "check") return;
  assert.equal(phase, "verify");

  step = "allow once";
  const allow = { behavior: "allow", selectedActionId: "allow" };
  await client.respondToPermissionAndWait(id, request, allow);
  await finished(1, "end_turn");
  assert.ok((await stream()).includes(session + "/1 #3 allow decisions=1"));
  step = "second prompt";
  await client.sendAgentMessage(id, "Second fixture turn");
  await until("second streamed chunk", async () => (await stream()).includes(session + "/2 #1 blocked"));
  release(2);
  const next = await until("second permission", () => pending(2));
  assert.notEqual(next, request);
  step = "stale response";
  await assert.rejects(client.respondToPermissionAndWait(id, request, allow),
    error => error.name === "DaemonRpcError" && error.requestId === request &&
      error.requestType === "agent_permission_response" && error.code === "handler_error" &&
      error.userMessage.includes("No pending permission request with id '" + request + "'"));
  assert.equal(await pending(2), next);
  step = "cancel";
  await client.cancelAgent(id);
  await finished(2, "cancelled");
  await until("update idle after cancellation", idle);
  assert.equal((await stream()).split("#3 ").length, 2);
}

async function main() {
  assert.equal(process.env.PASEO_HOME, home + "/data");
  if (phase === "init") return init();
  step = "client import";
  assert.ok(["blocked", "pending", "check", "verify"].includes(phase));
  const path = dirname(process.execPath) + "/app/node_modules/@getpaseo/client/dist/node/index.js";
  const { createHostClient } = await import(pathToFileURL(path));
  const quiet = () => {};
  const client = createHostClient("unix://" + socket, {
    clientId: randomUUID(), logger: { debug: quiet, info: quiet, warn: quiet, error: quiet },
  });
  try {
    step = "connect";
    await client.connect();
    await probe(client);
  } finally {
    await client.close();
  }
}
main().then(() => console.log("PASS approval " + phase), error => {
  const line = error.stack?.match(/approval-client[.]mjs:([0-9]+)/)?.[1];
  console.error("Approval probe failed during", step, error.name, error.code, "line", line);
  const message = String(error.message).split("\n")[0];
  if (!/token|secret|authorization|bearer|password|api.?key|credential|:\/\//i.test(message))
    console.error("Reason", message.replace(/[a-z0-9_=-]{24,}/ig, "[redacted]").slice(0, 240));
  if (error.name === "DaemonRpcError") console.error("RPC", error.requestType);
  if (error.name === "AssertionError") console.error("operator", error.operator);
  process.exitCode = 1;
});
