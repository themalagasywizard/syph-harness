# SyphKit

Swift code shared by the iPhone app (`ios/`) and the Mac app (`apple/macOS/`):

| Folder | What |
| --- | --- |
| `Models/` | The API's data shapes (mirrors `ui/src/api.ts` and `contracts/api/`) |
| `API/` | `SyphBackend` and `RemoteBackend`, the HTTP + SSE client for the engine |
| `Chat/` | `LiveRun`, which folds a chat's event stream into the answer being written |
| `Sync/` | Session links: moving a chat between computers through the phone |
| `Design/` | Tokens (generated), palette, fonts, logo, living mark, Markdown |
| `Support/` | Formatting (dates, money, model names, cron) |

Both apps compile `Sources/SyphKit` directly into their own module through an Xcode synchronized
folder, so types stay `internal`. Use only Foundation and SwiftUI here, with `#if os(iOS)` /
`#if os(macOS)` for the few platform differences. Run the tests on a Mac:

```bash
cd apple/SyphKit && swift test
```

The tests decode every fixture in `contracts/fixtures/api/` (recorded from the real engine by
`npm test`), so a change to the engine's API that the apps can't read fails here.
