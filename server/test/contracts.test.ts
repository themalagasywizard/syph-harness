// The contract between the engine and every app (contracts/, see AGENTS.md).
//
// A server runs on the demo data folder (server/src/demo-home.ts). Each route the apps call must answer
// with the shape in contracts/api/schemas.json, and match the fixture recorded in contracts/fixtures/api.
// The Swift tests (apple/SyphKit) decode the same fixtures, so a change on either side fails a test.
//
// Re-record after an intended change: npm run fixtures
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { after, before, test } from "node:test";
import { fileURLToPath } from "node:url";
import type { AddressInfo } from "node:net";
import { Harness, registerMockModel, store } from "@syph/core";
import { createApp } from "../src/server.ts";
import { DEMO, seedDemoHome } from "../src/demo-home.ts";
import { validate } from "./schema.ts";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const contracts = join(root, "contracts");
const schemas = JSON.parse(readFileSync(join(contracts, "api/schemas.json"), "utf8"));
const routes: { name: string; get: string; schema: string; array?: boolean }[] = JSON.parse(readFileSync(join(contracts, "api/routes.json"), "utf8")).routes;
const events = JSON.parse(readFileSync(join(contracts, "events/events.json"), "utf8"));
const RECORD = process.env.RECORD_FIXTURES === "1";
// Paths on Windows differ from the recordings (made on macOS and Linux), so only the shapes are checked there.
const COMPARE = process.platform !== "win32";

let base = "";
let homeRoot = "";
let close: () => Promise<void>;
let harness: Harness;

before(async () => {
  // No network: provider model lists, usage meters and the like must not change the recordings.
  const realFetch = globalThis.fetch;
  globalThis.fetch = ((input: any, init?: any) => {
    const url = String(input instanceof Request ? input.url : input);
    if (!url.startsWith("http://127.0.0.1:")) return Promise.reject(new Error("offline in contract tests"));
    return realFetch(input, init);
  }) as typeof fetch;
  homeRoot = mkdtempSync(join(tmpdir(), "syph-contract-"));
  seedDemoHome(homeRoot);
  const h = await new Harness(homeRoot).init({ mcp: false, scheduler: false });
  harness = h;
  const server = createApp(h, { phonePort: 0 });
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", () => r()));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  close = async () => {
    await h.close();
    server.close();
  };
});
after(() => close?.());

/** Removes what differs between machines and runs: the data folder's path, times, addresses, random ids. */
function normalize(value: unknown): unknown {
  let text = JSON.stringify(value);
  const escaped = JSON.stringify(homeRoot).slice(1, -1);
  text = text.split(escaped).join("/Users/demo/.syph");
  const out = JSON.parse(text, (key, v) => {
    if (typeof v !== "string") return v;
    if (key === "syncedAt" || key === "exportedAt" || key === "time") return "2026-12-01T00:00:00.000Z";
    if (key === "computer") return "Demo Mac";
    // The shell depends on the machine (zsh on a Mac, bash or sh on Linux, cmd on Windows); the fixture says "sh".
    if (key === "shell" && typeof v === "string") return "sh";
    if (/^lnk_\w+$/.test(v)) return "lnk_demo";
    if (/^plk_\w+$/.test(v)) return "plk_demo";
    return v;
  });
  const scrub = (o: any) => {
    if (o && typeof o === "object" && !Array.isArray(o)) {
      if ("urls" in o && Array.isArray(o.urls)) o.urls = [];
      if ("port" in o && typeof o.port === "number") o.port = 7338;
      for (const v of Object.values(o)) scrub(v);
    } else if (Array.isArray(o)) o.forEach(scrub);
  };
  scrub(out);
  return out;
}

for (const r of routes) {
  test(`contract: GET ${r.get} → ${r.array ? `[${r.schema}]` : r.schema}`, async () => {
    const res = await fetch(base + r.get);
    const body = await res.json();
    assert.equal(res.status, 200, `${r.get} answered ${res.status}: ${JSON.stringify(body)}`);
    const schema = r.array ? { type: "array", items: { $ref: `#/$defs/${r.schema}` } } : { $ref: `#/$defs/${r.schema}` };
    const errors = validate(body, schema, schemas.$defs);
    assert.deepEqual(errors, [], `${r.get} doesn't match contracts/api/schemas.json (${r.schema}):\n${errors.join("\n")}`);

    const file = join(contracts, "fixtures/api", `${r.name}.json`);
    const got = normalize(body);
    if (RECORD || !existsSync(file)) {
      mkdirSync(dirname(file), { recursive: true });
      writeFileSync(file, JSON.stringify(got, null, 2) + "\n");
    } else if (COMPARE) {
      const want = JSON.parse(readFileSync(file, "utf8"));
      assert.deepEqual(got, want, `${r.get} changed from contracts/fixtures/api/${r.name}.json. If the change is intended and additive, run: npm run fixtures`);
    }
    // Recorded fixtures must match the schema too (the Swift tests decode them).
    assert.deepEqual(validate(JSON.parse(readFileSync(file, "utf8")), schema, schemas.$defs), []);
  });
}

test("contract: a chat run streams only known events, each with its documented shape", async () => {
  registerMockModel("contract", async (req) => {
    req.onToken?.("Hello from the demo.");
    return { content: "Hello from the demo.", toolCalls: [], promptTokens: 10, completionTokens: 4, costUsd: 0 };
  });
  const chat = store.createChat(harness.home, { title: "Contract", model: "mock:contract" });
  const got: any[] = [];
  await harness.chat(chat.id, "Say hello", { model: "mock:contract", emit: (e) => got.push(JSON.parse(JSON.stringify(e))) });
  assert.ok(got.some((e) => e.type === "token"), "the stream carries tokens");
  assert.ok(got.some((e) => e.type === "run_end"), "the stream ends with run_end");
  for (const e of got) {
    assert.ok(events.types.includes(e.type), `event type ${e.type} isn't listed in contracts/events/events.json`);
    assert.deepEqual(validate(e, { $ref: "#/$defs/AgentEvent" }, schemas.$defs), [], `event ${e.type}`);
  }
  const saved = store.getChat(harness.home, chat.id);
  assert.equal(saved?.turns.at(-1)?.content, "Hello from the demo.");
});

test("contract: a chat handed off to another computer refuses new messages here", async () => {
  const bundle: any = await (await fetch(`${base}/api/link/export?chatId=${DEMO.question}`)).json();
  const off = await fetch(`${base}/api/link/handed-off`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ linkId: bundle.linkId, to: "MacBook" }) });
  assert.equal(off.status, 200);
  const send = await fetch(`${base}/api/chats/${DEMO.question}/messages`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ text: "hi" }) });
  assert.equal(send.status, 409);
  assert.match(((await send.json()) as any).error, /continues on MacBook/);
  const back = await fetch(`${base}/api/link/reclaim`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ chatId: DEMO.question }) });
  assert.equal(back.status, 200);
  const chat: any = await (await fetch(`${base}/api/chats/${DEMO.question}`)).json();
  assert.equal(chat.link.state, "active");
});

test("contract: the Windows and Mac browsers run the same inspect script, and the shell messages are listed", () => {
  const main = readFileSync(join(root, "desktop/main.cjs"), "utf8").replace(/\r\n/g, "\n");
  const inWindows = main.match(/const INSPECT_JS = `([\s\S]*?)`;/)![1].replace(/\\\\/g, "\\").trim();
  const shared = readFileSync(join(contracts, "shell/inspect.js"), "utf8").replace(/\r\n/g, "\n").replace(/^\/\/.*\n/gm, "").trim();
  assert.equal(inWindows, shared, "desktop/main.cjs INSPECT_JS and contracts/shell/inspect.js differ");
  const messages = JSON.parse(readFileSync(join(contracts, "shell/messages.json"), "utf8"));
  const shell = readFileSync(join(root, "server/src/shell.ts"), "utf8") + readFileSync(join(root, "server/src/server.ts"), "utf8");
  for (const type of [...Object.keys(messages.toShell), ...Object.keys(messages.fromShell)]) assert.ok(shell.includes(`"${type}"`) || type === "syph:open" || type === "syph:reveal", `${type} isn't used by the engine`);
  const actions = readFileSync(join(root, "core/src/browser.ts"), "utf8").match(/action: ([^;]+);/)![1].match(/"(\w+)"/g)!.map((a) => a.slice(1, -1));
  assert.deepEqual(actions, messages.browser.actions);
});
