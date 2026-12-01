import SwiftUI
import AppKit
import Observation

/// The app's state: the engine it runs, what the engine reports, and where the window is.
/// Every screen reads it from the environment; changes come from the engine's live events.
@MainActor @Observable
final class MacModel {
    static let shared = MacModel()

    let engine = EngineHost()
    private(set) var backend: RemoteBackend?
    var state: AppState?
    var models: [ModelInfo] = []
    var route: Route = .chat(nil)
    /// Text waiting to go into the next new chat's composer (Quick Ask, Services, interface buttons).
    var pendingDraft: String?
    /// Send `pendingDraft` as soon as the chat opens.
    var pendingSend = false
    var error: String?
    var searchOpen = false
    /// Bumped on every live "chats" event, so open screens can reload.
    var tick = 0
    /// The engine's own phone listener status (Connect phone).
    var interface = InterfaceModel()
    let shell = ShellBridge()
    private var events: Task<Void, Never>?
    private var started = false
    var openWindow: OpenWindowAction?
    /// The chat open in the window (kept while it stays open; see ChatScreen).
    @ObservationIgnored var openChats: [String: ChatModel] = [:]

    var ready: Bool { backend != nil && state != nil }
    var yolo: Bool { state?.config.approval.yolo == true }
    var pendingProposals: Int { state?.pendingProposals ?? 0 }

    // MARK: Start

    func start() async {
        guard !started else { return }
        started = true
        await connect()
    }

    /// Start (or find) the engine, then load everything.
    func connect() async {
        error = nil
        do {
            let base = try await engine.start()
            let b = RemoteBackend(base: base)
            backend = b
            if let token = engine.shellToken { shell.connect(base: base, token: token) }
            await refresh()
            listen()
            Task { await loadModels() }
            Task { await interface.load(self) }
            Notifier.shared.setUp()
            Spotlight.shared.index(self)
            Snapshots.runIfAsked(self)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The engine stopped or the user pressed Restart: start it again and reconnect everything.
    func reconnect() async {
        events?.cancel()
        shell.disconnect()
        backend = nil
        error = nil
        do {
            let base = try await engine.restart()
            backend = RemoteBackend(base: base)
            if let token = engine.shellToken { shell.connect(base: base, token: token) }
            await refresh()
            listen()
            await interface.load(self)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func refresh() async {
        guard let backend else { return }
        do {
            let s = try await backend.state()
            let before = state
            state = s
            Notifier.shared.stateChanged(from: before, to: s, app: self)
            if before?.chats.count != s.chats.count || before?.chats.first?.updatedAt != s.chats.first?.updatedAt { Spotlight.shared.index(self) }
            error = nil
        } catch {
            if state == nil { self.error = error.localizedDescription }
        }
    }

    func loadModels() async {
        guard let backend else { return }
        if let m = try? await backend.models(), !m.isEmpty { models = m }
    }

    private func listen() {
        events?.cancel()
        guard let backend else { return }
        events = Task { [weak self] in
            while !Task.isCancelled {
                for await e in backend.events() {
                    guard let self else { return }
                    switch e.type {
                    case "chats", "task", "proposal", "threads", "job":
                        self.tick &+= 1
                        await self.refresh()
                    case "connectors":
                        self.tick &+= 1
                        await self.refresh()
                        await self.interface.load(self)
                    case "ui":
                        await self.interface.load(self)
                    default: break
                    }
                }
                // The stream ended (engine restarted?): wait and listen again.
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                await self.refresh()
            }
        }
    }

    // MARK: Lookups

    func project(_ id: String?) -> Project? {
        guard let id else { return nil }
        return state?.projects.first { $0.id == id }
    }

    func chatSummary(_ id: String?) -> ChatSummary? {
        guard let id else { return nil }
        return state?.chats.first { $0.id == id }
    }

    /// The sidebar's lists, as on Windows: Pinned holds every project, then pinned chats; Recent the chats
    /// outside a project; Tasks the chats a scheduled task started. A pinned chat shows only under Pinned.
    private var allChats: [ChatSummary] { (state?.chats ?? []).sorted { ($0.updatedAt ?? "") > ($1.updatedAt ?? "") } }
    var pinnedChats: [ChatSummary] { allChats.filter { $0.pinned == true && $0.role != "coordinator" } }
    var recentChats: [ChatSummary] { Array(allChats.filter { $0.pinned != true && $0.projectId == nil && $0.role == nil && !$0.isTask }.prefix(60)) }
    var taskChats: [ChatSummary] { Array(allChats.filter { $0.pinned != true && $0.isTask }.prefix(30)) }
    var projects: [Project] { state?.projects ?? [] }

    /// A project opens on its coordinator chat.
    func coordinator(of projectId: String) -> ChatSummary? {
        state?.chats.first { $0.role == "coordinator" && $0.projectId == projectId }
    }

    func openProject(_ id: String) {
        if let c = coordinator(of: id) { go(.chat(c.id)); return }
        Task {
            // The engine makes the coordinator on first open.
            if let data = try? await backend?.raw("GET", "/projects/\(id)/coordinator"),
               let c = try? JSONDecoder().decode(Chat.self, from: data) {
                go(.chat(c.id))
                await refresh()
            } else {
                go(.project(id))
            }
        }
    }

    // MARK: Navigation

    func go(_ r: Route) {
        withAnimation(.smooth(duration: 0.2)) { route = r }
        if case .chat(let id?) = r { Handoff.shared.viewing(chatId: id, title: chatSummary(id)?.title) }
    }

    func openChat(_ id: String) { go(.chat(id)) }

    func newChat(projectId: String? = nil, draft: String? = nil, send: Bool = false) {
        pendingDraft = draft
        pendingSend = send && draft != nil
        go(.newChat(projectId: projectId))
    }

    func showMainWindow() {
        NSApp.activate()
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "Syph" }), w.canBecomeMain {
            w.makeKeyAndOrderFront(nil)
        } else {
            openWindow?(id: "main")
        }
    }

    // MARK: Settings

    func patchSettings(_ patch: JSONValue) async {
        guard let backend else { return }
        do {
            try await backend.updateSettings(patch)
            await refresh()
        } catch { self.error = error.localizedDescription }
    }

    /// YOLO runs every tool without asking. Turning it on asks for Touch ID (or the password) first.
    func setYolo(_ on: Bool) async {
        if on {
            guard await Auth.confirm("turn on YOLO mode, so Syph runs every tool without asking") else { return }
        }
        await patchSettings(["approval": ["yolo": .bool(on)]])
    }

    // MARK: Chats

    func togglePin(_ c: ChatSummary) async {
        guard let backend else { return }
        try? await backend.patchChat(c.id, ["pinned": .bool(!(c.pinned ?? false))])
        await refresh()
    }

    func rename(_ id: String, to title: String) async {
        guard let backend, !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        try? await backend.patchChat(id, ["title": .string(title)])
        await refresh()
    }

    func delete(chat id: String) async {
        guard let backend else { return }
        do {
            try await backend.deleteChat(id)
            if route.chatId == id { go(.chat(nil)) }
            await refresh()
        } catch { self.error = error.localizedDescription }
    }

    /// Quit: stop the engine this app started (an engine it found already running is left alone).
    func shutdown() {
        shell.disconnect()
        engine.stop()
    }
}

extension MacModel {
    /// The agent opened the browser: show the main window and the pane.
    func showBrowser() {
        BrowserController.shared.visible = true
    }
}
