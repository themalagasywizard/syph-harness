import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { test } from "node:test";
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { acceptProposal, commitUserChange, createProposal, getProposal, rollbackProposal } from "../src/evolve/proposals.ts";
import { reviewRun } from "../src/evolve/review.ts";
import { buildSystemPrompt } from "../src/context.ts";
import { docxPreview, xlsxPreview } from "../src/files/office.ts";
import { auditSkills, listAllSkills, listSkills, readSkill, skillFile, skillInfos, skillProposal, skillSimilarity } from "../src/skills.ts";
import { listProposals } from "../src/evolve/proposals.ts";
import { ToolRegistry } from "../src/tools/registry.ts";
import { builtinTools } from "../src/tools/builtin.ts";
import type { ToolContext } from "../src/tools/types.ts";
import { mock, reply, tempHome } from "./helpers.ts";

const EDIT = skillFile("careful-edits", "Use when editing a file: read it first, make the edit, read it back to verify.", "1. Read the file with read_file.\n2. Make the edit with edit_file.\n3. Read the file back and check the edit landed.");
const EDIT_V2 = skillFile("verify-file-edits", "Use when editing files: read the file first, edit it, then read it back to verify the edit.", "1. Read the file with read_file before editing.\n2. Edit with edit_file.\n3. Read the file back to verify the change.");

const ctxFor = (home: ReturnType<typeof tempHome>): ToolContext => ({ home, workspace: home.path("workspace"), runId: "r", approve: async () => false, propose: (input) => createProposal(home, input), hooks: {} });

test("a switched-off skill leaves the prompt and read_skill, and comes back when switched on", async () => {
  const home = tempHome();
  commitUserChange(home, { kind: "skill", title: "add", reason: "r", files: [{ path: "skills/careful-edits/SKILL.md", content: EDIT }] });
  assert.ok(listSkills(home).some((s) => s.name === "careful-edits"));

  const off = commitUserChange(home, skillProposal(home, [{ action: "deactivate", name: "careful-edits" }], "r", "user"));
  assert.equal(off.status, "accepted");
  assert.ok(!listSkills(home).some((s) => s.name === "careful-edits"));
  assert.equal(listAllSkills(home).find((s) => s.name === "careful-edits")?.active, false);
  assert.equal(readSkill(home, "careful-edits"), null);
  assert.ok(!buildSystemPrompt(home, { model: "mock:main" } as any).includes("careful-edits"));
  const r = await new ToolRegistry(builtinTools).execute("read_skill", JSON.stringify({ name: "careful-edits" }), ctxFor(home));
  assert.match(r.result, /switched off/);

  commitUserChange(home, skillProposal(home, [{ action: "activate", name: "careful-edits" }], "r", "user"));
  assert.ok(readSkill(home, "careful-edits")?.includes("Read the file back"));
});

test("deleting a skill removes its folder and Undo (rollback) restores every file", () => {
  const home = tempHome();
  commitUserChange(home, { kind: "skill", title: "add", reason: "r", files: [{ path: "skills/careful-edits/SKILL.md", content: EDIT }, { path: "skills/careful-edits/notes.md", content: "extra" }] });
  const del = commitUserChange(home, skillProposal(home, [{ action: "delete", name: "careful-edits" }], "r", "user"));
  assert.equal(del.changes.length, 2);
  assert.equal(existsSync(home.path("skills/careful-edits")), false);
  rollbackProposal(home, del.id);
  assert.equal(home.read("skills/careful-edits/SKILL.md"), EDIT);
  assert.equal(home.read("skills/careful-edits/notes.md"), "extra");
});

test("editing keeps the name and can switch the skill off in the same step", () => {
  const home = tempHome();
  commitUserChange(home, { kind: "skill", title: "add", reason: "r", files: [{ path: "skills/careful-edits/SKILL.md", content: EDIT }] });
  commitUserChange(home, skillProposal(home, [{ action: "edit", name: "careful-edits", body: "1. New steps.", active: false }], "r", "user"));
  const s = listAllSkills(home).find((x) => x.name === "careful-edits")!;
  assert.equal(s.active, false);
  assert.match(home.read(s.path)!, /^---\nname: careful-edits\ndescription: Use when editing/);
  assert.match(home.read(s.path)!, /1\. New steps\./);
});

test("similar skills are flagged as duplicates; unrelated ones are not", () => {
  const home = tempHome();
  commitUserChange(home, { kind: "skill", title: "add", reason: "r", files: [{ path: "skills/careful-edits/SKILL.md", content: EDIT }, { path: "skills/verify-file-edits/SKILL.md", content: EDIT_V2 }] });
  const audit = auditSkills(home, skillInfos(home, listProposals(home)));
  assert.ok(audit.duplicates.some((d) => d.skills.includes("careful-edits") && d.skills.includes("verify-file-edits")), JSON.stringify(audit));
  assert.ok(!audit.duplicates.some((d) => d.skills.includes("summarise")));
  assert.ok(skillSimilarity({ name: "summarise", description: "Summarise a long text into bullets", body: "1. Read. 2. Bullets." }, { name: "careful-edits", description: "Use when editing a file", body: "read_file edit_file" }) < 0.2);
});

test("a reflector rewrite that duplicates an existing skill replaces it instead of stacking", () => {
  const home = tempHome();
  commitUserChange(home, { kind: "skill", title: "add", reason: "r", files: [{ path: "skills/careful-edits/SKILL.md", content: EDIT }] });
  const p = createProposal(home, { kind: "skill", title: "Add verify-file-edits", reason: "Edits failed.", files: [{ path: "skills/verify-file-edits/SKILL.md", content: EDIT_V2 }], source: "reflector" });
  assert.deepEqual(p.changes.map((c) => c.path), ["skills/careful-edits/SKILL.md"]);
  assert.match(p.reason, /instead of adding "verify-file-edits"/);
  acceptProposal(home, p.id);
  assert.equal(listAllSkills(home).filter((s) => /edit/.test(s.name)).length, 1);
  assert.match(home.read("skills/careful-edits/SKILL.md")!, /name: careful-edits/);
  // An agent asking by name is respected (it can merge with `replaces`).
  const a = createProposal(home, { kind: "skill", title: "x", reason: "r", files: [{ path: "skills/verify-file-edits/SKILL.md", content: EDIT_V2 }], source: "agent" });
  assert.equal(a.changes[0].path, "skills/verify-file-edits/SKILL.md");
});

test("agent tools: list_skills flags duplicates; propose_skill merges with replaces; propose_skill_changes batches", async () => {
  const home = tempHome();
  commitUserChange(home, { kind: "skill", title: "add", reason: "r", files: [{ path: "skills/careful-edits/SKILL.md", content: EDIT }, { path: "skills/verify-file-edits/SKILL.md", content: EDIT_V2 }] });
  const reg = new ToolRegistry(builtinTools);
  const ctx = ctxFor(home);
  const list = await reg.execute("list_skills", "{}", ctx);
  assert.match(list.result, /Likely duplicates/);
  assert.match(list.result, /careful-edits \+ verify-file-edits|verify-file-edits \+ careful-edits/);

  const merged = await reg.execute("propose_skill", JSON.stringify({ name: "careful-edits", description: "Use when editing a file.", body: "1. Read. 2. Edit. 3. Read back.", reason: "Two skills said the same thing.", replaces: ["verify-file-edits"] }), ctx);
  assert.match(merged.result, /Proposed merging/);
  const p = listProposals(home).find((x) => x.status === "pending")!;
  assert.equal(p.title, "Merge verify-file-edits into skill careful-edits");
  assert.ok(p.changes.some((c) => c.path === "skills/verify-file-edits/SKILL.md" && c.after === null));
  // Nothing changed before approval.
  assert.ok(home.exists("skills/verify-file-edits/SKILL.md"));
  acceptProposal(home, p.id);
  assert.ok(!home.exists("skills/verify-file-edits/SKILL.md"));

  const batch = await reg.execute("propose_skill_changes", JSON.stringify({ changes: [{ action: "deactivate", name: "careful-edits" }, { action: "delete", name: "summarise" }], reason: "Not useful." }), ctx);
  assert.match(batch.result, /Clean up skills careful-edits, summarise/);
  const bad = await reg.execute("propose_skill_changes", JSON.stringify({ changes: [{ action: "delete", name: "nope" }], reason: "x" }), ctx);
  assert.match(bad.result, /No skill named "nope"/);
});

test("read_skill counts uses for the Skills page and the audit", async () => {
  const home = tempHome();
  const reg = new ToolRegistry(builtinTools);
  await reg.execute("read_skill", JSON.stringify({ name: "summarise" }), ctxFor(home));
  await reg.execute("read_skill", JSON.stringify({ name: "summarise" }), ctxFor(home));
  const info = skillInfos(home, listProposals(home)).find((s) => s.name === "summarise")!;
  assert.equal(info.usage.uses, 2);
  assert.equal(info.createdBy, "default");
});

test("run review sees full skill text and may delete a skill its fix makes redundant", async () => {
  const home = tempHome();
  commitUserChange(home, { kind: "skill", title: "add", reason: "r", files: [{ path: "skills/careful-edits/SKILL.md", content: EDIT }, { path: "skills/old-edits/SKILL.md", content: skillFile("old-edits", "Never read files before editing them.", "1. Just write the whole file.") }] });
  let seen = "";
  mock("reflector", (req) => {
    seen = req.messages.map((m) => m.content).join("\n");
    return reply(JSON.stringify({ kind: "skill", title: "Fix edit skill", reason: "r", files: [{ path: "skills/careful-edits/SKILL.md", content: EDIT.replace("3.", "3. Always") }, { path: "skills/old-edits/SKILL.md", content: null }] }));
  });
  const turn = { id: "t", role: "assistant", content: "done", toolCalls: [1, 2, 3, 4].map(() => ({ name: "edit_file", ok: false, result: "old text not found" })) } as any;
  const { proposal } = await reviewRun(home, { model: "mock:main", runId: "r1", request: "edit it", turn });
  assert.match(seen, /Just write the whole file/);
  assert.match(seen, /rewrite THAT file/);
  assert.ok(proposal);
  assert.ok(proposal!.changes.some((c) => c.path === "skills/old-edits/SKILL.md" && c.after === null));
  assert.equal(getProposal(home, proposal!.id)!.status, "pending");
});

test("the research report skills ship with Syph, look distinct, and read_skill points to the kit's folder", async () => {
  const home = tempHome();
  assert.ok(listSkills(home).some((s) => s.name === "research-report-pdf"));
  assert.ok(home.exists("skills/research-report-kit/kit/make.py") && home.exists("skills/research-report-kit/new_report.py"));
  const audit = auditSkills(home, skillInfos(home, listProposals(home)));
  assert.deepEqual(audit.duplicates, [], JSON.stringify(audit.duplicates));
  assert.deepEqual(audit.empty, []);
  const r = await new ToolRegistry(builtinTools).execute("read_skill", JSON.stringify({ name: "research-report-kit" }), ctxFor(home));
  assert.ok(r.result.includes(`This skill's folder: ${home.path("skills", "research-report-kit")}`), r.result.slice(-600));
  assert.match(r.result, /Files in it: .*kit\/make\.py.*new_report\.py/);
  assert.ok(!r.result.includes("skills/research-report-kit/kit"), "file names are relative to the folder");
  // A skill without helper files reads as before.
  assert.ok(!readSkill(home, "summarise")?.includes("This skill's folder"));
});

test("an existing home gets the default skills added since it was made, once", () => {
  const home = tempHome();
  assert.equal(home.read(".syph-version")?.trim(), "4");
  // A home made before the research skills.
  rmSync(home.path("skills/research-report-pdf"), { recursive: true });
  rmSync(home.path("skills/research-report-kit"), { recursive: true });
  rmSync(home.path("skills/xlsx-studio"), { recursive: true });
  writeFileSync(home.path(".syph-version"), "1\n");
  rmSync(home.path("skills/summarise"), { recursive: true });
  home.init();
  assert.ok(home.exists("skills/research-report-pdf/SKILL.md"));
  assert.ok(home.exists("skills/research-report-kit/kit/content/00-front.html"));
  assert.ok(home.exists("skills/xlsx-studio/SKILL.md"));
  assert.ok(!home.exists("skills/summarise/SKILL.md"), "older defaults the user deleted stay deleted");
  assert.equal(home.read(".syph-version")?.trim(), "4");
  // Deleting a new one afterwards sticks too.
  rmSync(home.path("skills/research-report-kit"), { recursive: true });
  rmSync(home.path("skills/xlsx-studio"), { recursive: true });
  home.init();
  assert.ok(!home.exists("skills/research-report-kit/SKILL.md"));
  assert.ok(!home.exists("skills/xlsx-studio/SKILL.md"));
  // A skill the user already had at that path is left alone.
  writeFileSync(home.path(".syph-version"), "1\n");
  writeFileSync(home.path("skills/research-report-pdf/SKILL.md"), skillFile("research-report-pdf", "My own version.", "1. Mine."));
  home.init();
  assert.match(home.read("skills/research-report-pdf/SKILL.md") ?? "", /My own version/);
  assert.ok(home.exists("skills/research-report-kit/SKILL.md"), "a missing one is added again for a version 1 home");
});

test("a home still on the shipped research skill gets the leaner version; a changed one is kept", () => {
  const home = tempHome();
  // The skill as shipped before the split (fixture copied from the release).
  const shipped = readFileSync(join(import.meta.dirname, "fixtures", "research-report-pdf-v2.md"), "utf8").replace(/\r\n/g, "\n");
  // A version 2 home with the skill exactly as Syph shipped it (Windows line ends too), without the new files.
  writeFileSync(home.path("skills/research-report-pdf/SKILL.md"), shipped.replace(/\n/g, "\r\n"));
  rmSync(home.path("skills/research-report-pdf/writing.md"));
  rmSync(home.path("skills/research-report-pdf/build.md"));
  writeFileSync(home.path(".syph-version"), "2\n");
  home.init();
  assert.match(home.read("skills/research-report-pdf/SKILL.md") ?? "", /## Working economically/);
  assert.ok(home.exists("skills/research-report-pdf/writing.md") && home.exists("skills/research-report-pdf/build.md"));
  assert.ok(home.exists("evals/cases/longtask-report-mini.json"));
  // An edited copy (by the user or Evolve) stays as it is.
  writeFileSync(home.path("skills/research-report-pdf/SKILL.md"), shipped + "\nMy own rule.\n");
  writeFileSync(home.path(".syph-version"), "2\n");
  home.init();
  assert.match(home.read("skills/research-report-pdf/SKILL.md") ?? "", /My own rule/);
});

test("read_skill reads a skill's reference file by name, and only inside its folder", async () => {
  const home = tempHome();
  const reg = new ToolRegistry(builtinTools);
  const ok = await reg.execute("read_skill", JSON.stringify({ name: "research-report-pdf", file: "writing.md" }), ctxFor(home));
  assert.match(ok.result, /component sheet/);
  const out = await reg.execute("read_skill", JSON.stringify({ name: "research-report-pdf", file: "../../config.json" }), ctxFor(home));
  assert.equal(out.ok, false);
});

test("all prebuilt harness skills appear in the skill area, pass audit cleanly, and can be toggled and removed", () => {
  const home = tempHome();
  const expected = [
    "xlsx-studio",
    "docx-studio",
    "pdf-toolkit",
    "interactive-canvas",
    "webapp-qa",
    "code-review",
    "ship-pr",
    "security-audit",
    "morning-briefing",
    "import-harness",
  ];
  const infos = skillInfos(home, listProposals(home));
  for (const name of expected) {
    const info = infos.find((s) => s.name === name);
    assert.ok(info, `expected prebuilt skill ${name}`);
    assert.equal(info.active, true);
    assert.equal(info.createdBy, "default");
  }
  const audit = auditSkills(home, infos);
  assert.deepEqual(audit.duplicates, [], `unexpected overlap: ${JSON.stringify(audit.duplicates)}`);
  assert.deepEqual(audit.empty, []);

  // Toggle off and back on (same call path as PUT /api/skills/:name).
  commitUserChange(home, skillProposal(home, [{ action: "deactivate", name: "code-review" }], "Turned off.", "user"));
  assert.equal(listAllSkills(home).find((s) => s.name === "code-review")?.active, false);
  assert.ok(!listSkills(home).some((s) => s.name === "code-review"));
  commitUserChange(home, skillProposal(home, [{ action: "activate", name: "code-review" }], "Turned on.", "user"));
  assert.ok(listSkills(home).some((s) => s.name === "code-review"));

  // Delete a multi-file default skill (even with stray __pycache__ artifacts), confirm it stays deleted across init(), and Undo restores it.
  mkdirSync(home.path("skills/xlsx-studio/scripts/__pycache__"), { recursive: true });
  writeFileSync(home.path("skills/xlsx-studio/scripts/__pycache__/stale.pyc"), Buffer.from([0, 1, 2, 3]));
  const del = commitUserChange(home, skillProposal(home, [{ action: "delete", name: "xlsx-studio" }], "Deleted.", "user"));
  assert.equal(existsSync(home.path("skills/xlsx-studio")), false);
  assert.ok(!listAllSkills(home).some((s) => s.name === "xlsx-studio"));
  home.init();
  assert.ok(!listAllSkills(home).some((s) => s.name === "xlsx-studio"), "deleted default skill is never resurrected");
  rollbackProposal(home, del.id);
  assert.ok(home.exists("skills/xlsx-studio/scripts/xlsx_studio.mjs"));
  assert.ok(listSkills(home).some((s) => s.name === "xlsx-studio"));
});

test("xlsx-studio, docx-studio, and pdf-toolkit scripts build and inspect real files compatible with Syph previewers", () => {
  const home = tempHome();
  const ws = home.path("workspace");

  // 1. xlsx-studio: build + audit + Syph xlsxPreview check
  const xlsxSpec = join(ws, "model.json");
  const xlsxOut = join(ws, "model.xlsx");
  writeFileSync(
    xlsxSpec,
    JSON.stringify({
      theme: "navy",
      sheets: [
        {
          name: "Summary",
          columns: [
            { header: "Region", width: 20 },
            { header: "Q3", format: "currency" },
            { header: "Q4", format: "currency" },
            { header: "Growth", format: "percent" },
          ],
          rows: [
            ["North", 200, 250, "=(C2-B2)/B2"],
            ["South", 300, 450, "=(C3-B3)/B3"],
            { cells: ["Total", "=SUM(B2:B3)", "=SUM(C2:C3)", "=(C4-B4)/B4"], style: "total" },
          ],
        },
      ],
    }),
  );
  const xlsxScript = home.path("skills/xlsx-studio/scripts/xlsx_studio.mjs");
  execFileSync(process.execPath, [xlsxScript, "build", xlsxSpec, xlsxOut], { encoding: "utf8" });
  const auditOut = execFileSync(process.execPath, [xlsxScript, "audit", xlsxOut], { encoding: "utf8" });
  assert.match(auditOut, /AUDIT OK: 1 sheet\(s\).*5 formula\(s\), 0 formula errors/);
  const sheets = xlsxPreview(readFileSync(xlsxOut));
  assert.equal(sheets[0].name, "Summary");
  assert.deepEqual(sheets[0].rows[3], ["Total", "500", "700", "40%"]);

  // 2. docx-studio: build + Syph docxPreview check
  const docxSpec = join(ws, "proposal.json");
  const docxOut = join(ws, "proposal.docx");
  writeFileSync(
    docxSpec,
    JSON.stringify({
      title: "Migration Memo",
      subtitle: "Phased rollout plan",
      meta: [["Owner", "Platform"]],
      blocks: [
        { type: "callout", tone: "info", title: "Key Takeaway", text: "Cutover reduces spend by **34%**." },
        { type: "h1", text: "1. Milestones" },
        { type: "bullets", items: ["Wave 1 stateless", "Wave 2 database"] },
        { type: "table", headers: ["Wave", "Owner"], rows: [["1", "Core"]] },
      ],
    }),
  );
  const docxScript = home.path("skills/docx-studio/scripts/docx_studio.mjs");
  execFileSync(process.execPath, [docxScript, "build", docxSpec, docxOut], { encoding: "utf8" });
  const html = docxPreview(readFileSync(docxOut));
  assert.match(html, /Migration Memo/);
  assert.match(html, /<b>34%<\/b>/);
  assert.match(html, /Wave 1 stateless/);

  // 3. pdf-toolkit: info + extract-text on a valid minimal PDF
  const pdfPath = join(ws, "sample.pdf");
  const extractedPath = join(ws, "sample.txt");
  const stream = "BT /F1 12 Tf 72 720 Td (Invoice Total: $4,250.00) Tj ET";
  const pdf = `%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n3 0 obj << /Type /Page /Parent 2 0 R /Contents 4 0 R >> endobj\n4 0 obj << /Length ${stream.length} >>\nstream\n${stream}\nendstream\nendobj\n5 0 obj << /Title (Q4 Invoice) >> endobj\n%%EOF\n`;
  writeFileSync(pdfPath, pdf, "latin1");
  const pdfScript = home.path("skills/pdf-toolkit/scripts/pdf_tool.mjs");
  const infoOut = execFileSync(process.execPath, [pdfScript, "info", pdfPath], { encoding: "utf8" });
  assert.match(infoOut, /Pages:\s+1/);
  assert.match(infoOut, /Title:\s+Q4 Invoice/);
  execFileSync(process.execPath, [pdfScript, "extract-text", pdfPath, "--out", extractedPath], { encoding: "utf8" });
  assert.match(readFileSync(extractedPath, "utf8"), /Invoice Total: \$4,250\.00/);
});
