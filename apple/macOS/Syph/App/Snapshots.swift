import SwiftUI
import AppKit

/// Screenshots for CI: with `SYPH_SNAPSHOTS=<folder>` and `SYPH_HOME` set to a demo data folder
/// (node scripts/demo-home.mjs), Syph opens each screen of the demo, saves a PNG of the window into
/// the folder, writes `report.txt`, then quits. The same screens as scripts/ui-smoke.mjs on Windows.
@MainActor
enum Snapshots {
    static let screens: [(String, Route)] = [
        ("chat-new", .chat(nil)),
        ("chat", .chat("c_demo_hello")),
        ("chat-question", .chat("c_demo_question")),
        ("chat-credit", .chat("c_demo_credit")),
        ("coordinator", .chat("c_demo_coord")),
        ("thread", .chat("c_demo_thread_page")),
        ("projects", .projects),
        ("project", .project("p_demo_site")),
        ("tasks", .tasks),
        ("evolve", .evolve),
        ("skills", .skills),
        ("connectors", .connectors),
        ("settings", .settings(section: "providers")),
        ("phone", .phone),
    ]
    private static var running = false
    private static var progress: URL?

    /// Called at launch: starts the engine without waiting for the window, logs each step to
    /// `progress.txt` and stdout, and quits after 4 minutes whatever happens, so CI never hangs.
    static func begin() {
        guard let dir = ProcessInfo.processInfo.environment["SYPH_SNAPSHOTS"], !dir.isEmpty else { return }
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        progress = out.appending(path: "progress.txt")
        step("launched")
        let engineLog = EngineHost.logURL
        DispatchQueue.global().asyncAfter(deadline: .now() + 225) {
            let log = ((try? String(contentsOf: engineLog, encoding: .utf8)) ?? "(no engine log)").suffix(4000)
            let text = "Timed out after 225 s. Steps so far:\n" + ((try? String(contentsOf: out.appending(path: "progress.txt"), encoding: .utf8)) ?? "") + "\nEngine log:\n" + log
            try? text.data(using: .utf8)?.write(to: out.appending(path: "report.txt"))
            print(text)
            exit(2)
        }
        // Heartbeats from a background thread: they show whether the main queue and the main actor still run.
        let progressFile = progress
        DispatchQueue.global().async {
            for i in 1...20 {
                sleep(10)
                DispatchQueue.main.async { step("main queue alive (\(i * 10) s)") }
                Task { @MainActor in step("main actor alive (\(i * 10) s)") }
                let line = "\(Date().formatted(.iso8601)) background tick \(i * 10) s\n"
                if let f = progressFile, let h = try? FileHandle(forWritingTo: f) { _ = try? h.seekToEnd(); h.write(line.data(using: .utf8)!); try? h.close() }
            }
        }
        let app = MacModel.shared
        step("scheduling the start")
        DispatchQueue.main.async { step("main queue ran the first block") }
        Task { @MainActor in
            step("starting the engine")
            await app.start()
            runIfAsked(app)
        }
    }

    static func step(_ text: String) {
        let line = "\(Date().formatted(.iso8601)) \(text)\n"
        print(line, terminator: "")
        fflush(stdout)
        guard let progress else { return }
        if let h = try? FileHandle(forWritingTo: progress) {
            _ = try? h.seekToEnd()
            h.write(line.data(using: .utf8)!)
            try? h.close()
        } else {
            try? line.data(using: .utf8)?.write(to: progress)
        }
    }

    static func runIfAsked(_ app: MacModel) {
        guard !running, let dir = ProcessInfo.processInfo.environment["SYPH_SNAPSHOTS"], !dir.isEmpty else { return }
        running = true
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        Task { @MainActor in
            var report: [String] = []
            step("waiting for the engine")
            for _ in 0..<150 where !app.ready && app.error == nil { try? await Task.sleep(for: .milliseconds(200)) }
            guard app.ready else {
                let text = "The engine didn't start: \(app.error ?? "no answer")\n\(EngineHost.logTail(40))"
                step(text)
                write(text, to: out.appending(path: "report.txt"))
                exit(1)
            }
            step("engine ready")
            if mainWindow() == nil {
                step("no window yet, opening one")
                app.showMainWindow()
                try? await Task.sleep(for: .seconds(2))
            }
            await app.loadModels()
            for theme in ["dark", "light"] {
                UserDefaults.standard.set(theme, forKey: "syph.theme")
                let list = theme == "dark" ? screens : screens.filter { ["chat", "coordinator", "projects", "settings"].contains($0.0) }
                for (name, route) in list {
                    if case .project(let id) = route { app.go(.project(id)) } else { app.go(route) }
                    try? await Task.sleep(for: .milliseconds(1800))
                    let file = "\(name)\(theme == "light" ? "-light" : "").png"
                    step("capturing \(file)")
                    if let w = mainWindow(), save(w, to: out.appending(path: file)) {
                        report.append("✓ \(file)\(app.error.map { "  (error shown: \($0))" } ?? "")")
                    } else {
                        report.append("✗ \(file): no window to capture")
                    }
                    app.error = nil
                }
            }
            UserDefaults.standard.removeObject(forKey: "syph.theme")
            report.append("\nEngine log (last lines):\n\(EngineHost.logTail(20))")
            write(report.joined(separator: "\n"), to: out.appending(path: "report.txt"))
            app.shutdown()
            exit(report.contains { $0.hasPrefix("✗") } ? 1 : 0)
        }
    }

    private static func mainWindow() -> NSWindow? {
        let w = NSApp.windows.first { $0.identifier?.rawValue == "main" || $0.title == "Syph" } ?? NSApp.windows.first { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) }
        if let w, w.frame.size != NSSize(width: 1280, height: 820) {
            w.setFrame(NSRect(x: 40, y: 40, width: 1280, height: 820), display: true)
        }
        return w
    }

    private static func save(_ w: NSWindow, to url: URL) -> Bool {
        guard let view = w.contentView?.superview ?? w.contentView else { return false }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: url)) != nil
    }

    private static func write(_ text: String, to url: URL) {
        try? text.data(using: .utf8)?.write(to: url)
    }
}
