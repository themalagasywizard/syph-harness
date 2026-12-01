import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { ToolContext } from "./types.ts";

/** Command output longer than this goes to a file; the model gets the start, the end, the problem lines and the path. */
export const SPILL_CHARS = 6_000;

/**
 * Keep long command output out of the context: every step re-sends it. The full text is saved in
 * the workspace (.cache/tool-output/, which the chat never lists as a deliverable) so nothing is lost.
 */
export function spillLong(text: string, ctx: Pick<ToolContext, "workspace" | "runId">, max = SPILL_CHARS): string {
  if (text.length <= max) return text;
  let saved = "";
  try {
    const dir = join(ctx.workspace, ".cache", "tool-output");
    mkdirSync(dir, { recursive: true });
    const file = join(dir, `${ctx.runId || "run"}-${Date.now().toString(36)}.txt`);
    writeFileSync(file, text);
    saved = file;
  } catch {
    /* no file: the head and tail below still carry the essentials */
  }
  const lines = text.split("\n");
  const head = text.slice(0, Math.floor(max * 0.25));
  const tail = text.slice(-Math.floor(max * 0.5));
  // Problem lines from the middle: what a build or test run usually needs fixing.
  const middle = text.slice(head.length, text.length - tail.length).split("\n");
  const problems = middle.filter((l) => /^\s*!|\b(error|failed|failure|exception|traceback|warning)\b/i.test(l)).slice(0, 40).map((l) => l.slice(0, 300));
  return [
    head,
    `…[${text.length - head.length - tail.length} chars (of ${lines.length} lines) left out to save context${saved ? `; the full output is in ${saved}, read parts with read_file and startLine/endLine` : ""}]…`,
    problems.length ? `Problem lines from the part left out:\n${problems.join("\n")}\n…` : "",
    tail,
  ]
    .filter(Boolean)
    .join("\n");
}
