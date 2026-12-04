import SwiftUI
import AppKit

/// A repo's git state: branch, changed files, commits to push or pull.
struct RepoStateLine: View {
    var repo: RepoStatus
    var body: some View {
        HStack(spacing: 8) {
            if !repo.exists {
                Text("folder missing").foregroundStyle(Palette.err)
            } else if repo.error != nil {
                Text("git error").foregroundStyle(Palette.err).help(repo.error ?? "")
            } else {
                Label(repo.branch ?? "?", systemImage: "arrow.triangle.branch")
                if let d = repo.dirty, d > 0 { Text("● \(d) changed").foregroundStyle(Palette.warn) }
                if let a = repo.ahead, a > 0 { Label("\(a)", systemImage: "arrow.up") }
                if let b = repo.behind, b > 0 { Label("\(b)", systemImage: "arrow.down") }
                if (repo.dirty ?? 0) == 0 && (repo.ahead ?? 0) == 0 && (repo.behind ?? 0) == 0 && repo.upstream != nil {
                    Text("up to date").foregroundStyle(Palette.faint)
                }
            }
        }
        .font(.sans(12))
        .foregroundStyle(Palette.muted)
    }
}

/// Link one of your GitHub repos (or paste owner/name or a URL) to this chat or its project, and manage
/// the linked ones: pull, push, open, unlink.
struct RepoSheet: View {
    @Environment(MacModel.self) private var app
    @Environment(ChatModel.self) private var chat
    @Environment(\.dismiss) private var dismiss
    @State private var all: [GithubRepo]?
    @State private var query = ""
    @State private var scope = "chat"
    @State private var busy: String?
    @State private var error: String?
    @State private var output: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Repositories").font(.serif(28))
                Spacer()
                IconButton(system: "xmark", help: "Close") { dismiss() }
            }
            if !chat.repos.isEmpty {
                VStack(spacing: 8) {
                    ForEach(chat.repos) { r in
                        HStack(spacing: 10) {
                            Image(systemName: r.active == true ? "checkmark.circle.fill" : "circle").foregroundStyle(r.active == true ? Palette.ok : Palette.faint)
                                .onTapGesture { setActive(r) }
                                .help("The repo this chat works on")
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(r.name).font(.sans(14, weight: .medium))
                                    Text(r.scope == "project" ? "project" : "chat").font(.sans(11)).foregroundStyle(Palette.faint)
                                }
                                RepoStateLine(repo: r)
                            }
                            Spacer()
                            if busy == r.path { ProgressView().controlSize(.small) }
                            IconButton(system: "arrow.down.circle", help: "Pull") { run(r, push: false) }
                            IconButton(system: "arrow.up.circle", help: "Push (never to main of this app's own repo)") { run(r, push: true) }
                            IconButton(system: "folder", help: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.path)]) }
                            IconButton(system: "link.badge.plus", help: "Unlink (the folder stays)") { unlink(r) }
                        }
                        .padding(10)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
            if let output { CodeBox(text: output, label: "git") }
            if let error { InlineError(text: error) { self.error = nil } }
            Divider().overlay(Palette.stroke)
            if app.state?.github?.connected != true {
                Banner(system: "chevron.left.forwardslash.chevron.right", text: "Connect GitHub to pick from your repos, or paste a repo's address below.") {
                    Button("Connect") { dismiss(); app.go(.connectors) }.buttonStyle(.syph(.tonal, small: true))
                }
            }
            HStack(spacing: 10) {
                TextField("Search your repos, or paste owner/name or a URL", text: $query).syphField()
                if chat.projectId != nil {
                    Picker("", selection: $scope) {
                        Text("This chat").tag("chat")
                        Text("The project").tag("project")
                    }
                    .pickerStyle(.segmented).frame(width: 190).labelsHidden()
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if looksLikeRepo && !shown.contains(where: { $0.full_name.lowercased() == query.lowercased() }) {
                        repoRow(name: query.trimmingCharacters(in: .whitespaces), detail: "Link this repository", isPrivate: false)
                    }
                    ForEach(shown) { r in repoRow(name: r.full_name, detail: r.description ?? "", isPrivate: r.private) }
                    if all == nil && app.state?.github?.connected == true { ProgressView().padding() }
                }
            }
            .frame(minHeight: 200)
        }
        .padding(24)
        .frame(width: 640, height: 600)
        .background(Palette.bg)
        .task {
            if chat.projectId != nil { scope = "project" }
            if app.state?.github?.connected == true { all = (try? await app.backend?.githubRepos(query: nil)) ?? [] }
        }
    }

    private var shown: [GithubRepo] {
        let t = query.trimmingCharacters(in: .whitespaces).lowercased()
        return (all ?? []).filter { t.isEmpty || $0.full_name.lowercased().contains(t) || ($0.description ?? "").lowercased().contains(t) }.prefix(200).map { $0 }
    }

    private var looksLikeRepo: Bool {
        let t = query.trimmingCharacters(in: .whitespaces)
        return t.range(of: "^[\\w.-]+/[\\w.-]+$", options: .regularExpression) != nil || t.hasPrefix("https://") || t.hasPrefix("git@github.com:")
    }

    private func repoRow(name: String, detail: String, isPrivate: Bool) -> some View {
        Button { link(name) } label: {
            HStack(spacing: 10) {
                Image(systemName: isPrivate ? "lock" : "book.closed").foregroundStyle(Palette.faint).frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.sans(13.5, weight: .medium)).foregroundStyle(Palette.text)
                    if !detail.isEmpty { Text(detail).font(.sans(12)).foregroundStyle(Palette.muted).lineLimit(1) }
                }
                Spacer()
                if busy == name { ProgressView().controlSize(.small) } else { Image(systemName: "plus").foregroundStyle(Palette.muted) }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy != nil)
    }

    private func link(_ repo: String) {
        busy = repo
        error = nil
        Task {
            defer { busy = nil }
            do {
                let cid = scope == "chat" ? try await chat.ensureChat() : chat.chatId
                try await app.backend?.linkRepo(repo, scope: scope, projectId: chat.projectId, chatId: cid)
                await chat.loadExtras()
                await app.refresh()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func unlink(_ r: RepoStatus) {
        Task {
            do {
                try await app.backend?.unlinkRepo(r.path, projectId: r.scope == "project" ? chat.projectId : nil, chatId: r.scope == "project" ? nil : chat.chatId)
                await chat.loadExtras()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func setActive(_ r: RepoStatus) {
        guard let id = chat.chatId else { return }
        Task {
            try? await app.backend?.setActiveRepo(chatId: id, path: r.path)
            await chat.loadExtras()
        }
    }

    private func run(_ r: RepoStatus, push: Bool) {
        busy = r.path
        Task {
            defer { busy = nil }
            do {
                let res: RepoActionResult?
                if push { res = try await app.backend?.pushRepo(r.path) } else { res = try await app.backend?.pullRepo(r.path) }
                output = res?.output
                await chat.loadExtras()
            } catch { self.error = error.localizedDescription }
        }
    }
}

/// Folders linked to a chat or project: read or write access, unlink.
struct FolderList: View {
    @Environment(MacModel.self) private var app
    var projectId: String?
    var chatId: String?
    @State private var folders: [FolderLink] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(folders) { f in
                HStack(spacing: 10) {
                    Image(systemName: f.exists ? "folder" : "folder.badge.questionmark").foregroundStyle(f.exists ? Palette.muted : Palette.err)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.name).font(.sans(13.5, weight: .medium))
                        Text(f.path).font(.mono(11.5)).foregroundStyle(Palette.faint).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Picker("", selection: Binding(get: { f.access }, set: { setAccess(f, $0) })) {
                        Text("Can change").tag("write")
                        Text("Read only").tag("read")
                    }
                    .labelsHidden().frame(width: 120)
                    IconButton(system: "folder", help: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.path)]) }
                    IconButton(system: "xmark", help: "Unlink (nothing is deleted)") { unlink(f) }
                }
                .padding(10)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if folders.isEmpty { Text("No folders linked yet.").font(.sans(13)).foregroundStyle(Palette.faint) }
            Button { add() } label: { Label("Link a folder…", systemImage: "folder.badge.plus") }.buttonStyle(.syph(.tonal, small: true))
            if let error { InlineError(text: error) { self.error = nil } }
        }
        .task { await load() }
    }

    private func load() async {
        folders = ((try? await app.backend?.folders(projectId: projectId, chatId: chatId)) ?? []).filter { chatId != nil || $0.scope == "project" }
    }
    private func add() {
        guard let path = FolderPicker.pick(title: "Link a folder", message: "Syph can read and change files in it, and run commands there.") else { return }
        Task {
            do { try await app.backend?.linkFolder(path, access: "write", projectId: projectId, chatId: chatId); await load() }
            catch { self.error = error.localizedDescription }
        }
    }
    private func unlink(_ f: FolderLink) {
        Task {
            do { try await app.backend?.unlinkFolder(f.path, projectId: projectId, chatId: chatId); await load() }
            catch { self.error = error.localizedDescription }
        }
    }
    private func setAccess(_ f: FolderLink, _ access: String) {
        Task {
            do { try await app.backend?.setFolderAccess(f.path, access: access, projectId: projectId, chatId: chatId); await load() }
            catch { self.error = error.localizedDescription }
        }
    }
}
