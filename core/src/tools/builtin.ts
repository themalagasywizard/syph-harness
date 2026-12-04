import { exec, execFile } from "node:child_process";
import { existsSync, readdirSync, readFileSync, statSync, writeFileSync, mkdirSync } from "node:fs";
import { dirname, isAbsolute, join, relative, resolve, sep } from "node:path";
import { z } from "zod";
import { auditSkills, findSkill, listSkills, readSkill, recordSkillUse, SKILL_NAME, skillFile, skillFiles, skillInfos, skillProposal, type SkillAction } from "../skills.ts";
import { listProposals } from "../evolve/proposals.ts";
import { headTail, truncate } from "../util.ts";
import { scopeViolation } from "../scope.ts";
import { folderFor, within } from "../folders.ts";
import { commandReport, defaultShell, WIN, type ShellKind } from "../terminal.ts";
import { defineTool, type Tool, type ToolContext } from "./types.ts";

/** Refuse a write the task's contract puts out of bounds. Permissions, not prose. */
function checkScope(ctx: ToolContext, abs: string) {
  const c = ctx.hooks.contract?.get();
  const folder = within(ctx.workspace, abs) ? null : folderFor(ctx.folders ?? [], abs);
  if (!folder) {
    const v = scopeViolation(c, relative(ctx.workspace, abs));
    if (v) throw new Error(v.replace(/^Error: /, ""));
    return;
  }
  // In a linked folder the contract's paths may be written relative to the folder or in full.
  const vs = [scopeViolation(c, relative(folder.path, abs)), scopeViolation(c, abs.replace(/\\/g, "/"))];
  const never = vs.find((v) => v?.includes("off limits"));
  if (never) throw new Error(never.replace(/^Error: /, ""));
  if (vs.every(Boolean)) throw new Error(vs[0]!.replace(/^Error: /, ""));
}

/**
 * Resolve a path the model gave. Relative paths are in the workspace. Absolute ones may be in the
 * workspace or in a folder the user linked; writing needs a folder linked with write access.
 */
export function resolvePath(ctx: Pick<ToolContext, "workspace" | "folders">, p: string, mode: "read" | "write" = "read") {
  const raw = (p || ".").trim();
  const abs = isAbsolute(raw) ? resolve(raw) : resolve(ctx.workspace, raw);
  if (within(ctx.workspace, abs)) return abs;
  const folder = folderFor(ctx.folders ?? [], abs);
  if (!folder) {
    const linked = (ctx.folders ?? []).map((f) => f.path);
    throw new Error(`Path is outside the workspace${linked.length ? ` and the linked folders (${linked.join(", ")})` : " (no folder is linked)"}: ${p}. Ask the user to link the folder if you need it.`);
  }
  if (mode === "write" && folder.access !== "write") throw new Error(`${folder.path} is linked read-only, so ${p} can't be changed. Ask the user to allow writing in it.`);
  return abs;
}

const inWorkspace = (ctx: ToolContext, p: string, mode: "read" | "write" = "read") => resolvePath(ctx, p, mode);

const SKIP = new Set(["node_modules", ".git", "dist", ".next", ".netlify", ".turbo", ".nuxt", ".svelte-kit", ".parcel-cache", "coverage", ".venv", "__pycache__", ".cache"]);

function walk(dir: string, base: string, out: string[], depth: number, max: number) {
  if (depth < 0 || out.length >= max) return;
  for (const name of readdirSync(dir).sort()) {
    if (SKIP.has(name)) continue;
    const full = join(dir, name);
    const rel = relative(base, full).split(sep).join("/");
    if (statSync(full).isDirectory()) {
      out.push(rel + "/");
      walk(full, base, out, depth - 1, max);
    } else out.push(rel);
    if (out.length >= max) return;
  }
}

export const listFiles = defineTool({
  name: "list_files",
  description: "List files and folders in the workspace or a linked folder (full path), recursive up to a depth. Use before reading paths you have not seen.",
  schema: z.object({ path: z.string().default("."), depth: z.number().int().min(0).max(6).default(3) }),
  permission: "auto",
  run: ({ path, depth }, ctx) => {
    const abs = inWorkspace(ctx, path);
    if (!existsSync(abs)) return `No such folder: ${path}`;
    const out: string[] = [];
    walk(abs, abs, out, depth, 400);
    return out.length ? out.join("\n") : "(empty)";
  },
});

/** Lines read_file returns when no range is given: enough for most files, small enough to keep context lean. */
export const READ_DEFAULT_LINES = 400;

export const readFile = defineTool({
  name: "read_file",
  description: `Read a text file from the workspace or a linked folder. Without a range it returns the first ${READ_DEFAULT_LINES} lines and says how many there are; pass startLine/endLine (1-based, inclusive) for other parts.`,
  schema: z.object({ path: z.string(), startLine: z.number().int().positive().optional(), endLine: z.number().int().positive().optional() }),
  permission: "auto",
  run: ({ path, startLine, endLine }, ctx) => {
    const abs = inWorkspace(ctx, path);
    if (!existsSync(abs)) return `Error: file not found: ${path}. List its folder with list_files to see what is there.`;
    if (statSync(abs).isDirectory()) return `Error: ${path} is a folder, not a file. Use list_files on it.`;
    const text = readFileSync(abs, "utf8");
    const lines = text.split("\n");
    const from = startLine ?? 1;
    const to = Math.min(lines.length, endLine ?? (startLine ? lines.length : READ_DEFAULT_LINES));
    if (from > lines.length) return `Error: ${path} has only ${lines.length} lines; startLine ${from} is past the end.`;
    const part = lines.slice(from - 1, to).join("\n");
    // A file that itself starts with "Error" gets a header, so it isn't mistaken for a failed call.
    const whole = from === 1 && to === lines.length && !/^Error\b/.test(part);
    return truncate(whole ? part : `[${path}: lines ${from}-${to} of ${lines.length}${to < lines.length ? `; read more with startLine=${to + 1}` : ""}]\n${part}`, 24_000);
  },
});

export const writeFile = defineTool({
  name: "write_file",
  description: "Create or overwrite a file in the workspace, or in a folder linked with write access (full path), with the given content.",
  schema: z.object({ path: z.string(), content: z.string() }),
  permission: "auto",
  run: ({ path, content }, ctx) => {
    const abs = inWorkspace(ctx, path, "write");
    checkScope(ctx, abs);
    const existed = existsSync(abs);
    mkdirSync(dirname(abs), { recursive: true });
    writeFileSync(abs, content);
    return `Wrote ${content.length} characters to ${path}${existed ? " (replaced the old file)" : " (new file)"}`;
  },
});

export const editFile = defineTool({
  name: "edit_file",
  description: "Replace an exact snippet in a file in the workspace or a folder linked with write access. old_text must match exactly once; include surrounding lines to make it unique.",
  schema: z.object({ path: z.string(), old_text: z.string().min(1), new_text: z.string() }),
  permission: "auto",
  run: ({ path, old_text, new_text }, ctx) => {
    const abs = inWorkspace(ctx, path, "write");
    if (!existsSync(abs)) return `Error: file not found: ${path}`;
    checkScope(ctx, abs);
    const src = readFileSync(abs, "utf8");
    const count = src.split(old_text).length - 1;
    if (count === 1) {
      writeFileSync(abs, src.replace(old_text, () => new_text));
      return `Edited ${path}`;
    }
    if (count > 1) return `Error: old_text matches ${count} times. Include more surrounding text.`;
    // Fallback for CRLF/LF mismatch on Windows while preserving the file's original line endings.
    const normSrc = src.replace(/\r\n/g, "\n");
    const normOld = old_text.replace(/\r\n/g, "\n");
    const normCount = normSrc.split(normOld).length - 1;
    if (normCount === 0) return "Error: old_text not found. Read the file and copy the snippet exactly.";
    if (normCount > 1) return `Error: old_text matches ${normCount} times. Include more surrounding text.`;
    const updated = normSrc.replace(normOld, () => new_text.replace(/\r\n/g, "\n"));
    writeFileSync(abs, src.includes("\r\n") ? updated.replace(/\n/g, "\r\n") : updated);
    return `Edited ${path}`;
  },
});

export const searchFiles = defineTool({
  name: "search_files",
  description: "Search files in the workspace or a linked folder for a text or regex pattern. Returns matching lines with paths and line numbers.",
  schema: z.object({ pattern: z.string(), path: z.string().default("."), regex: z.boolean().default(false) }),
  permission: "auto",
  run: ({ pattern, path, regex }, ctx) => {
    const base = inWorkspace(ctx, path);
    const files: string[] = [];
    walk(base, base, files, 8, 3000);
    const scan = (useRegex: boolean) => {
      let re: RegExp | null = null;
      if (useRegex) re = new RegExp(pattern, "i");
      const found: string[] = [];
      for (const f of files) {
        if (f.endsWith("/")) continue;
        let text: string;
        try {
          text = readFileSync(join(base, f), "utf8");
        } catch {
          continue;
        }
        if (text.includes("\u0000")) continue;
        text.split("\n").forEach((line, i) => {
          if (found.length < 200 && (re ? re.test(line) : line.toLowerCase().includes(pattern.toLowerCase()))) {
            found.push(`${f}:${i + 1}: ${line.trim().slice(0, 200)}`);
          }
        });
      }
      return found;
    };
    let hits = scan(regex);
    let autoRegex = false;
    if (!hits.length && !regex && (pattern.includes("|") || /\\[bdsSwW]|^\^|\$$/.test(pattern))) {
      try {
        hits = scan(true);
        if (hits.length) autoRegex = true;
      } catch {
        /* invalid regex; keep empty literal result */
      }
    }
    if (!hits.length) return `No matches for "${pattern}" in ${files.filter((f) => !f.endsWith("/")).length} files under ${path}.`;
    const prefix = autoRegex ? "[matched as regex]\n" : "";
    return hits.length >= 200 ? `${prefix}${hits.join("\n")}\n[stopped at 200 matches: narrow the pattern or the path]` : `${prefix}${hits.join("\n")}`;
  },
});


export { SPILL_CHARS, spillLong } from "./spill.ts";
import { spillLong } from "./spill.ts";

/** PowerShell on Windows, the default POSIX shell elsewhere. */
export function runShell(command: string, cwd: string, timeoutMs: number, signal?: AbortSignal) {
  return new Promise<string>((res) => {
    const done = (err: any, stdout: string, stderr: string) => {
      const code = err ? (typeof err.code === "number" ? err.code : err.killed ? "timeout" : 1) : 0;
      res(`exit code: ${code}\n--- stdout ---\n${headTail(stdout, 10_000)}\n--- stderr ---\n${headTail(stderr, 4_000)}`);
    };
    const opts = { cwd, timeout: timeoutMs, maxBuffer: 4 * 1024 * 1024, windowsHide: true, signal };
    if (WIN) execFile("powershell.exe", ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", command], opts, done);
    else exec(command, opts, done);
  });
}

/** Where a command runs: the folder the model named (workspace or a linked folder), else the first writable linked folder, else the workspace. */
export function commandCwd(ctx: Pick<ToolContext, "workspace" | "folders">, cwd?: string): { abs: string; writable: boolean; linked: boolean } {
  const folders = ctx.folders ?? [];
  if (!cwd) {
    const primary = folders.find((f) => f.access === "write" && existsSync(f.path));
    return primary ? { abs: primary.path, writable: true, linked: true } : { abs: ctx.workspace, writable: true, linked: false };
  }
  const abs = resolvePath(ctx, cwd, "read");
  if (!existsSync(abs) || !statSync(abs).isDirectory()) throw new Error(`No folder at ${abs}.`);
  if (within(ctx.workspace, abs)) return { abs, writable: true, linked: false };
  return { abs, writable: folderFor(folders, abs)?.access === "write", linked: true };
}

const shellSchema = z.object({
  command: z.string().min(1),
  cwd: z.string().optional().describe("Folder to run in: a linked folder (full path) or a workspace folder. Default: the first linked folder with write access, else the workspace."),
  timeoutSec: z.number().int().min(1).max(3600).default(120),
  background: z.boolean().default(false).describe("Start it and return at once (servers, watchers, long builds). Read it later with command_output, stop it with stop_command."),
  ...(WIN ? { shell: z.enum(["powershell", "cmd"]).default("powershell").describe("powershell (default) or cmd.") } : {}),
});

export const shell = defineTool({
  name: "shell",
  description: `Run a ${WIN ? "PowerShell (or cmd)" : "shell (sh)"} command on the user's computer, in a linked folder or the workspace, and return its output and exit code. The user sees it in the chat's command log and can stop it; depending on their settings they are asked first.`,
  schema: shellSchema,
  permission: "ask",
  needsApproval: (args, ctx) => {
    const where = commandCwd(ctx, args.cwd);
    return `Syph wants to run a command in ${where.abs}${where.writable ? "" : " (a read-only folder)"}.`;
  },
  run: async (args, ctx) => {
    const { command, timeoutSec, background } = args;
    const kind = ((args as { shell?: ShellKind }).shell ?? defaultShell()) as ShellKind;
    const where = commandCwd(ctx, args.cwd);
    if (!ctx.terminal) return runShell(command, where.abs, timeoutSec * 1000, ctx.signal);
    const { entry, done } = ctx.terminal.start({ command, cwd: where.abs, shell: kind, chatId: ctx.chatId, runId: ctx.runId, timeoutMs: background ? 0 : timeoutSec * 1000, signal: ctx.signal, background });
    ctx.hooks.terminal?.(entry);
    if (background) {
      // Give it a moment: a command that fails at once should say so now.
      const early = await Promise.race([done, new Promise<null>((r) => setTimeout(() => r(null), 3000))]);
      if (early) {
        ctx.hooks.terminal?.(early);
        return early.status === "done" ? commandReport(early) : `Error: the command ended at once.\n${commandReport(early)}`;
      }
      return `Started in the background as ${entry.id} in ${where.abs}. Output so far:\n${entry.output.slice(-3000) || "(none yet)"}\nRead more with command_output, stop it with stop_command.`;
    }
    const end = await done;
    ctx.hooks.terminal?.(end);
    const report = spillLong(commandReport(end), ctx);
    return end.status === "stopped" ? `Error: the user stopped this command.\n${report}` : end.status === "timeout" ? `Error: the command timed out after ${timeoutSec}s.\n${report}` : report;
  },
});

export const commandOutput = defineTool({
  name: "command_output",
  description: "Read the output of a command started with shell (for example a background server), and whether it is still running.",
  schema: z.object({ id: z.string() }),
  permission: "auto",
  run: ({ id }, ctx) => {
    const e = ctx.terminal?.get(id);
    if (!e || e.chatId !== ctx.chatId) return `Error: no command ${id} in this chat.`;
    return `${e.status === "running" ? "still running" : e.status}\n${spillLong(commandReport(e), ctx)}`;
  },
});

export const stopCommand = defineTool({
  name: "stop_command",
  description: "Stop a command started with shell (and everything it started).",
  schema: z.object({ id: z.string() }),
  permission: "auto",
  run: async ({ id }, ctx) => {
    const e = ctx.terminal?.get(id);
    if (!e || e.chatId !== ctx.chatId) return `Error: no command ${id} in this chat.`;
    if (!ctx.terminal!.stop(id)) return `${id} already ended (${e.status}).`;
    return `Stopped ${id}.`;
  },
});

export const WEB_PAGE_CHARS = 12_000;

export const webFetch = defineTool({
  name: "web_fetch",
  description: `Fast headless HTTP fetch for a web page or JSON API URL (HTML is reduced to readable text), ${WEB_PAGE_CHARS} characters at a time. Prefer web_search + web_fetch (or shell scripts for batch HTTP/DNS/API checks) over the slow visible in-app browser. Pass offset to read further.`,
  schema: z.object({ url: z.string().url(), offset: z.number().int().min(0).default(0) }),
  permission: "auto",
  run: async ({ url, offset }, ctx) => {
    const res = await fetch(url, {
      signal: ctx.signal ?? AbortSignal.timeout(20_000),
      headers: {
        "user-agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
        accept: "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8",
        "accept-language": "fr-FR,fr;q=0.9,en-US;q=0.8,en;q=0.7",
      },
    });
    const type = res.headers.get("content-type") ?? "";
    let text = await res.text();
    if (type.includes("html")) text = htmlToText(text);
    const part = text.slice(offset, offset + WEB_PAGE_CHARS);
    const more = offset + WEB_PAGE_CHARS < text.length ? `\n[characters ${offset}-${offset + part.length} of ${text.length}; read more with offset=${offset + WEB_PAGE_CHARS}]` : "";
    if (!res.ok) return `Error: HTTP ${res.status} from ${url}\n${part.slice(0, 2000)}`;
    return `HTTP ${res.status}\n${part || "(the page has no text)"}${more}`;
  },
});

export function htmlToText(html: string) {
  return html
    .replace(/<(script|style|noscript|svg)[\s\S]*?<\/\1>/gi, "")
    .replace(/<\/(p|div|h[1-6]|li|tr|br|section|article)>/gi, "\n")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<[^>]+>/g, "")
    .replace(/&nbsp;/g, " ")
    .replace(/&amp;/g, "&")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/[ \t]+/g, " ")
    .replace(/\n\s*\n+/g, "\n\n")
    .trim();
}

export const readSkillTool = defineTool({
  name: "read_skill",
  description: "Load the full instructions of a skill listed in the system prompt. Pass file to read one of the skill's reference files (named at the end of its instructions) when it tells you to.",
  schema: z.object({ name: z.string(), file: z.string().optional().describe("A text file in the skill's folder, e.g. reference.md") }),
  permission: "auto",
  run: ({ name, file }, ctx) => {
    if (file) {
      const s = findSkill(ctx.home, name);
      if (!s) return `Error: no skill named "${name}".`;
      const rel = file.replace(/\\/g, "/").replace(/^\.?\//, "");
      if (rel.split("/").includes("..") || !/\.(md|txt|json|ya?ml|css|html?)$/i.test(rel)) return "Error: pass the name of a text file inside the skill's folder, such as reference.md.";
      const text = ctx.home.read(`skills/${s.dir}/${rel}`);
      return text === null ? `Error: the skill ${s.name} has no file ${rel}.` : text;
    }
    const text = readSkill(ctx.home, name);
    if (text === null) {
      const off = findSkill(ctx.home, name, { includeInactive: true });
      return off ? `The skill "${off.name}" is switched off. Work without it, or propose turning it back on with propose_skill_changes.` : `No skill named "${name}". Available: ${listSkills(ctx.home).map((s) => s.name).join(", ")}`;
    }
    recordSkillUse(ctx.home, findSkill(ctx.home, name)?.name ?? name);
    return text;
  },
});

export const proposeSkill = defineTool({
  name: "propose_skill",
  description: "Propose a new reusable skill, or a rewrite of an existing one (pass its exact name to rewrite it in place; never add a second skill for the same job). Use `replaces` to merge: the named skills are deleted in the same change. The user approves it in Evolve before it is used.",
  schema: z.object({
    name: z.string().regex(SKILL_NAME, "kebab-case"),
    description: z.string().describe("One line: when to use this skill."),
    body: z.string().describe("Numbered steps a capable model can follow."),
    reason: z.string().describe("Why this skill is worth having."),
    replaces: z.array(z.string()).optional().describe("Existing skills this one makes redundant (merged into it). They are deleted when the user accepts."),
  }),
  permission: "auto",
  run: ({ name, description, body, reason, replaces }, ctx) => {
    const existing = findSkill(ctx.home, name, { includeInactive: true });
    const path = existing?.path ?? `skills/${name}/SKILL.md`;
    const gone = [...new Set((replaces ?? []).filter((r) => r !== name && r !== existing?.dir))];
    const missing = gone.filter((r) => !findSkill(ctx.home, r, { includeInactive: true }));
    if (missing.length) return `No skill named ${missing.map((m) => `"${m}"`).join(", ")}. Call list_skills to see the exact names.`;
    const files = [{ path, content: skillFile(existing?.name ?? name, description, body) }, ...gone.flatMap((r) => skillFiles(ctx.home, findSkill(ctx.home, r, { includeInactive: true })!.dir).map((p) => ({ path: p, content: null })))];
    const title = gone.length ? `Merge ${gone.join(", ")} into skill ${name}` : `${existing ? "Update" : "Add"} skill ${name}`;
    try {
      const p = ctx.propose({ kind: "skill", title, reason, files, source: "agent" });
      return `Proposed ${gone.length ? "merging into" : "skill"} "${name}" (${p.id}). It waits for the user's approval in Evolve.`;
    } catch (e) {
      return `${(e as Error).message}`;
    }
  },
});

export const listSkillsTool = defineTool({
  name: "list_skills",
  description: "List every skill (including switched-off ones) with how often each was used, plus a first pass at likely duplicates, unused and empty skills. Use it when asked to tidy, review or prune skills, then read the suspects with read_file (skills/<name>/SKILL.md) before proposing anything.",
  schema: z.object({}),
  permission: "auto",
  run: (_args, ctx) => {
    const infos = skillInfos(ctx.home, listProposals(ctx.home));
    if (!infos.length) return "There are no skills yet.";
    const audit = auditSkills(ctx.home, infos);
    const rows = infos.map((s) => `- ${s.name}${s.active ? "" : " [off]"}: ${s.description || "(no description)"} — used ${s.usage.uses}×${s.usage.lastUsed ? `, last ${s.usage.lastUsed.slice(0, 10)}` : ""}; ${s.versions} version${s.versions === 1 ? "" : "s"}${s.pending.length ? `; change waiting in Evolve (${s.pending.map((p) => p.id).join(", ")})` : ""}; ${s.path}`);
    const flags = [
      audit.duplicates.length ? `Likely duplicates (word overlap, check them yourself):\n${audit.duplicates.map((d) => `- ${d.skills.join(" + ")} (${Math.round(d.similarity * 100)}% alike)`).join("\n")}` : "No obvious duplicates by word overlap. Still read skills that cover nearby jobs: two skills can contradict each other with different words.",
      audit.unused.length ? `Never used:\n${audit.unused.map((u) => `- ${u.name} (${u.ageDays} days old)`).join("\n")}` : "",
      audit.empty.length ? `Too thin to help:\n${audit.empty.map((n) => `- ${n}`).join("\n")}` : "",
    ].filter(Boolean);
    return `${infos.length} skills (${infos.filter((s) => s.active).length} on).\n${rows.join("\n")}\n\n${flags.join("\n\n")}\n\nTo clean up: propose_skill with \`replaces\` to merge duplicates into one, or propose_skill_changes to edit, switch off or delete. Everything waits for the user in Evolve.`;
  },
});

const skillActionSchema = z.object({
  action: z.enum(["edit", "deactivate", "activate", "delete"]),
  name: z.string().describe("Exact skill name from list_skills."),
  description: z.string().optional().describe("edit only: the new one-line description."),
  body: z.string().optional().describe("edit only: the full new instructions (replaces the old body)."),
});

export const proposeSkillChanges = defineTool({
  name: "propose_skill_changes",
  description: "Propose editing, switching off (deactivate), switching back on (activate) or deleting one or more skills, as ONE change the user approves in Evolve. Prefer deactivate when unsure whether a skill still helps; delete duplicates and skills that contradict a better one.",
  schema: z.object({
    changes: z.array(skillActionSchema).min(1),
    reason: z.string().describe("Why: e.g. which skills duplicate or contradict each other, or why one is not useful."),
  }),
  permission: "auto",
  run: ({ changes, reason }, ctx) => {
    let input;
    try {
      input = skillProposal(ctx.home, changes as SkillAction[], reason, "agent");
    } catch (e) {
      return `${(e as Error).message} Call list_skills to see the exact names and states.`;
    }
    try {
      const p = ctx.propose(input);
      return `Proposed "${p.title}" (${p.id}). Nothing changes until the user accepts it in Evolve.`;
    } catch (e) {
      return `${(e as Error).message}`;
    }
  },
});

export const proposeMemory = defineTool({
  name: "propose_memory",
  description: "Propose saving a lasting, reusable fact or preference about the user or current project (never one-off task data or single-item trivia). The user approves it before it is saved.",
  schema: z.object({ fact: z.string().describe("One short reusable line, e.g. 'Prefers metric units.'"), scope: z.enum(["user", "project"]).default("user") }),
  permission: "auto",
  run: ({ fact, scope }, ctx) => {
    const path = scope === "project" && ctx.projectId ? `memory/project-${ctx.projectId}.md` : "memory/user.md";
    const before = ctx.home.read(path) ?? (scope === "project" ? "# Project memory\n\n" : "# About the user\n\n");
    const line = `- ${fact.trim().replace(/^-\s*/, "")}`;
    if (before.includes(line)) return "Already in memory.";
    if (listProposals(ctx.home).some((p) => p.status === "pending" && p.changes.some((c) => c.path === path && (c.after ?? "").includes(line)))) {
      return "Already queued for approval in Evolve.";
    }
    try {
      const p = ctx.propose({ kind: "memory", title: `Remember: ${fact.slice(0, 60)}`, reason: "Learned in conversation.", files: [{ path, content: before.replace(/\s*$/, "\n") + line + "\n" }], source: "agent" });
      return `Proposed memory update (${p.id}). The user will approve it in Evolve; meanwhile, apply the preference in this conversation.`;
    } catch (e) {
      return `${(e as Error).message}`;
    }
  },
});

export const createTaskTool = defineTool({
  name: "create_task",
  description: "Schedule a prompt to run automatically on a cron schedule (5 fields: minute hour day month weekday).",
  schema: z.object({ name: z.string(), prompt: z.string(), schedule: z.string() }),
  permission: "ask",
  run: (args, ctx) => {
    if (!ctx.hooks.createTask) return "Tasks are not available here.";
    const t = ctx.hooks.createTask({ ...args, projectId: ctx.projectId });
    return `Created task ${t.id} "${args.name}" (${args.schedule}).`;
  },
});

export const subagent = defineTool({
  name: "run_subagent",
  description: "Delegate a self-contained subtask to a fresh agent with the same tools. Returns its final answer. Use for independent research or work that would clutter this conversation.",
  schema: z.object({ prompt: z.string() }),
  permission: "auto",
  run: async ({ prompt }, ctx) => (ctx.hooks.runSubagent ? ctx.hooks.runSubagent(prompt) : "Sub-agents are not available here."),
});

export const builtinTools: Tool[] = [listFiles, readFile, writeFile, editFile, searchFiles, shell, commandOutput, stopCommand, webFetch, readSkillTool, listSkillsTool, proposeSkill, proposeSkillChanges, proposeMemory, createTaskTool, subagent] as Tool[];
