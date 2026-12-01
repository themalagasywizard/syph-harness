// Token efficiency on long tasks: a bounded context, no old thinking re-sent, large tool output
// spilled to files, pause and resume on a usage window, and cost per verified task.
import assert from "node:assert/strict";
import { test } from "node:test";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { z } from "zod";
import { contextBudget, dropOldReasoning, historyTokens } from "../src/context.ts";
import { runCostEval, summarizeTrace, formatTraceCost } from "../src/evals/cost.ts";
import { Harness, resetOf } from "../src/harness.ts";
import { store } from "../src/index.ts";
import { runAgent } from "../src/loop.ts";
import { CreditsError } from "../src/providers/client.ts";
import { SPILL_DIR } from "../src/spill.ts";
import { builtinTools } from "../src/tools/builtin.ts";
import { ToolRegistry } from "../src/tools/registry.ts";
import { defineTool, type ToolContext } from "../src/tools/types.ts";
import type { ChatMessage } from "../src/types.ts";
import { call, mock, reply, tempHome } from "./helpers.ts";

const ctxFor = (home: ReturnType<typeof tempHome>): ToolContext => ({ home, workspace: home.path("workspace"), runId: "run_t", approve: async () => false, propose: () => { throw new Error("no"); }, hooks: {} });

const bigTool = defineTool({
  name: "big_output",
  description: "Returns a lot of text.",
  schema: z.object({ n: z.number().default(0) }),
  permission: "auto",
  run: ({ n }) => `START ${n}\n${"filler line\n".repeat(3000)}END ${n}`,
});

test("the context budget caps a big window and falls back to 60% of a small one", () => {
  const home = tempHome();
  assert.ok(contextBudget(home, "mock:main") <= 128_000, "never more than the default cap");
  home.saveConfig({ ...home.config(), agent: { ...home.config().agent, contextBudget: 0 } });
  const off = contextBudget(home, "mock:main");
  home.saveConfig({ ...home.config(), agent: { ...home.config().agent, contextBudget: 5000 } });
  assert.equal(contextBudget(home, "mock:main"), Math.min(5000, off));
});

test("only the latest thinking is re-sent", () => {
  const msgs: ChatMessage[] = [{ role: "user", content: "go" }, ...[1, 2, 3, 4].map((i) => ({ role: "assistant" as const, content: null, reasoning_content: `think ${i}`, tool_calls: [call("list_files", {})] }))];
  const out = dropOldReasoning(msgs, 2);
  assert.deepEqual(out.map((m) => m.reasoning_content), [undefined, undefined, undefined, "think 3", "think 4"]);
  assert.equal(msgs[1].reasoning_content, "think 1", "pure: the input is unchanged");
  assert.equal(dropOldReasoning(out, 2), out, "nothing to drop returns the same list");
});

test("a large tool output is spilled to a file with a preview and the path", async () => {
  const home = tempHome();
  const reg = new ToolRegistry([...builtinTools, bigTool]);
  const r = await reg.execute("big_output", JSON.stringify({ n: 7 }), ctxFor(home));
  assert.equal(r.ok, true);
  assert.ok(r.result.length < 5000, `kept ${r.result.length} chars`);
  assert.match(r.result, /START 7/);
  assert.match(r.result, /END 7/);
  const path = /saved at (\S+\.txt)/.exec(r.result)?.[1];
  assert.ok(path?.startsWith(SPILL_DIR));
  const full = readFileSync(join(home.path("workspace"), path!), "utf8");
  assert.equal(full.length, `START 7\n${"filler line\n".repeat(3000)}END 7`.length);
  // The model can read the spilled file back, and read_file itself is never spilled.
  const back = await reg.execute("read_file", JSON.stringify({ path, startLine: 3001, endLine: 3002 }), ctxFor(home));
  assert.match(back.result, /END 7/);
  // Off switch.
  home.saveConfig({ ...home.config(), agent: { ...home.config().agent, spillChars: 0 } });
  const raw = await reg.execute("big_output", "{}", ctxFor(home));
  assert.ok(raw.result.length > 30_000);
});

test("a long run stays inside the context budget and sends back only recent thinking", async () => {
  const home = tempHome();
  home.saveConfig({ ...home.config(), agent: { ...home.config().agent, contextBudget: 6000 } });
  const reg = new ToolRegistry([bigTool]);
  let i = 0;
  const sent: number[] = [];
  let maxReasoning = 0;
  mock("main", (req) => {
    sent.push(historyTokens(req.messages));
    maxReasoning = Math.max(maxReasoning, req.messages.filter((m) => m.reasoning_content).length);
    return i++ < 12 ? { ...reply("", [call("big_output", { n: i })]), reasoning: `thinking ${i}` } : reply("Done.");
  });
  const r = await runAgent({ home, model: "mock:main", messages: [{ role: "system", content: "sys" }, { role: "user", content: "go" }], tools: reg, ctx: ctxFor(home), maxSteps: 20 });
  assert.equal(r.content, "Done.");
  assert.ok(Math.max(...sent) < 6000 * 1.25, `peak ${Math.max(...sent)}`); // the fresh result can sit on top of the budget for one step
  assert.ok(maxReasoning <= 2, `re-sent ${maxReasoning} thoughts`);
});

test("a usage limit mid-run pauses with the run's work kept", async () => {
  const home = tempHome();
  let n = 0;
  mock("main", () => {
    if (++n === 3) throw new CreditsError("minimax");
    return reply("", [call("list_files", { path: "." })]);
  });
  const r = await runAgent({ home, model: "mock:main", messages: [{ role: "system", content: "sys" }, { role: "user", content: "go" }], tools: new ToolRegistry(builtinTools), ctx: ctxFor(home), maxSteps: 20 });
  assert.equal(r.stopReason, "paused");
  assert.match(r.content, /Paused: the MiniMax usage limit/);
  assert.equal(r.added.filter((m) => m.role === "tool").length, 2, "both finished steps are kept");
});

test("a paused chat keeps the run in its history and the next turn starts from it", async () => {
  const home = tempHome();
  const h = new Harness(home.root);
  await h.init({ scheduler: false });
  let n = 0;
  let seen: ChatMessage[] = [];
  mock("main", (req) => {
    n++;
    if (n === 1) return reply("", [call("write_file", { path: "a.txt", content: "one" })]);
    if (n === 2) throw new CreditsError("minimax");
    seen = req.messages;
    return reply("Finished.");
  });
  const c = store.createChat(h.home, { model: "mock:main" });
  const t = await h.chat(c.id, "make the files", {});
  assert.equal(t.stopReason, "paused");
  assert.equal(t.resumeAt, undefined, "a mock provider never says when it resets");
  const t2 = await h.chat(c.id, "Continue", {});
  assert.equal(t2.content, "Finished.");
  assert.ok(seen.some((m) => m.tool_calls?.some((x) => x.function.name === "write_file")), "the resumed turn sees the earlier run's calls");
  assert.ok(existsSync(join(home.path("workspace"), "a.txt")));
  await h.close();
});

test("the resume time is the reset of the meter that ran out", () => {
  const now = 1_000_000;
  assert.equal(resetOf([], now), undefined);
  const meters = [
    { label: "5-hour window", used: 100, total: 100, unit: "percent" as const, resetsAt: now + 3_600_000 },
    { label: "Weekly", used: 29, total: 100, unit: "percent" as const, resetsAt: now + 5 * 86_400_000 },
  ];
  assert.equal(resetOf(meters, now), now + 3_600_000);
  assert.equal(resetOf([{ ...meters[0], used: 50 }, meters[1]], now), now + 3_600_000, "none reads as used up: the soonest reset");
  assert.equal(resetOf([meters[0], { ...meters[1], used: 100 }], now), now + 5 * 86_400_000, "both used up: wait for the later one");
});

test("a trace summary says where the tokens went", () => {
  const ev = [
    { type: "meta", runId: "run_x", model: "minimax:MiniMax-M3.1", input: "Write the report" },
    { type: "status", step: 1, contextTokens: 300_000, cachedTokens: 100_000 },
    { type: "step", step: 1, usage: { promptTokens: 300_000, completionTokens: 1000, costUsd: 0.1 } },
    { type: "tool_result", name: "web_fetch", ok: true, result: "x".repeat(40_000) },
    { type: "status", step: 2, contextTokens: 500_000, cachedTokens: 0 },
    { type: "step", step: 2, usage: { promptTokens: 500_000, completionTokens: 1000, costUsd: 0.2 } },
    { type: "checks", checks: [{ status: "pass" }, { status: "fail" }] },
    { type: "run_end", status: "ok", stopReason: "checks_failed", usage: {} },
  ];
  const t = summarizeTrace(ev, 128_000);
  assert.equal(t.steps, 2);
  assert.equal(t.promptTokens, 800_000);
  assert.equal(t.peakContext, 500_000);
  assert.equal(t.verified, false);
  assert.equal(t.projected?.promptTokens, 256_000);
  assert.equal(t.heaviestTools[0].name, "web_fetch");
  assert.match(formatTraceCost(t), /Projection, not a measurement/);
});

test("the cost eval divides spend by verified runs", async () => {
  const home = tempHome();
  const brief = JSON.parse(readFileSync(home.path("evals/cost/cost-report-brief.json"), "utf8"));
  assert.ok(brief.maxSteps > 8);
  const report = "## Summary\nRetainers lead.\n\n## Findings\n- €1,450\n- 38%\n- €620\n\n## Sources\n- 01-retainers.md\n- 02-audits.md\n- 03-reports.md\n";
  let step = 0;
  mock("main", (req) => (req.tools?.length && step++ % 2 === 0 ? reply("", [call("write_file", { path: "report.md", content: report })]) : reply("Wrote report.md.")));
  const s = await runCostEval(home, "mock:main", { caseIds: ["cost-report-brief"], samples: 2, record: false });
  assert.equal(s.runs.length, 2);
  assert.equal(s.verified, 2);
  assert.ok(s.costPerVerifiedTask !== null && Math.abs(s.costPerVerifiedTask - s.totalCostUsd / 2) < 1e-12);
  // A run that fails its checks still costs money but doesn't count as done.
  mock("main", (req) => (req.tools?.length && step++ % 2 === 0 ? reply("", [call("write_file", { path: "report.md", content: "## Summary\nNo numbers." })]) : reply("Wrote it.")));
  const bad = await runCostEval(home, "mock:main", { caseIds: ["cost-report-brief"], record: false });
  assert.equal(bad.verified, 0);
  assert.equal(bad.costPerVerifiedTask, null);
});
