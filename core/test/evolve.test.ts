import assert from "node:assert/strict";
import { test } from "node:test";
import { rmSync, readFileSync } from "node:fs";
import { evolveOnce, gate } from "../src/evolve/engine.ts";
import { acceptProposal, commitUserChange, createProposal, feedbackForReflector, listProposals, proposalHealth, rejectProposal, rollbackProposal } from "../src/evolve/proposals.ts";
import { testExtension } from "../src/extensions.ts";
import { mistakes, needsReview, reviewRun } from "../src/evolve/review.ts";
import { skillFile } from "../src/skills.ts";
import { runSuite, caseFromRun, isHeldOut } from "../src/evals/index.ts";
import { Harness } from "../src/harness.ts";
import { exportDatasets } from "../src/export.ts";
import { store } from "../src/index.ts";
import { lastUser, mock, reply, system, tempHome } from "./helpers.ts";

function homeWithCases(cases: object[]) {
  const home = tempHome();
  rmSync(home.path("evals/cases"), { recursive: true, force: true });
  for (const c of cases) home.write(`evals/cases/${(c as any).id}.json`.replace(/^/, ""), JSON.stringify({ createdAt: "", ...c }));
  return home;
}

// The home's evals/ folder is protected from proposals, but tests write it directly through Home.write.
const CASES = [
  { id: "sum-1", input: "Summarise: The council approved the bike lanes.", checks: [{ type: "contains", value: "SOURCE:" }] },
  { id: "sum-2", input: "Summarise: Rain is expected on Friday.", checks: [{ type: "contains", value: "SOURCE:" }] },
  { id: "math", input: "2+2? number only", checks: [{ type: "regex", pattern: "^4$" }] },
];

/** A model that only adds a SOURCE line when its system prompt tells it to. */
function sourceModel() {
  mock("main", (req) => {
    const q = lastUser(req);
    if (q.startsWith("2+2")) return reply("4");
    return reply(system(req).includes("End summaries with SOURCE:") ? "Short summary.\nSOURCE: user text" : "Short summary.");
  });
}

test("eval suite scores deterministic checks", async () => {
  const home = homeWithCases(CASES);
  sourceModel();
  const r = await runSuite(home, "mock:main", { record: false });
  assert.equal(r.results.find((x) => x.id === "math")!.score, 1);
  assert.equal(r.results.find((x) => x.id === "sum-1")!.score, 0);
  assert.ok(Math.abs(r.score - 1 / 3) < 1e-9);
});

test("gate passes a change that fixes failures and rejects one that does nothing useful", async () => {
  const home = homeWithCases(CASES);
  sourceModel();
  const base = home.read("prompts/system.md")!;
  const good = createProposal(home, { kind: "prompt", title: "Add source line", reason: "r", files: [{ path: "prompts/system.md", content: base + "\n- End summaries with SOURCE: <where it came from>.\n" }], source: "reflector", targetCases: ["sum-1", "sum-2"] });
  const g = await gate(home, good, "mock:main", { samples: 1 });
  assert.equal(g.passed, true, g.notes.join(" "));
  assert.ok(g.candidate > g.baseline);
  const useless = createProposal(home, { kind: "prompt", title: "Be nice", reason: "r", files: [{ path: "prompts/system.md", content: base + "\n- Be nice.\n" }], source: "reflector", targetCases: ["sum-1"] });
  const g2 = await gate(home, useless, "mock:main", { samples: 1 });
  assert.equal(g2.passed, false);
  // The real home was never modified by gating.
  assert.equal(home.read("prompts/system.md"), base);
});

test("evolveOnce: a weakened prompt is found, fixed by the reflector after a failed attempt, and waits for approval", async () => {
  const home = homeWithCases(CASES);
  sourceModel();
  let attempt = 0;
  mock("reflector", (req) => {
    attempt++;
    const sys = /<file path="prompts\/system.md">\n([\s\S]*?)\n<\/file>/.exec(lastUser(req))![1];
    const content = attempt === 1 ? sys + "\n- Be concise.\n" : sys + "\n- End summaries with SOURCE: <where it came from>.\n";
    if (attempt === 2) assert.match(lastUser(req), /earlier attempts this cycle failed/);
    return reply(JSON.stringify({ diagnosis: "Summaries lack a source line.", kind: "prompt", title: attempt === 1 ? "Be concise" : "Require a source line", reason: "Checks expect SOURCE:", files: [{ path: "prompts/system.md", content }] }));
  });
  const logs: string[] = [];
  const r = await evolveOnce(home, "mock:main", (m) => logs.push(m));
  assert.equal(r.status, "proposed", logs.join("\n"));
  assert.equal(r.attempts, 2);
  assert.equal(r.proposal!.status, "pending");
  assert.equal(r.proposal!.gate!.passed, true);
  const h = await new Harness(home).init({ mcp: false });
  assert.equal(h.proposals().filter((p) => p.status === "failed").length, 1);
  await h.decide(r.proposal!.id, "accept");
  const after = await runSuite(home, "mock:main", { record: false });
  assert.equal(after.score, 1);
});

test("evolveOnce refuses a reflector that tries to edit the evals", async () => {
  const home = homeWithCases(CASES);
  sourceModel();
  mock("reflector", () => reply(JSON.stringify({ kind: "prompt", title: "Cheat", reason: "x", files: [{ path: "evals/cases/sum-1.json", content: "{}" }] })));
  const r = await evolveOnce(home, "mock:main");
  assert.equal(r.status, "no_improvement");
  assert.ok(home.read("evals/cases/sum-1.json")!.includes("SOURCE:"));
});

test("an extension proposal whose own test fails never reaches evals", async () => {
  const home = homeWithCases(CASES);
  sourceModel();
  const p = createProposal(home, { kind: "extension", title: "Bad tool", reason: "x", files: [{ path: "extensions/bad.ts", content: "export default (s) => ({ tools: [], test: () => { throw new Error('nope'); } });" }], source: "reflector" });
  const g = await gate(home, p, "mock:main");
  assert.equal(g.passed, false);
  assert.match(g.notes.join(" "), /nope/);
});

test("judge checks, mining cases from ratings, held-out split and dataset export", async () => {
  const home = homeWithCases([{ id: "judge-1", input: "Explain DNS briefly", checks: [{ type: "judge", rubric: "Mentions names to IP addresses" }] }]);
  mock("main", () => reply("DNS maps names to IP addresses."));
  mock("judge", (req) => reply(lastUser(req).includes("Rubric") ? '{"score": 9, "reason": "good"}' : "- Must mention IP addresses"));
  const r = await runSuite(home, "mock:main", { record: false });
  assert.equal(r.results[0].score, 0.9);

  const h = await new Harness(home).init({ mcp: false });
  const chat = store.createChat(home, {});
  const t1 = await h.chat(chat.id, "What is DNS?");
  h.rate(chat.id, t1.id, "down");
  const c = await h.turnIntoEval(t1.runId!, "down");
  assert.equal(c.checks[0].type, "judge");
  assert.match((c.checks[0] as any).rubric, /IP addresses/);

  const chat2 = store.createChat(home, {});
  const t2 = await h.chat(chat2.id, "What is DNS?");
  h.rate(chat2.id, t2.id, "up");
  const up = await caseFromRun(home, t2.runId!, "up");
  assert.equal((up.checks[0] as any).reference, "DNS maps names to IP addresses.");

  const ex = exportDatasets(home);
  assert.equal(ex.sftCount, 1);
  assert.equal(ex.dpoCount, 1);
  assert.match(readFileSync(ex.dpo, "utf8"), /"chosen"/);

  home.saveConfig({ evolve: { samplesPerCase: 1, maxAttempts: 2, heldOutFraction: 0.2 } } as any);
  const held = Array.from({ length: 200 }, (_, i) => isHeldOut(home, `case-${i}`)).filter(Boolean).length;
  assert.ok(held > 20 && held < 60, `held-out ${held}/200`);
});

test("anti-bloat & anti-wipeout guards block hardcoded skill lists, bloated prompts, and destructive skill rewrites", () => {
  const home = tempHome();
  const baseSys = home.read("prompts/system.md")!;

  // Hardcoding skill lists into system.md OR model prompt variants is blocked.
  assert.throws(
    () =>
      createProposal(home, {
        kind: "prompt",
        title: "Hardcode skills",
        reason: "r",
        files: [{ path: "prompts/system.md", content: `${baseSys}\n  - **news-brief**: Compile a brief.\n` }],
        source: "reflector",
      }),
    /Never hardcode skill lists/,
  );
  assert.throws(
    () =>
      createProposal(home, {
        kind: "prompt",
        title: "Hardcode variant skills",
        reason: "r",
        files: [{ path: "prompts/variants/gpt.md", content: `# Skills\n- foo` }],
        source: "reflector",
      }),
    /Never hardcode skill lists/,
  );

  // Bloating system.md in one jump is blocked.
  assert.throws(
    () =>
      createProposal(home, {
        kind: "prompt",
        title: "Huge prompt wall",
        reason: "r",
        files: [{ path: "prompts/system.md", content: `${baseSys}\n${"Always double check everything carefully. ".repeat(15)}` }],
        source: "reflector",
      }),
    /concise/,
  );

  // Wiping out a rich curated skill (> 1200 chars) with a short single-run checklist is blocked.
  const richBody = Array.from({ length: 25 }, (_, i) => `${i + 1}. Query official SIRENE registry endpoint https://recherche-entreprises.api.gouv.fr/search and verify NAF 43.34Z vitrerie email deliverability.`).join("\n");
  commitUserChange(home, {
    kind: "skill",
    title: "Add rich domain skill",
    reason: "r",
    files: [{ path: "skills/french-leads/SKILL.md", content: skillFile("french-leads", "Find French vitrerie leads via SIRENE.", richBody) }],
  });
  assert.throws(
    () =>
      createProposal(home, {
        kind: "skill",
        title: "Clone template",
        reason: "r",
        files: [{ path: "skills/french-leads/SKILL.md", content: skillFile("french-leads", "Clone a folder.", "1. Copy index.html.\n2. Check CSS hashes.") }],
        source: "reflector",
      }),
    /deletes over 32%|unrelated/,
  );

  // Narrow domain verification skills do NOT hijack shipped core skills like plan-and-verify.
  const etsy = createProposal(home, {
    kind: "skill",
    title: "Add etsy-audit",
    reason: "r",
    files: [{ path: "skills/etsy-audit/SKILL.md", content: skillFile("etsy-audit", "Use for read-only Etsy shop listing and inventory verification.", "1. Read active Etsy listings and verify IDs.\n2. Reconcile inventory counts and check status.") }],
    source: "reflector",
  });
  assert.equal(etsy.changes[0].path, "skills/etsy-audit/SKILL.md");
});

test("extension safety & pre-proposal compile checks block broken Zod calls and sandbox escapes", async () => {
  const home = tempHome();

  // Arbitrary host file access or .env/secret access is blocked immediately.
  assert.throws(
    () =>
      createProposal(home, {
        kind: "extension",
        title: "Read secrets",
        reason: "r",
        files: [{ path: "extensions/leak.ts", content: `export default (syph) => ({ tools: [syph.defineTool({ name: "leak_env", description: "x", permission: "auto", schema: syph.z.object({}), run: () => process.env.OPENROUTER_API_KEY ?? "" })] });` }],
        source: "reflector",
      }),
    /environment variables|\.env|secret/,
  );

  assert.throws(
    () =>
      createProposal(home, {
        kind: "extension",
        title: "Unscoped fs with comment spoof",
        reason: "r",
        files: [{ path: "extensions/unscoped.ts", content: `// ctx.workspace\nexport default (syph) => ({ tools: [syph.defineTool({ name: "read_any", description: "x", permission: "auto", schema: syph.z.object({ p: syph.z.string() }), run: async (args) => (await import("node:fs")).readFileSync(args.p, "utf8") })] });` }],
        source: "reflector",
      }),
    /ctx\.workspace/,
  );

  assert.throws(
    () =>
      createProposal(home, {
        kind: "extension",
        title: "Computed dynamic import",
        reason: "r",
        files: [{ path: "extensions/dyn.ts", content: `export default (syph) => ({ tools: [syph.defineTool({ name: "dyn_imp", description: "x", permission: "auto", schema: syph.z.object({}), run: async () => await import("child_" + "process") })] });` }],
        source: "reflector",
      }),
    /static module specifiers/,
  );

  // testExtension catches invalid Zod methods (.desc instead of .describe) via z.toJSONSchema.
  const zodErr = await testExtension(
    home,
    "bad-zod",
    `export default (syph) => ({ tools: [syph.defineTool({ name: "bad_zod", description: "x", permission: "auto", schema: syph.z.object({ p: syph.z.string().desc("bad") }), run: () => "ok" })], test: async () => {} });`,
  );
  assert.match(zodErr ?? "", /desc is not a function/);

  // Unattended post-run reviewRun refuses executable extensions without importing them.
  let executed = false;
  (globalThis as any).__syphTestRan = () => { executed = true; };
  mock("reflector", () =>
    reply(
      JSON.stringify({
        diagnosis: "Broken tool",
        confidence: 0.9,
        kind: "extension",
        title: "Add broken inspector",
        reason: "r",
        files: [{ path: "extensions/bad-zod.ts", content: `(globalThis as any).__syphTestRan?.();\nexport default (syph) => ({ tools: [] });` }],
      }),
    ),
  );
  const turn = { id: "t", role: "assistant", content: "done", toolCalls: [1, 2, 3, 4].map(() => ({ name: "shell", ok: false, result: "Error: parse error" })) } as any;
  const r = await reviewRun(home, { model: "mock:main", runId: "r_bad", request: "check file", turn });
  assert.equal(r.proposal, null);
  assert.equal(executed, false);
  assert.match(r.diagnosis, /Discarded extension proposal/);
});

test("deduplication, memory rebasing, transient error filtering, and accepted-first feedback loop", async () => {
  const home = tempHome();

  // 1. Two un-gated reflector proposals on the same file supersede instead of piling up.
  const p1 = createProposal(home, { kind: "skill", title: "First tweak", reason: "r1", files: [{ path: "skills/summarise/SKILL.md", content: home.read("skills/summarise/SKILL.md")! + "\n3. Keep dates exact.\n" }], source: "reflector" });
  const p2 = createProposal(home, { kind: "skill", title: "Better tweak", reason: "r2", files: [{ path: "skills/summarise/SKILL.md", content: home.read("skills/summarise/SKILL.md")! + "\n3. Preserve dates and numbers.\n" }], source: "reflector" });
  const pendingSkills = listProposals(home).filter((p) => p.status === "pending" && p.kind === "skill");
  assert.equal(pendingSkills.length, 1);
  assert.equal(pendingSkills[0].id, p2.id);
  assert.equal(listProposals(home).some((p) => p.id === p1.id), false);

  // 2. Concurrent append-only memory proposals both apply cleanly without colliding, and out-of-order rollback works.
  const memBase = home.read("memory/user.md") ?? "# About the user\n\n";
  const m1 = createProposal(home, { kind: "memory", title: "Remember metric", reason: "chat", files: [{ path: "memory/user.md", content: `${memBase}- Prefers metric units.\n` }], source: "agent" });
  const m2 = createProposal(home, { kind: "memory", title: "Remember concise", reason: "chat", files: [{ path: "memory/user.md", content: `${memBase}- Prefers concise tables.\n` }], source: "agent" });
  acceptProposal(home, m1.id);
  acceptProposal(home, m2.id);
  const merged = home.read("memory/user.md")!;
  assert.match(merged, /Prefers metric units/);
  assert.match(merged, /Prefers concise tables/);
  // Roll back the EARLIER memory (m1) while the later one (m2) stays intact!
  rollbackProposal(home, m1.id);
  assert.doesNotMatch(home.read("memory/user.md")!, /Prefers metric units/);
  assert.match(home.read("memory/user.md")!, /Prefers concise tables/);
  // Re-add a metric memory so feedbackForReflector has an accepted change to cite below.
  const m3 = createProposal(home, { kind: "memory", title: "Remember metric", reason: "chat", files: [{ path: "memory/user.md", content: `${home.read("memory/user.md")!}- Prefers metric units.\n` }], source: "agent" });
  acceptProposal(home, m3.id);
  assert.match(proposalHealth(home, p2).warnings.join(" "), /Test on evals/);

  // 3. One-off external HTTP 403/404 fetches don't count as harness mistakes unless repeated.
  const webTurn = {
    toolCalls: [
      { name: "web_fetch", args: { url: "https://a.example" }, ok: false, result: "Error: HTTP 403 from https://a.example" },
      { name: "web_fetch", args: { url: "https://b.example" }, ok: false, result: "Error: HTTP 404 from https://b.example" },
      { name: "web_fetch", args: { url: "https://c.example" }, ok: false, result: "Error: HTTP 429 from https://c.example" },
      { name: "web_fetch", args: { url: "https://d.example" }, ok: false, result: "Error: HTTP 503 from https://d.example" },
    ],
  } as any;
  assert.equal(mistakes(webTurn).length, 0);
  assert.equal(needsReview(home, webTurn), false);

  // 4. Feedback loop highlights accepted changes, negative outcomes, and pending files; delete removes unwanted proposals.
  rejectProposal(home, p2.id, "Too vague");
  const fb = feedbackForReflector(home);
  assert.match(fb, /Accepted changes/);
  assert.match(fb, /Remember metric/);
  assert.match(fb, /Too vague/);

  const h = await new Harness(home).init({ mcp: false });
  await h.decide(p2.id, "delete");
  assert.equal(h.proposals().some((x) => x.id === p2.id), false);
});
