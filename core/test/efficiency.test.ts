// Token economy of long runs: a bounded, cache-stable context, pauses that keep the work, and the
// numbers to measure cost per verified task.
import assert from "node:assert/strict";
import { test } from "node:test";
import { existsSync, readFileSync } from "node:fs";
import { historyTokens, stripReasoning, workingBudget } from "../src/context.ts";
import { costReport, formatRunBreakdown, runBreakdown } from "../src/cost.ts";
import { listCases, suiteCases } from "../src/evals/index.ts";
import { Harness } from "../src/harness.ts";
import { store } from "../src/index.ts";
import { findToolsTool, useToolTool } from "../src/longtask.ts";
import { runAgent } from "../src/loop.ts";
import { CreditsError, type CompletionRequest } from "../src/providers/client.ts";
import { builtinTools, spillLong } from "../src/tools/builtin.ts";
import { ToolRegistry } from "../src/tools/registry.ts";
import type { ToolContext } from "../src/tools/types.ts";
import type { ChatMessage } from "../src/types.ts";
import { call, mock, reply, tempHome } from "./helpers.ts";

const ctxFor = (home: ReturnType<typeof tempHome>): ToolContext => ({ home, workspace: home.path("workspace"), runId: "r", approve: async () => false, propose: () => { throw new Error("no"); }, hooks: {} });
const canCall = (req: CompletionRequest) => !!req.tools?.length && req.toolChoice !== "none";
const big = (n: number) => "x".repeat(n);

test("the working budget caps context on big-window models", async () => {
  const home = tempHome();
  const { getProfile } = await import("../src/providers/models.ts");
  const window = getProfile(home, "mock:main").contextWindow;
  assert.equal(workingBudget(home, "mock:main"), Math.min(128_000, Math.floor(window * 0.6)), "the default, never more than 60% of the window");
  home.saveConfig({ agent: { ...home.config().agent, workingBudget: 10_000 } });
  assert.equal(workingBudget(home, "mock:main"), 10_000);
});

test("a long run compacts once past the working budget, then leaves the prefix alone", async () => {
  const home = tempHome();
  home.saveConfig({ agent: { ...home.config().agent, workingBudget: 8_000 } });
  const { writeFileSync } = await import("node:fs");
  writeFileSync(home.path("workspace", "page.txt"), big(6_000));
  const prompts: number[] = [];
  const firstMessages: string[] = [];
  let step = 0;
  mock("main", (req) => {
    prompts.push(historyTokens(req.messages));
    firstMessages.push(JSON.stringify(req.messages.slice(0, 4)));
    if (!canCall(req) || step >= 24) return reply("Done.");
    step++;
    // Each step reads a different range so it isn't a repeated call.
    return reply("", [call("read_file", { path: "page.txt", startLine: 1, endLine: step })]);
  });
  const notes: string[] = [];
  const res = await runAgent({ home, model: "mock:main", messages: [{ role: "system", content: "sys" }, { role: "user", content: "read it all" }], tools: new ToolRegistry(builtinTools), ctx: ctxFor(home), maxSteps: 40, emit: (e) => e.type === "note" && notes.push(e.text) });
  assert.equal(res.content, "Done.");
  const compactions = notes.filter((n) => /^Compacted the context/.test(n)).length;
  assert.ok(compactions >= 1, "it compacted");
  assert.ok(compactions <= 6, `hysteresis: ${compactions} compactions in ${prompts.length} steps`);
  assert.ok(Math.max(...prompts) < 8_000 + 3_000, `context stayed near the budget (peak ${Math.max(...prompts)})`);
  // Between compactions, the start of the conversation is byte-identical from step to step.
  let unchanged = 0;
  for (let i = 1; i < firstMessages.length; i++) if (firstMessages[i] === firstMessages[i - 1]) unchanged++;
  assert.ok(unchanged >= firstMessages.length / 2, `stable prefix on ${unchanged} of ${firstMessages.length - 1} steps`);
});

test("the last step keeps the tool list and only forbids calling it", async () => {
  const home = tempHome();
  const seen: { tools: number; choice?: string }[] = [];
  mock("main", (req) => {
    seen.push({ tools: req.tools?.length ?? 0, choice: req.toolChoice });
    return canCall(req) ? reply("", [call("list_files", { path: ".", depth: seen.length % 6 })]) : reply("Status: listed.");
  });
  const res = await runAgent({ home, model: "mock:main", messages: [{ role: "user", content: "go" }], tools: new ToolRegistry(builtinTools), ctx: ctxFor(home), maxSteps: 2 });
  assert.equal(res.stopReason, "budget");
  const last = seen.at(-1)!;
  assert.equal(last.choice, "none");
  assert.equal(last.tools, seen[0].tools, "same tools as every other step");
});

test("old thinking is dropped from saved history", async () => {
  const home = tempHome();
  const h = await new Harness(home).init({ mcp: false });
  let n = 0;
  mock("main", (req) => (canCall(req) && n++ === 0 ? { ...reply("", [call("list_files", { path: "." })]), reasoning: "long private thinking" } : reply("Listed.")));
  const chat = store.createChat(home, {});
  await h.chat(chat.id, "list my files");
  const saved = store.getChat(home, chat.id)!;
  assert.ok(saved.history.some((m) => m.tool_calls?.length), "the calls are kept");
  assert.ok(!saved.history.some((m) => m.reasoning_content), "their thinking is not");
  assert.deepEqual(stripReasoning([{ role: "assistant", content: "a", reasoning_content: "r" }]), [{ role: "assistant", content: "a" }]);
});

test("a plan window running out mid-run pauses it and keeps the work for the next window", async () => {
  const home = tempHome();
  const h = await new Harness(home).init({ mcp: false });
  let n = 0;
  mock("main", () => {
    n++;
    if (n === 1) return reply("", [call("list_files", { path: "." })]);
    throw new CreditsError("minimax");
  });
  const chat = store.createChat(home, {});
  const turn = await h.chat(chat.id, "write the big report");
  assert.equal(turn.stopReason, "quota");
  assert.match(turn.content, /Paused/);
  const saved = store.getChat(home, chat.id)!;
  assert.ok(saved.history.some((m) => m.tool_calls?.some((c) => c.function.name === "list_files")), "the run's steps are in the history");
  assert.ok(saved.history.some((m) => m.role === "tool"), "with their results");
  await h.close();
});

test("the quota check pauses a run with a handover before the window is empty", async () => {
  const home = tempHome();
  const asked: string[] = [];
  mock("main", (req) => {
    const last = req.messages.at(-1)?.content ?? "";
    asked.push(last);
    return canCall(req) ? reply("", [call("list_files", { path: ".", depth: asked.length % 6 })]) : reply("Handover: listed files; next, write the summary.");
  });
  let checks = 0;
  const res = await runAgent({ home, model: "mock:main", messages: [{ role: "user", content: "go" }], tools: new ToolRegistry(builtinTools), ctx: ctxFor(home), maxSteps: 20, quota: async () => (++checks >= 2 ? "The 5-hour window of the model plan has 2% left." : null) });
  assert.equal(res.stopReason, "quota");
  assert.match(res.content, /Handover/);
  assert.match(asked.at(-1)!, /handover/);
});

test("long command output goes to a file; the model gets the ends, the problems and the path", () => {
  const home = tempHome();
  const lines = Array.from({ length: 2000 }, (_, i) => (i === 1000 ? "! figure 3: label off the canvas" : `line ${i} ok`));
  const out = spillLong(lines.join("\n"), { workspace: home.path("workspace"), runId: "run_x" });
  assert.ok(out.length < 7_000, `${out.length} chars`);
  assert.match(out, /line 0 ok/);
  assert.match(out, /line 1999 ok/);
  assert.match(out, /! figure 3: label off the canvas/);
  const path = /the full output is in (\S+), read parts/.exec(out)?.[1];
  assert.ok(path && existsSync(path) && readFileSync(path, "utf8").includes("line 1000") === false && readFileSync(path, "utf8").includes("! figure 3"));
  assert.equal(spillLong("short", { workspace: home.path("workspace"), runId: "r" }), "short");
});

test("screenshots are dropped once the model has looked at them", async () => {
  const home = tempHome();
  const withImages: number[] = [];
  let step = 0;
  mock("main", (req) => {
    withImages.push(req.messages.filter((m) => m.images?.length).length);
    step++;
    return step < 4 ? reply("", [call("shot", { n: step })]) : reply("Looks fine.");
  });
  const { z } = await import("zod");
  const { defineTool } = await import("../src/tools/types.ts");
  const shot = defineTool({ name: "shot", description: "screenshot", schema: z.object({ n: z.number() }), permission: "auto", run: (_a, ctx) => (ctx.hooks.attachImage?.("data:image/png;base64,AAAA"), "Captured.") });
  await runAgent({ home, model: "mock:main", messages: [{ role: "user", content: "check the page" }], tools: new ToolRegistry([shot]), ctx: ctxFor(home) });
  assert.deepEqual(withImages, [0, 1, 1, 1], "only the newest screenshot is ever sent");
});

test("a step that only follows up on a write thinks less, when effort is set", async () => {
  const home = tempHome();
  home.saveConfig({ defaults: { ...home.config().defaults, effort: "high" } });
  const efforts: (string | undefined)[] = [];
  let step = 0;
  mock("main", (req) => {
    efforts.push(req.effort);
    step++;
    return step === 1 ? reply("", [call("write_file", { path: "a.txt", content: "1" })]) : step === 2 ? reply("", [call("read_file", { path: "a.txt" })]) : reply("Done.");
  });
  await runAgent({ home, model: "mock:main", messages: [{ role: "user", content: "write it" }], tools: new ToolRegistry(builtinTools), ctx: ctxFor(home), category: "chat" });
  assert.deepEqual(efforts, ["high", "low", "high"]);
});

test("with a stable tool list, found tools are called through use_tool and the list never changes", async () => {
  const { z } = await import("zod");
  const { defineTool } = await import("../src/tools/types.ts");
  let wrote = "";
  const write = defineTool({ name: "sheets_write", description: "Write values to a Google Sheet range.", schema: z.object({ range: z.string() }), permission: "auto", run: ({ range }) => ((wrote = range), "Wrote 10 rows.") });
  const reg: ToolRegistry = new ToolRegistry([...builtinTools, findToolsTool((ctx) => reg.hidden(ctx), true), useToolTool((ctx) => reg.hidden(ctx), (n, a, ctx) => reg.execute(n, a, ctx)), write], {}, ["sheets_write"]);
  const home = tempHome();
  const lists: string[] = [];
  let step = 0;
  let found = "";
  mock("main", (req) => {
    lists.push((req.tools ?? []).map((t) => t.function.name).join(","));
    step++;
    if (step === 1) return reply("", [call("find_tools", { query: "sheet write" })]);
    if (step === 2) {
      found = req.messages.at(-1)?.content ?? "";
      return reply("", [call("use_tool", { name: "sheets_write", arguments: { range: "A1:B2" } })]);
    }
    return reply("Done.");
  });
  const ctx = { ...ctxFor(home), loadedTools: new Set<string>() };
  await runAgent({ home, model: "mock:main", messages: [{ role: "user", content: "update the sheet" }], tools: reg, ctx });
  assert.match(found, /sheets_write/);
  assert.match(found, /"range"/, "find_tools shows the parameters");
  assert.equal(wrote, "A1:B2");
  assert.equal(new Set(lists).size, 1, "the same tool list on every step");
  assert.ok(!lists[0].includes("sheets_write"));
});

test("cost per verified task counts only runs whose checks all passed", async () => {
  const home = tempHome();
  const { appendFileSync, mkdirSync } = await import("node:fs");
  mkdirSync(home.path("traces"), { recursive: true });
  const at = new Date().toISOString();
  const run = (o: Record<string, unknown>) => appendFileSync(home.path("traces/index.jsonl"), JSON.stringify({ runId: Math.random().toString(36), kind: "chat", model: "mock:main", strategy: "direct", startedAt: at, status: "ok", completionTokens: 100, costUsd: 0, input: "", output: "", toolErrors: 0, file: "", ...o }) + "\n");
  run({ promptTokens: 1_000_000, cachedTokens: 800_000, checks: { passed: 2, total: 2 }, stopReason: "done", quotaPct: 20 });
  run({ promptTokens: 1_000_000, cachedTokens: 0, stopReason: "quota", quotaPct: 30 });
  run({ promptTokens: 500_000, checks: { passed: 1, total: 2 }, stopReason: "done" });
  const r = costReport(home);
  assert.equal(r.runs, 3);
  assert.equal(r.verified, 1);
  assert.equal(r.perVerified!.promptTokens, 2_500_000);
  assert.equal(r.perVerified!.quotaPct, 50);
  assert.ok(Math.abs(r.cacheHitRate - 0.32) < 1e-9);
});

test("any long tool result goes to a file, except files the model asked to read", async () => {
  const home = tempHome();
  const { defineTool } = await import("../src/tools/types.ts");
  const { z } = await import("zod");
  const page = defineTool({ name: "fetch_page", description: "page", permission: "auto", schema: z.object({}), run: () => "start " + big(40_000) + " end" });
  const reg = new ToolRegistry([page, ...builtinTools]);
  const r = await reg.execute("fetch_page", "{}", ctxFor(home));
  assert.ok(r.ok && r.result.length < 20_000, "spilled");
  assert.match(r.result, /full output is in .*tool-output/);
  assert.match(r.result, /end$/);
  const { writeFileSync } = await import("node:fs");
  writeFileSync(home.path("workspace", "long.txt"), big(20_000));
  const read = await reg.execute("read_file", JSON.stringify({ path: "long.txt" }), ctxFor(home));
  assert.doesNotMatch(read.result, /tool-output/, "read_file sizes its own result");
});

test("cost benchmarks stay out of the normal eval suite", () => {
  const home = tempHome();
  assert.ok(listCases(home).some((c) => c.id === "longtask-report-mini"));
  assert.ok(!suiteCases(home).some((c) => c.id === "longtask-report-mini"));
});

test("a run's breakdown shows where its tokens went", async () => {
  const home = tempHome();
  const { appendFileSync, mkdirSync } = await import("node:fs");
  mkdirSync(home.path("traces/d"), { recursive: true });
  const ev = (o: object) => appendFileSync(home.path("traces/d/r1.jsonl"), JSON.stringify(o) + "\n");
  ev({ type: "status", contextTokens: 10_000 });
  ev({ type: "tool_result", name: "web_fetch", ok: true, result: big(8_000) });
  ev({ type: "tool_result", name: "shell", ok: false, result: "Error: x" });
  ev({ type: "status", contextTokens: 14_000 });
  appendFileSync(home.path("traces/index.jsonl"), JSON.stringify({ runId: "r1", kind: "chat", model: "mock:main", strategy: "direct", startedAt: new Date().toISOString(), status: "ok", promptTokens: 24_000, cachedTokens: 12_000, completionTokens: 100, costUsd: 0, input: "", output: "", toolErrors: 1, file: "traces/d/r1.jsonl", steps: 2, peakContext: 14_000 }) + "\n");
  const b = runBreakdown(home, "latest")!;
  assert.deepEqual(b.contextBySteps, [10_000, 14_000]);
  assert.equal(b.tools[0].name, "web_fetch");
  assert.equal(b.tools[0].resultTokens, 2_000);
  assert.equal(b.tools[1].errors, 1);
  assert.match(formatRunBreakdown(b), /50% cached.*average 12K, peak 14K/s);
});

test("legacy default.json 32k window never shrinks MiniMax-M4 or provider windows, and tool ergonomics avoid wasted retries", async () => {
  const home = tempHome();
  const { mkdirSync, writeFileSync } = await import("node:fs");
  const { getProfile } = await import("../src/providers/models.ts");
  const { scopeViolation } = await import("../src/scope.ts");
  const { noteProgressTool } = await import("../src/longtask.ts");
  const { verify } = await import("../src/strategies/index.ts");
  const { z } = await import("zod");
  const { defineTool } = await import("../src/tools/types.ts");

  // Simulate an existing ~/.syph home that still has the old 32k profiles/default.json on disk.
  home.write("profiles/default.json", JSON.stringify({ id: "default", contextWindow: 32000, nativeTools: true, strategy: "direct", fewShot: 0, temperature: 0.3 }));
  assert.equal(getProfile(home, "minimax:MiniMax-M4").contextWindow, 1_000_000);
  assert.equal(workingBudget(home, "minimax:MiniMax-M4"), 128_000);
  assert.equal(getProfile(home, "chatgpt:gpt-6.2-sol").contextWindow, 500_000);
  assert.equal(getProfile(home, "chatgpt:gpt-6.1-sol").contextWindow, 272_000);
  assert.equal(getProfile(home, "openrouter:some/new-model").contextWindow, 128_000);

  // search_files skips .next/.netlify build artifacts and auto-falls back to regex on pipe patterns.
  mkdirSync(home.path("workspace", ".next"), { recursive: true });
  mkdirSync(home.path("workspace", "src"), { recursive: true });
  writeFileSync(home.path("workspace", ".next", "bundle.js"), "catalogueStoreName = 1;\n");
  writeFileSync(home.path("workspace", "src", "runtime.ts"), "export function isProductionCatalogue() { return true; }\n");
  const reg = new ToolRegistry(builtinTools);
  const searchRes = await reg.execute("search_files", JSON.stringify({ pattern: "catalogueStoreName|isProductionCatalogue", path: "." }), ctxFor(home));
  assert.equal(searchRes.ok, true);
  assert.match(searchRes.result, /src\/runtime\.ts:1:/);
  assert.doesNotMatch(searchRes.result, /\.next/);

  // Coerce numeric/boolean string primitives passed via use_tool / tool calls.
  let seenLimit: unknown;
  let seenFlag: unknown;
  const listDeploys = defineTool({
    name: "netlify_list_deploys",
    description: "List deploys",
    permission: "auto",
    schema: z.object({ limit: z.number().int(), prodOnly: z.boolean().optional() }),
    run: ({ limit, prodOnly }) => {
      seenLimit = limit;
      seenFlag = prodOnly;
      return "ok";
    },
  });
  const reg2: ToolRegistry = new ToolRegistry([...builtinTools, useToolTool((ctx) => reg2.hidden(ctx), (n, a, ctx) => reg2.execute(n, a, ctx)), listDeploys], {}, ["netlify_list_deploys"]);
  const callRes = await reg2.execute("use_tool", JSON.stringify({ name: "netlify_list_deploys", arguments: { limit: "5", prodOnly: "true" } }), { ...ctxFor(home), loadedTools: new Set() });
  assert.equal(callRes.ok, true, callRes.result);
  assert.equal(seenLimit, 5);
  assert.equal(seenFlag, true);

  // note_progress clips >300 char notes instead of throwing a Zod error, and .syph-tmp is allowed in scoped tasks.
  let savedNote = "";
  const reg3 = new ToolRegistry([noteProgressTool]);
  const noteRes = await reg3.execute("note_progress", JSON.stringify({ dead_end: "x".repeat(450) }), {
    ...ctxFor(home),
    hooks: { progress: (e) => ((savedNote = e.deadEnd ?? ""), "Saved to progress.") },
  });
  assert.equal(noteRes.ok, true, noteRes.result);
  assert.equal(savedNote.length, 400);

  const contract = { goal: "fix", scope: ["src/**"], never: [".env"], doneWhen: [], updatedAt: "" };
  assert.equal(scopeViolation(contract, ".syph-tmp/probe.mjs"), null);
  assert.match(scopeViolation(contract, "other/file.ts")!, /outside this task's scope/);

  // verify strategy skips blind post-run critique when a run already executed >10 tool calls.
  let stepCount = 0;
  let critiqued = false;
  mock("heavy", (req) => {
    if (req.messages[0]?.content?.includes("check an assistant's answer")) {
      critiqued = true;
      return reply('{"ok": false, "issues": ["false alarm"], "confidence": 0.9}');
    }
    stepCount++;
    return stepCount <= 11 ? reply("", [call("list_files", { path: ".", depth: stepCount % 5 })]) : reply("Completed 11 tool calls.");
  });
  const vRes = await verify.run({ home, model: "mock:heavy", request: "do 11 steps", messages: [{ role: "user", content: "do 11 steps" }], tools: reg, ctx: ctxFor(home) });
  assert.equal(vRes.content, "Completed 11 tool calls.");
  assert.equal(critiqued, false);
});

// Type-only use, so the import of ChatMessage stays meaningful for readers of the helpers above.
export type _M = ChatMessage;
