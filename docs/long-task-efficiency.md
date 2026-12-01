# Long-task token efficiency

Long runs used to keep re-sending everything until the history reached 60% of the model's
window. On a 1M-token model (MiniMax M3.1) that is about 600K tokens on every step. These
settings bound what a step re-sends without changing the model, the skills or their checks.

## What the harness does

| Part | Where | Default | Setting (`config.json` → `agent`) |
| --- | --- | --- | --- |
| Context budget: trim old tool output, then fold the older middle of the run into a summary, once a step would send more than this | `core/src/context.ts`, `core/src/loop.ts` | 128,000 tokens (or 60% of a smaller window) | `contextBudget` (0 restores the old 60%-of-window rule) |
| Old thinking: only the last two assistant steps send their `reasoning_content` back; the next turn gets none | `dropOldReasoning` in `core/src/context.ts` | on | none |
| Spill: a tool result over the limit is saved to `.cache/tool-output/<run>/` in the workspace; the context keeps the start, the end and the path | `core/src/spill.ts`, `core/src/tools/registry.ts` | 12,000 characters | `spillChars` (0 turns it off) |
| Pause and resume: when the provider's usage window or balance runs out mid-run, the run stops with stop reason `paused`, its work stays in the chat history, and Syph continues the chat by itself a minute after the window resets (MiniMax plans and ChatGPT report the reset time) | `core/src/loop.ts`, `core/src/harness.ts` | on, at most 3 automatic tries in a row | `autoResume` |

`read_file`, `read_skill` and the bookkeeping tools are never spilled: the model asked for that
exact text.

## Measuring: cost per verified task

A saving only counts if the work still passes its checks, so the number to watch is spend (and
prompt tokens) divided by runs whose checks all passed.

1. **Where a past run's tokens went.** On the computer that ran it:

   ```
   npm run syph -- trace-cost ~/.syph/traces            # every trace, largest first
   npm run syph -- trace-cost ~/.syph/traces/2026-12-01/run_xxx.jsonl
   npm run syph -- trace-cost latest --budget 128000
   ```

   It prints steps, prompt/cached/output tokens, average and peak context, the tools whose output
   was heaviest, whether the done-when checks passed, and a projection of the prompt tokens with
   each step capped at the budget. The projection is arithmetic on the trace, not a measured run.

2. **The report eval.** `evals/cost/` holds two small research-brief cases (3 and 6 long notes
   files, with superseded figures to ignore). A run is verified when `report.md` has the three
   sections, every confirmed figure and every source name, under 900 words.

   ```
   npm run syph -- cost minimax:MiniMax-M3.1 --samples 3
   npm run syph -- cost minimax:MiniMax-M3.1 --case cost-report-brief
   ```

   This spends real tokens. Results are saved to `evals/cost-results/` with the context budget
   and spill limit used, and each run is compared with the previous one for the same model. To
   compare against the old behaviour, run it once with `contextBudget: 0, spillChars: 0`.
