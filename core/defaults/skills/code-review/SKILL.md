---
name: code-review
description: Review git diffs or modules for real logic bugs, edge cases, regressions, and dead-code simplification without style nitpicks.
---

# Code Review & Simplify — High-Signal Bug & Complexity Pass

Perform grounded engineering code reviews (or `/simplify` cleanups on recent changes) that catch real runtime defects and unnecessary complexity while ignoring trivial formatting preferences.

## Workflow

1. **Gather exact diff & caller context:**
   - Run `git status` and `git diff` (or `git diff <base>...HEAD`) via `shell` (or Syph's `git` tool when a repo is linked).
   - Never judge a hunk in isolation: read surrounding functions, type definitions, and callers with `read_file` and `search_files` to verify invariants.

2. **Split large diffs across focused passes (`run_subagent` when >300 changed lines):**
   - **Pass A — Correctness & Regressions:** Null/undefined paths, off-by-one bounds, async race conditions, leaked timers/handles, swallowed errors, broken backwards compatibility, and missing test coverage on tricky branches.
   - **Pass B — Simplify & De-duplicate:** Dead code left behind by refactors, duplicated helpers that already exist in the repo, premature abstractions, and avoidable O(n²) or chatty I/O loops.

3. **Filter aggressively before reporting:**
   - Drop speculative "might maybe" complaints and pure style opinions that do not violate project conventions.
   - Every reported issue must name the exact `file:line`, explain the concrete failure scenario or maintenance cost, and give the minimal fix.

4. **Output or apply:**
   - **Review mode** (user asked for a review): Group findings by severity (`Critical`, `Major`, `Simplify`), ordered highest impact first, ending with a clear verdict (`Ready`, `Ready with minor fixes`, or `Blocked`).
   - **Simplify / fix mode** (user asked to clean up or simplify recent changes): Apply the surgical edits with `edit_file`, run the project's test/typecheck suite via `shell`, and summarize what was simplified.
