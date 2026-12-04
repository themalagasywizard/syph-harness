// The improvement loop: find failing cases, ask the reflector for one change, measure it in a
// shadow copy of the home, and keep it only if it wins. Then it waits for the user.
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { corePromptPath } from "../context.ts";
import { listCases, suiteCases, runSuite, type CaseResult } from "../evals/index.ts";
import { testExtension } from "../extensions.ts";
import type { Home } from "../home.ts";
import { complete } from "../providers/llm.ts";
import { getProfile, profilePath } from "../providers/models.ts";
import { listSkills } from "../skills.ts";
import type { GateResult, Proposal, ProposalKind } from "../types.ts";
import { extractJson, mean, stdErr } from "../util.ts";
import { acceptProposal, applyChanges, createProposal, feedbackForReflector, kindForPath, save } from "./proposals.ts";

export type Log = (msg: string) => void;

/**
 * Asked of every failure before a prompt rewrite: most "model" failures are missing harness parts.
 * Kept in code (not only in prompts/reflector.md, which is copied once) so every home gets it.
 */
export const HARNESS_LENS = `Before you write a change, sort the failure with three questions:
1. Could it see it? Did the information it needed exist in its context or files? (Remember: Syph ALREADY injects # Project, # Memory, # Skills with every active skill's name + description, and # Connectors below prompts/system.md automatically — never list skills or copy memories into prompts/system.md.)
2. Could it do it? Did it have the right tool, and use it? If it guessed instead of calling a tool, or picked the wrong one: a concise skill with the exact steps, or a profile change.
3. Could it tell? Was there anything that would have shown it was wrong? If not: switch the profile's strategy to "verify" (a self-check) or set a "critic" model, or add one concrete verification step that checks the result with a tool (run it, read it back).
Prefer the change that turns a sentence into a mechanism (a step that checks, a profile setting) over adding another "always do X" paragraph or bureaucratic ledger ceremony. Say which question failed in your diagnosis.`;

/** Keeps skills from piling up or getting wiped out by single-task rewrites. */
export const SKILL_RULES = `Skills: if an existing skill covers the exact same job, rewrite THAT file at its existing path (same name) instead of adding a new skill beside it — while preserving all existing domain knowledge, endpoints, and rules that were not at fault. Never hijack general-purpose skills (like plan-and-verify or frontend-design) with single-task or domain-specific rules. Two skills that disagree are worse than none. If your new or rewritten skill makes another one redundant, delete the old one in the same change by listing its path with "content": null. A skill with "active: false" in its frontmatter is switched off; leave it alone unless you mean to turn it back on.`;

/** Strict anti-bloat and quality bar so non-technical users only ever see changes worth accepting. */
export const QUALITY_BAR = `Quality bar (strict):
- Every line added to prompts/system.md or a skill costs tokens and attention on future runs. Never propose filler, generic "be careful / build an acceptance matrix / write a scratch word-counter" bloat, or single-request overfitting.
- Extensions (extensions/*.ts) run on every chat: propose one ONLY for a genuinely reusable, deterministic capability that built-in tools (read_file, edit_file, shell, web_fetch) cannot cleanly do. Extensions must stay strictly inside ctx.workspace and never read .env, secrets, or arbitrary host paths.
- Learn from the user's accepted vs rejected history: accepted changes define the bar for concise, high-leverage improvements.`;

const PASS = 0.8;

/** Score a proposal: run the suite on the current home (baseline) and on a shadow copy with the change applied. */
export async function gate(home: Home, proposal: Proposal, model: string, opts: { baseline?: CaseResult[]; samples?: number; log?: Log } = {}): Promise<GateResult> {
  const log = opts.log ?? (() => {});
  const samples = opts.samples ?? home.config().evolve.samplesPerCase;
  const notes: string[] = [];
  const shadowDir = mkdtempSync(join(tmpdir(), "syph-shadow-"));
  try {
    const shadow = home.cloneTo(shadowDir);
    applyChanges(shadow, proposal.changes, "forward");

    for (const c of proposal.changes.filter((c) => c.path.startsWith("extensions/") && c.after)) {
      const err = await testExtension(shadow, c.path.replace(/^extensions\/|\.ts$/g, ""), c.after!);
      if (err) {
        notes.push(`Extension failed safety or test check: ${err}`);
        return { model, baseline: 0, candidate: 0, delta: 0, stdErr: 0, targetedBaseline: 0, targetedCandidate: 0, regressions: [], heldOutBaseline: 0, heldOutCandidate: 0, passed: false, notes };
      }
    }

    let baseline = opts.baseline;
    if (!baseline) {
      log("Running baseline evals…");
      baseline = (await runSuite(home, model, { samples, record: false })).results;
    }
    log("Running evals with the change applied…");
    const candidate = (await runSuite(shadow, model, { samples, record: false, onProgress: (d, t) => d % 5 === 0 && log(`  ${d}/${t} cases`) })).results;

    const byId = new Map(baseline.map((r) => [r.id, r]));
    const pairs = candidate.filter((r) => byId.has(r.id)).map((r) => ({ id: r.id, b: byId.get(r.id)!.score, c: r.score, held: r.heldOut }));
    const visible = pairs.filter((p) => !p.held);
    const held = pairs.filter((p) => p.held);
    const targeted = pairs.filter((p) => proposal.targetCases?.includes(p.id));
    const deltas = visible.map((p) => p.c - p.b);
    const regressions = visible.filter((p) => p.b >= PASS && p.c < 0.5).map((p) => p.id);
    const result: GateResult = {
      model,
      baseline: mean(visible.map((p) => p.b)),
      candidate: mean(visible.map((p) => p.c)),
      delta: mean(deltas),
      stdErr: stdErr(deltas),
      targetedBaseline: mean(targeted.map((p) => p.b)),
      targetedCandidate: mean(targeted.map((p) => p.c)),
      regressions,
      heldOutBaseline: mean(held.map((p) => p.b)),
      heldOutCandidate: mean(held.map((p) => p.c)),
      passed: false,
      notes,
    };

    const addedChars = proposal.changes.reduce((sum, c) => sum + ((c.after?.length ?? 0) - (c.before?.length ?? 0)), 0);
    const baseTokens = baseline.reduce((sum, r) => sum + (r.promptTokens ?? 0), 0);
    const candTokens = candidate.reduce((sum, r) => sum + (r.promptTokens ?? 0), 0);
    const bloatFailed = addedChars > 2200 && result.delta < 0.05;
    const tokenSpikeFailed = baseTokens > 2000 && candTokens > baseTokens * 1.35 && result.delta < 0.1;

    const targetedOk = !targeted.length || result.targetedCandidate > result.targetedBaseline;
    const overallOk = result.delta > 0;
    const heldOk = !held.length || result.heldOutCandidate >= result.heldOutBaseline - Math.max(0.05, stdErr(held.map((p) => p.c - p.b)));
    if (!targetedOk) notes.push("Targeted cases did not improve.");
    if (!overallOk) notes.push(`Overall score did not rise (${(result.delta * 100).toFixed(1)} pts).`);
    if (regressions.length) notes.push(`Regressed: ${regressions.join(", ")}.`);
    if (!heldOk) notes.push("Held-out cases got worse, which suggests overfitting.");
    if (bloatFailed) notes.push(`Adds +${addedChars} chars of bloat for less than a 5 pt gain.`);
    if (tokenSpikeFailed) notes.push(`Increases prompt token spend by ${Math.round(((candTokens - baseTokens) / baseTokens) * 100)}% without a strong quality gain.`);
    result.passed = targetedOk && overallOk && !regressions.length && heldOk && !bloatFailed && !tokenSpikeFailed;
    return result;
  } finally {
    rmSync(shadowDir, { recursive: true, force: true });
  }
}

/** Everything the reflector may edit, as it stands now. */
function editableSnapshot(home: Home, model: string) {
  const profile = getProfile(home, model);
  const files: { path: string; content: string }[] = [];
  const prompt = corePromptPath(home, profile);
  files.push({ path: prompt, content: home.read(prompt) ?? "" });
  for (const s of listSkills(home)) files.push({ path: s.path, content: home.read(s.path) ?? "" });
  for (const m of home.list("memory")) files.push({ path: m, content: home.read(m) ?? "" });
  files.push({ path: profilePath(model), content: JSON.stringify(profile, null, 2) });
  return files;
}

export interface EvolveResult {
  status: "no_failures" | "proposed" | "no_improvement" | "error";
  proposal?: Proposal;
  baselineScore?: number;
  attempts: number;
  message: string;
}

/**
 * One improvement cycle for `model`. Returns a gated proposal awaiting the user, or explains why
 * none was produced. Failed attempts are kept (status "failed") so the reflector learns from them.
 */
export async function evolveOnce(home: Home, model: string, log: Log = () => {}): Promise<EvolveResult> {
  const cfg = home.config();
  const samples = cfg.evolve.samplesPerCase;
  log(`Baseline: running ${suiteCases(home).length} eval cases on ${model} (${samples} samples each)…`);
  const base = await runSuite(home, model, { samples, onProgress: (d, t) => d % 5 === 0 && log(`  ${d}/${t} cases`) });
  log(`Baseline score ${(base.score * 100).toFixed(1)}% (held-out ${(base.heldOutScore * 100).toFixed(1)}%).`);
  const failing = base.results.filter((r) => !r.heldOut && r.score < PASS).sort((a, b) => a.score - b.score);
  if (!failing.length) return { status: "no_failures", attempts: 0, baselineScore: base.score, message: "Every visible case passes. Add harder cases (rate answers or write cases) to keep improving." };

  const cases = new Map(listCases(home).map((c) => [c.id, c]));
  const failures = failing.slice(0, 6).map((r) => ({ id: r.id, input: cases.get(r.id)?.input, checks: cases.get(r.id)?.checks.map((c) => (c.type === "judge" ? { type: "judge", rubric: c.rubric } : c)), score: r.score, problems: r.notes, answer: r.answers[0]?.slice(0, 1500) }));
  const feedback = feedbackForReflector(home);

  const attemptsNotes: string[] = [];
  for (let attempt = 1; attempt <= cfg.evolve.maxAttempts; attempt++) {
    log(`Reflector attempt ${attempt}/${cfg.evolve.maxAttempts}…`);
    const res = await complete(home, {
      model: cfg.defaults.reflectorModel,
      category: "evolve",
      temperature: 0.3,
      jsonMode: true,
      messages: [
        { role: "system", content: `${home.read("prompts/reflector.md") ?? ""}\n\n${HARNESS_LENS}\n\n${SKILL_RULES}\n\n${QUALITY_BAR}` },
        {
          role: "user",
          content: [
            `Target model being improved: ${model}`,
            `# Editable files (note: # Skills, # Memory, # Project and # Connectors are injected below prompts/system.md automatically)\n${editableSnapshot(home, model).map((f) => `<file path="${f.path}">\n${f.content}\n</file>`).join("\n")}`,
            `# Failing eval cases\n${JSON.stringify(failures, null, 2)}`,
            feedback,
            attemptsNotes.length ? `# Your earlier attempts this cycle failed the gate\n${attemptsNotes.join("\n")}` : "",
          ].filter(Boolean).join("\n\n"),
        },
      ],
    });
    const plan = extractJson<{ diagnosis?: string; kind?: ProposalKind; title?: string; reason?: string; files?: { path: string; content: string | null }[] }>(res.content);
    if (!plan?.files?.length) {
      attemptsNotes.push(`Attempt ${attempt}: reply was not valid JSON with files.`);
      continue;
    }
    // Interface changes are made in chat when the user asks, never by the eval-driven reflector.
    if (plan.files.some((f) => f.path.replace(/^\/+/, "").startsWith("ui/"))) {
      attemptsNotes.push(`Attempt ${attempt}: ui/ files are not editable here.`);
      continue;
    }
    let proposal: Proposal;
    try {
      proposal = createProposal(home, {
        kind: plan.kind ?? kindForPath(plan.files[0].path),
        title: plan.title ?? "Reflector improvement",
        reason: [plan.diagnosis, plan.reason].filter(Boolean).join(" "),
        files: plan.files,
        source: "reflector",
        targetCases: failing.map((f) => f.id),
      });
    } catch (e) {
      attemptsNotes.push(`Attempt ${attempt}: ${(e as Error).message}`);
      continue;
    }
    log(`Gating "${proposal.title}"…`);
    proposal.gate = await gate(home, proposal, model, { baseline: base.results, samples, log });
    log(`  ${proposal.gate.passed ? "Passed" : "Failed"}: ${(proposal.gate.baseline * 100).toFixed(1)}% → ${(proposal.gate.candidate * 100).toFixed(1)}%. ${proposal.gate.notes.join(" ")}`);
    if (!proposal.gate.passed) {
      proposal.status = "failed";
      save(home, proposal);
      attemptsNotes.push(`Attempt ${attempt} "${proposal.title}": ${proposal.gate.notes.join(" ")}`);
      continue;
    }
    save(home, proposal);
    const auto = cfg.approval.autoAccept;
    if ((proposal.kind === "memory" && auto.memory) || (proposal.kind === "skill" && auto.skill)) {
      acceptProposal(home, proposal.id, "Auto-accepted: evals improved with no regressions.");
      return { status: "proposed", proposal: { ...proposal, status: "accepted" }, attempts: attempt, baselineScore: base.score, message: "Change passed the gate and was auto-accepted." };
    }
    return { status: "proposed", proposal, attempts: attempt, baselineScore: base.score, message: "A change passed the gate and is waiting for your approval in Evolve." };
  }
  return { status: "no_improvement", attempts: cfg.evolve.maxAttempts, baselineScore: base.score, message: `No proposal beat the current version after ${cfg.evolve.maxAttempts} attempts.` };
}
