// Cost per verified task: what runs spent, divided by the runs whose done-when checks all passed.
// A run that ends without green checks counts its cost but not its task. Read from traces/index.jsonl.
import type { Home } from "./home.ts";
import { listRuns, readTrace, type RunSummary } from "./trace.ts";

export interface CostReport {
  since: string;
  runs: number;
  /** Runs whose done-when checks ran and all passed, and that ended normally. */
  verified: number;
  promptTokens: number;
  cachedTokens: number;
  completionTokens: number;
  costUsd: number;
  /** Cached share of prompt tokens, 0..1. */
  cacheHitRate: number;
  /** Percent points of the provider plan's 5-hour window, summed over runs that reported it. */
  quotaPct: number;
  steps: number;
  peakContext: number;
  perVerified: { promptTokens: number; completionTokens: number; costUsd: number; quotaPct: number } | null;
  byModel: { model: string; runs: number; verified: number; promptTokens: number; cacheHitRate: number }[];
}

export const isVerified = (r: RunSummary) => r.status === "ok" && (r.stopReason ?? "done") === "done" && !!r.checks && r.checks.total > 0 && r.checks.passed === r.checks.total;

/**
 * Chat and task runs since a date (ISO, default: the last 7 days), optionally for one model. A run
 * paused by a used-up plan window and its continuation are separate runs: their cost adds up
 * toward the one task the continuation verifies.
 */
export function costReport(home: Home, opts: { since?: string; model?: string } = {}): CostReport {
  const since = opts.since ?? new Date(Date.now() - 7 * 86_400_000).toISOString();
  const runs = listRuns(home).filter((r) => (r.kind === "chat" || r.kind === "task") && r.startedAt >= since && (!opts.model || r.model === opts.model));
  const sum = (f: (r: RunSummary) => number | undefined, rs = runs) => rs.reduce((n, r) => n + (f(r) ?? 0), 0);
  const verified = runs.filter(isVerified).length;
  const promptTokens = sum((r) => r.promptTokens);
  const cachedTokens = sum((r) => r.cachedTokens);
  const completionTokens = sum((r) => r.completionTokens);
  const costUsd = sum((r) => r.costUsd);
  const quotaPct = sum((r) => r.quotaPct);
  const models = [...new Set(runs.map((r) => r.model))];
  return {
    since,
    runs: runs.length,
    verified,
    promptTokens,
    cachedTokens,
    completionTokens,
    costUsd,
    cacheHitRate: promptTokens ? cachedTokens / promptTokens : 0,
    quotaPct,
    steps: sum((r) => r.steps),
    peakContext: Math.max(0, ...runs.map((r) => r.peakContext ?? 0)),
    perVerified: verified ? { promptTokens: promptTokens / verified, completionTokens: completionTokens / verified, costUsd: costUsd / verified, quotaPct: quotaPct / verified } : null,
    byModel: models.map((model) => {
      const rs = runs.filter((r) => r.model === model);
      const p = sum((r) => r.promptTokens, rs);
      return { model, runs: rs.length, verified: rs.filter(isVerified).length, promptTokens: p, cacheHitRate: p ? sum((r) => r.cachedTokens, rs) / p : 0 };
    }),
  };
}

/** The report as a few lines of text (CLI). */
export function formatCostReport(r: CostReport): string {
  const k = (n: number) => (n >= 1e6 ? `${(n / 1e6).toFixed(1)}M` : n >= 1e3 ? `${Math.round(n / 1e3)}K` : String(Math.round(n)));
  const lines = [
    `Since ${r.since.slice(0, 10)}: ${r.runs} runs, ${r.verified} verified (all done-when checks passed).`,
    `Prompt tokens ${k(r.promptTokens)} (${Math.round(r.cacheHitRate * 100)}% cached), output ${k(r.completionTokens)}, $${r.costUsd.toFixed(2)}${r.quotaPct ? `, ${r.quotaPct.toFixed(1)}% of plan windows` : ""}. Peak context ${k(r.peakContext)}.`,
    r.perVerified
      ? `Per verified task: ${k(r.perVerified.promptTokens)} prompt tokens, ${k(r.perVerified.completionTokens)} output, $${r.perVerified.costUsd.toFixed(3)}${r.perVerified.quotaPct ? `, ${r.perVerified.quotaPct.toFixed(1)}% of a plan window` : ""}.`
      : "No verified tasks yet: give long tasks a contract with done-when commands.",
    ...r.byModel.map((m) => `  ${m.model}: ${m.runs} runs, ${m.verified} verified, ${k(m.promptTokens)} prompt tokens, ${Math.round(m.cacheHitRate * 100)}% cached`),
  ];
  return lines.join("\n");
}

export interface RunBreakdown {
  run: RunSummary;
  /** Per tool: calls, failed calls and the tokens its results added (about 4 characters a token). */
  tools: { name: string; calls: number; errors: number; resultTokens: number }[];
  /** Prompt size of each step, in tokens, as the provider counted it. */
  contextBySteps: number[];
}

/** Where one run's tokens went (`syph cost --run <id|latest>`). Null when the run isn't found. */
export function runBreakdown(home: Home, runId: string): RunBreakdown | null {
  const runs = listRuns(home).filter((r) => r.kind === "chat" || r.kind === "task");
  const run = runId === "latest" ? runs.at(-1) : runs.find((r) => r.runId === runId);
  if (!run) return null;
  const tools = new Map<string, { name: string; calls: number; errors: number; resultTokens: number }>();
  const contextBySteps: number[] = [];
  for (const e of readTrace(home, run.runId) as any[]) {
    if (e.type === "tool_result") {
      const t = tools.get(e.name) ?? { name: e.name, calls: 0, errors: 0, resultTokens: 0 };
      t.calls++;
      if (!e.ok) t.errors++;
      t.resultTokens += Math.ceil(String(e.result ?? "").length / 4);
      tools.set(e.name, t);
    }
    if (e.type === "status") contextBySteps.push(Number(e.contextTokens) || 0);
  }
  return { run, tools: [...tools.values()].sort((a, b) => b.resultTokens - a.resultTokens), contextBySteps };
}

export function formatRunBreakdown(b: RunBreakdown): string {
  const k = (n: number) => (n >= 1e3 ? `${Math.round(n / 1e3)}K` : String(Math.round(n)));
  const r = b.run;
  const steps = b.contextBySteps;
  const avg = steps.length ? steps.reduce((a, n) => a + n, 0) / steps.length : 0;
  return [
    `${r.runId} (${r.model}, ${r.startedAt.slice(0, 16).replace("T", " ")}): ${r.stopReason ?? r.status}, ${isVerified(r) ? "verified" : "not verified"}.`,
    `${r.steps ?? steps.length} steps, ${k(r.promptTokens)} prompt tokens (${r.promptTokens ? Math.round(((r.cachedTokens ?? 0) / r.promptTokens) * 100) : 0}% cached), ${k(r.completionTokens)} output. Context per step: average ${k(avg)}, peak ${k(r.peakContext ?? Math.max(0, ...steps))}, ${r.compactions ?? 0} compactions.`,
    "Tool results (each is re-sent on every later step until compacted):",
    ...b.tools.map((t) => `  ${t.name}: ${t.calls} calls${t.errors ? `, ${t.errors} failed` : ""}, ${k(t.resultTokens)} tokens`),
  ].join("\n");
}
