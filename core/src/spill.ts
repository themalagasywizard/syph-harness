// Large tool outputs go to a file; the context keeps a preview and the path. A 40k-character
// search result or log is otherwise re-sent on every later step of a long run.
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { headTail } from "./util.ts";

/** Under the workspace's .cache, so the chat never lists these as deliverables. */
export const SPILL_DIR = ".cache/tool-output";
export const DEFAULT_SPILL_CHARS = 12_000;
/** Characters of a spilled output that stay in the context (start and end). */
export const SPILL_PREVIEW = 4_000;
/** A spilled file is capped too, so a runaway command can't fill the disk. */
const SPILL_MAX_FILE = 5_000_000;
/** Tools whose output the model asked for by exact range or must see whole. */
export const NO_SPILL = new Set(["read_file", "read_skill", "find_tools", "update_plan", "set_contract", "note_progress", "ask_user"]);

let seq = 0;
const safe = (s: string) => s.replace(/[^\w.-]+/g, "_").slice(0, 60);

/**
 * Save `text` under the workspace and return what the model sees instead: the start and end of
 * the output and how to read the rest. Returns null when it can't be saved (the caller keeps the text).
 */
export function spillToolResult(workspace: string, runId: string, tool: string, text: string, preview = SPILL_PREVIEW): string | null {
  const dir = `${SPILL_DIR}/${safe(runId)}`;
  const rel = `${dir}/${String(++seq).padStart(4, "0")}-${safe(tool)}.txt`;
  try {
    mkdirSync(join(workspace, dir), { recursive: true });
    writeFileSync(join(workspace, rel), text.length > SPILL_MAX_FILE ? text.slice(0, SPILL_MAX_FILE) : text);
  } catch {
    return null;
  }
  const lines = text.split("\n").length;
  return `${headTail(text, preview)}\n[This output was ${text.length} characters (${lines} lines), too long to keep in context. The full text is saved at ${rel}. Read the parts you need with read_file (startLine/endLine), or search_files with path \"${dir}\", instead of running the tool again.]`;
}
