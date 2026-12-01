// Cost per verified task: what a finished, checked piece of work costs, not what a step costs.
// Two halves:
// - summarizeTrace reads any run's trace (including a failed one) and says where the tokens went;
// - runCostEval runs the report cases in evals/cost and divides the spend by the runs whose
//   checks all passed. A change that saves tokens but fails more checks shows up as a worse number.
import { existsSync, readdirSync, readFileSync, rmSync, statSync } from "node:fs";
import { join } from "node:path";
import { contextBudget } from "../context.ts";
import { DEFAULTS_DIR, type Home } from "../home.ts";
import { listRuns, readTrace } from "../trace.ts";
import type { EvalCase } from "../types.ts";
import { id, now, readJson, writeJson } from "../util.ts";
import { runCaseOnce, scoreCheck } from "./index.ts";

type Ev = Record<string, any>;

export interface TraceCost {
  runId?: string;
  model?: string;
  input?: string;
  status?: string;
  stopReason?: string;
  steps: number;
  promptTokens: number;
  completionTokens: number;
  cachedTokens: number;
  costUsd: number;
  /** Largest prompt one step sent. */
  peakContext: number;
  avgContext: number;
  toolCalls: number;
  toolErrors: number;
  /** Characters of tool output that went into the context. */
  toolResultChars: number;
  /** Tools by the characters their results added, largest first. */
  heaviestTools: { name: string; chars: number; calls: number }[];
  trims: number;
  /** All done-when checks passed (undefined: the run had none). */
  verified?: boolean;
  /** Prompt tokens the same steps would have sent with each step capped at `budget` (a rough projection, not a measurement). */
  projected?: { budget: number; promptTokens: number };
}

export function readTraceFile(path: string): Ev[] {
  return readFileSync(path, "utf8")
    .split("\n")
    .filter(Boolean)
    .flatMap((l) => {
      try {
        return [JSON.parse(l)];
      } catch {
        return [];
      }
    });
}

/** Where a run's tokens went, from its trace events. */
export function summarizeTrace(events: Ev[], budget?: number): TraceCost {
  const meta = events.find((e) => e.type === "meta") ?? {};
  const end = [...events].reverse().find((e) => e.type === "run_end");
  const summary = events.find((e) => e.type === "summary");
  const steps = events.filter((e) => e.type === "step");
  const status = events.filter((e) => e.type === "status");
  const results = events.filter((e) => e.type === "tool_result");
  const contexts = status.map((e) => Number(e.contextTokens) || 0);
  const tools = new Map<string, { chars: number; calls: number }>();
  for (const r of results) {
    const t = tools.get(r.name) ?? { chars: 0, calls: 0 };
    t.chars += String(r.result ?? "").length;
    t.calls++;
    tools.set(r.name, t);
  }
  const checks = [...events].reverse().find((e) => e.type === "checks")?.checks as { status: string }[] | undefined;
  const sum = (xs: Ev[], f: (e: Ev) => number) => xs.reduce((n, e) => n + (f(e) || 0), 0);
  const promptTokens = steps.length ? sum(steps, (e) => e.usage?.promptTokens) : Number(summary?.promptTokens ?? end?.usage?.promptTokens ?? 0);
  return {
    runId: meta.runId ?? summary?.runId,
    model: meta.model,
    input: typeof meta.input === "string" ? meta.input.slice(0, 200) : undefined,
    status: end?.status ?? summary?.status,
    stopReason: end?.stopReason,
    steps: steps.length,
    promptTokens,
    completionTokens: steps.length ? sum(steps, (e) => e.usage?.completionTokens) : Number(summary?.completionTokens ?? 0),
    cachedTokens: sum(status, (e) => e.cachedTokens),
    costUsd: steps.length ? sum(steps, (e) => e.usage?.costUsd) : Number(summary?.costUsd ?? 0),
    peakContext: contexts.length ? Math.max(...contexts) : 0,
    avgContext: contexts.length ? Math.round(contexts.reduce((a, b) => a + b, 0) / contexts.length) : 0,
    toolCalls: results.length,
    toolErrors: results.filter((r) => r.ok === false).length,
    toolResultChars: [...tools.values()].reduce((n, t) => n + t.chars, 0),
    heaviestTools: [...tools.entries()].map(([name, t]) => ({ name, ...t })).sort((a, b) => b.chars - a.chars).slice(0, 5),
    trims: events.filter((e) => e.type === "note" && /^Trimmed/.test(String(e.text ?? ""))).length,
    verified: checks?.length ? checks.every((c) => c.status === "pass") : undefined,
    ...(budget && contexts.length ? { projected: { budget, promptTokens: contexts.reduce((n, c) => n + Math.min(c, budget), 0) } } : {}),
  };
}

const k = (n: number) => (n >= 1e6 ? `${(n / 1e6).toFixed(2)}M` : n >= 1e3 ? `${Math.round(n / 1e3)}K` : String(Math.round(n)));

export function formatTraceCost(t: TraceCost): string {
  const lines = [
    `Run ${t.runId ?? "?"} (${t.model ?? "?"}) ${t.status ?? ""}${t.stopReason && t.stopReason !== "done" ? `, stopped: ${t.stopReason}` : ""}`,
    t.input ? `  Request: ${t.input.replace(/\s+/g, " ").slice(0, 120)}` : "",
    `  ${t.steps} steps, ${t.toolCalls} tool calls (${t.toolErrors} failed), ${t.trims} trims`,
    `  Prompt ${k(t.promptTokens)} tokens (${k(t.cachedTokens)} cached), output ${k(t.completionTokens)}, $${t.costUsd.toFixed(4)}`,
    `  Context per step: average ${k(t.avgContext)}, peak ${k(t.peakContext)}`,
    t.heaviestTools.length ? `  Heaviest tool output: ${t.heaviestTools.map((h) => `${h.name} ${k(h.chars)} chars/${h.calls} calls`).join(", ")}` : "",
    t.verified !== undefined ? `  Done-when checks: ${t.verified ? "all passed" : "failed"}` : "",
    t.projected ? `  Projection, not a measurement: the same steps capped at ${k(t.projected.budget)} context would send about ${k(t.projected.promptTokens)} prompt tokens (${t.promptTokens ? (t.promptTokens / Math.max(1, t.projected.promptTokens)).toFixed(1) : "?"}x less).` : "",
  ];
  return lines.filter(Boolean).join("\n");
}

/**
 * Summarise traces given as files, folders of traces, or run ids from this home. A folder is
 * searched for .jsonl traces (one level of date folders deep), largest prompt first.
 */
export function traceCosts(home: Home, targets: string[], budget = 128_000): TraceCost[] {
  const files: string[] = [];
  const addDir = (dir: string, depth: number) => {
    for (const name of readdirSync(dir)) {
      const p = join(dir, name);
      if (statSync(p).isDirectory()) depth > 0 && addDir(p, depth - 1);
      else if (name.endsWith(".jsonl") && name.startsWith("run_")) files.push(p);
    }
  };
  const out: TraceCost[] = [];
  for (const t of targets) {
    if (existsSync(t) && statSync(t).isDirectory()) addDir(t, 1);
    else if (existsSync(t)) files.push(t);
    else if (t === "latest") {
      const r = listRuns(home).filter((r) => r.kind === "chat" || r.kind === "task").at(-1);
      if (r) out.push(summarizeTrace(readTrace(home, r.runId), budget));
    } else out.push(summarizeTrace(readTrace(home, t), budget));
  }
  for (const f of files) out.push(summarizeTrace(readTraceFile(f), budget));
  return out.filter((t) => t.steps || t.promptTokens).sort((a, b) => b.promptTokens - a.promptTokens);
}

// ---------- The cost eval ----------

export function listCostCases(home: Home): EvalCase[] {
  const dir = existsSync(home.path("evals/cost")) ? home.path("evals/cost") : join(DEFAULTS_DIR, "evals/cost");
  if (!existsSync(dir)) return [];
  return readdirSync(dir)
    .filter((f) => f.endsWith(".json"))
    .map((f) => readJson<EvalCase | null>(join(dir, f), null))
    .filter((c): c is EvalCase => !!c && !!c.input && Array.isArray(c.checks));
}

export interface CostRun {
  caseId: string;
  verified: boolean;
  costUsd: number;
  promptTokens: number;
  completionTokens: number;
  cachedTokens: number;
  steps: number;
  peakContext: number;
  stopReason?: string;
  notes: string[];
  runId: string;
}

export interface CostEvalSummary {
  id: string;
  model: string;
  startedAt: string;
  /** The settings that shape cost, so two results can be compared fairly. */
  settings: { contextBudget: number; spillChars: number };
  runs: CostRun[];
  verified: number;
  totalCostUsd: number;
  totalPromptTokens: number;
  /** Spend divided by verified runs: null when none passed. */
  costPerVerifiedTask: number | null;
  promptTokensPerVerifiedTask: number | null;
}

/** Run each cost case `samples` times and report the cost per run whose checks all passed. */
export async function runCostEval(home: Home, model: string, opts: { samples?: number; caseIds?: string[]; record?: boolean; onRun?: (r: CostRun) => void } = {}): Promise<CostEvalSummary> {
  const cases = listCostCases(home).filter((c) => !opts.caseIds?.length || opts.caseIds.includes(c.id));
  const runs: CostRun[] = [];
  for (const c of cases) {
    for (let i = 0; i < (opts.samples ?? 1); i++) {
      const out = await runCaseOnce(home, model, c);
      const scores = await Promise.all(c.checks.map((ch) => scoreCheck(home, ch, c, out).catch((e) => ({ score: 0, note: `check error: ${(e as Error).message}` }))));
      rmSync(out.workspace, { recursive: true, force: true });
      const t = summarizeTrace(readTrace(home, out.runId));
      const r: CostRun = {
        caseId: c.id,
        verified: scores.every((s) => s.score >= 1),
        costUsd: out.costUsd,
        promptTokens: out.promptTokens,
        completionTokens: out.completionTokens,
        cachedTokens: out.cachedTokens,
        steps: t.steps,
        peakContext: t.peakContext,
        stopReason: out.stopReason,
        notes: scores.map((s) => s.note).filter(Boolean),
        runId: out.runId,
      };
      runs.push(r);
      opts.onRun?.(r);
    }
  }
  const verified = runs.filter((r) => r.verified).length;
  const totalCostUsd = runs.reduce((n, r) => n + r.costUsd, 0);
  const totalPromptTokens = runs.reduce((n, r) => n + r.promptTokens, 0);
  const summary: CostEvalSummary = {
    id: id("ce_"),
    model,
    startedAt: now(),
    settings: { contextBudget: contextBudget(home, model), spillChars: home.config().agent.spillChars ?? 12_000 },
    runs,
    verified,
    totalCostUsd,
    totalPromptTokens,
    costPerVerifiedTask: verified ? totalCostUsd / verified : null,
    promptTokensPerVerifiedTask: verified ? Math.round(totalPromptTokens / verified) : null,
  };
  if (opts.record !== false) writeJson(home.path("evals/cost-results", `${summary.startedAt.replace(/[:.]/g, "-")}_${summary.id}.json`), summary);
  return summary;
}

export function costHistory(home: Home): CostEvalSummary[] {
  const dir = home.path("evals/cost-results");
  if (!existsSync(dir)) return [];
  return readdirSync(dir)
    .filter((f) => f.endsWith(".json"))
    .sort()
    .map((f) => readJson<CostEvalSummary | null>(join(dir, f), null))
    .filter((r): r is CostEvalSummary => !!r);
}

export function formatCostEval(s: CostEvalSummary, previous?: CostEvalSummary): string {
  const per = (v: number | null, f: (n: number) => string) => (v === null ? "n/a (nothing verified)" : f(v));
  const lines = [
    `Cost eval ${s.model}: ${s.verified}/${s.runs.length} runs verified (context budget ${k(s.settings.contextBudget)}, spill over ${k(s.settings.spillChars)} chars)`,
    ...s.runs.map((r) => `  ${r.verified ? "PASS" : "FAIL"} ${r.caseId}: ${r.steps} steps, prompt ${k(r.promptTokens)} (${k(r.cachedTokens)} cached), peak ${k(r.peakContext)}, $${r.costUsd.toFixed(4)}${r.stopReason && r.stopReason !== "done" ? `, ${r.stopReason}` : ""}${r.notes.length ? ` [${r.notes.join("; ")}]` : ""}`),
    `Cost per verified task: ${per(s.costPerVerifiedTask, (v) => `$${v.toFixed(4)}`)}; prompt tokens per verified task: ${per(s.promptTokensPerVerifiedTask, k)}`,
  ];
  if (previous && previous.model === s.model && previous.promptTokensPerVerifiedTask && s.promptTokensPerVerifiedTask) {
    lines.push(`Previous run (${previous.startedAt.slice(0, 10)}): ${k(previous.promptTokensPerVerifiedTask)} prompt tokens per verified task, ${previous.verified}/${previous.runs.length} verified.`);
  }
  return lines.join("\n");
}
