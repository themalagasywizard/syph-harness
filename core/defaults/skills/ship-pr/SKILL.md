---
name: ship-pr
description: Stage clean commits, run preflight checks, open or update GitHub pull requests, resolve review comments, and fix failing GitHub Actions CI.
---

# Ship PR & Autopilot — Commit, Pull Request & CI Triage

Take local changes all the way to a green, merge-ready pull request, or repair an existing PR with review feedback or red CI checks.

## Workflow

1. **Preflight state & checks (before committing or pushing):**
   - Inspect `git status`, active branch, and `git diff` (via `git` tool or `shell`). Verify no `.env`, credentials, build artifacts, or unrelated scratch files are staged.
   - Run the repository's typecheck, lint, and test commands first. Fix failures before pushing.

2. **Branch, atomic commit & push:**
   - Unless the user explicitly asked to push straight to `main`, create or switch to a descriptive topic branch (`feat/...`, `fix/...`, `chore/...`).
   - Write a concise commit message whose subject line states *why* the change exists, grouping logically distinct work into separate commits when requested (`split-to-prs` style).

3. **Open or update the Pull Request (`github_api` / `find_tools("github")`):**
   - Check if `.github/PULL_REQUEST_TEMPLATE.md` exists and follow its sections.
   - Summarize: (a) what changed and why, (b) key architectural/trade-off notes, and (c) exact verification commands run.

4. **PR Autopilot — Review comments & failing CI (when working on an open PR):**
   - **Failing CI:** Fetch check runs and failed job logs via `github_api` (`repos/{owner}/{repo}/actions/runs/...`). Reproduce the failure locally, apply the root-cause fix, re-run locally, and push.
   - **Review comments:** Fetch PR review threads and issue comments. Address clear actionable feedback in code, run tests, push, and summarize each resolved comment clearly. Ask the user before making disputed product/design trade-offs.
