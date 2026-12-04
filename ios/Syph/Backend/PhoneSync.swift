import Foundation
import Network

// Finding the paired computer again and keeping the phone and the computer in step.
//
// - The QR holds the computer's stable id and every address it answers on (Wi-Fi, Tailscale, its .local
//   name). The phone keeps them all, tries them together, and if none answers (the computer got a new
//   address) looks for it on the network with Bonjour (`_syph._tcp`). `/api/ping` says which computer
//   answered, so the phone never syncs with another Syph by mistake.
// - What the phone does on its own (projects, prompts for chats on the computer, deletions) waits in an
//   outbox. Chats made on the phone wait in LocalBackend. Both go to the computer in one push.

/// The computer this phone is paired with.
struct PairedComputer: Codable, Equatable, Sendable {
    var serverId: String
    var name: String
    var urls: [URL]
    var lastUrl: URL?
    var lastSyncedAt: String?

    /// Addresses to try: the one that worked last, then the rest.
    var orderedUrls: [URL] {
        var seen = Set<String>()
        return ([lastUrl].compactMap { $0 } + urls).filter { seen.insert(Self.key($0)).inserted }
    }

    mutating func merge(_ incoming: [URL], active: URL?) {
        if let active { lastUrl = active }
        var seen = Set<String>()
        urls = Array(([active].compactMap { $0 } + incoming + urls).filter { seen.insert(Self.key($0)).inserted }.prefix(12))
    }

    private static func key(_ u: URL) -> String { u.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }

    private static let defaultsKey = "syph.pairedComputer"
    static func load() -> PairedComputer? {
        UserDefaults.standard.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(PairedComputer.self, from: $0) }
    }
    static func save(_ pc: PairedComputer?) {
        if let pc, let d = try? JSONEncoder().encode(pc) {
            UserDefaults.standard.set(d, forKey: defaultsKey)
            remember(pc)
        } else { UserDefaults.standard.removeObject(forKey: defaultsKey) }
    }

    // Every computer this phone has paired with (a PC and a Mac, say). `load()` is the one in use;
    // the others are where a chat can continue ("Continue on…").
    private static let listKey = "syph.pairedComputers"
    static func all() -> [PairedComputer] {
        var list = UserDefaults.standard.data(forKey: listKey).flatMap { try? JSONDecoder().decode([PairedComputer].self, from: $0) } ?? []
        if let current = load(), !list.contains(where: { $0.serverId == current.serverId }) { list.insert(current, at: 0) }
        return list
    }
    static func remember(_ pc: PairedComputer) {
        var list = UserDefaults.standard.data(forKey: listKey).flatMap { try? JSONDecoder().decode([PairedComputer].self, from: $0) } ?? []
        if let i = list.firstIndex(where: { $0.serverId == pc.serverId }) { list[i] = pc } else { list.append(pc) }
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: listKey) }
    }
    static func forget(serverId: String) {
        let list = all().filter { $0.serverId != serverId }
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: listKey) }
    }
}

/// Finds the paired computer across address changes, Wi-Fi ↔ Tailscale and restarts.
final class ConnectionManager: @unchecked Sendable {
    struct Match: Sendable {
        var url: URL
        var ping: PingResult
    }

    private let probeSession: URLSession
    private var monitor: NWPathMonitor?
    private let monitorQueue = DispatchQueue(label: "app.syph.ios.netmonitor")

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3
        cfg.timeoutIntervalForResource = 4
        cfg.waitsForConnectivity = false
        probeSession = URLSession(configuration: cfg)
    }

    deinit { monitor?.cancel() }

    /// Calls `onChange` when the phone joins a network (Wi-Fi, cellular, a VPN such as Tailscale), not on start.
    func startMonitoring(onChange: @escaping @Sendable () -> Void) {
        monitor?.cancel()
        let m = NWPathMonitor()
        let first = OnceFlag()
        m.pathUpdateHandler = { path in
            if first.fire() { return }
            if path.status == .satisfied { onChange() }
        }
        m.start(queue: monitorQueue)
        monitor = m
    }

    func stopMonitoring() {
        monitor?.cancel()
        monitor = nil
    }

    /// The saved addresses first (all at once); if none answers, Bonjour on the local network.
    func locate(_ computer: PairedComputer, token: String?) async -> Match? {
        if let m = await probeFirst(computer.orderedUrls, token: token, serverId: computer.serverId) { return m }
        let found = await browseBonjour(serverId: computer.serverId, timeout: 3.5)
        guard !found.isEmpty else { return nil }
        return await probeFirst(found, token: token, serverId: computer.serverId)
    }

    /// Probe addresses at once and take the first that is this computer.
    func probeFirst(_ urls: [URL], token: String?, serverId: String?) async -> Match? {
        var seen = Set<String>()
        let unique = urls.filter { seen.insert($0.absoluteString).inserted }
        guard !unique.isEmpty else { return nil }
        return await withTaskGroup(of: Match?.self) { group in
            for u in unique { group.addTask { await self.probe(u, token: token, serverId: serverId) } }
            for await m in group {
                if let m {
                    group.cancelAll()
                    return m
                }
            }
            return nil
        }
    }

    private func probe(_ base: URL, token: String?, serverId: String?) async -> Match? {
        guard let ping = URL(string: "/api/ping", relativeTo: base)?.absoluteURL else { return nil }
        var req = URLRequest(url: ping)
        req.timeoutInterval = 3
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        guard let answer = try? await probeSession.data(for: req), let http = answer.1 as? HTTPURLResponse else { return nil }
        let data = answer.0
        if (200..<300).contains(http.statusCode), let p = try? JSONDecoder().decode(PingResult.self, from: data), p.ok {
            // Another Syph on the same network: not ours.
            if let serverId, !serverId.isEmpty, !serverId.contains("://"), p.serverId != serverId { return nil }
            return Match(url: base, ping: p)
        }
        // An older Syph without /api/ping: it's ours if our token works.
        if http.statusCode == 404 { return await probeState(base, token: token, serverId: serverId) }
        return nil
    }

    private func probeState(_ base: URL, token: String?, serverId: String?) async -> Match? {
        guard let state = URL(string: "/api/state", relativeTo: base)?.absoluteURL else { return nil }
        var req = URLRequest(url: state)
        req.timeoutInterval = 3
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        guard let answer = try? await probeSession.data(for: req), let http = answer.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return Match(url: base, ping: PingResult(ok: true, serverId: serverId ?? base.absoluteString, computer: base.host() ?? "Syph", port: base.port, urls: [base.absoluteString]))
    }

    // MARK: Bonjour

    /// Addresses of Syph computers advertising `_syph._tcp` (only ours when its id is in the TXT record).
    func browseBonjour(serverId: String?, timeout: TimeInterval) async -> [URL] {
        await withCheckedContinuation { (cont: CheckedContinuation<[URL], Never>) in
            let queue = DispatchQueue(label: "app.syph.ios.bonjour")
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_syph._tcp", domain: "local."), using: .tcp)
            let found = Accumulator()
            let finish: @Sendable () -> Void = {
                guard found.finish() else { return }
                browser.cancel()
                cont.resume(returning: found.urls())
            }
            browser.browseResultsChangedHandler = { results, _ in
                for r in results {
                    if case .bonjour(let txt) = r.metadata, let id = txt["id"], !id.isEmpty, let serverId, !serverId.isEmpty, !serverId.contains("://"), id != serverId { continue }
                    Self.resolve(r.endpoint, queue: queue) { u in if let u { found.add(u) } }
                }
            }
            browser.stateUpdateHandler = { state in
                if case .failed = state { finish() }
            }
            browser.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish() }
        }
    }

    /// A Bonjour service → `http://<ip>:<port>`, by opening a connection and reading where it went.
    private static func resolve(_ endpoint: NWEndpoint, queue: DispatchQueue, done: @escaping @Sendable (URL?) -> Void) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        let once = OnceFlag()
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                var url: URL?
                if case .hostPort(let host, let port)? = conn.currentPath?.remoteEndpoint {
                    var h: String
                    switch host {
                    case .ipv4(let a): h = "\(a)"
                    case .ipv6(let a): h = "[\(a)]"
                    case .name(let n, _): h = n
                    @unknown default: h = ""
                    }
                    // Drop a scope id ("%en0"); URLs can't carry it unescaped.
                    if let i = h.firstIndex(of: "%") { h = String(h[..<i]) + (h.hasPrefix("[") ? "]" : "") }
                    if !h.isEmpty { url = URL(string: "http://\(h):\(port.rawValue)") }
                }
                if once.fire() { conn.cancel(); done(url) }
            case .failed, .cancelled:
                if once.fire() { done(nil) }
            default: break
            }
        }
        conn.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 2) { if once.fire() { conn.cancel(); done(nil) } }
    }
}

private final class Accumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [URL] = []
    private var finished = false
    func add(_ u: URL) { lock.lock(); list.append(u); lock.unlock() }
    func urls() -> [URL] { lock.lock(); defer { lock.unlock() }; return list }
    /// True the first time only.
    func finish() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if finished { return false }
        finished = true
        return true
    }
}

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    func fire() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if fired { return false }
        fired = true
        return true
    }
}
