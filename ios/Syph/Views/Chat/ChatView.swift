import SwiftUI

struct ChatView: View {
    @Environment(AppModel.self) private var app
    @State private var vm: ChatViewModel?
    var route: ChatRoute

    var body: some View {
        Group {
            if let vm { ChatScreen(vm: vm) } else { Palette.bg.ignoresSafeArea() }
        }
        .onAppear {
            guard vm == nil else { return }
            switch route {
            case .chat(let id): vm = ChatViewModel(app: app, chatId: id, projectId: nil, draft: nil)
            case .new(let p, let d, _): vm = ChatViewModel(app: app, chatId: nil, projectId: p, draft: d)
            }
        }
    }
}

/// The main screen: the conversation and the chat bar, nothing else.
private struct ChatScreen: View {
    @Environment(AppModel.self) private var app
    @Bindable var vm: ChatViewModel
    @FocusState private var focused: Bool
    @State private var showModels = false
    @State private var linkingRepo = false
    @State private var showFiles = false
    @State private var pickPhotos = false
    @State private var pickFiles = false
    @State private var showThreads = false
    @State private var showFolders = false
    @State private var showTerminal = false
    /// Reading-first scrolling: the view follows new text only after you've scrolled to the end yourself.
    @State private var following = true
    @State private var atBottom = true
    @State private var dragging = false
    /// New text arrived below the fold while you were reading.
    @State private var unread = false
    @State private var viewport: CGFloat = 0
    @State private var dictation = Dictation()
    @State private var repoActions = RepoActions()

    /// The desktop's new-chat pills (ui/src/views/Chat.tsx).
    private static let pills: [(label: String, prompt: String, icon: String)] = [
        ("Turn work into a skill", "Turn what we did today into a reusable skill", "lightbulb"),
        ("Schedule a task", "Schedule a daily summary of my research notes", "clock"),
        ("Improve my prompt", "Review your system prompt and suggest one improvement", "sparkles"),
    ]
    private static let coordinatorPills: [(label: String, prompt: String, icon: String)] = [
        ("Project status", "Give me a quick overview of this project's current state and threads.", "square.3.layers.3d"),
        ("Inspect files", "Inspect the files and folders in this project and summarize the architecture.", "folder.badge.questionmark"),
        ("Plan parallel work", "Help me break down our next steps into parallel worker threads.", "arrow.triangle.branch"),
    ]

    var body: some View {
        ScrollViewReader { proxy in conversation(proxy) }
            .background(Backdrop(tint: vm.project.map { Color(hex: $0.color ?? "#9EC7FF") } ?? Palette.accent))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .modifier(ChatSheets(vm: vm, showModels: $showModels, linkingRepo: $linkingRepo, showFiles: $showFiles))
            .modifier(AttachPickers(photos: $pickPhotos, files: $pickFiles) { name, data in Task { await vm.attach(name: name, data: data) } })
            .sheet(isPresented: $showThreads) { ThreadsSheet(vm: vm).presentationDetents([.medium, .large]) }
            .sheet(isPresented: $showFolders) { FoldersSheet(vm: vm).presentationDetents([.medium, .large]) }
            .sheet(isPresented: $showTerminal) { if let id = vm.chatId { TerminalSheet(chatId: id).presentationDetents([.medium, .large]) } }
            .task(id: app.threadsTick) { if vm.isCoordinator || vm.isThread { await vm.loadThreads() } }
            .task { await vm.load() }
            .onChange(of: app.state?.config.defaults.chatModel) { _, m in if vm.model == nil { vm.model = m } }
            .onChange(of: vm.projectId) { Task { await vm.loadRepos() } }
            .onDisappear { vm.stopWatching(); dictation.stop() }
            // A soft tap when the first words of an answer arrive.
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: !(vm.live?.content.isEmpty ?? true)) { old, new in new && !old }
    }

    /// Changes whenever something new appears in the conversation, to keep it scrolled to the end.
    private var scrollKey: String {
        let live = vm.live
        let steps = live?.plan?.filter { $0.status == "done" }.count ?? -1
        return "\(vm.turns.count)|\(live?.toolCalls?.count ?? -1)|\(vm.approval?.id ?? "")|\(steps)|\(live?.plan?.count ?? -1)|\(live?.files?.count ?? -1)"
    }

    private func conversation(_ proxy: ScrollViewProxy) -> some View {
        ScrollView { transcript }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(vm.isEmpty ? .top : .bottom)
            // Tapping the conversation puts the keyboard away (buttons in it still work).
            .simultaneousGesture(TapGesture().onEnded { focused = false })
            .onScrollGeometryChange(for: CGFloat.self) { g in
                g.containerSize.height - g.contentInsets.top - g.contentInsets.bottom
            } action: { _, h in viewport = h }
            .onScrollPhaseChange { _, phase in
                dragging = phase == .interacting || phase == .tracking || phase == .decelerating
            }
            .onChange(of: vm.live?.content) { follow(proxy) }
            .onChange(of: scrollKey) { follow(proxy, animated: true) }
            .onChange(of: vm.pendingUser?.id) { _, id in if id != nil { pin(proxy) } }
            .overlay(alignment: .bottom) { jumpButton(proxy) }
            .animation(.snappy(duration: 0.2), value: atBottom)
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
    }

    /// Where the newest exchange starts: your last message (thread updates and follow-ups don't count).
    private var lastExchange: Int {
        let turns = vm.turns
        return turns.lastIndex { $0.role == .user && $0.threadUpdate == nil && $0.auto != true } ?? turns.count
    }

    private var transcript: some View {
        let turns = vm.turns
        let split = min(lastExchange, turns.count)
        let hasLatest = split < turns.count || vm.live != nil
        return LazyVStack(alignment: .leading, spacing: 24) {
            if vm.isEmpty {
                hero
            } else {
                ForEach(Array(turns[..<split])) { t in row(t) }
                if hasLatest {
                    // The newest exchange takes at least a screen, so your message can sit at the top
                    // while the answer grows beneath it (as in the ChatGPT and Claude apps).
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(Array(turns[split...])) { t in row(t) }
                        if let live = vm.live {
                            AssistantTurnView(turn: live, chatId: nil, streaming: true, approval: vm.approval, note: vm.note, onApprove: vm.answer, onAlways: vm.allowAlways, startedAt: vm.liveStarted, steering: vm.steered)
                                .id("live")
                        }
                    }
                    .frame(minHeight: max(0, viewport - 32), alignment: .top)
                }
            }
            // The end of the chat: while it's on screen you're at the bottom and the ↓ button hides.
            Color.clear.frame(height: 1).id("bottom")
                .onScrollVisibilityChange(threshold: 0.01) { visible in
                    atBottom = visible
                    if visible { unread = false }
                    // Your own scroll decides: down to the end follows the stream, up to read stops it.
                    if dragging { following = visible }
                }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    @ViewBuilder private func row(_ t: Turn) -> some View {
        if let u = t.threadUpdate {
            ThreadUpdateCard(update: u).id(t.id)
        } else if t.auto == true {
            Label("Following up on the thread update", systemImage: "arrow.triangle.branch")
                .font(.caption).foregroundStyle(Palette.faint).id(t.id)
        } else if t.role == .user {
            // A little more room above each of your messages marks where a new exchange starts.
            UserBubble(text: t.content, attachments: t.attachments ?? []).id(t.id)
                .padding(.top, 8)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
        } else {
            AssistantTurnView(turn: t, chatId: vm.chat?.id, duration: vm.duration(of: t),
                              last: t.id == vm.turns.last?.id && vm.live == nil, settle: t.id == vm.justFinished,
                              onSend: { text in Task { await vm.send(text) } }, onRetry: { Task { await vm.retry() } },
                              onPickModel: { m, start in Task { await vm.pickModel(m, pendingStart: start) } }).id(t.id)
        }
    }

    /// The round "↓" button over the chat bar when you're away from the end; a dot means new text.
    @ViewBuilder private func jumpButton(_ proxy: ScrollViewProxy) -> some View {
        if !atBottom && !vm.isEmpty {
            Button {
                Haptic.tap()
                following = true
                unread = false
                scroll(proxy, animated: true)
            } label: {
                Image(systemName: "arrow.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .frame(width: 40, height: 40)
                    .glass(radius: 20)
                    .overlay(alignment: .topTrailing) {
                        if unread { Circle().fill(Palette.accent).frame(width: 9, height: 9).offset(x: 1, y: -1) }
                    }
            }
            .buttonStyle(.pressable)
            .padding(.bottom, 10)
            .transition(.scale(scale: 0.8).combined(with: .opacity))
            .accessibilityLabel(unread ? "Jump to the newest text" : "Jump to the end")
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Haptic.tap()
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { app.drawerOpen = true }
                } label: {
                    Image(systemName: "line.3.horizontal").font(.body.weight(.semibold))
                }
                .accessibilityLabel("Menu")
            }
            ToolbarItem(placement: .principal) {
                Button { showModels = true } label: {
                    VStack(spacing: 1) {
                        HStack(spacing: 5) {
                            Text(Fmt.model(vm.model).isEmpty ? "Syph" : Fmt.model(vm.model)).lineLimit(1)
                            if let e = app.state?.config.defaults.effort, e != "auto", !Effort.levels(vm.model).isEmpty {
                                Text(Effort.label(e)).font(.caption2.weight(.bold)).foregroundStyle(Palette.muted)
                                    .padding(.horizontal, 5).padding(.vertical, 1).background(Palette.surface3, in: Capsule())
                            }
                            Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Palette.muted)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.text)
                        if let sub = contextLine {
                            Text(sub).font(.caption2.weight(.medium)).foregroundStyle(Palette.muted).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: 230)
                }
                .accessibilityLabel("Model: \(Fmt.model(vm.model))")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if vm.isThread, let parent = vm.chat?.parentId {
                    Button { Haptic.tap(); app.openChat(parent) } label: {
                        Image(systemName: "arrow.uturn.backward.circle").font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("Back to the coordinator")
                }
                if vm.isCoordinator || vm.isThread {
                    Button { Haptic.tap(); showThreads = true } label: {
                        let waiting = vm.threads?.threads.filter { $0.resolved != true && ($0.threadState == "blocked" || $0.status == "waiting") }.count ?? 0
                        Image(systemName: "arrow.triangle.branch")
                            .font(.body.weight(.semibold))
                            .overlay(alignment: .topTrailing) {
                                if waiting > 0 { Circle().fill(Palette.warn).frame(width: 8, height: 8).offset(x: 4, y: -3) }
                            }
                    }
                    .accessibilityLabel("Threads")
                } else {
                    Button { app.newChat(projectId: vm.projectId) } label: {
                        Image(systemName: "square.and.pencil").font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("New chat")
                    .disabled(vm.isEmpty)
                }
            }
    }

    /// "Research · Coordinator", "Research · thread", or "On this iPhone" under the model name.
    private var contextLine: String? {
        let p = vm.project?.name
        if vm.isCoordinator { return [p, "Coordinator"].compactMap { $0 }.joined(separator: " · ") }
        if vm.isThread { return [p, "Thread"].compactMap { $0 }.joined(separator: " · ") }
        if app.isStandalone { return vm.readOnly ? "From your computer · runs there when it's back" : "On this iPhone" }
        return p
    }

    /// Keeps up with new text only while you're following; otherwise marks it as unread.
    private func follow(_ proxy: ScrollViewProxy, animated: Bool = false) {
        if following { scroll(proxy, animated: animated) }
        else if !atBottom { unread = true }
    }

    /// When you send, your message moves to the top and the answer grows below it.
    private func pin(_ proxy: ScrollViewProxy) {
        following = false
        unread = false
        DispatchQueue.main.async {
            withAnimation(.smooth) { proxy.scrollTo("pending", anchor: .top) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool = false) {
        if animated { withAnimation(.smooth) { proxy.scrollTo("bottom", anchor: .bottom) } }
        else { proxy.scrollTo("bottom", anchor: .bottom) }
    }

    // MARK: Empty state

    /// Like the desktop's new-chat page: the living logo, a serif greeting and three pills, centred.
    private var hero: some View {
        VStack(spacing: 14) {
            LivingMark(size: 64, mode: .streaming)
                .padding(.bottom, 6)
            if vm.isCoordinator {
                HeroEyebrow(icon: "arrow.triangle.branch", text: "Coordinator")
                Text(vm.project?.name ?? "Project").font(.serif(40)).heroTitle()
            } else {
                if let p = vm.project { HeroEyebrow(icon: "folder", text: p.name) }
                Text("\(Fmt.greeting()).").font(.serif(40)).heroTitle()
            }
            FlowLayout(spacing: 8, centered: true) {
                ForEach(vm.isCoordinator ? Self.coordinatorPills : Self.pills, id: \.label) { p in
                    Button { Task { await vm.send(p.prompt) } } label: {
                        HStack(spacing: 7) {
                            Image(systemName: p.icon).font(.system(size: 13)).foregroundStyle(Palette.faint)
                            Text(p.label).font(.system(size: 14)).foregroundStyle(Palette.muted)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Palette.surface.opacity(0.65), in: Capsule())
                        .overlay(Capsule().strokeBorder(Palette.stroke))
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(.top, 12)
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .padding(.bottom, 40)
        .containerRelativeFrame(.vertical, alignment: .center)
    }

    // MARK: Chat bar

    private var composer: some View {
        VStack(spacing: 10) {
            Group {
                if showSyncBar { ComposerSyncBar().transition(.move(edge: .bottom).combined(with: .opacity)) }
                if let e = vm.error { ErrorBanner(text: e).transition(.move(edge: .bottom).combined(with: .opacity)) }
                if vm.noKey && !vm.readOnly {
                    HStack(spacing: 10) {
                        Image(systemName: "key.fill").foregroundStyle(Palette.warn)
                        Text("Add your \(Fmt.providerLabel(vm.keyProvider)) key in Settings\(app.isStandalone ? " on this phone" : "") to chat with \(Fmt.model(vm.model)).").font(.footnote)
                        Spacer(minLength: 0)
                        Button("Open") { app.open(.settings) }.font(.footnote.weight(.semibold))
                    }
                    .padding(12)
                    .background(Palette.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .padding(.horizontal, 12)

            if let m = repoActions.message {
                Text(m).font(.caption).foregroundStyle(repoActions.failed ? Palette.err : Palette.muted).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .transition(.opacity)
            }
            if !vm.attachments.isEmpty || vm.uploading {
                HStack(spacing: 8) {
                    if vm.uploading { ProgressView().controlSize(.small) }
                    AttachmentChips(items: vm.attachments, onRemove: vm.removeAttachment)
                }
                .padding(.horizontal, 16)
            }

            if let note = app.moveNote {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.left.arrow.right").foregroundStyle(Palette.muted)
                    Text(note).font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button { app.moveNote = nil } label: { Image(systemName: "xmark").font(.caption) }
                }
                .padding(.horizontal, 20)
            }
            if let link = vm.chat?.link, link.state == "handed_off", let id = vm.chatId {
                // This copy moved to another computer: it can be read here, and taken back.
                HStack(spacing: 10) {
                    Image(systemName: "arrow.right.circle").foregroundStyle(Palette.muted)
                    Text("Continued on \(link.handedOffTo ?? "another computer").").font(.footnote).foregroundStyle(Palette.muted)
                    Spacer(minLength: 4)
                    Button("Take it back") {
                        Task {
                            try? await app.takeBack(chatId: id)
                            await vm.load()
                        }
                    }
                    .font(.footnote.weight(.semibold))
                }
                .padding(.horizontal, 20)
            }
            if vm.readOnly {
                // A chat from the computer: a message sent here waits and runs there at the next sync.
                HStack(spacing: 10) {
                    Image(systemName: "desktopcomputer").foregroundStyle(Palette.muted)
                    Text(app.pairedServer == nil ? "This chat is on your computer." : "Messages here wait for your computer and run there when it's back.")
                        .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Continue here") { Task { await vm.continueOnPhone() } }.font(.footnote.weight(.semibold))
                }
                .padding(.horizontal, 20)
            }
            if !vm.readOnly || app.pairedServer != nil {
            HStack(alignment: .bottom, spacing: 8) {
                plusMenu
                if !vm.repos.isEmpty { RepoButton(vm: vm, actions: repoActions) { linkingRepo = true } }
                TextField(vm.readOnly ? "Message for your computer" : vm.live != nil && app.capabilities.computer ? "Steer it while it works" : "Ask Syph", text: $vm.draft, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($focused)
                    .font(.body)
                    .padding(.vertical, 9)
                if app.yolo {
                    Image(systemName: "bolt.fill").font(.caption).foregroundStyle(Palette.warn).padding(.bottom, 12)
                        .accessibilityLabel("YOLO is on")
                }
                let typed = !vm.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !vm.attachments.isEmpty
                if dictation.listening || (!typed && vm.live == nil && !vm.uploading) { micButton } else { sendButton }
            }
            .padding(.leading, 6)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .glass(radius: 24)
            .padding(.horizontal, 12)
            }
            if vm.live != nil, app.isStandalone {
                Text("Keep this chat open while it answers on the phone.")
                    .font(.caption2).foregroundStyle(Palette.faint)
            }
        }
        .padding(.bottom, 6)
        .animation(.smooth, value: vm.error)
        .animation(.smooth, value: repoActions.message)
        .animation(.smooth, value: vm.live == nil)
        .animation(.smooth, value: focused)
    }

    /// While paired: searching, syncing, the computer offline, or changes waiting to sync.
    private var showSyncBar: Bool {
        guard app.pairedServer != nil else { return false }
        switch app.syncStatus {
        case .searching, .syncing, .offline: return true
        default: return app.pendingSyncCount > 0
        }
    }

    private var plusMenu: some View {
        Menu {
            Section("Attach") {
                Button { pickPhotos = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
                Button { pickFiles = true } label: { Label("Files", systemImage: "paperclip") }
            }
            .disabled(!app.capabilities.computer)
            if app.capabilities.computer {
            Section("Project") {
                Button { vm.projectId = nil } label: { Label("No project", systemImage: vm.projectId == nil ? "checkmark" : "circle") }
                ForEach(app.state?.projects ?? []) { p in
                    Button { vm.projectId = p.id } label: { Label(p.name, systemImage: p.id == vm.projectId ? "checkmark" : "folder") }
                }
            }
            Section("Work on") {
                Button { linkingRepo = true } label: { Label(vm.repos.isEmpty ? "Link a GitHub repo" : "Link another repo", systemImage: "shippingbox") }
                Button { showFolders = true } label: {
                    Label(vm.folders.isEmpty ? "Folders on your computer" : "Folders (\(vm.folders.count))", systemImage: "folder.badge.gearshape")
                }
                if vm.chatId != nil {
                    Button { showTerminal = true } label: { Label("Terminal", systemImage: "terminal") }
                }
                if hasFiles {
                    Button { showFiles = true } label: { Label("Files in this chat", systemImage: "doc.on.doc") }
                }
            }
            Section("Tools") {
                Button(action: vm.toggleYolo) {
                    Label(app.yolo ? "YOLO on: tools run without asking" : "Ask first before running tools", systemImage: app.yolo ? "bolt.fill" : "hand.raised")
                }
            }
            }
            Section {
                Button { showModels = true } label: { Label("Model: \(Fmt.model(vm.model))", systemImage: "cpu") }
            }
            if let id = vm.chatId, vm.live == nil, vm.chat?.link?.state != "handed_off", !app.otherComputers.isEmpty {
                Section("Continue on") {
                    ForEach(app.otherComputers, id: \.serverId) { pc in
                        Button {
                            Task {
                                do { try await app.continueOn(chatId: id, title: vm.chat?.title ?? "This chat", target: pc) }
                                catch { vm.error = error.localizedDescription }
                                await vm.load()
                            }
                        } label: { Label(pc.name, systemImage: "laptopcomputer.and.arrow.down") }
                    }
                }
            }
        } label: {
            Image(systemName: vm.project == nil ? "plus" : "folder.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(vm.project.map { Color(hex: $0.color ?? "#888") } ?? Palette.text)
                .frame(width: 38, height: 38)
                .background(Palette.surface3.opacity(0.8), in: Circle())
        }
        .accessibilityLabel("Options")
        .simultaneousGesture(TapGesture().onEnded { Haptic.tap() })
    }

    private var hasFiles: Bool { vm.chatId != nil && vm.turns.contains { !($0.files ?? []).isEmpty } }

    /// Dictation: tap to talk, tap again to stop. The words land in the message box to check before sending.
    private var micButton: some View {
        Button {
            if dictation.listening { dictation.stop(); return }
            let base = vm.draft.trimmingCharacters(in: .whitespacesAndNewlines)
            dictation.start { said in vm.draft = base.isEmpty ? said : base + " " + said }
        } label: {
            Image(systemName: dictation.listening ? "waveform" : "mic")
                .font(.system(size: 16, weight: .semibold))
                .symbolEffect(.variableColor.iterative, isActive: dictation.listening)
                .foregroundStyle(dictation.listening ? Palette.bg : Palette.text)
                .frame(width: 38, height: 38)
                .background(dictation.listening ? Palette.text : Palette.surface3, in: Circle())
        }
        .accessibilityLabel(dictation.listening ? "Stop dictating" : "Dictate")
        .onChange(of: dictation.error) { _, e in if let e { vm.error = e } }
        .onDisappear { dictation.stop() }
    }

    private var sendButton: some View {
        let typed = !vm.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let ready = typed || !vm.attachments.isEmpty
        let running = vm.live != nil
        // While it works: a typed message steers it (on the computer); an empty box stops it.
        let steer = running && typed && app.capabilities.computer
        return Button {
            dictation.stop()
            if steer { Task { await vm.steer() } }
            else if running { vm.stop() }
            else { Task { await vm.send() } }
        } label: {
            Image(systemName: steer ? "arrow.turn.down.right" : running ? "stop.fill" : "arrow.up")
                .font(.system(size: running && !steer ? 13 : 16, weight: .bold))
                .foregroundStyle(ready || running ? Palette.bg : Palette.muted)
                .frame(width: 38, height: 38)
                .background(ready || running ? Palette.text : Palette.surface3, in: Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .disabled((!ready && !running) || vm.uploading)
        .animation(.snappy, value: ready)
        .accessibilityLabel(steer ? "Send while it works" : running ? "Stop" : "Send")
    }
}

// MARK: - Turns

/// The chat's sheets, kept apart so the screen's body type-checks quickly.
private struct ChatSheets: ViewModifier {
    var vm: ChatViewModel
    @Binding var showModels: Bool
    @Binding var linkingRepo: Bool
    @Binding var showFiles: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $linkingRepo) {
                RepoPickerSheet(projectName: vm.project?.name) { repo, scope in try await vm.linkRepo(repo, scope: scope) }
            }
            .sheet(isPresented: $showFiles) {
                if let id = vm.chatId { ChatFilesSheet(chatId: id).presentationDetents([.medium, .large]) }
            }
            .sheet(isPresented: $showModels) {
                ModelPickerSheet(value: vm.model, effort: true) { vm.model = $0; pushRecentModel($0) }.presentationDetents([.medium, .large])
            }
    }
}

struct UserBubble: View {
    var text: String
    var attachments: [Attachment] = []
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !attachments.isEmpty {
                HStack { Spacer(minLength: 50); AttachmentChips(items: attachments).fixedSize(horizontal: true, vertical: false) }
            }
            if !text.isEmpty { bubble }
        }
    }
    private var bubble: some View {
        HStack {
            Spacer(minLength: 50)
            Text(text)
                .font(.body)
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(Palette.surface3, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .textSelection(.enabled)
        }
    }
}

struct AssistantTurnView: View {
    @Environment(AppModel.self) private var app
    var turn: Turn
    var chatId: String?
    var streaming = false
    var approval: PendingApproval?
    var note: String?
    var onApprove: ((Bool) -> Void)?
    var onAlways: (() -> Void)? = nil
    /// How long the request took (finished turns), or when it started (the live turn).
    var duration: TimeInterval?
    var startedAt: Date?
    var steering: [String] = []
    /// The newest answer in the chat (its cards can be acted on).
    var last = false
    /// It just finished: its mark springs back into shape.
    var settle = false
    var onSend: ((String) -> Void)? = nil
    var onRetry: (() -> Void)? = nil
    var onPickModel: ((String, Bool) -> Void)? = nil

    @State private var rating: String?
    @State private var copied = false
    @State private var feedback: Feedback = .none
    @State private var expectation = ""
    @State private var preview: FileRef?
    @State private var showWork = false
    @State private var selecting = false

    enum Feedback { case none, open, saved }

    private var loaderMode: CellLoader.Mode {
        if approval != nil { return .idle }
        let toolRunning = turn.toolCalls?.contains { $0.ok == nil } ?? false
        return !turn.content.isEmpty && !toolRunning ? .streaming : .loading
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The work folds into one line: live while it runs, a quiet summary once it's done.
            if streaming {
                LiveStatusLine(turn: turn, waiting: approval != nil, startedAt: startedAt,
                               mark: AnyView(LivingMark(size: 22, mode: loaderMode, beat: turn.content.count, birth: true, color: approval != nil ? Palette.warn : Palette.text, glow: false))) { showWork = true }
                // The plan stays in view only while it's being worked through.
                if let plan = turn.plan, !plan.isEmpty, plan.contains(where: { $0.status != "done" }) {
                    PlanChecklist(steps: plan, streaming: true)
                }
            } else if turn.hasWork {
                WorkSummaryRow(turn: turn, duration: duration, settle: settle) { showWork = true }
            } else if settle {
                LivingMark(size: 18, mode: .idle, birth: false, color: Palette.muted, glow: false, settle: true)
            }
            if let note { Text(note).font(.footnote).foregroundStyle(Palette.muted).italic() }
            if let approval { ApprovalCard(approval: approval, onAnswer: { onApprove?($0) }, onAlways: onAlways) }
            if streaming, !steering.isEmpty { SteeringList(items: steering) }

            Group {
                if let f = turn.failure, f.kind == "credits", !streaming {
                    CreditsCard(failure: f, onRetry: last ? onRetry : nil)
                } else if let q = turn.question, !streaming {
                    if hasIntro(q) { answerText }
                    QuestionCard(question: q, disabled: !last, onAnswer: { onSend?($0) }, onPickModel: { m, s in onPickModel?(m, s) })
                } else if !turn.content.isEmpty {
                    answerText
                } else if streaming && approval == nil {
                    TypingDots()
                }
            }
            if !streaming, last, let r = turn.stopReason { StopCard(reason: r, disabled: false) { onSend?($0) } }

            if let files = turn.files, !files.isEmpty { FileCards(files: files, streaming: streaming) { preview = $0 } }

            // Copy, rate and retry sit under the newest answer; older ones have them on long-press.
            if !streaming, last { actions }
            if feedback == .open { feedbackBox }
            if feedback == .saved {
                Label("Saved as an eval case. Evolve uses it to measure future changes.", systemImage: "checkmark.seal.fill")
                    .font(.footnote).foregroundStyle(Palette.ok)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { rating = turn.rating }
        // A file named in the answer is a link: open it here rather than in Safari.
        .environment(\.openURL, OpenURLAction { url in
            guard let path = FileLink.path(url) else { return .systemAction }
            if let f = turn.files?.first(where: { $0.path == path }) { Haptic.tap(); preview = f }
            return .handled
        })
        .sheet(item: $preview) { f in FilePreviewSheet(file: f) }
        .sheet(isPresented: $showWork) { WorkSheet(turn: turn, streaming: streaming, duration: duration).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $selecting) { SelectTextSheet(text: turn.content).presentationDetents([.large]) }
    }

    /// The answer itself. Long-press for copy, select, share, rating and retry.
    private var answerText: some View {
        MarkdownView(text: turn.content + (streaming ? " ▍" : ""), files: streaming ? [] : turn.files ?? [], streaming: streaming)
            .contentShape(Rectangle())
            .contextMenu { if !streaming { menu } }
    }

    @ViewBuilder private var menu: some View {
        Button { copy() } label: { Label("Copy", systemImage: "doc.on.doc") }
        Button { selecting = true } label: { Label("Select text", systemImage: "selection.pin.in.out") }
        ShareLink(item: turn.content) { Label("Share", systemImage: "square.and.arrow.up") }
        Divider()
        Button { rate("up") } label: { Label(rating == "up" ? "Rated good" : "Good answer", systemImage: rating == "up" ? "hand.thumbsup.fill" : "hand.thumbsup") }
        Button { rate("down") } label: { Label(rating == "down" ? "Rated bad" : "Bad answer", systemImage: rating == "down" ? "hand.thumbsdown.fill" : "hand.thumbsdown") }
        if turn.runId != nil, turn.local != true {
            Button { withAnimation { feedback = .open } } label: { Label("Turn into eval", systemImage: "flask") }
        }
        if last, turn.failure == nil, let onRetry {
            Button { onRetry() } label: { Label("Send again", systemImage: "arrow.counterclockwise") }
        }
        if let m = turn.model {
            Divider()
            Text([Fmt.model(m), duration.map { Fmt.duration($0) }].compactMap { $0 }.joined(separator: " · "))
        }
    }

    private func copy() {
        UIPasteboard.general.string = turn.content
        Haptic.success()
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
    }

    /// The answer has text besides the question itself (an explanation above it).
    private func hasIntro(_ q: UserQuestion) -> Bool {
        let trimmed = turn.content.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = ([q.question] + q.options.map { "- \($0)" }).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != bare && trimmed != q.question.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var actions: some View {
        HStack(spacing: 2) {
            iconButton(copied ? "checkmark" : "doc.on.doc", active: copied) { copy() }
                .accessibilityLabel("Copy")
            iconButton(rating == "up" ? "hand.thumbsup.fill" : "hand.thumbsup", active: rating == "up") { rate("up") }
                .accessibilityLabel("Good answer")
            iconButton(rating == "down" ? "hand.thumbsdown.fill" : "hand.thumbsdown", active: rating == "down") { rate("down") }
                .accessibilityLabel("Bad answer")
            if turn.runId != nil, rating != nil, feedback == .none, turn.local != true {
                iconButton("flask", active: false) { feedback = .open }
            }
            if last, turn.failure == nil, let onRetry {
                iconButton("arrow.counterclockwise", active: false) { onRetry() }
                    .accessibilityLabel("Send the last message again")
            }
            if turn.local == true {
                Image(systemName: "iphone").font(.caption).foregroundStyle(Palette.faint).padding(.horizontal, 6)
                    .accessibilityLabel("Answered on this phone")
            }
            Spacer()
            HStack(spacing: 6) {
                if let m = turn.model { Text(Fmt.model(m)).lineLimit(1) }
                if let duration, !turn.hasWork {
                    Text("·")
                    Label(Fmt.duration(duration), systemImage: "timer").labelStyle(.titleAndIcon)
                }
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(Palette.faint)
        }
        .padding(.leading, -9)
    }

    private func iconButton(_ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.footnote.weight(.medium))
                .foregroundStyle(active ? Palette.text : Palette.faint)
                .frame(width: 34, height: 34)
                .contentTransition(.symbolEffect(.replace))
        }
    }

    private var feedbackBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Turn into an eval case").font(.subheadline.weight(.semibold))
            TextField(rating == "up" ? "Optional: what made this good?" : "What should a good answer do? (Syph drafts it if blank)", text: $expectation, axis: .vertical)
                .lineLimit(1...4)
                .padding(12)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            HStack {
                Button("Skip") { withAnimation { feedback = .none } }.buttonStyle(.tonalCompact)
                Spacer()
                Button { toEval() } label: { Label("Turn into eval", systemImage: "flask.fill") }.buttonStyle(.primaryCompact)
            }
        }
        .card(padding: 14, radius: 20)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func rate(_ r: String) {
        let next = rating == r ? nil : r
        Haptic.tap()
        withAnimation(.snappy) { rating = next }
        if let chatId { Task { try? await app.backend.rate(chatId: chatId, turnId: turn.id, rating: next) } }
        if next == "down" { withAnimation { feedback = .open } }
    }

    private func toEval() {
        guard let runId = turn.runId else { return }
        let exp = expectation.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            try? await app.backend.turnIntoEval(runId: runId, rating: rating ?? "down", expectation: exp.isEmpty ? nil : exp)
            Haptic.success()
            withAnimation { feedback = .saved }
        }
    }
}

struct ToolCallRow: View {
    var call: ToolCallView
    var step: Int = 1
    var last = true
    @State private var open = false

    private var status: String { call.ok == nil ? "running" : call.ok! ? "ok" : "error" }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Timeline rail
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(Palette.bg.opacity(0.6))
                    if call.ok == nil { ProgressView().controlSize(.mini) }
                    else { Text("\(step)").font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(call.ok == false ? Palette.err : Palette.muted) }
                }
                .frame(width: 22, height: 22)
                if !last { Rectangle().fill(Palette.stroke).frame(width: 1.5).frame(maxHeight: .infinity) }
            }
            .frame(width: 22)

            VStack(alignment: .leading, spacing: 6) {
                Button {
                    Haptic.tap()
                    withAnimation(.snappy) { open.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text(call.name).font(.system(.footnote, design: .monospaced).weight(.semibold)).foregroundStyle(Palette.text)
                        Text(call.args?.inlineSummary ?? "").font(.system(.caption, design: .monospaced)).foregroundStyle(Palette.muted).lineLimit(1)
                        Spacer(minLength: 4)
                        if let ms = call.ms { Text(Fmt.duration(ms / 1000)).font(.caption2.monospacedDigit()).foregroundStyle(Palette.faint) }
                        if call.ok == false { StatusDot(status: "error") }
                    }
                    .frame(minHeight: 22)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(call.result ?? "…")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Palette.muted)
                            .textSelection(.enabled)
                            .padding(10)
                    }
                    .frame(maxHeight: 220)
                    .background(Palette.bg.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .transition(.opacity)
                }
            }
            .padding(.bottom, last ? 2 : 10)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

struct ApprovalCard: View {
    var approval: PendingApproval
    var onAnswer: (Bool) -> Void
    var onAlways: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconTile(system: "hand.raised.fill", color: Palette.warn, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Allow \(approval.tool)?").font(.headline)
                    Text("Syph wants to run a tool that asks first.").font(.caption).foregroundStyle(Palette.muted)
                }
            }
            if let args = approval.args {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(args.pretty).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.text).padding(12)
                }
                .frame(maxHeight: 160)
                .background(Palette.bg.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            HStack(spacing: 10) {
                Button { onAnswer(false) } label: { Text("Deny").frame(maxWidth: .infinity) }.buttonStyle(.tonalCompact)
                if let onAlways {
                    Button { onAlways() } label: { Text("Always").frame(maxWidth: .infinity) }.buttonStyle(.tonalCompact)
                        .accessibilityHint(approval.tool == "shell" ? "Run this exact command without asking from now on" : "Let \(approval.tool) run without asking from now on")
                }
                Button { onAnswer(true) } label: { Text("Allow").frame(maxWidth: .infinity) }.buttonStyle(.primaryCompact)
            }
        }
        .padding(16)
        .background(Palette.warn.opacity(0.08), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.warn.opacity(0.35)))
        .transition(.scale(scale: 0.96).combined(with: .opacity))
    }
}

struct TypingDots: View {
    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3) { i in
                    Circle()
                        .fill(Palette.muted)
                        .frame(width: 7, height: 7)
                        .opacity(0.35 + 0.65 * max(0, sin(t * 5 - Double(i) * 0.7)))
                }
            }
        }
        .padding(.vertical, 6)
    }
}

/// The small pill above the new-chat title (a project's name, or "Coordinator").
private struct HeroEyebrow: View {
    var icon: String
    var text: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11))
            Text(text).font(.system(size: 12, weight: .medium)).tracking(0.2)
        }
        .foregroundStyle(Palette.muted)
        .padding(.horizontal, 11).padding(.vertical, 4)
        .background(Palette.surface.opacity(0.75), in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.stroke))
    }
}

private extension Text {
    func heroTitle() -> some View {
        self.tracking(-0.6).lineSpacing(2).foregroundStyle(Palette.text).lineLimit(2).minimumScaleFactor(0.7)
    }
}

/// A slim line above the composer: where the phone stands with its computer, and a way to reconnect.
private struct ComposerSyncBar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(status: app.syncStatus.dot, pulse: app.syncStatus.busy)
            Text(message).font(.footnote.weight(.medium)).foregroundStyle(Palette.muted).lineLimit(1)
            Spacer(minLength: 4)
            if app.syncStatus.busy {
                ProgressView().controlSize(.mini)
            } else if app.isStandalone {
                Button("Reconnect") { Haptic.tap(); Task { await app.reconnectNow() } }.font(.footnote.weight(.semibold))
            } else if app.pendingSyncCount > 0 {
                Button("Sync") { Haptic.tap(); Task { await app.syncWithComputer() } }.font(.footnote.weight(.semibold))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Palette.surface2.opacity(0.9), in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.stroke))
    }

    private var message: String {
        let n = app.pendingSyncCount
        let waiting = n > 0 ? " · \(n) to sync" : ""
        let name = app.pairedComputer?.name ?? "your computer"
        switch app.syncStatus {
        case .searching: return "Looking for \(name)…"
        case .syncing: return "Syncing with \(name)…"
        case .offline: return "\(name) is offline · working on this iPhone\(waiting)"
        default: return "\(n) change\(n == 1 ? "" : "s") waiting to sync"
        }
    }
}
