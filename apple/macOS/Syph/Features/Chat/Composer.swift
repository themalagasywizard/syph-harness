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

    var body: some View {
        @Bindable var chat = chat
        VStack(alignment: .leading, spacing: 8) {
            if let key = chat.missingKey, let model = chat.model {
                Banner(system: "key", text: "Add your \(key) key in Settings to chat with \(model.replacingOccurrences(of: "openrouter:", with: "")).") {
                    Button("Settings") { app.go(.settings(section: "models")) }.buttonStyle(.syph(.tonal, small: true))
                }
            }
            if let e = chat.error { InlineError(text: e) { chat.error = nil } }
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
                    ModelMenu(model: $chat.model)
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
        if chat.running { Task { await chat.steer() } } else { Task { await chat.send() } }
    }
}

/// The model menu: recent models first, then every model by provider, and the effort.
struct ModelMenu: View {
    @Environment(MacModel.self) private var app
    @Binding var model: String?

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
            Divider()
            Button("Models and keys…") { app.go(.settings(section: "models")) }
        } label: {
            HStack(spacing: 4) {
                Text(label(model ?? "")).font(.sans(13.5)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(Palette.text)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("The model for this chat")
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
