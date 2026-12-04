// When a run makes real, systemic mistakes, the harness asks the reflector whether a missing
// reusable capability caused them. Most runs need NO change: only high-signal, non-bloated,
// pre-validated fixes ever reach Evolve.
import type { Home } from "../home.ts";
import { complete } from "../providers/llm.ts";
import { listSkills } from "../skills.ts";
import type { Proposal, ProposalKind, Turn } from "../types.ts";
import { extractJson } from "../util.ts";
import { HARNESS_LENS, QUALITY_BAR, SKILL_RULES } from "./engine.ts";
import { createProposal, feedbackForReflector, kindForPath, listProposals } from "./proposals.ts";

const EXTERNAL_TRANSIENT = /^Error:\s*HTTP\s+(401|403|404|408|429|5\d\d)\b|fetch failed|ETIMEDOUT|ECONNRESET/i;

/**
 * Failed calls that count as harness/agent mistakes.
 * Excludes user declines and one-off external HTTP/network blocks (unless the agent repeated the identical call).
 */
export function mistakes(turn: Pick<Turn, "toolCalls">) {
  const all = turn.toolCalls ?? [];
  const callCounts = new Map<string, number>();
  for (const c of all) {
    if (c.ok !== false) continue;
    const key = `${c.name}:${JSON.stringify(c.args ?? {})}`;
    callCounts.set(key, (callCounts.get(key) ?? 0) + 1);
  }
  return all.filter((c) => {
    if (c.ok !== false) return false;
    const res = c.result ?? "";
    if (/^The user declined/.test(res)) return false;
    const key = `${c.name}:${JSON.stringify(c.args ?? {})}`;
    const repeated = (callCounts.get(key) ?? 0) > 1;
    if (!repeated && (c.name === "web_fetch" || c.name === "web_search") && EXTERNAL_TRANSIENT.test(res)) return false;
    return true;
  });
}

export function needsReview(home: Home, turn: Turn): boolean {
  const threshold = home.config().agent.reviewAfterErrors ?? 4;
  if (threshold <= 0 || home.config().killSwitch) return false;
  // Backpressure: don't flood Evolve while earlier reflector proposals haven't been reviewed yet.
  const pendingReflector = listProposals(home).filter((p) => p.status === "pending" && p.source === "reflector").length;
  if (pendingReflector >= 5) return false;

  if (turn.stopReason === "repeated_error" || turn.stopReason === "checks_failed") return true;
  const bad = mistakes(turn);
  if (bad.length < threshold) return false;

  // On long multi-step runs that finished cleanly, a few early exploration errors are normal unless repeated.
  const total = (turn.toolCalls ?? []).length;
  if ((!turn.stopReason || turn.stopReason === "done") && total >= 25 && bad.length / total < 0.15) {
    const keys = new Map<string, number>();
    for (const c of bad) {
      const k = `${c.name}:${JSON.stringify(c.args ?? {})}`;
      keys.set(k, (keys.get(k) ?? 0) + 1);
    }
    const maxRepeat = Math.max(0, ...keys.values());
    if (maxRepeat < 3) return false;
  }
  return true;
}

const REVIEWER = `You review one run of an AI assistant called Syph that hit errors, and decide whether ONE genuinely reusable improvement to Syph's files is warranted.

DEFAULT TO {"none": true, "diagnosis": "..."}! Most runs should NOT produce a proposal. Reply {"none": true} whenever:
- the errors came from external websites (HTTP 403/404/Cloudflare), missing API keys/scopes, missing local programs, or user environment;
- the agent recovered on its own and delivered a good result;
- the issue was specific to this single request's topic, cohort count, word limit, company, or file names;
- your fix would only add generic nagging ("always verify", "create an acceptance matrix/ledger", "write a word-counting script") or bloat an existing skill like plan-and-verify;
- a pending proposal already covers the target file.

Only propose a change when it gives Syph a clear, concise, reusable capability across future unrelated chats:
- a focused domain skill: skills/<kebab-name>/SKILL.md with frontmatter (---\\nname: <name>\\ndescription: <when to use it>\\n---) and concise numbered steps (under 2,500 chars);
- a targeted fix to an existing skill that failed (preserve ALL its existing domain knowledge and endpoints);
- a single crisp rule in prompts/system.md (give the whole file; NEVER list skills or memories there — Syph injects # Skills, # Memory, # Project and # Connectors automatically);
- a profile setting in profiles/<model>.json (e.g. "strategy": "verify").
Never propose extensions/*.ts in post-run auto-review.

Reply with JSON only:
- When no high-value reusable change is needed (most common): {"none": true, "diagnosis": "..."}
- When a high-value reusable change IS warranted: {"diagnosis": "...", "confidence": 0.0-1.0, "question": "see|do|tell", "kind": "skill|prompt|memory|profile", "title": "<clear plain-English title>", "reason": "<plain-English explanation for a non-technical user of what improves and why, 1-2 sentences>", "files": [{"path": "...", "content": "<full file>"}]}`;

export interface ReviewInput {
  model: string;
  runId: string;
  request: string;
  turn: Turn;
}

/** Ask the reflector whether one high-leverage fix is warranted. Returns null when none passes the bar. */
export async function reviewRun(home: Home, input: ReviewInput): Promise<{ proposal: Proposal | null; diagnosis: string }> {
  const calls = (input.turn.toolCalls ?? []).map((c, i) => `${i + 1}. ${c.ok === false ? "FAILED " : ""}${c.name} ${JSON.stringify(c.args ?? {}).slice(0, 400)}\n   → ${(c.result ?? "").replace(/\s+/g, " ").slice(0, c.ok === false ? 600 : 200)}`).join("\n");
  const prompt = home.read("prompts/system.md") ?? "";
  const usedSkills = new Set(
    (input.turn.toolCalls ?? [])
      .filter((c) => c.name === "read_skill" && c.args && typeof (c.args as { name?: unknown }).name === "string")
      .map((c) => String((c.args as { name: string }).name)),
  );
  // Never slice a skill mid-file (which caused the reflector to wipe out the truncated bottom half!).
  // Pass full text for skills <= 12k chars or skills used in this run; summarise huge manuals by metadata.
  const skills = listSkills(home)
    .map((s) => {
      const full = home.read(s.path) ?? "";
      if (full.length <= 12_000 || usedSkills.has(s.name) || usedSkills.has(s.dir)) {
        return `<file path="${s.path}">\n${full}\n</file>`;
      }
      return `<skill-summary path="${s.path}" chars="${full.length}" note="Large curated reference skill — do not rewrite wholesale">${s.name}: ${s.description}</skill-summary>`;
    })
    .join("\n");
  const feedback = feedbackForReflector(home);
  const cfg = home.config();
  const res = await complete(home, {
    model: cfg.defaults.reflectorModel,
    category: "evolve",
    temperature: 0.2,
    jsonMode: true,
    messages: [
      { role: "system", content: `${REVIEWER}\n\n${HARNESS_LENS}\n\n${SKILL_RULES}\n\n${QUALITY_BAR}` },
      {
        role: "user",
        content: [
          `Model: ${input.model}\nRun: ${input.runId}\nStopped because: ${input.turn.stopReason ?? "finished"}`,
          `# Request\n${input.request.slice(0, 4000)}`,
          `# Tool calls (${(input.turn.toolCalls ?? []).length}, ${mistakes(input.turn).length} failed)\n${calls.slice(0, 20_000)}`,
          `# Final answer\n${input.turn.content.slice(0, 2000)}`,
          `# Current system prompt (Syph automatically appends # Project, # Memory, # Skills, and # Connectors below this)\n<file path="prompts/system.md">\n${prompt}\n</file>`,
          skills ? `# Current skills (rewrite an existing skill ONLY if that skill caused the failure, keeping all its valid domain knowledge)\n${skills}` : "",
          feedback,
        ].filter(Boolean).join("\n\n"),
      },
    ],
  });
  const out = extractJson<{ none?: boolean; confidence?: number; diagnosis?: string; question?: string; kind?: ProposalKind; title?: string; reason?: string; files?: { path: string; content: string | null }[] }>(res.content);
  if (!out) return { proposal: null, diagnosis: "The review didn't produce a usable answer." };
  if (out.none || !out.files?.length) return { proposal: null, diagnosis: out.diagnosis ?? "No reusable change to Syph needed." };
  if (typeof out.confidence === "number" && out.confidence < 0.75) {
    return { proposal: null, diagnosis: `${out.diagnosis ?? "Low-confidence suggestion skipped."} (Confidence ${Math.round(out.confidence * 100)}% below 75% quality bar.)` };
  }
  // content null deletes a file; only allowed for skills (e.g. one the fix makes redundant).
  const files = out.files.filter((f) => typeof f?.path === "string" && (typeof f.content === "string" || (f.content === null && /^skills\//.test(f.path) && home.exists(f.path))) && home.isEvolvable(f.path));
  if (!files.length) return { proposal: null, diagnosis: `${out.diagnosis ?? ""} (The suggested change touched files Syph may not edit.)`.trim() };

  // Never dynamically compile/import or propose executable extensions from unattended post-run auto-review.
  for (const f of files) {
    const clean = home.rel(f.path);
    if (clean.startsWith("extensions/")) {
      return { proposal: null, diagnosis: "Discarded extension proposal: unattended post-run review may only propose skills, prompts, memory, or profiles." };
    }
  }

  try {
    const proposal = createProposal(home, {
      kind: out.kind && ["skill", "prompt", "memory", "profile"].includes(out.kind) ? out.kind : kindForPath(files[0].path),
      title: out.title?.slice(0, 120) || "Fix mistakes from a run",
      reason: `${out.diagnosis ? `${out.diagnosis} ` : ""}${out.reason ?? ""} (From a run with ${mistakes(input.turn).length} failed tool calls: ${input.runId}.)`.trim(),
      files,
      source: "reflector",
    });
    return { proposal, diagnosis: out.diagnosis ?? "" };
  } catch (e) {
    return { proposal: null, diagnosis: `Skipped low-quality or duplicate proposal: ${(e as Error).message}` };
  }
}
