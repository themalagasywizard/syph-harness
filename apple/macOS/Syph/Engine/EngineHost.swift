import SystemConfiguration
import Foundation
import AppKit
import Observation

/// Runs the engine (the same TypeScript engine as the Windows app) inside the Mac app.
///
/// Order of preference:
///  1. `SYPH_ENGINE_URL` (development: an engine you started yourself with `npm start`).
///  2. An engine already answering on 127.0.0.1:7337 (one you started in a terminal). It is used as is.
///  3. The engine bundled in Syph.app (Contents/Resources/Engine), run with the bundled Node
///     (Contents/Helpers/node) or the node on the login PATH. It stops when the app quits, or crashes.
@MainActor @Observable
final class EngineHost {
    enum Status: Equatable { case idle, starting, running(URL), external(URL), failed(String) }

    private(set) var status: Status = .idle
    /// The token the engine expects from this app's window channel (ShellBridge). Nil for an external engine.
    private(set) var shellToken: String?
    private var process: Process?
    private var stopping = false
    private var restarts = 0

    static let preferredPort = 7337
    static var logURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Syph", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "engine.log")
    }
    static var supportDir: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Syph", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var baseURL: URL? {
        switch status {
        case .running(let u), .external(let u): return u
        default: return nil
        }
    }
    var isExternal: Bool { if case .external = status { return true }; return false }

    // MARK: Start

    func start() async throws -> URL {
        if let url = baseURL { return url }
        status = .starting
        let env = ProcessInfo.processInfo.environment
        if let s = env["SYPH_ENGINE_URL"], let url = URL(string: s) {
            guard await Self.ping(url) else { throw fail("No Syph engine answers at \(s).") }
            status = .external(url)
            return url
        }
        // A demo data folder (screenshots) always gets its own engine.
        let demoHome = env["SYPH_HOME"]
        let preferred = URL(string: "http://127.0.0.1:\(Self.preferredPort)")!
        if demoHome == nil, await Self.ping(preferred) {
            status = .external(preferred)
            return preferred
        }
        guard let bundle = Bundle.main.url(forResource: "Engine", withExtension: nil),
              FileManager.default.fileExists(atPath: bundle.appending(path: "server.mjs").path) else {
            throw fail("This copy of Syph has no engine inside. Build it with Xcode from the repo (the build adds it), or start one with npm start.")
        }
        guard let node = Self.nodeBinary() else {
            throw fail("Syph needs Node.js 22 or newer to run its engine, and none is bundled. Install it from nodejs.org (or with Homebrew: brew install node), then open Syph again.")
        }
        let port = Self.freePort(preferred: demoHome == nil ? Self.preferredPort : 7600 + Int.random(in: 0..<300))
        let token = Self.randomToken()
        let p = Process()
        p.executableURL = node
        p.arguments = [bundle.appending(path: "server.mjs").path, "serve", "--port", String(port)]
        p.currentDirectoryURL = Self.supportDir
        var e = env
        e["SYPH_DEFAULTS_DIR"] = bundle.appending(path: "defaults").path
        e["SYPH_UI_DIST"] = bundle.appending(path: "ui").path
        e["SYPH_APP_DIR"] = Self.supportDir.path
        e["SYPH_SHELL_TOKEN"] = token
        e["SYPH_PARENT_PID"] = String(ProcessInfo.processInfo.processIdentifier)
        e["SYPH_COMPUTER_NAME"] = Self.computerName()
        e["NODE_NO_WARNINGS"] = "1"
        p.environment = e
        let log = Self.openLog()
        p.standardOutput = log
        p.standardError = log
        p.terminationHandler = { [weak self] proc in
            Task { @MainActor in self?.exited(proc.terminationStatus) }
        }
        do { try p.run() } catch { throw fail("Couldn't start the engine: \(error.localizedDescription)") }
        process = p
        stopping = false
        let url = URL(string: "http://127.0.0.1:\(port)")!
        for _ in 0..<160 {
            if await Self.ping(url) {
                shellToken = token
                status = .running(url)
                return url
            }
            if !p.isRunning { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        p.terminate()
        throw fail("The engine didn't start. The last lines of its log:\n\(Self.logTail())")
    }

    private func fail(_ message: String) -> SyphError {
        status = .failed(message)
        return SyphError(message: message)
    }

    private func exited(_ code: Int32) {
        process = nil
        shellToken = nil
        guard !stopping else { status = .idle; return }
        status = .failed("The engine stopped (code \(code)). The last lines of its log:\n\(Self.logTail())")
        // One automatic restart, then the window offers a button.
        if restarts < 1 {
            restarts += 1
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                await MacModel.shared.reconnect()
            }
        }
    }

    func stop() {
        stopping = true
        guard let p = process, p.isRunning else { return }
        p.terminate()
        // Give it a moment to save, then make sure it's gone.
        let deadline = Date().addingTimeInterval(3)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
    }

    func restart() async throws -> URL {
        stop()
        status = .idle
        return try await start()
    }

    // MARK: Helpers

    static func ping(_ base: URL) async -> Bool {
        var req = URLRequest(url: base.appending(path: "api/ping"))
        req.timeoutInterval = 1.5
        guard let (data, res) = try? await URLSession.shared.data(for: req), (res as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return (try? JSONDecoder().decode(PingResult.self, from: data))?.ok == true
    }

    /// Bundled Node, else the node a login shell finds (Homebrew, nvm, Volta…), else the usual places.
    static func nodeBinary() -> URL? {
        let fm = FileManager.default
        let bundled = Bundle.main.bundleURL.appending(path: "Contents/Helpers/node")
        if fm.isExecutableFile(atPath: bundled.path) { return bundled }
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = ["-l", "-c", "command -v node"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil {
            p.waitUntilExit()
            let path = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .split(separator: "\n").last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            if !path.isEmpty, fm.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        for path in ["/opt/homebrew/bin/node", "/usr/local/bin/node"] where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    static func freePort(preferred: Int) -> Int {
        if canBind(preferred) && canBind(preferred + 1) { return preferred }
        for _ in 0..<50 {
            let p = Int.random(in: 20_000..<40_000)
            if canBind(p) && canBind(p + 1) { return p }
        }
        return preferred
    }

    private static func canBind(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        return r == 0
    }

    private static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func openLog() -> FileHandle {
        let url = logURL
        // Keep the log small: start over past 5 MB.
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 5_000_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let h = (try? FileHandle(forWritingTo: url)) ?? FileHandle.nullDevice
        _ = try? h.seekToEnd()
        h.write("\n--- Syph engine starting \(Date()) ---\n".data(using: .utf8)!)
        return h
    }

    /// The name shown in Sharing settings ("Ryan's MacBook Pro"). SystemConfiguration answers at once,
    /// unlike Host.current(), which can wait on a network lookup.
    static func computerName() -> String {
        (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    }

    static func logTail(_ lines: Int = 12) -> String {
        guard let text = try? String(contentsOf: logURL, encoding: .utf8) else { return "(no log)" }
        return text.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).joined(separator: "\n")
    }
}

extension EngineHost {
    /// One line for Settings › This Mac.
    var statusText: String {
        switch status {
        case .idle: return "Not started."
        case .starting: return "Starting…"
        case .running(let u): return "Running inside Syph at \(u.host() ?? "127.0.0.1"):\(u.port ?? 0). It stops when Syph quits."
        case .external(let u): return "Using the engine already running at \(u.host() ?? "127.0.0.1"):\(u.port ?? 0)."
        case .failed(let e): return "Stopped: \(e)"
        }
    }
}
