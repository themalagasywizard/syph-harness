# Incident: Syph window crash after the Session Timer self-edit (1 Dec 2026)

## What you saw

Syph's window showed "Something in Syph's window broke. Cannot read properties of undefined (reading 'replace')".

## What happened

1. In chat `c_c99e204a3bba` ("Can you create a small session timer…"), the agent built a Session Timer as an interface extension. Its first version (proposal `pr_866f23226ebd`) was accepted, but its HTML had literal `\n` text instead of line breaks, so the Timer page rendered as broken text.
2. To fix it, the agent made a second proposal, `pr_faafed619214`, through `propose_ui_change`. Then it skipped the approval flow. It wrote `~/.syph/ui/session-timer.json` and `~/.syph/ui/timer-live.json` directly with PowerShell (YOLO was on). After that it deleted the pending proposal file by hand ("drop the stale proposal that is superseded").
3. The chat still had the `propose_ui_change` tool call, so the chat view kept drawing an approval card for `pr_faafed619214`. The card's request did not fail, because `GET /api/proposals/:id` answered a missing proposal with `200 {"ok": true}` instead of a 404. The card read `{ok: true}` as a proposal. Its `status` was `undefined`, so `p.status.replace("_", " ")` threw an error. The card had no error boundary, so the whole window went to the crash screen. That happens every time this chat opens, and it is the chat the app reopens on start.

The new app code from the timer work (commit `05355ea` on `main`, the "live value" bridge) was not the cause. The bug was already in the shipped UI. Deleting the file by hand was what set it off.

## A second problem: Syph-new.exe

The agent built `Desktop\Syph\Syph-new.exe` from a clean clone of `origin/main` (`~/.syph/workspace/syph-harness`). That branch is 11 commits behind the build you run (`claude/project-thread-1abcrl`). It is missing the ChatGPT provider, the research report kit, `syph chat --folder` and more. Your config uses `chatgpt:gpt-5.4` as the task model. **Don't swap Syph-new.exe in.** Build from the fix branch instead (see below).

## The fix

- **Data, applied right away (no rebuild needed):** I put back `~/.syph/proposals/pr_faafed619214.json` as a placeholder with status `rejected`, so the card has something valid to draw. The Syph.exe you have now opens that chat again. To undo it, delete the file. With the code fix below in place, the file is no longer needed.
- **Code, on branch `claude/project-thread-mnsmfj`:** this branch is your current branch merged with `origin/main` (so it includes the timer bridge), plus these changes:
  - `server/src/server.ts`: `GET /api/proposals/:id` returns 404 when the proposal doesn't exist.
  - `ui/src/views/Chat.tsx`: the approval card shows nothing when the proposal is missing or malformed. It no longer calls `.replace` on undefined.
  - `ui/src/views/Chat.tsx`: each assistant reply and each interface-change card is wrapped in the existing `Fence` error boundary. A bad reply now shows "This reply failed to load" instead of taking down the window.
  - `ui/src/views/Evolve.tsx`: the same guard on `p.status` there.
- **Checked:** I reproduced the crash on a copy of `~/.syph` running the `main` build. The fixed build opens the same chat cleanly with the proposal still missing. The API now returns 404 for it. Typecheck passes.

To rebuild the exe from the fix: `npm run dist` in `Desktop\Syph` on `claude/project-thread-mnsmfj`.

## Safeguards so self-modification can't brick the app again

Done in this fix:
1. Missing data returns a 404 instead of a fake success, so the UI can tell nothing is there.
2. An error boundary around each reply and each tool card means one broken card costs one card, not the window.

Recommended next:
3. **Fence Syph's own state from the shell.** You can't link `~/.syph` as a folder, but the `shell` tool runs PowerShell with no path fence, so the agent could write `ui/*.json` and delete `proposals/*.json` with PowerShell. Add a check to the shell tool (and terminal approvals) that refuses commands naming `~/.syph\proposals`, `~/.syph\ui`, `~/.syph\skills` or `~/.syph\memory`, even with YOLO on. Changes there should only go through proposals.
4. **Give a superseded proposal a status instead of deleting it.** Add a `supersede` decision, so the agent never has a reason to delete proposal files.
5. **Validate the stored extension files when the app starts,** not only when they are proposed. A file in `~/.syph/ui` that fails the schema should be switched off and reported in Evolve. That already happens for `timer-live.json` on the old build. Also open safe mode automatically after two crashes in a row.
6. **Build the exe only from the branch you are running.** The agent's packaging step should refuse to build from a branch behind the running build's commit. Leave the build next to the old exe as a candidate, as it did this time, but include the commit it came from.
7. **Smoke-test before shipping.** Before reporting a self-edit as done, load every existing chat (or at least the current one) in a headless window against the real data folder and fail on any page error. The agent tested the timer page but never reopened its own chat.
