import SwiftUI
import Observation

/// One open chat: its turns, the run it is watching, and the composer. Watching, not owning: leaving
/// the chat only stops watching; the run carries on in the engine (same as the Windows ChatView).
@MainActor @Observable
final class ChatModel {
    let app: MacModel
    var chatId: String?
    var chat: Chat?
    var projectId: String?
    var model: String?
    var draft = ""
    var attachments: [Attachment] = []
    var uploading = false
    var sending = false
    var error: String?

    // The live run (SyphKit's LiveRun folds the stream events, the same reading as the iPhone app).
    var live: Turn?
    var liveStarted: Date?
    var note: String?
    var approval: PendingApproval?
    var steered: [String] = []
    var pendingUser: Turn?
    var justFinished: String?

    var threads: ProjectThreads?
    var folders: [FolderLink] = []
    var repos: [RepoStatus] = []
    var files: [FileRef] = []
    private var watch: Task<Void, Never>?

    init(app: MacModel, chatId: String?, projectId: String?) {
        self.app = app
        self.chatId = chatId
        self.projectId = projectId
        self.model = app.state?.config.defaults.chatModel
        if chatId == nil, let d = app.pendingDraft {
            draft = d
            app.pendingDraft = nil
        }
    }

    var turns: [Turn] { (chat?.turns ?? []) + (pendingUser.map { [$0] } ?? []) }
    var isEmpty: Bool { turns.isEmpty && live == nil }
    var project: Project? { app.project(projectId) }
    var role: String? { chat?.role }
    var isCoordinator: Bool { role == "coordinator" }
    var isThread: Bool { role == "thread" }
    var running: Bool { live != nil }
    var handedOff: Bool { chat?.handedOff == true }
    var title: String { chat?.title ?? (isCoordinator ? project?.name ?? "Project" : "New chat") }

    /// The provider of the chosen model has no key.
    var missingKey: String? {
        guard let cfg = app.state?.config, let m = model else { return nil }
        let provider = m.split(separator: ":").first.map(String.init) ?? ""
        switch provider {
        case "openrouter": return cfg.hasOpenRouterKey ? nil : "OpenRouter"
        case "minimax": return cfg.hasMiniMaxKey == true ? nil : "MiniMax"
        case "gemini": return cfg.hasGeminiKey == true ? nil : "Gemini"
        default: return nil
        }
    }

    // MARK: Loading

    func load() async {
        guard let backend = app.backend else { return }
        if model == nil { model = app.state?.config.defaults.chatModel }
        if let id = chatId {
            do {
                let c = try await backend.chat(id)
                chat = c
                projectId = c.projectId
                if let m = c.model { model = m }
                if c.running == true && watch == nil { follow(id) }
            } catch {
                self.error = error.localizedDescription
            }
        }
        if app.pendingSend, chatId == nil, !draft.isEmpty {
            app.pendingSend = false
            await send()
        }
        await loadExtras()
    }

    func loadExtras() async {
        guard let backend = app.backend else { return }
        if let pid = projectId ?? chat?.projectId, isCoordinator || chat?.role == "coordinator" {
            threads = try? await backend.projectThreads(pid)
        }
        if chatId != nil || projectId != nil {
            folders = (try? await backend.folders(projectId: projectId, chatId: chatId)) ?? []
            repos = (try? await backend.repos(projectId: projectId, chatId: chatId)) ?? []
        }
        if let id = chatId { files = (try? await backend.chatFiles(id)) ?? [] }
    }

    /// The chat changed elsewhere (another window, the phone, a thread): reload unless a run is showing.
    func reloadIfIdle() async {
        guard live == nil, let id = chatId, let backend = app.backend else { return }
        if let c = try? await backend.chat(id) {
            if c != chat { chat = c }
            if c.running == true && watch == nil { follow(id) }
        }
        await loadExtras()
    }

    func stopWatching() {
        watch?.cancel()
        watch = nil
    }

    // MARK: Running

    /// Show the chat's current run, replayed from its start, until it ends.
    func follow(_ id: String) {
        guard let backend = app.backend else { return }
        watch?.cancel()
        live = Turn(id: "live", role: .assistant, content: "", toolCalls: [], createdAt: ISO8601DateFormatter().string(from: Date()))
        steered = []
        liveStarted = turns.last(where: { $0.role == .user }).flatMap { Fmt.date($0.createdAt) }.map { min($0, Date()) } ?? Date()
        note = nil
        approval = nil
        watch = Task { [weak self] in
            do {
                for try await e in backend.follow(id) {
                    guard let self, !Task.isCancelled else { return }
                    self.apply(e)
                }
            } catch {}
            guard let self, !Task.isCancelled else { return }
            let fresh = try? await backend.chat(id)
            withAnimation(.smooth(duration: 0.25)) {
                if let fresh { self.chat = fresh }
                self.justFinished = fresh?.turns.last(where: { $0.role == .assistant })?.id
                self.live = nil
                self.steered = []
                self.pendingUser = nil
                self.approval = nil
                self.note = nil
            }
            self.watch = nil
            await self.loadExtras()
            await self.app.refresh()
            if fresh?.running == true { self.follow(id) }
        }
    }

    private func apply(_ e: AgentEvent) {
        guard let t = live else { return }
        var run = LiveRun(turn: t, started: liveStarted ?? Date(), note: note, approval: approval, steered: steered, error: error)
        _ = run.apply(e)
        live = run.turn
        if note != run.note { note = run.note }
        if approval != run.approval {
            approval = run.approval
            if let a = run.approval, let id = chatId { Notifier.shared.approvalShown(a, chatId: id, title: title) }
        }
        if steered != run.steered { steered = run.steered }
        if error != run.error { error = run.error }
        if liveStarted != run.started { liveStarted = run.started }
    }

    func send(_ override: String? = nil) async {
        let text = (override ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty, live == nil, !sending, let b = app.backend else { return }
        if handedOff { error = "This chat continues on \(chat?.link?.handedOffTo ?? "another computer"). Take it back first."; return }
        let files = attachments
        sending = true
        defer { sending = false }
        error = nil
        if override == nil { draft = "" }
        attachments = []
        justFinished = nil
        do {
            var id = chatId
            if id == nil {
                let c = try await b.createChat(projectId: projectId, model: model)
                id = c.id
                chatId = c.id
                chat = c
            } else if let chat, chat.projectId != projectId || chat.model != model {
                try await b.patchChat(chat.id, ["projectId": .str(projectId), "model": .str(model)])
            }
            withAnimation(.smooth(duration: 0.2)) {
                pendingUser = Turn(id: "pending", role: .user, content: text, createdAt: ISO8601DateFormatter().string(from: Date()), attachments: files.isEmpty ? nil : files)
            }
            try await b.sendMessage(id!, text: text, model: model, attachments: files)
            RecentModels.push(model)
            if let c = try? await b.chat(id!) {
                chat = c
                pendingUser = nil
            }
            if case .newChat = app.route {
                app.openChats[id!] = self
                app.route = .chat(id!)
            }
            follow(id!)
            await app.refresh()
        } catch {
            pendingUser = nil
            if override == nil { draft = text }
            attachments = files
            self.error = error.localizedDescription
        }
    }

    /// While it works: a message the agent reads at its next step.
    func steer() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let id = chatId, let b = app.backend else { return }
        draft = ""
        do {
            try await b.queueMessage(id, text: text)
            withAnimation(.smooth) { steered.append(text) }
        } catch {
            draft = text
            self.error = error.localizedDescription
        }
    }

    func stop() {
        guard let id = chatId, let b = app.backend else { return }
        Task { try? await b.stopChat(id) }
    }

    func retry() async {
        guard let last = chat?.turns.last(where: { $0.role == .user }) else { return }
        await send(last.content)
    }

    func answer(_ allow: Bool) {
        guard let a = approval, let b = app.backend else { return }
        withAnimation(.smooth) { approval = nil }
        Task { try? await b.resolveApproval(a.id, allow: allow) }
    }

    /// "Always allow" needs Touch ID or the password, since it lets this tool run unasked from now on.
    func allowAlways() {
        guard let a = approval, let b = app.backend else { return }
        Task {
            guard await Auth.confirm("always allow \(a.tool) without asking") else { return }
            withAnimation(.smooth) { approval = nil }
            try? await b.allowAlways(a.id)
        }
    }

    func rate(_ turn: Turn, _ rating: String?) {
        guard let id = chatId, let b = app.backend else { return }
        Task {
            try? await b.rate(chatId: id, turnId: turn.id, rating: rating)
            if let c = try? await b.chat(id) { chat = c }
        }
    }

    /// A question card asked which model to use (or a thread waits for one to start).
    func pickModel(_ picked: String, pendingStart: Bool) async {
        model = picked
        if pendingStart, let id = chatId, let b = app.backend {
            do {
                try await b.startThread(id, model: picked)
                if let c = try? await b.chat(id) { chat = c; if c.running == true { follow(id) } }
                await app.refresh()
            } catch { self.error = error.localizedDescription }
            return
        }
        await send("Use \(Fmt.model(picked)) and continue.")
    }

    // MARK: Composer extras

    func ensureChat() async throws -> String {
        if let chatId { return chatId }
        guard let b = app.backend else { throw SyphError(message: "Syph isn't running.") }
        let c = try await b.createChat(projectId: projectId, model: model)
        chatId = c.id
        chat = c
        return c.id
    }

    func attach(_ urls: [URL]) async {
        guard let b = app.backend else { return }
        uploading = true
        defer { uploading = false }
        do {
            let id = try await ensureChat()
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                let a = try await b.uploadAttachment(id, name: url.lastPathComponent, data: data)
                withAnimation(.smooth) { attachments.append(a) }
            }
        } catch { self.error = error.localizedDescription }
    }

    func linkFolder(_ path: String, access: String = "write") async {
        guard let b = app.backend else { return }
        do {
            let id = try await ensureChat()
            try await b.linkFolder(path, access: access, projectId: nil, chatId: id)
            await loadExtras()
        } catch { self.error = error.localizedDescription }
    }

    func setProject(_ id: String?) {
        projectId = id
        guard let cid = chatId, let b = app.backend else { return }
        Task {
            do {
                try await b.patchChat(cid, ["projectId": .str(id)])
                await app.refresh()
            } catch { self.error = error.localizedDescription }
        }
    }

    // MARK: Session links

    /// Carry on here: this computer's copy becomes the active one again.
    func takeBack() async {
        guard let id = chatId, let b = app.backend else { return }
        do {
            try await b.reclaim(chatId: id)
            if let c = try? await b.chat(id) { chat = c }
            await app.refresh()
        } catch { self.error = error.localizedDescription }
    }
}

/// The model menu opens on the last few models used, like on Windows.
enum RecentModels {
    private static let key = "syph.recentModels"
    static var list: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func push(_ ref: String?) {
        guard let ref, !ref.isEmpty else { return }
        UserDefaults.standard.set(Array(([ref] + list.filter { $0 != ref }).prefix(6)), forKey: key)
    }
}
