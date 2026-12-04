// Proposals are the only way Syph changes itself. Each one records the full before/after of every
// file it touches, so accepting is a write and rolling back is the reverse write.
import { createTwoFilesPatch } from "diff";
import { existsSync, readdirSync, rmSync, rmdirSync, unlinkSync } from "node:fs";
import { dirname, join } from "node:path";
import { checkExtensionSafety } from "../extensions.ts";
import type { Home } from "../home.ts";
import { parseSkill, redirectDuplicateSkills, skillSimilarity } from "../skills.ts";
import type { FileChange, Proposal, ProposalKind } from "../types.ts";
import { id, now, readJson, writeJson } from "../util.ts";

export interface ProposalInput {
  kind: ProposalKind;
  title: string;
  reason: string;
  files: { path: string; content: string | null }[];
  source: Proposal["source"];
  targetCases?: string[];
}

export interface ProposalHealth {
  canApply: boolean;
  stale: boolean;
  conflictsWith: string[];
  warnings: string[];
}

export function kindForPath(path: string): ProposalKind {
  if (path.startsWith("memory/")) return "memory";
  if (path.startsWith("skills/")) return "skill";
  if (path.startsWith("profiles/")) return "profile";
  if (path.startsWith("extensions/")) return "extension";
  if (path.startsWith("ui/")) return "ui";
  return "prompt";
}

/**
 * Deterministic quality, anti-bloat and safety checks on reflector proposals so low-signal bloat,
 * destructive skill wipeouts, hardcoded prompt lists and unsafe extensions never reach the user.
 */
export function validateReflectorChanges(changes: FileChange[]) {
  for (const c of changes) {
    if (c.path === "prompts/system.md" || c.path.startsWith("prompts/variants/")) {
      if (c.after === null) throw new Error(`${c.path} cannot be deleted.`);
      if (/^\s*-\s+\*\*[a-z0-9-]+\*\*:/im.test(c.after) || /^#\s*(Skills|Memory|Connectors)\b/m.test(c.after)) {
        throw new Error(`Never hardcode skill lists, memories, or connectors in ${c.path}; Syph injects them automatically.`);
      }
      if (c.before && c.after.length > c.before.length + 350) {
        throw new Error(`Keep ${c.path} concise (+350 chars max); put multi-step workflows in a skill instead.`);
      }
      if (c.after.length > 3000) {
        throw new Error(`${c.path} is at its size ceiling; move detailed procedures into a skill.`);
      }
      if (c.before && c.before.length >= 400 && c.after.length < c.before.length * 0.7) {
        throw new Error(`Refusing prompt rewrite that deletes more than 30% of ${c.path}.`);
      }
    }

    if (/^skills\/[\w-]+\/SKILL\.md$/.test(c.path) && c.after !== null) {
      const afterDoc = parseSkill(c.after);
      if (!afterDoc.meta.description?.trim() || afterDoc.body.trim().length < 15) {
        throw new Error(`Skill "${c.path}" must have a one-line description and actionable steps.`);
      }
      if (c.after.length > 5200) {
        throw new Error(`Skill "${c.path}" is too verbose (${c.after.length} chars > 5,200 max); keep skills concise.`);
      }
      if (c.before !== null) {
        if (c.before.length >= 1200 && c.after.length < c.before.length * 0.68) {
          throw new Error(`Refusing rewrite of "${c.path}" that deletes over 32% of an established skill.`);
        }
        if (c.before.length >= 500) {
          const beforeDoc = parseSkill(c.before);
          const sim = skillSimilarity(
            { name: beforeDoc.meta.name || "", description: beforeDoc.meta.description || "", body: beforeDoc.body },
            { name: afterDoc.meta.name || "", description: afterDoc.meta.description || "", body: afterDoc.body },
          );
          if (sim < 0.28) {
            throw new Error(`Refusing rewrite of "${c.path}" that replaces its core topic with unrelated instructions.`);
          }
        }
        if (c.before.length >= 900 && c.after.length > Math.max(c.before.length * 1.5, c.before.length + 1400)) {
          throw new Error(`Refusing rewrite of "${c.path}" that bloats an existing skill; make a targeted edit instead.`);
        }
      }
    }

    if (c.path.startsWith("extensions/") && c.after !== null) {
      const err = checkExtensionSafety(c.after);
      if (err) throw new Error(err);
    }
  }
}

/** Extract `- ...` bullet lines added between two versions of a memory file. */
function addedMemoryBullets(before: string | null, after: string | null): string[] | null {
  if (after === null) return null;
  const bLines = (before ?? "").split(/\r?\n/);
  const aLines = after.split(/\r?\n/);
  const bSet = new Set(bLines.map((l) => l.trim()).filter(Boolean));
  const aSet = new Set(aLines.map((l) => l.trim()).filter(Boolean));
  // Only append-style edits (nothing non-trivial deleted from `before`) can rebase cleanly.
  const removed = [...bSet].filter((l) => !l.startsWith("#") && !aSet.has(l));
  if (removed.length) return null;
  const added = aLines.map((l) => l.trim()).filter((l) => l.startsWith("- ") && !bSet.has(l));
  return added.length ? added : null;
}

export function createProposal(home: Home, input: ProposalInput): Proposal {
  if (!input.files.length) throw new Error("A proposal must change at least one file.");
  let files = input.files;
  let reason = input.reason;
  // Rewrites replace the skill they fix instead of stacking a near-copy beside it.
  if (input.source === "reflector") {
    const r = redirectDuplicateSkills(home, files.map((f) => ({ ...f, path: home.rel(f.path) })));
    files = r.files;
    if (r.notes.length) reason = `${reason} ${r.notes.join(" ")}`.trim();
  }
  const changes: FileChange[] = files.map((f) => {
    const path = home.rel(f.path);
    if (!home.isEvolvable(path)) throw new Error(`"${path}" is protected or not an editable Syph file.`);
    return { path, before: home.read(path), after: f.content };
  });
  if (changes.every((c) => c.before === c.after)) throw new Error("The proposal does not change anything.");

  if (input.source === "reflector") validateReflectorChanges(changes);
  for (const c of changes) {
    if (c.path.startsWith("extensions/") && c.after !== null) {
      const err = checkExtensionSafety(c.after);
      if (err) throw new Error(err);
    }
  }

  const diff = diffOf(changes);
  const pending = listProposals(home).filter((p) => p.status === "pending");
  if (pending.some((p) => p.diff === diff)) throw new Error("An identical change is already waiting in Evolve.");

  // Deduplicate pending memory bullets on the same memory file.
  if (input.kind === "memory" && changes.length === 1 && changes[0].path.startsWith("memory/")) {
    const bullets = addedMemoryBullets(changes[0].before, changes[0].after);
    if (bullets?.length) {
      const dup = pending.some((p) =>
        p.changes.some((c) => c.path === changes[0].path && bullets.every((b) => (c.after ?? "").includes(b))),
      );
      if (dup) throw new Error("That memory update is already waiting in Evolve.");
    }
  }

  // Never stack multiple pending reflector rewrites on the same file: refuse if a gated proposal
  // already awaits review, or supersede an older un-gated reflector proposal on the exact same paths.
  if (input.source === "reflector") {
    const paths = new Set(changes.map((c) => c.path));
    for (const existing of pending) {
      const overlap = existing.changes.some((c) => paths.has(c.path));
      if (!overlap) continue;
      if (existing.gate?.passed) {
        throw new Error(`A tested improvement for ${[...paths].join(", ")} is already waiting for your approval.`);
      }
      if (existing.source === "reflector" && !existing.gate && existing.changes.every((c) => paths.has(c.path))) {
        deleteProposal(home, existing.id);
      }
    }
  }

  const proposal: Proposal = {
    id: id("pr_"),
    kind: input.kind,
    title: input.title,
    reason,
    changes,
    diff,
    source: input.source,
    targetCases: input.targetCases,
    status: "pending",
    createdAt: now(),
  };
  save(home, proposal);
  return proposal;
}

export function diffOf(changes: FileChange[]) {
  return changes
    .map((c) => createTwoFilesPatch(c.path, c.path, c.before ?? "", c.after ?? "", "", "", { context: 3 }).split("\n").slice(2).join("\n"))
    .join("\n");
}

export const save = (home: Home, p: Proposal) => writeJson(home.path("proposals", `${p.id}.json`), p);

export function getProposal(home: Home, pid: string): Proposal | null {
  return readJson<Proposal | null>(home.path("proposals", `${pid}.json`), null);
}

export function listProposals(home: Home): Proposal[] {
  const dir = home.path("proposals");
  if (!existsSync(dir)) return [];
  return readdirSync(dir)
    .filter((f) => f.endsWith(".json"))
    .map((f) => readJson<Proposal | null>(home.path("proposals", f), null))
    .filter((p): p is Proposal => !!p)
    .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
}

/** Check whether a pending proposal can still apply cleanly, conflicts with siblings, or carries risk. */
export function proposalHealth(home: Home, p: Proposal, allPending?: Proposal[]): ProposalHealth {
  const warnings: string[] = [];
  let canApply = true;
  for (const c of p.changes) {
    const cur = home.read(c.path);
    if (cur === c.before) continue;
    if (c.path.startsWith("memory/") && addedMemoryBullets(c.before, c.after)) continue;
    canApply = false;
  }
  const peers = (allPending ?? listProposals(home).filter((x) => x.status === "pending")).filter((x) => x.id !== p.id);
  const myPaths = new Set(p.changes.map((c) => c.path));
  const conflictsWith = peers
    .filter((x) => x.changes.some((c) => myPaths.has(c.path) && !c.path.startsWith("memory/")))
    .map((x) => x.id);

  if (p.source === "reflector" && !p.gate && p.kind !== "ui") {
    warnings.push("Suggested after a rough run and not tested on evals yet. Click Test on evals first unless you recognise the exact fix.");
  }
  if (p.changes.some((c) => c.path === "prompts/system.md" || c.path.startsWith("prompts/variants/"))) {
    warnings.push("Changes the core system prompt sent on every chat.");
  }
  if (p.kind === "extension") {
    warnings.push("Adds custom TypeScript tool code that runs on every chat.");
  }
  return { canApply, stale: !canApply, conflictsWith, warnings };
}

/** Write each change's `after` content. Rebases append-only memory bullets in both directions; fails cleanly if another file drifted. */
export function applyChanges(home: Home, changes: FileChange[], direction: "forward" | "back" = "forward") {
  const resolved = changes.map((c) => {
    const expected = direction === "forward" ? c.before : c.after;
    const current = home.read(c.path);
    if (current === expected) return c;
    if (c.path.startsWith("memory/")) {
      const bullets = addedMemoryBullets(c.before, c.after);
      if (bullets) {
        if (direction === "forward") {
          const base = current ?? (c.path === "memory/user.md" ? "# About the user\n" : "# Project memory\n");
          const missing = bullets.filter((b) => !base.includes(b));
          const next = missing.length ? `${base.replace(/\s*$/, "\n")}${missing.join("\n")}\n` : base;
          return { ...c, before: current, after: next };
        }
        if (direction === "back" && current !== null) {
          const drop = new Set(bullets);
          const kept = current.split(/\r?\n/).filter((l) => !drop.has(l.trim()));
          const next = kept.join("\n").replace(/\n{3,}/g, "\n\n");
          return { ...c, before: next };
        }
      }
    }
    throw new Error(`${c.path} changed since this proposal was made. Delete or re-run it against the current version.`);
  });
  for (let i = 0; i < changes.length; i++) {
    if (direction === "forward") changes[i] = resolved[i];
    const c = resolved[i];
    const content = direction === "forward" ? c.after : c.before;
    if (content === null) {
      if (home.exists(c.path)) unlinkSync(home.path(c.path));
      pruneEmptyDirs(home, c.path);
    } else home.write(c.path, content);
  }
}

/** After deleting a file, remove folders it leaves empty (e.g. a deleted skill's folder), up to the top-level folder. */
function pruneEmptyDirs(home: Home, path: string) {
  let dir = dirname(path).replace(/\\/g, "/");
  while (dir.includes("/")) {
    const abs = home.path(dir);
    if (!existsSync(abs)) return;
    const entries = readdirSync(abs);
    if (entries.every((e) => e === "__pycache__" || e.endsWith(".pyc"))) {
      for (const e of entries) rmSync(join(abs, e), { recursive: true, force: true });
    } else if (entries.length) {
      return;
    }
    rmdirSync(abs);
    dir = dirname(dir).replace(/\\/g, "/");
  }
}

export function acceptProposal(home: Home, pid: string, note?: string): Proposal {
  const p = getProposal(home, pid);
  if (!p) throw new Error(`No proposal ${pid}`);
  if (p.status !== "pending") throw new Error(`Proposal is already ${p.status}.`);
  applyChanges(home, p.changes, "forward");
  p.diff = diffOf(p.changes);
  p.status = "accepted";
  p.decidedAt = now();
  p.decisionNote = note;
  save(home, p);
  writeJson(home.path("history", `${p.decidedAt.replace(/[:.]/g, "-")}_${p.id}.json`), { action: "accept", proposal: p.id, title: p.title, changes: p.changes.map((c) => c.path) });

  // Auto-prune un-gated reflector siblings that were invalidated by accepting this change.
  const touched = new Set(p.changes.map((c) => c.path));
  for (const other of listProposals(home)) {
    if (other.id === p.id || other.status !== "pending" || other.source !== "reflector" || other.gate?.passed) continue;
    if (other.changes.some((c) => touched.has(c.path)) && proposalHealth(home, other).stale) {
      deleteProposal(home, other.id);
    }
  }
  return p;
}

/** A change the user made by hand (e.g. on the Skills page): recorded and applied at once, so it can be rolled back from Evolve. */
export function commitUserChange(home: Home, input: Omit<ProposalInput, "source">): Proposal {
  const p = createProposal(home, { ...input, source: "user" });
  try {
    return acceptProposal(home, p.id, "Made by you.");
  } catch (e) {
    rejectProposal(home, p.id, (e as Error).message);
    throw e;
  }
}

export function rejectProposal(home: Home, pid: string, note?: string): Proposal {
  const p = getProposal(home, pid);
  if (!p) throw new Error(`No proposal ${pid}`);
  p.status = "rejected";
  p.decidedAt = now();
  p.decisionNote = note;
  save(home, p);
  return p;
}

/** Permanently remove a non-accepted proposal (e.g. bloat or outdated items) so neither queue nor history is cluttered. */
export function deleteProposal(home: Home, pid: string): { deleted: boolean; id: string } {
  const p = getProposal(home, pid);
  if (!p) throw new Error(`No proposal ${pid}`);
  if (p.status === "accepted") throw new Error("Accepted changes keep their rollback history; roll it back first if you want to undo it.");
  const file = home.path("proposals", `${pid}.json`);
  if (existsSync(file)) unlinkSync(file);
  return { deleted: true, id: pid };
}

/** Bulk-delete stale or unmeasured reflector proposals from the pending queue. */
export function cleanupProposals(home: Home, mode: "stale" | "unmeasured" | "all_pending" = "stale"): { deleted: string[] } {
  const deleted: string[] = [];
  const pending = listProposals(home).filter((p) => p.status === "pending");
  for (const p of pending) {
    const h = proposalHealth(home, p, pending);
    const match =
      mode === "all_pending" ||
      (mode === "stale" && h.stale) ||
      (mode === "unmeasured" && p.source === "reflector" && !p.gate?.passed);
    if (match) {
      deleteProposal(home, p.id);
      deleted.push(p.id);
    }
  }
  return { deleted };
}

export function rollbackProposal(home: Home, pid: string): Proposal {
  const p = getProposal(home, pid);
  if (!p || p.status !== "accepted") throw new Error("Only accepted proposals can be rolled back.");
  applyChanges(home, p.changes, "back");
  p.status = "rolled_back";
  p.decidedAt = now();
  save(home, p);
  writeJson(home.path("history", `${p.decidedAt.replace(/[:.]/g, "-")}_${p.id}_rollback.json`), { action: "rollback", proposal: p.id, title: p.title });
  return p;
}

/**
 * Feedback loop grounded in ACCEPTED changes (positive signal of what actually helped) and
 * rejected/rolled-back/failed ones (negative signal of bloat or regressions to avoid).
 */
export function feedbackForReflector(home: Home): string {
  const all = listProposals(home);
  const accepted = all
    .filter((p) => p.status === "accepted" && p.source !== "user")
    .slice(0, 8)
    .map((p) => `- [accepted] ${p.title} (${p.changes.map((c) => c.path).join(", ")})${p.gate ? ` +${(p.gate.delta * 100).toFixed(1)} pts` : ""}`);
  const negative = all
    .filter((p) => p.status === "rejected" || p.status === "rolled_back" || p.status === "failed")
    .slice(0, 10)
    .map((p) => `- [${p.status}] ${p.title} (${p.changes.map((c) => c.path).join(", ")})${p.gate?.notes.length ? ` — ${p.gate.notes.join(" ")}` : ""}${p.decisionNote ? ` — user: ${p.decisionNote}` : ""}`);
  const pending = all
    .filter((p) => p.status === "pending")
    .map((p) => `- [pending review] ${p.title} → ${p.changes.map((c) => c.path).join(", ")}`);

  return [
    accepted.length ? `# Accepted changes (positive signal — match this bar of conciseness and real utility; never undo these)\n${accepted.join("\n")}` : "",
    negative.length ? `# Earlier failed, rejected, or rolled-back proposals (do not repeat failed ideas or bloat)\n${negative.join("\n")}` : "",
    pending.length ? `# Already waiting for user approval (do NOT propose changes to these files)\n${pending.join("\n")}` : "",
  ].filter(Boolean).join("\n\n");
}
