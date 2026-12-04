import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The message box: text (⏎ sends, ⇧⏎ new line), attachments, a folder or repo to work in, the model,
/// and Send, or Stop while it works (a message typed then steers the run).
struct Composer: View {
    @Environment(MacModel.self) private var app
    @Environment(ChatModel.self) private var chat
    @State private var textHeight: CGFloat = 24
    @State private var importing = false
    @State private var repoSheet = false
    @State private var dropping = false
    @State private var wsFiles: [String]?

    /// "/" offers skills (at the start), "@" offers workspace files, as on Windows. Return picks the first.
    private struct Mention { var kind: Character; var query: String; var start: String.Index }
    private struct MentionItem: Identifiable { var id: String { label }; var label: String; var hint: String; var insert: String }

    private var mention: Mention? {
        let d = chat.draft
        guard let r = d.range(of: #"(^|\s)([/@])([\w./-]*)$"#, options: .regularExpression) else { return nil }
        var start = r.lowerBound
        if d[start].isWhitespace { start = d.index(after: start) }
        let kind = d[start]
        if kind == "/" && start != d.startIndex { return nil }
        return Mention(kind: kind, query: String(d[d.index(after: start)...]).lowercased(), start: start)
    }

    private var mentionItems: [MentionItem] {
        guard let m = mention else { return [] }
        if m.kind == "/" {
            return (app.state?.skills ?? []).filter { m.query.isEmpty || $0.name.lowercased().contains(m.query) }.prefix(8)
                .map { MentionItem(label: $0.name, hint: $0.description, insert: "Use the \($0.name) skill: ") }
        }
        return (wsFiles ?? []).filter { m.query.isEmpty || $0.lowercased().contains(m.query) }.prefix(8)
            .map { MentionItem(label: $0, hint: "", insert: "\($0) ") }
    }

    private func pick(_ item: MentionItem) {
        guard let m = mention else { return }
        chat.draft = String(chat.draft[..<m.start]) + item.insert
    }

    @ViewBuilder private var mentionList: some View {
        let items = mentionItems
        if let m = mention, !items.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                SectionLabel(text: m.kind == "/" ? "Skills" : "Files").padding(.horizontal, 8).padding(.bottom, 2)
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    Button { pick(item) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: m.kind == "/" ? "slash.circle" : "at").foregroundStyle(Palette.muted).frame(width: 16)
                            Text(item.label).font(m.kind == "/" ? .sans(13.5, weight: .medium) : .mono(12.5)).foregroundStyle(Palette.text).lineLimit(1)
                            Text(item.hint).font(.sans(12)).foregroundStyle(Palette.faint).lineLimit(1)
                            Spacer()
                            if i == 0 { Text("↩").font(.sans(11)).foregroundStyle(Palette.faint) }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(i == 0 ? Palette.surface2 : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.stroke))
        }
    }

    var body: some View {
        @Bindable var chat = chat
        VStack(alignment: .leading, spacing: 8) {
            if let key = chat.missingKey, let model = chat.model {
                Banner(system: "key", text: "Add your \(key) key in Settings to chat with \(model.replacingOccurrences(of: "openrouter:", with: "")).") {
                    Button("Settings") { app.go(.settings(section: "providers")) }.buttonStyle(.syph(.tonal, small: true))
                }
            }
            if let e = chat.error { InlineError(text: e) { chat.error = nil } }
            mentionList
            VStack(alignment: .leading, spacing: 10) {
                if !chat.attachments.isEmpty || chat.uploading {
                    HStack(spacing: 6) {
                        ForEach(chat.attachments) { a in
                            HStack(spacing: 5) {
                                Image(systemName: a.kind == "image" ? "photo" : "doc").font(.system(size: 11))
                                Text(a.name).font(.sans(12)).lineLimit(1)
                                Button { chat.attachments.removeAll { $0.path == a.path } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                                    .buttonStyle(.plain)
                            }
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Palette.surface2, in: Capsule())
                        }
                        if chat.uploading { ProgressView().controlSize(.small) }
                    }
                }
                ZStack(alignment: .topLeading) {
                    if chat.draft.isEmpty {
                        Text(placeholder).font(.sans(15.5)).foregroundStyle(Palette.faint).padding(.leading, 4).padding(.top, 2)
                            .allowsHitTesting(false)
                    }
                    ComposerTextView(text: $chat.draft, height: $textHeight, font: NSFont(name: "Geist-Regular", size: 15.5) ?? .systemFont(ofSize: 15.5), focus: true, onSubmit: submit)
                        .frame(height: textHeight)
                }
                HStack(spacing: 4) {
                    IconButton(system: "plus", help: "Attach files or pictures", size: 14) { importing = true }
                    IconButton(system: "folder", help: chat.folders.isEmpty ? "Link a folder to work in" : "\(chat.folders.count) linked folder\(chat.folders.count == 1 ? "" : "s")", size: 13, active: !chat.folders.isEmpty) {
                        if let path = FolderPicker.pick(title: "Link a folder to this chat", message: "Syph can read and change files in it, and run commands there.") {
                            Task { await chat.linkFolder(path) }
                        }
                    }
                    IconButton(system: "chevron.left.forwardslash.chevron.right", help: chat.repos.isEmpty ? "Work on a GitHub repo" : "Repos: \(chat.repos.map(\.name).joined(separator: ", "))", size: 12, active: !chat.repos.isEmpty) {
                        repoSheet = true
                    }
                    SlotButtons(slot: "chat.composer", context: SlotContext(projectId: chat.projectId, chatId: chat.chatId, send: { t in Task { await chat.send(t) } }, setDraft: { chat.draft = $0 }), style: .pill)
                    Spacer()
                    ModelMenu(model: $chat.model, effort: true)
                    sendButton
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(dropping ? Palette.accent : Palette.stroke))
            .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                Task {
                    var urls: [URL] = []
                    for p in providers {
                        if let u = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data, let url = URL(dataRepresentation: u, relativeTo: nil) { urls.append(url) }
                    }
                    await chat.attach(urls)
                }
                return true
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await chat.attach(urls) } }
        }
        .sheet(isPresented: $repoSheet) { RepoSheet().environment(chat).environment(app) }
        .disabled(chat.handedOff)
        .onChange(of: mention?.kind) { _, k in
            guard k == "@", wsFiles == nil else { return }
            wsFiles = []
            let q = chat.projectId.map { "?projectId=\($0)" } ?? ""
            Task { wsFiles = (try? await app.backend?.json("GET", "/workspace-files\(q)", as: [String].self)) ?? [] }
        }
    }

    private var placeholder: String {
        if chat.running { return "Tell Syph something while it works…" }
        if chat.isCoordinator { return "Ask \(chat.project?.name ?? "the project") or start a task…" }
        return "Message Syph"
    }

    private var sendButton: some View {
        let running = chat.running
        let empty = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && chat.attachments.isEmpty
        return Button {
            if running && empty { chat.stop() } else { submit() }
        } label: {
            Image(systemName: running && empty ? "stop.fill" : "arrow.up")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(empty && !running ? Palette.faint : Palette.primaryInk)
                .frame(width: 32, height: 32)
                .background(empty && !running ? Palette.surface3 : Palette.primary, in: Circle())
        }
        .buttonStyle(.plain)
        .help(running && empty ? "Stop" : running ? "Send to the running chat (it reads it at its next step)" : "Send (⏎)")
        .disabled(chat.sending)
    }

    private func submit() {
        if let first = mentionItems.first { pick(first); return }
        if chat.running { Task { await chat.steer() } } else { Task { await chat.send() } }
    }
}

/// The model menu: recent models first, then every model by provider, and the effort.
struct ModelMenu: View {
    @Environment(MacModel.self) private var app
    @Binding var model: String?
    /// Also offer the effort (how long the model thinks), saved as the default like on Windows.
    var effort = false

    static let effortLabel = ["auto": "Auto", "low": "Low", "medium": "Medium", "high": "High", "xhigh": "Extra high", "max": "Max"]

    /// Effort levels a model's provider understands (ui/src/components/ModelPicker.tsx). Local models have none.
    static func levels(_ ref: String?) -> [String] {
        let r = ref ?? ""
        let provider = r.firstIndex(of: ":").map { String(r[..<$0]) } ?? "openrouter"
        switch provider {
        case "minimax": return ["auto", "low", "medium", "high", "xhigh", "max"]
        case "chatgpt": return r.range(of: #"^chatgpt:gpt-([6-9]|\d{2,})"#, options: .regularExpression) != nil ? ["auto", "low", "medium", "high", "xhigh", "max"] : ["auto", "low", "medium", "high", "xhigh"]
        case "openrouter", "gemini": return ["auto", "low", "medium", "high"]
        default: return []
        }
    }

    var body: some View {
        Menu {
            let recent = RecentModels.list.filter { r in app.models.contains { $0.ref == r } || r == model }
            if !recent.isEmpty {
                Section("Recent") {
                    ForEach(recent, id: \.self) { r in item(r, label: label(r)) }
                }
            }
            ForEach(providers, id: \.self) { p in
                Menu(Fmt.providerLabel(p)) {
                    ForEach(app.models.filter { $0.provider == p }) { m in item(m.ref, label: m.label) }
                }
            }
            if app.models.isEmpty { Text("No models yet: add a provider key in Settings.") }
            let levels = effort ? Self.levels(model) : []
            if !levels.isEmpty {
                let current = app.state?.config.defaults.effort ?? "auto"
                Section("Effort") {
                    ForEach(levels, id: \.self) { l in
                        Button { setEffort(l) } label: {
                            if l == current { Label(Self.effortLabel[l] ?? l, systemImage: "checkmark") } else { Text(Self.effortLabel[l] ?? l) }
                        }
                    }
                }
            }
            Divider()
            Button("Models and keys…") { app.go(.settings(section: "providers")) }
        } label: {
            HStack(spacing: 4) {
                Text(label(model ?? "")).font(.sans(13.5)).lineLimit(1)
                if effort, let e = app.state?.config.defaults.effort, e != "auto", !Self.levels(model).isEmpty {
                    Text(Self.effortLabel[e] ?? e).font(.sans(11, weight: .medium)).foregroundStyle(Palette.muted)
                        .padding(.horizontal, 6).padding(.vertical, 1).background(Palette.surface3, in: Capsule())
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(Palette.text)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("The model for this chat")
    }

    private func setEffort(_ e: String) {
        guard var d = app.state?.config.defaults.json, case .object(var o) = d else { return }
        o["effort"] = .string(e)
        d = .object(o)
        Task { await app.patchSettings(["defaults": d]) }
    }

    private var providers: [String] {
        var seen: [String] = []
        for m in app.models where !seen.contains(m.provider) { seen.append(m.provider) }
        return seen
    }

    private func label(_ ref: String) -> String {
        app.models.first { $0.ref == ref }?.label ?? Fmt.model(ref)
    }

    private func item(_ ref: String, label: String) -> some View {
        Button {
            model = ref
            RecentModels.push(ref)
        } label: {
            if ref == model { Label(label, systemImage: "checkmark") } else { Text(label) }
        }
    }
}
