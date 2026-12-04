# Working in this repo (for agents and people)

Syph ships three apps from one engine:

| App | Code | Built with |
| --- | --- | --- |
| Engine (agent loop, tools, connectors, HTTP API) | `core/`, `server/` | TypeScript, Node 22 |
| Windows app | `ui/` (React), `desktop/` (Electron) | `npm run dist` |
| Mac app | `apple/macOS/` | SwiftUI + AppKit, Xcode 16+ |
| iPhone app | `ios/` | SwiftUI, Xcode 16+ |
| Shared Swift code (iPhone + Mac) | `apple/SyphKit/` | Swift package |
| The contract between the engine and every app | `contracts/` | JSON Schema, JSON |

Every app talks to the engine over the same HTTP + server-sent-events API. The engine is the only
place that runs agents, so a fix to the engine reaches Windows, Mac and iPhone at once.

## Rules

1. **Never push to `main`.** Work on a branch (`agent/<lane>/<topic>`, or the `claude/…` branch you
   were given) and open a pull request. `main` is protected: it takes a PR with passing checks
   (the ruleset is `.github/rulesets/protect-main.json`; import it under Settings › Rules › Rulesets).
2. **Stay in one lane per PR.** Lanes are listed below and in `.github/lanes.json`. The `lanes`
   check fails a PR that touches more than one lane, unless it carries the `cross-lane` label.
3. **Contract first.** A change to an API shape, a stream event, a design token or an interface
   slot starts in `contracts/`, together with the engine change, in one PR. It must be additive
   (new optional fields, new routes). Each app adopts it in its own PR afterwards. A removal or
   rename needs a new version served next to the old one until every app has moved.
4. **Generated files are never edited by hand.** `ui/src/tokens.css` and
   `apple/SyphKit/Sources/SyphKit/Design/Tokens.swift` come from `contracts/tokens/tokens.json`
   through `node scripts/gen-tokens.mjs`. CI checks them.
5. **Keep the parity list true.** `contracts/features.yml` lists every feature and its state in each
   app. A PR that adds or finishes a feature updates its row.
6. **Run the checks for your lane before you open the PR** (table below). Say in the PR what you ran.

## Lanes

| Lane | Paths | Before a PR |
| --- | --- | --- |
| `engine` | `core/`, `server/` | `npm test`, `npm run typecheck` |
| `contracts` | `contracts/` | `npm test` (schemas and fixtures), `node scripts/gen-tokens.mjs --check` |
| `kit` | `apple/SyphKit/` | `swift test` in `apple/SyphKit` (macOS), then build both Apple apps |
| `mac-shell` | `apple/macOS/` outside `Features/` | build the Mac app (see below) |
| `mac-<feature>` | `apple/macOS/Syph/Features/<Feature>/` | build the Mac app |
| `ios` | `ios/` | build the iPhone app for the Simulator |
| `win` | `ui/`, `desktop/` | `npm run typecheck`, `node scripts/ui-smoke.mjs` |
| `repo` | `.github/`, `scripts/`, top-level files | the checks of whatever the change affects |

Several agents can work at once as long as each holds a different lane. The Mac app is split into
one folder per feature (`Chat`, `Projects`, `Tasks`, `Evolve`, `Skills`, `Connectors`, `Settings`,
`Phone`, `Files`, `Browser`, `Terminal`, `Interface`, `QuickAsk`, `Intents`) so each can be built by a
different agent.

## Commands

```bash
npm ci                                   # once
npm test                                 # engine + contract tests (no network, no key)
npm run typecheck                        # engine, server and Windows UI
node scripts/gen-tokens.mjs              # regenerate design tokens after editing tokens.json
node scripts/demo-home.mjs /tmp/demo     # a Syph data folder with demo projects, chats and tasks
node scripts/ui-smoke.mjs                # opens every demo chat in the Windows UI, fails on errors
node scripts/build-engine-mac.mjs        # bundles the engine for the Mac app (macOS only)

# Mac app (macOS, Xcode 16+)
xcodebuild -project apple/macOS/Syph.xcodeproj -scheme Syph -configuration Debug build
# iPhone app
xcodebuild -project ios/Syph.xcodeproj -target Syph -sdk iphonesimulator build
```

## Things that have gone wrong before

- An agent pushed straight to `main` and built an app from a branch 11 commits behind the running
  build. Syph's own `git` tool now refuses to push to `main` of this repository.
- A broken data file took down the whole window. Every reply and card is drawn behind an error
  boundary on Windows; on the Mac every chat row decodes leniently. Keep it that way.
- Missing data must be a 404, never `200 {"ok": true}`.
