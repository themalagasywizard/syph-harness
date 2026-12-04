import Foundation
import AppKit

/// The Mac side of the engine's window channel (server/src/shell.ts, contracts/shell/messages.json).
/// The engine asks for the in-app browser, the folder picker and opening files over server-sent events;
/// this answers over POST /api/shell/reply. Both carry the token the app gave the engine at start.
@MainActor
final class ShellBridge {
    private var base: URL?
    private var token: String?
    private var task: Task<Void, Never>?
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60 * 60 * 24
        c.timeoutIntervalForResource = 60 * 60 * 24 * 7
        return URLSession(configuration: c)
    }()

    func connect(base: URL, token: String) {
        self.base = base
        self.token = token
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.listen()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        BrowserController.shared.onState = { [weak self] state in self?.send(["type": "syph:browser:state", "state": state]) }
    }

    func disconnect() {
        task?.cancel()
        task = nil
    }

    private func listen() async {
        guard let base, let token else { return }
        var req = URLRequest(url: base.appending(path: "api/shell/events"))
        req.setValue("text/event-stream", forHTTPHeaderField: "accept")
        req.setValue(token, forHTTPHeaderField: "x-syph-shell")
        guard let (bytes, res) = try? await session.bytes(for: req), (res as? HTTPURLResponse)?.statusCode == 200 else { return }
        do {
            for try await line in bytes.lines {
                guard line.hasPrefix("data: "), let data = line.dropFirst(6).data(using: .utf8),
                      let m = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let type = m["type"] as? String else { continue }
                handle(type, m)
            }
        } catch {}
    }

    private func handle(_ type: String, _ m: [String: Any]) {
        switch type {
        case "syph:hello":
            // Tell the engine where the browser is now (it may have restarted).
            send(["type": "syph:browser:state", "state": BrowserController.shared.stateDict()])
        case "syph:browser:req":
            guard let reqId = m["reqId"] as? String else { return }
            let cmd = m["cmd"] as? [String: Any] ?? [:]
            let fromAgent = (m["fromAgent"] as? Bool) ?? true
            Task {
                let data = await BrowserController.shared.handle(cmd, fromAgent: fromAgent)
                var reply: [String: Any] = ["type": "syph:browser:res", "reqId": reqId, "ok": (data["ok"] as? Bool) != false, "data": data]
                if let e = data["error"] { reply["error"] = e }
                self.send(reply)
            }
        case "syph:pickFolder":
            guard let reqId = m["reqId"] as? String else { return }
            let path = FolderPicker.pick(title: "Link a folder to Syph")
            send(["type": "syph:picked", "reqId": reqId, "path": path.map { $0 as Any } ?? NSNull()])
        case "syph:open":
            if let p = m["path"] as? String, p.hasPrefix("/") { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
        case "syph:reveal":
            if let p = m["path"] as? String, p.hasPrefix("/") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
        default: break
        }
    }

    func send(_ message: [String: Any]) {
        guard let base, let token, JSONSerialization.isValidJSONObject(message),
              let body = try? JSONSerialization.data(withJSONObject: message) else { return }
        var req = URLRequest(url: base.appending(path: "api/shell/reply"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(token, forHTTPHeaderField: "x-syph-shell")
        req.httpBody = body
        let s = session
        Task.detached { _ = try? await s.data(for: req) }
    }
}

/// The system folder picker.
enum FolderPicker {
    @MainActor
    static func pick(title: String, message: String? = nil) -> String? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message ?? ""
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Link"
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
