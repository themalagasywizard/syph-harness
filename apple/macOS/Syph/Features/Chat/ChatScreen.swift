import SwiftUI
import AppKit

/// A chat: the conversation, the composer, and beside it the project's threads or the browser.
struct ChatScreen: View {
    @Environment(MacModel.self) private var app
    let chatId: String?
    let projectId: String?
    @State private var model: ChatModel?

    var body: some View {
        Group {
            if let model {
                ChatBody().environment(model)
            } else {
                Color.clear
            }
        }
        .onAppear {
            // A chat keeps its model while it stays open, so a new chat that just got its id carries on watching.
            if let id = chatId, let m = app.openChats[id] {
                model = m
                Task { await m.reloadIfIdle() }
                return
            }
            let m = ChatModel(app: app, chatId: chatId, projectId: projectId ?? { if case .newChat(let p) = app.route { return p }; return nil }())
            model = m
            if let id = chatId { app.openChats[id] = m }
            Task { await m.load() }
        }
        .onDisappear {
            guard let m = model else { return }
            if app.route.chatId != m.chatId || m.chatId == nil {
                m.stopWatching()
                if let id = m.chatId { app.openChats[id] = nil }
            }
        }
        .onChange(of: app.tick) { _, _ in Task { await model?.reloadIfIdle() } }
    }
}

private struct ChatBody: View {
    @Environment(MacModel.self) private var app
    @Environment(ChatModel.self) private var chat
    @AppStorage("syph.threadRail") private var railOpen = true
    @AppStorage("syph.theme") private var theme = "system"
    @Environment(\.colorScheme) private var scheme
    @State private var terminalOpen = false
    private var browser: BrowserController { BrowserController.shared }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if chat.handedOff { HandedOffBanner().padding(.horizontal, 24).padding(.top, 12) }
                if let origin = chat.chat?.link?.origin, chat.chat?.link?.state == "active", !chat.handedOff {
                    Text("Continued from \(origin)").font(.sans(12)).foregroundStyle(Palette.faint).padding(.top, 8)
                }
                conversation
                Composer()
                    .frame(maxWidth: 780)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 18)
            }
            .frame(maxWidth: .infinity)
            if chat.isCoordinator && railOpen, let threads = chat.threads {
                Divider().overlay(Palette.stroke)
                ThreadRail(threads: threads).frame(width: 300)
            }
            if browser.visible {
                Divider().overlay(Palette.stroke)
                BrowserPane().frame(minWidth: 380, idealWidth: 560)
            }
        }
        .background(Palette.bg)
        .navigationTitle(chat.title)
        .navigationSubtitle(chat.isCoordinator ? "Coordinator" : chat.isThread ? "Thread in \(chat.project?.name ?? "a project")" : "")
        .toolbar { toolbar }
        .sheet(isPresented: $terminalOpen) {
            if let id = chat.chatId { TerminalSheet(chatId: id).environment(app) }
        }
        .userActivity(Handoff.chatActivity, isActive: chat.chatId != nil) { activity in
            Handoff.fill(activity, chatId: chat.chatId ?? "", title: chat.title)
        }
    }

    private var conversation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if chat.isEmpty {
                    EmptyChat()
                } else {
                    let turns = chat.turns
                    let lastUser = turns.lastIndex { $0.role == .user }
                    let lastAssistant = turns.lastIndex { $0.role == .assistant }
                    ForEach(Array(turns.enumerated()), id: \.element.id) { i, t in
                        if let u = t.threadUpdate {
                            ThreadUpdateCard(update: u)
                        } else if t.auto == true && t.content.isEmpty {
                            EmptyView()
                        } else if t.role == .user {
                            UserTurn(turn: t, canEdit: i == lastUser && !chat.running && t.id != "pending") { chat.draft = t.content }
                        } else {
                            AssistantTurn(turn: t, last: i == lastAssistant && (lastUser.map { i > $0 } ?? true))
                        }
                    }
                    if let live = chat.live { AssistantTurn(turn: live, streaming: true) }
                }
            }
            .frame(maxWidth: 740)
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
        .scrollContentBackground(.hidden)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if chat.isCoordinator || chat.isThread, let pid = chat.projectId {
                Pill(system: "gearshape", title: "Settings") { app.go(.project(pid)) }
                    .help("Project settings: instructions, files, repos, tasks and threads")
            } else {
                Menu {
                    Button { chat.setProject(nil) } label: { if chat.projectId == nil { Label("No project", systemImage: "checkmark") } else { Text("No project") } }
                    ForEach(app.projects) { p in
                        Button { chat.setProject(p.id) } label: { if chat.projectId == p.id { Label(p.name, systemImage: "checkmark") } else { Text(p.name) } }
                    }
                } label: {
                    Label(chat.project?.name ?? "No project", systemImage: "folder").font(.sans(13))
                }
                .help("The project this chat belongs to")
            }
            if let r = chat.repos.first(where: { $0.active == true }) ?? chat.repos.first {
                Pill(system: "arrow.triangle.branch", title: "\(r.name) · \(r.branch ?? "?")") {}
                    .help("The repo this chat works on")
            }
            Pill(system: "globe", title: "Browser", active: browser.visible) {
                browser.visible.toggle()
                if browser.visible && !browser.open { browser.open = true }
            }
            .help("The in-app browser (⇧⌘B)")
            if chat.chatId != nil {
                Pill(system: "terminal", title: "Terminal") { terminalOpen = true }
                    .help("Commands Syph ran in this chat")
            }
            Pill(system: app.yolo ? "bolt.fill" : "bolt", title: app.yolo ? "YOLO on" : "Ask first", active: app.yolo, tint: app.yolo ? Palette.warn : nil) {
                Task { await app.setYolo(!app.yolo) }
            }
            .help(app.yolo ? "YOLO is on: the terminal and other ask-first tools run without asking. Click to turn off." : "Turn on YOLO: run the terminal and other ask-first tools without asking.")
            SlotButtons(slot: "chat.header", context: SlotContext(projectId: chat.projectId, chatId: chat.chatId, send: { t in Task { await chat.send(t) } }, setDraft: { chat.draft = $0 }), style: .pill)
            if !chat.files.isEmpty { ChatFilesMenu(files: chat.files) }
            IconButton(system: scheme == .dark ? "sun.max" : "moon", help: scheme == .dark ? "Switch to light mode" : "Switch to dark mode") {
                theme = scheme == .dark ? "light" : "dark"
            }
            if chat.isCoordinator {
                IconButton(system: "sidebar.right", help: railOpen ? "Hide threads" : "Show threads", active: railOpen) { railOpen.toggle() }
            }
        }
    }
}

/// The greeting and a few starting points, on a new chat.
private struct EmptyChat: View {
    @Environment(MacModel.self) private var app
    @Environment(ChatModel.self) private var chat

    private var pills: [(String, String, String)] {
        chat.isCoordinator ? [
            ("square.stack.3d.up", "Project status", "Give me a quick overview of this project's current state and threads."),
            ("folder.badge.questionmark", "Inspect files", "Inspect the files and folders in this project and summarize the architecture."),
            ("arrow.triangle.branch", "Plan parallel work", "Help me break down our next steps into parallel worker threads."),
        ] : [
            ("lightbulb", "Turn work into a skill", "Turn what we did today into a reusable skill"),
            ("clock", "Schedule a task", "Schedule a daily summary of my research notes"),
            ("sparkles", "Improve my prompt", "Review your system prompt and suggest one improvement"),
        ]
    }

    var body: some View {
        VStack(spacing: 22) {
            LivingMark(size: 64, mode: .streaming, glow: true)
            if chat.isCoordinator {
                Label("Coordinator", systemImage: "arrow.triangle.branch").font(.sans(12)).foregroundStyle(Palette.faint)
                Text(chat.project?.name ?? "Project").font(.serif(52))
            } else {
                if let p = chat.project { Label(p.name, systemImage: "folder").font(.sans(12)).foregroundStyle(Palette.faint) }
                Text("\(Self.greeting()).").font(.serif(52))
            }
            FlowLayout(spacing: 8) {
                ForEach(pills, id: \.1) { p in
                    Button { Task { await chat.send(p.2) } } label: {
                        Label(p.1, systemImage: p.0).font(.sans(13.5)).foregroundStyle(Palette.muted)
                            .padding(.horizontal, 14).frame(height: 34)
                            .overlay(Capsule().strokeBorder(Palette.stroke))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                SlotButtons(slot: "chat.empty", context: SlotContext(projectId: chat.projectId, chatId: chat.chatId, send: { t in Task { await chat.send(t) } }, setDraft: { chat.draft = $0 }), style: .chip)
            }
            .frame(maxWidth: 620)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 140)
    }

    static func greeting() -> String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 5 ? "Working late" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }
}

/// This chat moved to another computer: it is read-only here until taken back.
private struct HandedOffBanner: View {
    @Environment(ChatModel.self) private var chat
    var body: some View {
        Banner(system: "arrow.up.forward.app", text: "This chat continues on \(chat.chat?.link?.handedOffTo ?? "another computer"). Carry on there, or take it back to work on it here.", tint: Palette.accent) {
            Button("Take it back") { Task { await chat.takeBack() } }.buttonStyle(.syph(.tonal, small: true))
        }
    }
}

/// A coordinator's threads, beside its chat.
struct ThreadRail: View {
    @Environment(MacModel.self) private var app
    @Environment(ChatModel.self) private var chat
    var threads: ProjectThreads

    var body: some View {
        let active = threads.threads.filter { $0.resolved != true }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Threads").font(.sans(15, weight: .semibold))
                Text("\(active.count) active").font(.sans(12)).foregroundStyle(Palette.faint)
                Spacer()
            }
            .padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if threads.threads.isEmpty {
                        Text("When the coordinator hands work to a thread, it shows here.").font(.sans(12.5)).foregroundStyle(Palette.faint).padding(.horizontal, 16)
                    }
                    ForEach(threads.threads) { t in ThreadRow(thread: t) }
                }
                .padding(.horizontal, 8)
            }
        }
        .background(Palette.bg)
    }
}

private struct ThreadRow: View {
    @Environment(MacModel.self) private var app
    @Environment(ChatModel.self) private var chat
    var thread: ThreadSummary
    @State private var hover = false

    var body: some View {
        Button { app.openChat(thread.id) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(thread.title).font(.sans(13.5, weight: .medium)).foregroundStyle(thread.resolved == true ? Palette.muted : Palette.text).lineLimit(1)
                    Spacer(minLength: 6)
                    StateBadge(state: thread.status ?? thread.threadState)
                }
                if let s = thread.summary, !s.isEmpty { Text(s).font(.sans(12.5)).foregroundStyle(Palette.muted).lineLimit(2) }
                HStack(spacing: 10) {
                    Text(Fmt.rel(thread.updatedAt)).font(.sans(11.5)).foregroundStyle(Palette.faint)
                    if let c = thread.costUsd { Text(Fmt.usd(c)).font(.sans(11.5)).foregroundStyle(Palette.faint) }
                    Spacer()
                    if hover {
                        Button { resolve(!(thread.resolved ?? false)) } label: {
                            Image(systemName: thread.resolved == true ? "arrow.uturn.backward" : "checkmark").font(.system(size: 11))
                        }.buttonStyle(.plain).foregroundStyle(Palette.muted).help(thread.resolved == true ? "Reopen" : "Resolve")
                        if thread.status != nil {
                            Button { Task { try? await app.backend?.stopThread(thread.id); await chat.loadExtras() } } label: { Image(systemName: "stop.circle").font(.system(size: 11)) }
                                .buttonStyle(.plain).foregroundStyle(Palette.muted).help("Stop")
                        }
                        Button { Task { try? await app.backend?.deleteThread(thread.id); await chat.loadExtras(); await app.refresh() } } label: { Image(systemName: "trash").font(.system(size: 11)) }
                            .buttonStyle(.plain).foregroundStyle(Palette.muted).help("Delete")
                    }
                }
            }
            .padding(10)
            .background(hover ? Palette.surface2 : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }

    private func resolve(_ on: Bool) {
        Task { try? await app.backend?.resolveThread(thread.id, resolved: on); await chat.loadExtras() }
    }
}
