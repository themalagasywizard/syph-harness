---
name: morning-briefing
description: Compile a daily executive briefing from connected Gmail inboxes, Google Calendar, Google Tasks, and GitHub notifications, or schedule it as a Task.
---

# Morning Briefing & Inbox Triage

Synthesize a concise, high-signal daily digest across the user's connected apps, or configure it as an automated recurring Task.

## Workflow

1. **Discover active connectors (`find_tools`):**
   - Call `find_tools` for `"gmail calendar tasks"` and `"github"` to see which read-only connector tools are available and signed in. Never fabricate emails, meetings, or PRs if a connector is disconnected — tell the user which connector to enable on the **Connectors** page.

2. **Gather signals across accounts (read-only tools only):**
   - **Calendar:** List today's events (and tomorrow morning's first conflict/prep item), noting attendees, video links, and back-to-back gaps. Use `account: "all"` when multiple Google accounts are connected.
   - **Gmail:** Search recent unread human messages (`is:unread -category:promotions -category:social newer_than:2d`, `account: "all"`), reading full threads only for priority items asking for a reply, approval, or deadline.
   - **Tasks & GitHub:** List due/overdue Google Tasks and open GitHub PRs awaiting review or failing checks when GitHub is connected.

3. **Deliver a scannable 4-part brief:**
   - **Top 3 Priorities Today:** Decisions, replies, or deadlines that block others.
   - **Schedule Snapshot:** Chronological timeline with prep callouts and conflicts.
   - **Inbox Triage:** Grouped into *Action Needed* (sender, ask, suggested 1-line reply) vs. *FYI*. Never send replies without asking first.
   - **Engineering / Tasks Pulse:** Open PRs, failing checks, or due tasks.

4. **Optional recurring automation (`create_task`):**
   - If the user asks to receive this automatically (e.g. "every weekday at 8am"), confirm their preferred time and output format (chat brief vs. `.pptx` deck via `pptx-studio`), then schedule it with `create_task` (e.g. `0 8 * * 1-5`).
