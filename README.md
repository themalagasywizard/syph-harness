# Syph

A small, local-first agent harness with a clean UI: **Chat**, **Projects**, **Tasks** (scheduled prompts) and **Evolve** (Syph improves its own prompts, skills, memory and code, measured on evals, with you approving every change).

It works with OpenRouter (DeepSeek by default) and local models through Ollama, LM Studio or any OpenAI-compatible `/v1` endpoint.

## Quick start on Windows: Syph.exe

Double-click **Syph.exe**. It needs no Node or npm. It opens the app and starts its local server. Closing the window keeps Syph in the tray so Tasks keep running. The tray menu has **Start at login**, **Open data folder** and **Quit**.

Windows may show "Windows protected your PC" the first time, because the exe isn't code-signed. Click **More info → Run anyway**.

### Add your OpenRouter key

Open **Settings → OpenRouter**, paste your key (from [openrouter.ai/keys](https://openrouter.ai/keys)) and press **Save key**.

- Syph checks the key with OpenRouter first. If OpenRouter rejects it, you see why and nothing is saved.
- Once saved, Settings shows a masked form (`sk-or-v1-…abcd`), how much the key has used and what it has left.
- **Check** re-tests the key, **Replace** swaps it, and **Remove** deletes it.
- The key is stored in the `.env` of the Syph data folder (`%USERPROFILE%\.syph`). Syph's own file tools can't read it.
- A `.env` or `.env.txt` next to Syph.exe also works. It can hold `OPENROUTER_API_KEY=sk-or-v1-...` or just the bare key. A key saved in Settings takes priority.

### Many chats at once

Every chat runs on Syph's local server, not in the window. Start a long job, open **New chat** and start another, or go to Settings: both keep working. Running chats have a pulsing dot in the sidebar, and an amber dot when one is waiting for your approval. Open a chat again to see it catch up live. The square button stops that chat only.

### Projects: a coordinator and its threads

Every project has a **coordinator**: its main chat, at the top of the project page (or press **Coordinator**). Ask it for anything. Quick questions are answered right there; real work (editing files, code, research, long tasks) goes to its own **thread**, a separate chat with its own agent, and several can run at once.

- **Threads rail:** beside the coordinator you see each thread with its state (working, needs you, ready for review, done, failed), its summary and what it cost. Click one to open it and talk to that agent directly, like any chat. A breadcrumb takes you back.
- **Update cards:** when a thread finishes or needs you, a short card appears in the coordinator chat. The summary comes from what Syph saw the thread do (files changed, checks run), plus a one-line brief. The coordinator then follows up: it reads the thread and tells you the outcome, or starts the next step. Turn this off per project (**Follow up on finished threads**); Settings caps it per hour so two agents can't ping each other forever.
- **Same rules everywhere:** a thread is an ordinary chat, so budgets, step and time caps, approvals, contracts, git checkpoints and Evolve reviews all apply. Approvals and questions stay in the thread; the coordinator points you there but can't approve for you. Threads can't start threads.
- **Limits:** at most 3 threads run at once by default (Settings → Long tasks); more wait in a queue.
- **Every chat in a project is a thread**, including chats from before threads existed. A chat you open yourself (**New thread** in the project settings, or a new chat with the project picked) shows in the rail and the coordinator is told how it ended, without a card or a follow-up.
- **Tasks:** each run of a scheduled task in a project is a coordinator thread, so it reports to the coordinator.
- Opening a project opens its coordinator chat; the **Settings** button there holds the project's instructions, files, repos, tasks and threads.

### Folders on your computer and the terminal

Click the **folder** button under the message box and **Link a folder…** (Browse opens the Windows folder picker, or paste a path). Choose **Read, write and run commands** or **Only read**, and whether it is for this chat or the whole project. A project's folders (Settings → **Folders on this computer**) reach its coordinator and every thread; a folder linked to the coordinator chat reaches its threads too. Syph then uses full paths in those folders with its file tools. Nothing else on the computer is reachable, Syph's own data folder can't be linked, and a read-only folder can't be changed.

Syph runs terminal commands like Claude Code: PowerShell (or cmd) on Windows, in a linked folder (or its workspace), with long builds, background servers (`command_output`, `stop_command`) and a timeout. Each command shows a card with **Deny**, **Allow for this chat** (until Syph restarts), **Always allow this command** and **Allow once**. **Settings → Approvals → Run terminal commands without asking** lets commands in writable folders run straight away; read-only folders always ask. The **commands** pill at the top of a chat is its command log: every command, where it ran, how it ended and its output, with **Stop** for the ones still running (stopping the reply stops its commands too). YOLO, "Always allow", Task allow-lists and budgets work as before.

### YOLO mode

By default Syph asks before running shell commands (PowerShell on Windows), creating Tasks or using MCP tools. Click **Ask first** in the chat box to switch to **YOLO on**, or use **Settings → Tool approvals**. With YOLO on, those tools run without asking, and any that are already waiting run straight away. Scheduled Tasks have their own **YOLO for scheduled Tasks** switch, off by default, because nobody is watching them.

### Connectors: Google Workspace and other apps

Open **Connectors** in the sidebar.

- **Google Workspace** lets the agent work in Gmail, Drive, Docs, Sheets, Slides, Calendar, Contacts and Tasks. Google requires your own free OAuth client (about five minutes, once). The card walks you through it: create a Google Cloud project, turn on the APIs, create a **Desktop app** client, paste the Client ID and secret, then press **Sign in with Google**. Sign-in happens in your browser and comes back to Syph on its own.
- **Several Google accounts.** Press **Add another Google account** to connect a second (or third) mailbox, such as personal and work. Every Google tool then takes an `account` argument (the address, or a unique part like `work`); without it the agent uses the default account, which you pick with **Make default**. Read-only tools also take `all`, so "any unread mail today?" checks every inbox. **Remove** signs out one account.
- Reading (search mail, read docs, list events) runs freely. Sending mail, creating files and events, or changing anything asks first, unless YOLO is on. `google_api` reaches any other Google API with the same sign-in.
- **GitHub** is built in. Paste a personal access token (the card links to a GitHub page with the right scopes ticked) and Syph can list your repositories, clone them, pull, commit, push to main, open pull requests and call any GitHub API. A GitHub connector Syph wrote for you earlier is replaced by this one, and its token carries over.
- **Any other app:** ask in chat, e.g. "connect my Notion" or "add a connector for the Linear API". Syph writes the connector (you approve it), then its card appears here for you to add the key or sign in.
- Each card shows its status, its tools and whether they ask first. You can turn a connector off, disconnect it, or remove it (built-in ones are reset).
- Keys and sign-in tokens are stored in `~/.syph/secrets/connectors.json`, out of reach of Syph's file tools, and are only ever shown masked. The local server only accepts requests from Syph's own pages, so other websites can't use your connectors.

### Working on GitHub repos

Link a repository and Syph works on it on its own: it pulls, edits, commits with clear messages and pushes to main (or a branch and a pull request, if you ask).

- **Link a repo** from the **Repo** button in the chat bar, or **Link repo** on a project page. Pick from your GitHub repositories, or paste `owner/name` or a URL. Link it to the **whole project** (every chat in it works on it) or **this chat only**. Syph clones it into the project's folder (or `%USERPROFILE%\.syph\workspace`).
- **See what you're working on:** the chip at the top of a chat shows the active repo, its branch, uncommitted changes (●) and commits to push (↑) or pull (↓). Its menu has **Pull latest**, **Push**, **Show folder** and **Open on GitHub**. With several repos linked, pick the active one from the **Repo** button.
- **Syph handles git itself** with the `git` tool, signed in with your token for github.com only (the token is passed to git in its environment, never saved in the repo). Commits are made as your GitHub account (`id+login@users.noreply.github.com`) unless git already has a name and email. Force-pushes, `reset --hard`, `clean`, deleting branches or tags, and throwing away uncommitted changes ask first unless YOLO is on. `github_api` reaches issues, reviews, Actions and anything else on GitHub; only `DELETE` asks first.
- Git must be installed ([git-scm.com](https://git-scm.com/download/win), default options).

### Plans and tool calls in a chat

For tasks with several steps, Syph shows its plan as a checklist at the top of its answer and ticks steps off as it works, like Claude Code does. Its tool calls fold into one line, such as **Used 12 tools · 48.3s**. Click it to see each call and its result.

### Long tasks

Syph keeps long work on track with the harness, not with longer prompts:

- **Short or long, automatically.** A quick request gets 30 steps. Past that, or for any job Syph plans in three or more steps, it becomes a long task and runs until it is done, with no step, time or spend cap by default.
- **Contract.** For a big job Syph writes a contract: the goal, the paths it may change, the paths it must never touch, and *done when* checks, which are commands such as `npm test`. It sits behind the **Contract** button in the chat header, where you can edit it, and every ongoing contract is listed on the Tasks page. Writes outside the scope are refused.
- **Checks, not claims.** When the work is finished, Syph runs the done-when commands itself and shows the exit codes in the contract card. If one fails, the real output goes back to the agent so it fixes the cause.
- **Progress outside the chat.** Decisions, dead ends and finished steps are saved to a progress file (in `~/.syph/progress/`). Every turn reads it, so nothing is lost when old messages are trimmed, and scheduled Tasks resume where the last run stopped.
- **Exits.** Limits live in Settings → Long tasks. The daily chat budget still applies and pauses a run gracefully. If the same error comes back, Syph tries a different approach, then stops and says what it needs instead of burning tokens. Running the same build or tests again after editing a file counts as a new attempt, not a loop. A run with many failed calls is reviewed and a fix is proposed in Evolve.
- **Steer while it works.** Messages you send during a run reach the agent at its next step. When it needs a decision, it asks with answer buttons.
- **Checkpoints.** After each finished plan step in a linked repo, Syph saves a checkpoint commit on `refs/syph/checkpoints/`. Your branch is never touched and nothing is pushed.
- **Lean context.** A run holds at most a working budget of context (128K tokens by default, `agent.workingBudget`, or `workingBudget` in a model's profile), even on 1M-token models. Past it, Syph compacts once, well below the budget, and then leaves the start of the conversation alone, so the provider's prompt cache keeps hitting. Old MiniMax thinking is not sent again, a screenshot is dropped once the model has looked at it, long command output (over 6K characters) and any other long tool result (over 16K, except files the model reads by range) is saved to `.cache/tool-output/` with the start, the end and the problem lines shown, and steps that only follow up on a file write think less when the plan weighs effort. App and MCP tools are found with `find_tools` and called with `use_tool`, so the tool list stays the same for the whole run. Anthropic and Gemini models through OpenRouter get cache breakpoints; MiniMax and DeepSeek cache on their own. The status line shows how much was cached.
- **Plan windows.** On a MiniMax or ChatGPT plan, Syph checks the plan meter during a run. With less than 3% of a window left (`agent.quotaReservePct`), it asks the model for a handover and pauses; if the window runs out anyway, the run's work is kept rather than lost. The run continues by itself a minute after the window resets (`agent.autoResume`), or press **Continue now**. After three automatic continues in a row it waits for you. `agent.maxPromptTokensPerRun` caps a run by tokens, which works on subscriptions where the dollar caps see no cost.
- **Helper model.** Set `defaults.helperModel` to a cheaper model for research sub-agents and context summaries; the chat's model still plans and writes.
- **Cost per verified task.** Every run's trace records prompt, cached and output tokens, steps, peak context, compactions, whether its done-when checks passed and, on MiniMax, how much of the plan window it used. `npm run syph -- cost [days]` (or `GET /api/cost?days=7`) divides the spend by the tasks whose checks all passed. `cost --run latest` (or a run id) shows where one run's tokens went: context per step and the tokens each tool's results added. Eval cases tagged `cost`, like `longtask-report-mini` (a small sourced brief end to end), stay out of the normal suite and Evolve; `cost --eval [model]` runs them to check that a saving doesn't cost quality.

Drop or paste files and images into the message box to attach them. Type `/` for skills and `@` for files.

### Files Syph makes

Every file a chat creates or changes shows up under the answer as a card. That covers files from `write_file` and files a script writes, such as a deck built by a Python script. Each card shows:

- The full path on your computer, with a copy button.
- **Preview**, which opens a side panel: PowerPoint slides (text, shapes, tables, charts and pictures), Word documents, Excel and CSV sheets, PDFs, images, web pages, Markdown and code. Syph draws these previews itself, so fonts and effects can look a little different from Office.
- **Open**, which opens the file in its app (PowerPoint, Excel, ...). Programs and scripts are never opened from Syph, only shown in their folder.
- **Show in folder**, which opens File Explorer with the file selected.

The **N files** button at the top of a chat lists every file in that chat. A project page shows the project's folder (**Open folder**), its connected repositories, and a **Files** tab where any file can be previewed or opened. Files are saved in the project's folder, or in `%USERPROFILE%\.syph\workspace` for chats without a project.

### Research reports

Ask for in-depth research, such as a market or competitor landscape with ratings and recommendations, and Syph writes it up as a designed PDF report: a cover, contents, an executive summary, charts, numbered sources and PDF bookmarks. Two skills that come with Syph do this. `research-report-pdf` holds the method (framing, research with sources, ratings, writing, proofreading) and the design, and `research-report-kit` holds the build scripts. The method is kept short; its writing and build references (`writing.md`, `build.md`) are read only at the stage that needs them, and page reading goes to sub-agents that write notes, so a long report doesn't re-send every page it read.

The build needs Python 3.9 or newer (`winget install Python.Python.3.12` on Windows). The first report installs, once per computer, its Python packages (in a virtual environment under `%USERPROFILE%\.research-report-kit` on Windows, `~/.cache/research-report-kit` elsewhere) and Playwright's Chromium for printing: about 200 MB in all, and your system Python is not changed. Each report lives in `reports/<topic>/` in the workspace or project folder, with the PDF on top and its sources in `build/`, so it can be revised later.

### Syph can change its own interface

Ask in chat, for example "add a button to connect my GitHub repos". Syph writes the change and checks it against the interface schema. A card then appears in the chat showing what will be added and where, with **Approve** and **Reject**. Nothing changes until you approve.

- **Where buttons can go:** next to the message box, the top of a chat, the new-chat screen, project pages, or the sidebar (including whole pages).
- **What buttons can do:** send a prompt, fill the message box, open a link, show a searchable list read through a connector (such as your GitHub repositories), ask for a few values, or clone a repository into the project.
- **Connect repo:** with a GitHub connector set up, Syph can add a **Connect repo** button. It lists your repositories, clones the one you pick into the project folder (using the connector's sign-in, sent only to github.com), and connects it to the project. Chats in that project then know where the repo is. Cloning needs [Git for Windows](https://git-scm.com/download/win).
- **Undo:** each change has **Undo** on its card and in Evolve. **Settings → Interface** lists every change, with a switch and Remove for each.
- **If something breaks:**
  - **Safe mode** (in Settings, or **Open in safe mode** in the tray menu) hides every change Syph made.
  - **Reset interface** removes them all and keeps a backup in the history folder.
  - If the window itself fails, it offers to reopen in safe mode.
- **Why your own app can't break:** these changes are declarative files in `~/.syph/ui/` drawn by Syph's own components. Syph never edits the app's code, so the changes also work in Syph.exe.

### Syph on your iPhone

The iPhone app (in `ios/`) is a chat bar and its answers, with Projects, Tasks, Evolve, Connectors and Settings in a menu you slide open from the left. It talks to Syph on your computer, so your models, files, keys and connectors stay there.

- **Pair:** on the computer open **Settings → Phone** (or **Connect phone** in the sidebar) and press **Show QR code**. On the iPhone, open Syph and tap **Scan QR code**, or point the Camera app at the code. The phone and computer must be on the same Wi-Fi. A code works once and expires after 10 minutes.
- **What works from the phone:** chats (with live plans, tool calls, timings, approvals with "Always", questions Syph asks you, the out-of-credit card, and steering a run while it works), photos and files sent with a message, files Syph made (preview slides, docs, sheets, PDFs and images, or share them), linked GitHub repos (link, pull, push, switch the active one), projects (opening one goes straight to its coordinator, with its threads one tap away: open, stop, resolve or delete them), folders linked on the computer, the terminal Syph runs commands in, skills (switch off, edit, delete, write new ones), tasks, Evolve, connectors (several Google accounts), MiniMax, OpenRouter and Gemini keys with their usage, the effort selector and recent models.
- **On the phone alone:** if the computer can't be reached, Syph keeps working on the phone. Chats run straight against OpenRouter, MiniMax or Gemini with a key you add in Settings (kept in the iPhone's Keychain), and what the phone last saw from the computer stays readable. When the computer is back, the phone's chats are sent to it (`POST /api/chats/import`, once per chat) and the app switches over, so both show the same chats. Folders, the terminal, repos, tasks, Evolve and connectors wait for the computer. **Use on this phone only** on the welcome screen starts this way without pairing.
- **Launch and look:** the app opens on a small white dot that grows into the logo and springs into shape, like the desktop's new-chat logo. The living mark swims while Syph works and beats as text streams. Colours, flat surfaces, the Instrument Serif greeting and the new-chat pills match the desktop.
- **Security:** the phone talks to a second listener on port 7338. It only starts while a QR code is showing or a phone is paired. Every request needs the phone's own token (only its hash is stored, in `~/.syph/secrets/devices.json`). Browsers are refused, and a phone can't manage phones or open files on the computer's screen. Remove a phone in **Settings → Phone** to cut it off.
- **Build it:** open `ios/Syph.xcodeproj` in Xcode (iOS 18 or later), pick your team under Signing & Capabilities, choose your iPhone and press Run. **Explore the demo** on the welcome screen tries the app without a computer. Every push that touches `ios/` is compiled for the Simulator on a Mac runner (`.github/workflows/ios.yml`).

### Syph on your Mac

The Mac app (in `apple/macOS/`) is written in Swift with SwiftUI and AppKit. It runs the same engine as the Windows app (bundled inside Syph.app with its own Node.js), so chats, projects, tasks, Evolve, skills, connectors, settings and phone pairing work the same, and it looks the same: the near-black surfaces, Geist and the Instrument Serif titles.

- **Build and run:** open `apple/macOS/Syph.xcodeproj` in Xcode 16 or later (macOS 15 or later), pick your team under Signing & Capabilities if asked, and press Run. The first build bundles the engine; it needs Node.js 22 and `npm ci` in the repo. Every push that touches the app builds it on a Mac runner, takes a screenshot of each screen and makes a DMG (`.github/workflows/macos.yml`).
- **What the Mac adds:** a menu bar item (Syph keeps running with the window closed, so tasks keep their times), Quick Ask with ⌥Space from anywhere, ⌘K search, Spotlight finds your chats, Shortcuts and Siri can ask Syph, start a chat or run a task, Handoff, Services (Ask Syph with selected text, Link Folder to Syph in Finder), notifications with Allow and Deny on them, Touch ID before YOLO or Always allow, Quick Look for files, and Open at login. The agent's browser is a WebKit pane in the window.
- **Carry a chat between your PC and Mac:** pair the same iPhone with both. On the phone, open a chat from one computer, tap **+ → Continue on** and pick the other. The chat, its project and instructions move over; the copy it left says where it continues and stays read-only until you **Take it back**. If the other computer can't be reached yet, the phone keeps the chat and brings it over as soon as it can. Only one computer works on a chat at a time.

## Running from source (Windows, macOS, Linux)

You need [Node.js 22 or newer](https://nodejs.org).

```bash
cd Syph
npm install
```

| Command | What it does |
| --- | --- |
| `npm run desktop` | Opens Syph as a desktop app from source |
| `npm start` | Runs Syph in your browser at http://localhost:7337 |
| `npm run dev` | Development mode with live reload (UI on http://localhost:5173) |
| `npm test` | Runs the core test suite (no network, no key needed) |
| `npm run dist` | Rebuilds `desktop/dist/Syph.exe` (portable, x64) |

### Local models with Ollama

1. Install [Ollama](https://ollama.com) and pull a model, for example `ollama pull qwen3:8b`.
2. In Syph, open the model picker in the chat box. Local models appear under **Local · Ollama** while Ollama is running, stored as `ollama:qwen3:8b`.
3. In **Settings → Model profiles**, pick that model and set how Syph should help it. Local models default to the `verify` strategy (draft, self-check, revise) and 2 retrieved examples per prompt.

LM Studio and other servers work the same way through the **OpenAI-compatible** provider (`lmstudio:<model>`, default `http://localhost:1234/v1`).

## How it fits together

```
ui/       React app (Chat, Projects, Tasks, Evolve, Settings)
server/   Local HTTP + SSE server on 127.0.0.1:7337, and the `syph` CLI
core/     The harness: providers, agent loop, tools, strategies, evals, evolve, scheduler
desktop/  Electron shell that starts the server and adds a tray (npm run dist builds Syph.exe)
scripts/  dev runner and the server bundler used for Syph.exe
```

Everything Syph knows lives as plain files in its **home folder** (`~/.syph`, or set `SYPH_HOME`). Settings shows the exact path.

```
~/.syph/
  config.json          providers, default models, budgets, approval policy
  .env                 keys (never readable by Syph's file tools)
  prompts/system.md    core system prompt                       ← Syph may propose edits
  prompts/variants/    alternative prompts per model             ← Syph may propose edits
  skills/<name>/       SKILL.md + helper files                   ← Syph may propose edits
  memory/*.md          what Syph has learned about you           ← Syph may propose edits
  profiles/*.json      per-model settings (strategy, context)    ← Syph may propose edits
  extensions/*.ts      new tools and strategies, written by Syph ← Syph may propose edits
  ui/*.json            buttons and pages Syph added to its app   ← Syph may propose edits
  projects/<id>/       instructions.md, files/, chats
  evals/cases/*.json   the yardstick (Syph can never edit it)
  traces/              every run as JSONL, plus your ratings
  proposals/, history/ every change, with full before/after for rollback
  examples/bank.jsonl  good answers reused as few-shot examples
```

### The improvement loop

1. **Use it.** Every chat and task run is traced. Thumbs up/down and "Turn into eval" in chat feed the loop.
2. **Measure.** `Run evals` scores the current setup on 30 seed cases plus the ones mined from your ratings. 20% of cases are held out and never shown to the reflector, so improvements have to generalise.
3. **Propose.** `Improve now` sends failing cases to a reflector model, which proposes file changes (prompt, skill, memory, profile or a TypeScript extension).
4. **Gate.** Each proposal is applied in a shadow copy and re-scored. It passes only if the targeted cases improve, the overall score goes up, nothing regresses, and the held-out score holds.
5. **Decide.** Proposals wait in Evolve with the diff and the score change. Accept, reject, or roll back any time.

By default every change waits for you. In Settings you can let memory or skill changes that pass the gate apply on their own. Daily spend budgets per area (chat, tasks, evolve) and a kill switch stop all model calls.

### Making a small model better

Model profiles are how Syph lifts weaker models: a tuned prompt variant, a strategy (`verify`, `best_of_n`, `cascade` to escalate hard turns to a stronger model), retrieved few-shot examples from answers you rated well, and a text tool-call protocol for models without native tool calling. The recommended path is to evolve with a strong model first (DeepSeek), then pick your local model in Evolve and press **Improve now** to tune its profile against the same evals. `npm run syph -- export` writes SFT and DPO datasets from your rated runs if you want to fine-tune.

### Extending Syph

- **Skills:** a folder in `~/.syph/skills/` with a `SKILL.md` (frontmatter `name` and `description`). The agent reads a skill when it is relevant. Add `active: false` to the frontmatter to switch one off without deleting it. A skill can carry scripts and templates in its folder: `read_skill` gives the agent the folder's full path, and the agent runs them with `shell`. Skills added in a new version of Syph are copied into your home once; delete one and it stays deleted.

### Managing skills

The **Skills** page lists every skill with how often it was used, how many versions it has and who made it. Switch a skill off or on, edit its description and steps, or delete it; each of these is recorded in Evolve as a change you made, so the snackbar's Undo (or Roll back in Evolve) restores it. A "Worth a look" card flags skills that look alike, have gone unused, or are too thin to help.

The agent has the same powers, always through approval in Evolve: `list_skills` shows every skill with usage and likely duplicates, `propose_skill` can rewrite a skill in place or merge others into it (`replaces`), and `propose_skill_changes` edits, switches off, switches on or deletes several skills as one proposal. Ask it to "tidy my skills" (or press **Ask Syph to tidy**) and it reviews them and proposes merges and removals.

Evolve no longer stacks skills: when the reflector writes a new skill that covers the same job as an existing one, the change is redirected to rewrite that skill, and the reflector may delete a skill its fix makes redundant.
- **Extensions:** a `.ts` file in `~/.syph/extensions/` exporting `(syph) => ({ tools, strategies, test })`. Syph can write these itself; they go through the same proposal and gate, and their `test` must pass.
- **MCP servers:** add them to `config.json` under `mcpServers` (`[{ "name": "files", "command": "npx", "args": ["-y", "..."] }]`). Their tools appear as `name__tool` and always ask before running.

## CLI

```bash
npm run syph -- serve [--port 7337] [--home <dir>]
npm run syph -- chat "summarise the files in my workspace" [--model ollama:qwen3:8b]
npm run syph -- eval [model] [--samples 2]
npm run syph -- evolve [model]
npm run syph -- cost [days] [--model <ref>]
npm run syph -- export
npm run syph -- home
```

## Safety

- The server listens on `127.0.0.1` only.
- File tools are confined to the project's `files/` folder (or `~/.syph/workspace`) and the folders you linked (read-only ones can't be written). Links and junctions inside a linked folder are followed, so one pointing elsewhere does not open a way out. Syph's own data folder, and folders that contain it, can't be linked.
- Terminal commands run in the workspace or a linked folder and ask first unless you chose otherwise (Allow for this chat, terminal auto mode for writable folders, Always allow a command, or YOLO). A command can still reach anything your Windows account can, like any terminal, so link only folders you want worked on and read commands before allowing them.
- `shell` (PowerShell on Windows), `create_task` and MCP tools ask before running in chat unless YOLO mode is on. In unattended Tasks they are declined unless YOLO for scheduled Tasks is on.
- Syph can never edit its evals, judge or reflector prompts, config, keys, traces or history.
- The file preview and Open / Show in folder only reach the workspace, project folders and files Syph made. They never reach its keys or config. Previews of web pages run sandboxed.
- GitHub: your token reaches git only as a header for `https://github.com`, through git's environment. The `git` tool only runs everyday subcommands, refuses options that run other programs (`rebase --exec`, `--upload-pack`, ...) and only writes a few safe config keys. Git hooks run only in YOLO mode, since they are programs too.
- Interface changes can't contain code. A list in a button can only read: either a GET through a connector, or a tool that needs no approval.
