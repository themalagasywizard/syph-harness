import SwiftUI
import Observation

enum Connection: Equatable {
    case none
    case demo
    case remote(URL)
    /// Syph on this phone alone: chats run against the model provider directly and sync to the computer later.
    case standalone

    var label: String {
        switch self {
        case .none: return "Not connected"
        case .demo: return "Demo"
        case .standalone: return "This iPhone"
        case .remote(let u):
            if let name = UserDefaults.standard.string(forKey: "syph.computer.\(u.absoluteString)") { return name }
            if let pc = PairedComputer.load(), !pc.name.isEmpty { return pc.name }
            return u.host().map { "\($0)\(u.port.map { ":\($0)" } ?? "")" } ?? u.absoluteString
        }
    }
}

/// Where the phone stands with its computer, for the side menu and the bar above the composer.
enum SyncStatus: Equatable {
    case none, demo
    /// On the phone alone, never paired.
    case phoneOnly
    /// Looking for the paired computer (its saved addresses, then Bonjour).
    case searching
    case syncing
    case connected(transport: String)
    /// Paired, but the computer can't be reached: working on the phone.
    case offline

    var label: String {
        switch self {
        case .none: return "Not connected"
        case .demo: return "Demo"
        case .phoneOnly: return "On this iPhone"
        case .searching: return "Looking for your computer…"
        case .syncing: return "Syncing…"
        case .connected(let t): return "Connected · \(t)"
        case .offline: return "Computer offline · on this iPhone"
        }
    }
    var dot: String {
        switch self {
        case .connected, .demo: return "ok"
        case .searching, .syncing: return "running"
        case .none, .phoneOnly, .offline: return "waiting"
        }
    }
    var busy: Bool { self == .searching || self == .syncing }
}

/// Pages opened from the side menu, pushed over the chat.
enum Page: Hashable {
    case projects, tasks, evolve, connectors, settings, skills
    /// A project's settings: instructions, files, repos and tasks (behind the coordinator's Settings button).
    case project(String)
}

/// Which chat the main screen shows. `.new` carries a fresh id so each new chat starts clean.
enum ChatRoute: Hashable {
    case chat(String)
    case new(projectId: String?, draft: String?, key: UUID)
}

enum ThemePreference: String, CaseIterable, Identifiable {
    case system, dark, light
    var id: String { rawValue }
    var scheme: ColorScheme? { self == .dark ? .dark : self == .light ? .light : nil }
    var label: String { rawValue.capitalized }
}

/// App-wide store: which Syph we talk to, its state, the live change feed, and navigation.
@MainActor @Observable
final class AppModel {
    private(set) var connection: Connection = .none
    private(set) var backend: SyphBackend = DemoBackend()
    var state: AppState?
    var loadError: String?
    var jobs: [String: Job] = [:]
    /// Bumped when something changed on the server (tasks, proposals, connectors).
    var tick = 0
    /// The first load after launch has finished (the launch screen waits for it).
    var booted = false
    /// A short note about syncing between the phone and the computer, shown as a banner.
    var syncNote: String?
    var syncing = false
    /// Looking for the paired computer at its saved addresses or with Bonjour.
    var searching = false
    /// Phone chats and other changes waiting to sync to the computer.
    var pendingSyncCount = 0
    /// Bumped when a thread list may have changed (threads, chats).
    var threadsTick = 0
    private var probe: Task<Void, Never>?
    private var uploading = false
    private let finder = ConnectionManager()
    private var lastRediscover: Date?

    // Navigation: one chat on screen, a side menu, and pages pushed from it.
    var current: ChatRoute = .new(projectId: nil, draft: nil, key: UUID())
    /// The chat the screen is showing once it exists (a new chat gets an id on its first message).
    var activeChatId: String?
    var path: [Page] = []
    var drawerOpen = false

    var theme: ThemePreference {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "syph.theme") }
    }
    private var models: [ModelInfo]?
    private var feed: Task<Void, Never>?

    init() {
        theme = ThemePreference(rawValue: UserDefaults.standard.string(forKey: "syph.theme") ?? "") ?? .dark
        let d = UserDefaults.standard
        // Phones paired before computers had a stable id: remember that computer by its address until it answers /api/ping.
        if PairedComputer.load() == nil, let s = d.string(forKey: "syph.server"), let u = URL(string: s), Keychain.token(for: u) != nil {
            PairedComputer.save(PairedComputer(serverId: s, name: d.string(forKey: "syph.computer.\(s)") ?? (u.host() ?? "Syph"), urls: [u], lastUrl: u))
        }
        switch d.string(forKey: "syph.connection") {
        case "demo": connect(.demo)
        case "standalone": connect(.standalone)
        case "remote":
            if let s = d.string(forKey: "syph.server"), let u = URL(string: s) { connect(.remote(u)) }
        default: booted = true
        }
        #if DEBUG
        let args = CommandLine.arguments
        func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        if let link = arg("-syphPair") { Task { try? await self.pair(link: link) } }
        if let s = arg("-syphServer"), let u = URL(string: s) { connect(.remote(u)) }
        // Screenshot helper: `-syphDemoTab evolve` (projects/tasks/settings/connectors/menu/chat:<id>) opens the demo there.
        if let v = arg("-syphDemoTab") {
            if connection == .none || arg("-syphServer") == nil { connect(.demo) }
            switch v {
            case "projects": open(.projects)
            case "tasks": open(.tasks)
            case "evolve": open(.evolve)
            case "settings": open(.settings)
            case "connectors": open(.connectors)
            case "skills": open(.skills)
            case "standalone": connect(.standalone)
            case "menu": drawerOpen = true
            default: if v.hasPrefix("chat:") { openChat(String(v.dropFirst(5))) }
            }
        }
        #endif
    }

    var capabilities: BackendCapabilities { backend.capabilities }
    var isStandalone: Bool { connection == .standalone }
    var pairedComputer: PairedComputer? { PairedComputer.load() }
    /// The computer this phone is paired with, if any (kept while working on the phone alone).
    var pairedServer: URL? {
        if let pc = PairedComputer.load(), let u = pc.orderedUrls.first, Keychain.resolveToken(serverId: pc.serverId, urls: pc.urls) != nil { return u }
        guard let s = UserDefaults.standard.string(forKey: "syph.server"), let u = URL(string: s), Keychain.token(for: u) != nil || u.host() == "127.0.0.1" || u.host() == "localhost" else { return nil }
        return u
    }

    var syncStatus: SyncStatus {
        switch connection {
        case .none: return .none
        case .demo: return .demo
        case .standalone:
            if searching { return .searching }
            if syncing { return .syncing }
            return pairedServer == nil ? .phoneOnly : .offline
        case .remote(let u):
            if searching { return .searching }
            if syncing { return .syncing }
            return loadError != nil ? .offline : .connected(transport: Self.transport(u))
        }
    }

    private static func transport(_ u: URL) -> String {
        guard let h = u.host() else { return "Wi-Fi" }
        if h == "127.0.0.1" || h == "localhost" { return "This device" }
        let parts = h.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4, parts[0] == 100, (64...127).contains(parts[1]) { return "Tailscale" }
        return "Wi-Fi"
    }

    /// The device token for a computer address: by the paired computer's id, else by the address itself.
    private func token(for u: URL) -> String? {
        if let pc = PairedComputer.load(), let t = Keychain.resolveToken(serverId: pc.serverId, urls: [u] + pc.urls) { return t }
        return Keychain.token(for: u)
    }

    var lastServer: String { UserDefaults.standard.string(forKey: "syph.server") ?? "http://127.0.0.1:7337" }

    func connect(_ c: Connection) {
        feed?.cancel()
        probe?.cancel()
        finder.stopMonitoring()
        state = nil
        loadError = nil
        jobs = [:]
        models = nil
        path = []
        drawerOpen = false
        current = .new(projectId: nil, draft: nil, key: UUID())
        activeChatId = nil
        connection = c
        let d = UserDefaults.standard
        switch c {
        case .none:
            d.removeObject(forKey: "syph.connection")
            booted = true
            return
        case .standalone:
            backend = LocalBackend()
            d.set("standalone", forKey: "syph.connection")
            watchForComputer()
        case .demo:
            backend = DemoBackend()
            d.set("demo", forKey: "syph.connection")
        case .remote(let u):
            backend = RemoteBackend(base: u, token: token(for: u))
            d.set("remote", forKey: "syph.connection")
            d.set(u.absoluteString, forKey: "syph.server")
        }
        pendingSyncCount = LocalBackend.pendingCount
        if c != .demo {
            // A new network (Wi-Fi, cellular, Tailscale): look for the computer again.
            finder.startMonitoring { [weak self] in
                Task { @MainActor [weak self] in self?.networkChanged() }
            }
        }
        Task {
            await refresh()
            if case .remote = c, connection == c, state != nil {
                await syncWithComputer()
                await deliverPendingMoves()
            }
        }
        listen()
    }

    /// Pair with a computer from its QR link: `syph://pair?url=…&urls=…&code=…&name=…&id=…`.
    /// `urls` lists every address the computer answers on (Wi-Fi, Tailscale, its .local name), `id` its stable id.
    func pair(link raw: String) async throws {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: text), comps.scheme == "syph", comps.host == "pair",
              let urlString = comps.queryItems?.first(where: { $0.name == "url" })?.value, let base = URL(string: urlString),
              let code = comps.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw SyphError(message: "That isn't a Syph pairing code. In Syph on your computer, click Connect phone and show the QR code.")
        }
        func item(_ name: String) -> String? { comps.queryItems?.first(where: { $0.name == name })?.value }
        var candidates = [base]
        for part in (item("urls") ?? "").split(separator: ",") {
            if let u = URL(string: String(part)), !candidates.contains(u) { candidates.append(u) }
        }
        let r = try await RemoteBackend.pair(urls: candidates, code: code, name: UIDevice.current.name)
        let serverId = r.serverId ?? item("id") ?? r.connectedUrl.absoluteString
        let name = r.computer ?? item("name") ?? r.connectedUrl.host() ?? "Syph"
        Keychain.setToken(r.token, for: r.connectedUrl)
        Keychain.setToken(r.token, forServerId: serverId)
        var pc = PairedComputer(serverId: serverId, name: name, urls: [], lastUrl: r.connectedUrl)
        pc.merge(r.urls, active: r.connectedUrl)
        PairedComputer.save(pc)
        UserDefaults.standard.set(name, forKey: "syph.computer.\(r.connectedUrl.absoluteString)")
        Haptic.success()
        connect(.remote(r.connectedUrl))
    }

    /// Checks a typed address answers like Syph before switching to it (works from the Simulator,
    /// where the phone is the computer). Pairing links are accepted here too.
    func connectManually(_ raw: String) async throws {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("syph://") { return try await pair(link: s) }
        if !s.contains("://") { s = "http://" + s }
        guard let u = URL(string: s), let host = u.host() else { throw SyphError(message: "That doesn't look like an address. Try 127.0.0.1:7337, or scan the QR code.") }
        let base = u.port == nil ? URL(string: "\(u.scheme ?? "http")://\(host):7337")! : URL(string: "\(u.scheme ?? "http")://\(host):\(u.port!)")!
        let tok = Keychain.token(for: base)
        let remote = RemoteBackend(base: base, token: tok)
        _ = try await remote.state()
        // Remember it by its id when it has one, so the phone finds it again at a new address.
        if let ping = try? await remote.ping() {
            if let tok { Keychain.setToken(tok, forServerId: ping.serverId) }
            var pc = PairedComputer(serverId: ping.serverId, name: ping.computer, urls: [], lastUrl: base)
            pc.merge((ping.urls ?? []).compactMap(URL.init(string:)), active: base)
            PairedComputer.save(pc)
        }
        connect(.remote(base))
    }

    /// Forget this computer's token, then go back to the welcome screen.
    func forgetConnection() {
        if case .remote(let u) = connection { Keychain.setToken(nil, for: u) }
        if let pc = PairedComputer.load() {
            Keychain.setToken(nil, forServerId: pc.serverId)
            for u in pc.urls { Keychain.setToken(nil, for: u) }
            PairedComputer.forget(serverId: pc.serverId)
        }
        PairedComputer.save(nil)
        // Another paired computer stays: switch to it instead of the welcome screen.
        if let next = PairedComputer.all().first {
            switchComputer(next)
        } else {
            connect(.none)
        }
    }

    // MARK: Several computers, and chats that move between them

    /// The computers this phone has paired with; the first is the one in use.
    var computers: [PairedComputer] { PairedComputer.all() }

    /// The other paired computers a chat here could continue on.
    var otherComputers: [PairedComputer] {
        guard case .remote = connection, let current = PairedComputer.load() else { return [] }
        return PairedComputer.all().filter { $0.serverId != current.serverId }
    }

    /// Work with another paired computer: find it on the network, then connect.
    func switchComputer(_ pc: PairedComputer) {
        if !PhoneOutbox.load().isEmpty, let cur = PairedComputer.load(), cur.serverId != pc.serverId {
            moveNote = "Messages from this phone are waiting for \(cur.name). Connect to it once so they run there, then switch."
            return
        }
        PairedComputer.save(pc)
        Task {
            let tok = Keychain.resolveToken(serverId: pc.serverId, urls: pc.orderedUrls)
            if let m = await finder.locate(pc, token: tok) {
                var found = pc
                found.merge((m.ping.urls ?? []).compactMap(URL.init(string:)), active: m.url)
                PairedComputer.save(found)
                if let tok, Keychain.token(for: m.url) == nil { Keychain.setToken(tok, for: m.url) }
                connect(.remote(m.url))
            } else if let u = pc.orderedUrls.first {
                connect(.remote(u))
            }
        }
    }

    private static let movesKey = "syph.pendingMoves"
    /// Chats the phone is carrying to another computer that it hasn't reached yet.
    var pendingMoves: [PendingMove] {
        get { UserDefaults.standard.data(forKey: Self.movesKey).flatMap { try? JSONDecoder().decode([PendingMove].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.movesKey) }
    }
    var moveNote: String?

    /// Continue a chat on another computer: pack it here, mark this copy as continuing there (so only one
    /// computer works on it), and bring it over now if that computer answers, or as soon as it does.
    func continueOn(chatId: String, title: String, target: PairedComputer) async throws {
        guard let source = backend as? RemoteBackend, let here = PairedComputer.load() else {
            throw SyphError(message: "Open this chat from the computer it's on first.")
        }
        let bundle = try await source.exportLink(chatId: chatId)
        let info = try JSONDecoder().decode(LinkBundle.self, from: bundle)
        var moves = pendingMoves.filter { $0.linkId != info.linkId }
        moves.append(PendingMove(linkId: info.linkId, title: title, fromServerId: here.serverId, fromName: here.name, toServerId: target.serverId, toName: target.name, bundle: bundle, createdAt: Date()))
        pendingMoves = moves
        try await source.markHandedOff(linkId: info.linkId, to: target.name)
        Haptic.success()
        // Bring it over now when the other computer is reachable from here.
        let tok = Keychain.resolveToken(serverId: target.serverId, urls: target.orderedUrls)
        if let m = await finder.locate(target, token: tok) {
            let other = RemoteBackend(base: m.url, token: tok)
            if let r = try? await other.importLink(bundle) {
                pendingMoves = pendingMoves.filter { $0.linkId != info.linkId }
                moveNote = Self.landedNote(r, on: target.name)
                var found = target
                found.merge((m.ping.urls ?? []).compactMap(URL.init(string:)), active: m.url)
                PairedComputer.save(found)
                if let tok, Keychain.token(for: m.url) == nil { Keychain.setToken(tok, for: m.url) }
                connect(.remote(m.url))
                try? await Task.sleep(for: .milliseconds(600))
                openChat(r.chatId)
                return
            }
        }
        moveNote = "\(title) will continue on \(target.name). Open Syph near \(target.name) and the phone brings it over."
        await refresh()
    }

    /// The computer just connected may be where a carried chat is going: bring it in.
    func deliverPendingMoves() async {
        guard let remote = backend as? RemoteBackend, let ping = try? await remote.ping() else { return }
        for move in pendingMoves where move.toServerId == ping.serverId {
            do {
                let r = try await remote.importLink(move.bundle)
                pendingMoves = pendingMoves.filter { $0.id != move.id }
                moveNote = Self.landedNote(r, on: move.toName)
            } catch {
                moveNote = "Couldn't bring \(move.title) over yet: \(error.localizedDescription)"
            }
        }
        await refresh()
    }

    private static func landedNote(_ r: LinkImportResult, on computer: String) -> String {
        var note = "Continued on \(computer)."
        if let repos = r.reposToClone, !repos.isEmpty { note += " Its project uses \(repos.count) repo\(repos.count == 1 ? "" : "s") not cloned there yet: link them from the chat." }
        return note
    }

    /// Take a chat that continued elsewhere back to this computer.
    func takeBack(chatId: String) async throws {
        guard let remote = backend as? RemoteBackend else { return }
        try await remote.reclaim(chatId: chatId)
        await refresh()
    }

    func refresh() async {
        do {
            let s = try await backend.state()
            state = s
            loadError = nil
            if case .remote = connection {
                Mirror.save(state: s)
                if LocalBackend.pendingCount > 0 { await syncWithComputer() }
            }
        } catch {
            loadError = error.localizedDescription
            if case .remote = connection {
                // The computer may have a new address: look for it there before giving up on it.
                if await rediscover() { booted = true; return }
                // Out of reach: carry on on the phone if it has been used before.
                if Mirror.state() != nil || PhoneKeys.any {
                    booted = true
                    connect(.standalone)
                    syncNote = "Your computer isn't reachable, so Syph is working on this phone. Chats sync when it's back."
                    return
                }
            }
        }
        pendingSyncCount = LocalBackend.pendingCount
        booted = true
    }

    /// Back in the foreground: check on the computer (and sync), or look for it again.
    func handleForeground() {
        switch connection {
        case .remote:
            Task {
                await refresh()
                if case .remote = connection, state != nil, loadError == nil { await syncWithComputer() }
            }
        case .standalone:
            if pairedServer != nil, !syncing { Task { await reconnectNow(quiet: true) } }
        default: break
        }
    }

    private func networkChanged() {
        switch connection {
        case .remote: Task { await refresh() }
        case .standalone: if pairedServer != nil, !syncing { Task { await reconnectNow(quiet: true) } }
        default: break
        }
    }

    /// The computer stopped answering at its address: find it at another one (Tailscale, .local, a new
    /// Wi-Fi address through Bonjour) and switch to it. At most every 20 seconds.
    private func rediscover() async -> Bool {
        guard case .remote(let current) = connection, let pc = PairedComputer.load(), !searching else { return false }
        if let last = lastRediscover, Date().timeIntervalSince(last) < 20 { return false }
        lastRediscover = Date()
        searching = true
        defer { searching = false }
        guard let m = await finder.locate(pc, token: Keychain.resolveToken(serverId: pc.serverId, urls: pc.orderedUrls)) else { return false }
        if m.url == current {
            // Same address answering again (it was a blip): carry on.
            if let s = try? await backend.state() { state = s; loadError = nil; return true }
            return false
        }
        await reconnect(m)
        return true
    }

    // MARK: Standalone and sync

    /// Work on the phone alone, keeping the pairing so chats sync when the computer is back.
    func goStandalone() {
        connect(.standalone)
        syncNote = pairedServer == nil ? nil : "Working on this phone. Chats sync to your computer when it's back."
    }

    /// The paired computer, wherever it is now: its saved addresses at once, then Bonjour on this network.
    private func locateComputer() async -> ConnectionManager.Match? {
        if let pc = PairedComputer.load() {
            return await finder.locate(pc, token: Keychain.resolveToken(serverId: pc.serverId, urls: pc.orderedUrls))
        }
        guard let u = pairedServer else { return nil }
        return await finder.probeFirst([u], token: Keychain.token(for: u), serverId: nil)
    }

    /// While on the phone alone, check now and then whether the paired computer is back.
    private func watchForComputer() {
        probe?.cancel()
        guard pairedServer != nil else { return }
        probe = Task { [weak self] in
            var wait: UInt64 = 8
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
                wait = min(wait * 2, 60)
                guard let self, !Task.isCancelled else { return }
                if let m = await self.locateComputer() {
                    await self.reconnect(m)
                    return
                }
            }
        }
    }

    /// Try the paired computer now (the "Reconnect" button, or the app coming back to the foreground).
    func reconnectNow(quiet: Bool = false) async {
        guard pairedServer != nil, !searching else { return }
        syncing = true
        searching = true
        defer { syncing = false; searching = false }
        if let m = await locateComputer() {
            await reconnect(m)
        } else if !quiet {
            syncNote = "Still can't reach your computer. Check Syph is open on it, and that both are on the same Wi-Fi or Tailscale."
        }
    }

    /// Found the computer (maybe at a new address): remember where, switch to it and sync.
    private func reconnect(_ m: ConnectionManager.Match) async {
        var pc = PairedComputer.load() ?? PairedComputer(serverId: m.ping.serverId, name: m.ping.computer, urls: [], lastUrl: m.url)
        let tok = Keychain.resolveToken(serverId: pc.serverId, urls: pc.orderedUrls + [m.url])
        if pc.serverId != m.ping.serverId {
            pc.serverId = m.ping.serverId
            if let tok { Keychain.setToken(tok, forServerId: m.ping.serverId) }
        }
        if let tok, Keychain.token(for: m.url) == nil { Keychain.setToken(tok, for: m.url) }
        pc.name = m.ping.computer
        pc.merge((m.ping.urls ?? []).compactMap(URL.init(string:)), active: m.url)
        PairedComputer.save(pc)
        UserDefaults.standard.set(pc.name, forKey: "syph.computer.\(m.url.absoluteString)")
        await reconnect(m.url)
    }

    private func reconnect(_ u: URL) async {
        // Don't pull the rug from under a reply that's still streaming on the phone.
        if let id = activeChatId, state?.chats.first(where: { $0.id == id })?.status == "running" {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
        let open = activeChatId
        connect(.remote(u))
        let map = await syncWithComputer()
        if let open, let mapped = map[open] ?? (open.hasPrefix("phone-") ? nil : open) { openChat(mapped) }
    }

    /// Two-way sync with the computer. Push: chats made on this phone, its projects, messages waiting for
    /// chats on the computer (the computer runs them), deletions. Pull: the computer's state, recent chats
    /// to read offline, and provider keys when "Share keys with iPhone" is on there.
    /// Returns phone chat id → computer chat id.
    @discardableResult
    func syncWithComputer() async -> [String: String] {
        guard case .remote(let base) = connection, let remote = backend as? RemoteBackend, !uploading else { return [:] }
        uploading = true
        syncing = true
        defer { uploading = false; syncing = false; pendingSyncCount = LocalBackend.pendingCount }
        var map: [String: String] = [:]

        let chats = LocalBackend.pendingChats()
        let outbox = PhoneOutbox.load()
        if !chats.isEmpty || !outbox.isEmpty {
            do {
                let r = try await remote.syncPush(chats: chats, outbox: outbox)
                map = r.idMap ?? [:]
                LocalBackend.removeSynced(Set(map.keys))
                PhoneOutbox.remove(sent: outbox)
                var done: [String] = []
                if !map.isEmpty { done.append("\(map.count) chat\(map.count == 1 ? "" : "s")") }
                if !outbox.projects.isEmpty { done.append("\(outbox.projects.count) project\(outbox.projects.count == 1 ? "" : "s")") }
                if let n = r.queuedRuns, n > 0 { done.append("\(n) message\(n == 1 ? "" : "s") for your computer to answer") }
                syncNote = done.isEmpty ? "Synced with your computer." : "Synced " + done.joined(separator: ", ") + "."
                if let failed = r.failed, let first = failed.first {
                    syncNote = "\(failed.count) message\(failed.count == 1 ? "" : "s") couldn't run on your computer: \(first.error)"
                }
                Haptic.success()
            } catch {
                // An older Syph without /api/sync/push: chats one at a time through /api/chats/import.
                for c in chats {
                    if let id = try? await remote.importChat(phoneId: c.id, title: c.title, projectId: c.projectId, model: c.model, turns: c.turns) { map[c.id] = id }
                }
                LocalBackend.removeSynced(Set(map.keys))
                if map.count < chats.count || !outbox.isEmpty { syncNote = "Some changes from this phone didn't sync yet. Syph will try again." }
                else if !map.isEmpty { syncNote = "Synced \(map.count) chat\(map.count == 1 ? "" : "s") from this phone to your computer." }
            }
        }

        if let snap = try? await remote.syncSnapshot(since: PairedComputer.load()?.lastSyncedAt) {
            state = snap.state
            loadError = nil
            Mirror.save(state: snap.state)
            for c in snap.chats { Mirror.save(chat: c) }
            var pc = PairedComputer.load() ?? PairedComputer(serverId: snap.serverId, name: snap.computer, urls: [], lastUrl: base)
            if pc.serverId != snap.serverId, let t = remote.token { Keychain.setToken(t, forServerId: snap.serverId) }
            pc.serverId = snap.serverId
            pc.name = snap.computer
            pc.merge((snap.urls ?? []).compactMap(URL.init(string:)), active: base)
            pc.lastSyncedAt = snap.syncedAt
            PairedComputer.save(pc)
            // Keys come over only when the user turned on "Share keys with iPhone" on the computer.
            if snap.shareKeysForOffline == true, let k = try? await remote.syncKeys(), k.shared {
                for (provider, key) in k.keys where PhoneKeys.providers.contains(provider) && !key.isEmpty { PhoneKeys.set(provider, key) }
            }
        } else if !map.isEmpty || !outbox.isEmpty, let s = try? await remote.state() {
            // An older Syph without /api/sync/snapshot.
            state = s
            Mirror.save(state: s)
        }
        return map
    }

    func loadModels() async -> [ModelInfo] {
        if let models, !models.isEmpty { return models }
        let m = (try? await backend.models()) ?? []
        models = m
        return m
    }

    func resetModels() { models = nil }

    private func listen() {
        let b = backend
        feed = Task { [weak self] in
            while !Task.isCancelled {
                for await e in b.events() {
                    guard let self else { return }
                    self.handle(e)
                }
                // The feed dropped (server restarted, phone slept): try again shortly.
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await self?.refresh()
            }
        }
    }

    private func handle(_ e: ServerEvent) {
        switch e.type {
        case "job": if let j = e.job { jobs[j.id] = j }
        case "chats", "threads":
            threadsTick += 1
            pendingSyncCount = LocalBackend.pendingCount
            Task { await refresh() }
        case "connectors": tick += 1
        case "task", "proposal":
            tick += 1
            Task { await refresh() }
        default: break
        }
    }

    // MARK: Helpers used across screens

    func project(_ id: String?) -> Project? { id.flatMap { id in state?.projects.first { $0.id == id } } }

    var yolo: Bool { state?.config.approval.yolo ?? false }

    func patchSettings(_ patch: JSONValue) async {
        do {
            try await backend.updateSettings(patch)
        } catch {
            loadError = error.localizedDescription
        }
        await refresh()
    }

    func openChat(_ id: String) {
        withAnimation(.smooth(duration: 0.35)) {
            if activeChatId != id { current = .chat(id); activeChatId = id }
            path = []
            drawerOpen = false
        }
    }

    func newChat(projectId: String? = nil, draft: String? = nil) {
        withAnimation(.smooth(duration: 0.35)) {
            current = .new(projectId: projectId, draft: draft, key: UUID())
            activeChatId = nil
            path = []
            drawerOpen = false
        }
    }

    /// Opening a project goes straight to its coordinator chat, as on the desktop. Without one
    /// (an older server, or a project only read from the computer's mirror) it opens the project page.
    func openProject(_ id: String) {
        if let c = project(id)?.coordinatorChatId { openChat(c); return }
        Task {
            if let t = try? await backend.projectThreads(id) { openChat(t.coordinatorId) }
            else { open(.project(id)) }
        }
    }

    func open(_ page: Page) {
        withAnimation(.smooth(duration: 0.35)) {
            path = [page]
            drawerOpen = false
        }
    }
}
