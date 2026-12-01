// A Syph data folder filled with demo projects, chats, threads, tasks and proposals.
//
// Used by the contract tests (fixtures are recorded from a server running on it), by the Windows UI
// smoke test and by the Mac app's screenshots, so every app is checked against the same data.
// Everything has fixed ids and dates, so recordings are the same on every machine.
//
//   npm run syph -- demo-home <dir>      (or: node server.mjs demo-home <dir> in a packaged app)
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { Home, type ChatRecord, type Project, type Proposal, type Task, type Turn } from "@syph/core";

const T0 = Date.parse("2026-11-30T09:00:00.000Z");
const at = (minutes: number) => new Date(T0 + minutes * 60_000).toISOString();
const MODEL = "openrouter:deepseek/deepseek-chat-v3.1";

function write(path: string, value: unknown) {
  mkdirSync(join(path, ".."), { recursive: true });
  writeFileSync(path, JSON.stringify(value, null, 2));
}

export function seedDemoHome(root: string): Home {
  const home = new Home(root).init();
  home.saveConfig({
    defaults: { chatModel: MODEL, taskModel: MODEL, reflectorModel: MODEL, judgeModel: MODEL },
  } as never);
  // A stable id, so the phone-facing fixtures don't change between recordings.
  mkdirSync(home.path("secrets"), { recursive: true });
  writeFileSync(home.path("secrets", "server-id"), "srv_demo0000000000\n");

  const ws = home.path("workspace");
  mkdirSync(ws, { recursive: true });
  writeFileSync(join(ws, "market-notes.md"), "# Market notes\n\n- Three competitors ship a desktop app.\n- None of them runs agents locally.\n");
  writeFileSync(join(ws, "prices.csv"), "plan,monthly\nFree,0\nPro,12\nTeam,30\n");

  // ---- Projects ----
  const projects: Project[] = [
    { id: "p_demo_site", name: "Website relaunch", description: "New marketing site and pricing page", color: "#a9b8cc", createdAt: at(0), updatedAt: at(300), coordinatorChatId: "c_demo_coord", coordinatorWake: true },
    { id: "p_demo_research", name: "Market research", description: "Competitor landscape", color: "#a6c2ad", createdAt: at(10), updatedAt: at(200) },
  ];
  for (const p of projects) {
    write(home.path("projects", p.id, "project.json"), p);
    home.write(`projects/${p.id}/instructions.md`, p.id === "p_demo_site" ? "Keep the copy short. Use the brand colours." : "");
    mkdirSync(home.path("projects", p.id, "files"), { recursive: true });
  }
  const siteFiles = home.path("projects", "p_demo_site", "files");
  writeFileSync(join(siteFiles, "pricing.html"), "<!doctype html><title>Pricing</title><h1>Pricing</h1><p>Free, Pro and Team.</p>\n");

  // ---- Chats ----
  const chat = (c: Partial<ChatRecord> & { id: string; title: string; turns: Turn[] }): ChatRecord => ({
    createdAt: c.turns[0]?.createdAt ?? at(0),
    updatedAt: c.turns[c.turns.length - 1]?.createdAt ?? at(0),
    history: [],
    model: MODEL,
    ...c,
  });

  const chats: ChatRecord[] = [
    chat({
      id: "c_demo_hello",
      title: "Summarise the market notes",
      pinned: true,
      turns: [
        { id: "t1", role: "user", content: "Summarise market-notes.md and put the prices in a table.", createdAt: at(60) },
        {
          id: "t2",
          role: "assistant",
          model: MODEL,
          runId: "r_demo_1",
          createdAt: at(61),
          durationMs: 18_400,
          content:
            "Here is the summary of **market-notes.md**:\n\n- Three competitors ship a desktop app.\n- None of them runs agents locally.\n\n| Plan | Monthly |\n| --- | --- |\n| Free | $0 |\n| Pro | $12 |\n| Team | $30 |\n\n```bash\ncat prices.csv\n```",
          toolCalls: [
            { id: "tc1", name: "read_file", args: { path: "market-notes.md" }, result: "# Market notes …", ok: true, ms: 12 },
            { id: "tc2", name: "read_file", args: { path: "prices.csv" }, result: "plan,monthly …", ok: true, ms: 9 },
          ],
          plan: [
            { text: "Read the notes", status: "done" },
            { text: "Read the prices", status: "done" },
            { text: "Write the summary", status: "done" },
          ],
          files: [{ path: join(ws, "market-notes.md"), name: "market-notes.md", action: "modified", size: 96, rel: "market-notes.md", final: true }],
          usage: { promptTokens: 4200, completionTokens: 310, costUsd: 0.0012 } as never,
        },
      ],
    }),
    chat({
      id: "c_demo_question",
      title: "Pick a model for the report",
      turns: [
        { id: "t1", role: "user", content: "Write a long competitor report.", createdAt: at(120) },
        {
          id: "t2",
          role: "assistant",
          model: MODEL,
          createdAt: at(121),
          content: "Before I start: which depth do you want?",
          question: { question: "How deep should the report go?", options: ["A one-page brief", "A full report with charts"] },
          stopReason: "question",
        },
      ],
    }),
    chat({
      id: "c_demo_credit",
      title: "Out of credit",
      turns: [
        { id: "t1", role: "user", content: "Translate this page into French.", createdAt: at(150) },
        { id: "t2", role: "assistant", model: MODEL, createdAt: at(151), content: "", failure: { kind: "credits", provider: "openrouter", affordable: 1200 } },
      ],
    }),
    chat({
      id: "c_demo_task_run",
      title: "Morning digest",
      progressKey: "task-tk_demo_digest",
      turns: [
        { id: "t1", role: "user", content: "Summarise my unread email.", createdAt: at(30) },
        { id: "t2", role: "assistant", model: MODEL, createdAt: at(31), content: "You have **3 unread emails**. Nothing needs an answer today." },
      ],
    }),
    // A project's coordinator and two of its threads.
    chat({
      id: "c_demo_coord",
      title: "Website relaunch",
      projectId: "p_demo_site",
      role: "coordinator",
      turns: [
        { id: "t1", role: "user", content: "Build the new pricing page and check the copy.", createdAt: at(200) },
        { id: "t2", role: "assistant", model: MODEL, createdAt: at(201), content: "I started two threads: one builds the page, one reviews the copy." },
        {
          id: "t3",
          role: "assistant",
          model: MODEL,
          createdAt: at(260),
          auto: true,
          content: "The pricing page is ready for review.",
          threadUpdate: { threadId: "c_demo_thread_page", title: "Build the pricing page", state: "review_ready", summary: "Wrote pricing.html with three plans.", costUsd: 0.04, filesChanged: 1 },
        },
      ],
    }),
    chat({
      id: "c_demo_thread_page",
      title: "Build the pricing page",
      projectId: "p_demo_site",
      role: "thread",
      parentId: "c_demo_coord",
      origin: "coordinator",
      threadState: "review_ready",
      summary: "Wrote pricing.html with three plans.",
      turns: [
        { id: "t1", role: "user", content: "Build pricing.html with Free, Pro and Team.", createdAt: at(202) },
        {
          id: "t2",
          role: "assistant",
          model: MODEL,
          createdAt: at(259),
          durationMs: 3_400_000,
          content: "Done. **pricing.html** has the three plans.",
          toolCalls: [{ id: "tc1", name: "write_file", args: { path: "pricing.html" }, result: "Wrote 92 bytes", ok: true, ms: 4 }],
          files: [{ path: join(siteFiles, "pricing.html"), name: "pricing.html", action: "created", size: 92, rel: "pricing.html", final: true }],
        },
      ],
    }),
    chat({
      id: "c_demo_thread_copy",
      title: "Review the copy",
      projectId: "p_demo_site",
      role: "thread",
      parentId: "c_demo_coord",
      origin: "coordinator",
      threadState: "blocked",
      summary: "Needs the brand tone guide.",
      turns: [{ id: "t1", role: "user", content: "Review the copy on the pricing page.", createdAt: at(203) }],
    }),
  ];
  for (const c of chats) write(home.path("chats", `${c.id}.json`), c);

  // ---- Tasks ----
  const tasks: Task[] = [
    { id: "tk_demo_digest", name: "Morning digest", prompt: "Summarise my unread email.", schedule: "0 8 * * 1-5", enabled: true, createdAt: at(0), lastRun: at(30), lastStatus: "ok", lastChatId: "c_demo_task_run" },
    { id: "tk_demo_report", name: "Weekly competitor check", prompt: "Look for news about our competitors.", schedule: "0 18 * * 0", projectId: "p_demo_research", enabled: false, createdAt: at(0), lastStatus: "never" },
  ];
  write(home.path("tasks.json"), tasks);

  // ---- Evolve ----
  const proposals: Proposal[] = [
    {
      id: "pr_demo_skill",
      kind: "skill",
      title: "Add a skill for pricing tables",
      reason: "Three chats this week built pricing tables by hand.",
      changes: [],
      diff: "--- a/skills/pricing-table/SKILL.md\n+++ b/skills/pricing-table/SKILL.md\n@@\n+# Pricing table\n+Build a table with one column per plan.\n",
      source: "reflector",
      status: "pending",
      createdAt: at(280),
    },
  ];
  for (const p of proposals) write(home.path("proposals", `${p.id}.json`), p);

  return home;
}

/** Fixed ids used by tests and screenshots. */
export const DEMO = {
  chat: "c_demo_hello",
  question: "c_demo_question",
  credit: "c_demo_credit",
  coordinator: "c_demo_coord",
  thread: "c_demo_thread_page",
  project: "p_demo_site",
  task: "tk_demo_digest",
  proposal: "pr_demo_skill",
} as const;
