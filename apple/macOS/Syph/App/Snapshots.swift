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

    static func runIfAsked(_ app: MacModel) {
        guard !running, let dir = ProcessInfo.processInfo.environment["SYPH_SNAPSHOTS"], !dir.isEmpty else { return }
        running = true
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        Task { @MainActor in
            var report: [String] = []
            for _ in 0..<100 where !app.ready { try? await Task.sleep(for: .milliseconds(200)) }
            guard app.ready else {
                write("The engine didn't start: \(app.error ?? "no answer")\n\(EngineHost.logTail(40))", to: out.appending(path: "report.txt"))
                exit(1)
            }
            await app.loadModels()
            for theme in ["dark", "light"] {
                UserDefaults.standard.set(theme, forKey: "syph.theme")
                let list = theme == "dark" ? screens : screens.filter { ["chat", "coordinator", "projects", "settings"].contains($0.0) }
                for (name, route) in list {
                    if case .project(let id) = route { app.go(.project(id)) } else { app.go(route) }
                    try? await Task.sleep(for: .milliseconds(1800))
                    let file = "\(name)\(theme == "light" ? "-light" : "").png"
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
