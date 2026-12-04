---
name: import-harness
description: Import and adapt existing skills, coding rules, and preferences from Claude Code, Cursor, Codex, or AGENTS.md into Syph Evolve proposals.
---

# Import Harness — Migrate Skills & Rules from Claude, Cursor, or Codex

Bring a user's existing workflows and preferences from other coding harnesses into Syph cleanly without duplicating built-in skills or importing incompatible tool names.

## Workflow

1. **Locate source configurations:**
   - Check the workspace or linked folders for `.claude/skills/`, `.claude/commands/`, `CLAUDE.md`, `.cursor/skills/`, `.cursor/rules/`, `.codex/skills/`, `.agents/skills/`, or `AGENTS.md`.
   - If the user wants to import from their global home folders (`~/.claude`, `~/.cursor`, `~/.codex`, `~/.agents`) and those folders are not linked yet, ask them to link the folder with **Only read** access via the folder button under the chat box.

2. **Audit existing Syph skills & memory first:**
   - Call `list_skills` so you see every active and switched-off Syph skill before proposing anything.

3. **Translate & filter candidates:**
   - **Reusable multi-step workflows** (`SKILL.md`, `.claude/commands/*.md`, `.mdc` playbooks): Adapt hardcoded foreign tool names (`Bash` -> `shell`, `Read`/`Write`/`Edit` -> `read_file`/`write_file`/`edit_file`, `WebFetch` -> `web_fetch`, `Task` -> `run_subagent`) into clean kebab-case Syph skills. Skip skills that merely duplicate a built-in Syph skill unless the user's version adds domain-specific rules (in which case merge or scope it clearly).
   - **Durable user/project preferences** (concise coding conventions, language/unit preferences, stack rules in `CLAUDE.md` / `AGENTS.md`): Distill into short one-line facts via `propose_memory` (`scope: "user"` or `"project"`).

4. **Queue in Evolve & summarize:**
   - Call `propose_skill` for each adapted skill and `propose_memory` for each lasting preference so every imported item waits safely in **Evolve** (and appears on the **Skills** page once accepted).
   - Summarize what was queued, what was adapted, and anything skipped as redundant.
