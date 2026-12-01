import SwiftUI
import AppKit

/// Projects: a grid of cards. A project opens on its coordinator chat; its settings page holds the
/// instructions, folders, repos, files, threads and tasks (ui/src/views/Projects.tsx).
struct ProjectsView: View {
    @Environment(MacModel.self) private var app
    @State private var creating = false

    var body: some View {
        Page {
            PageHeader(title: "Projects", subtitle: "Open a project to chat with its coordinator, which hands real work to threads. Its settings hold the instructions, files, repos and tasks.") {
                Button { creating = true } label: { Label("New project", systemImage: "plus") }
                    .buttonStyle(.syphPrimary)
            }
            if app.projects.isEmpty {
                Panel { Text("No projects yet. A project keeps related chats, files and scheduled tasks together, with its own instructions.").font(.sans(14)).foregroundStyle(Palette.muted) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 14)], spacing: 14) {
                ForEach(app.projects) { p in ProjectCard(project: p) }
            }
        }
        .sheet(isPresented: $creating) { NewProjectSheet() }
    }
}

private struct ProjectCard: View {
    @Environment(MacModel.self) private var app
    var project: Project
    @State private var hover = false

    var body: some View {
        Button { app.openProject(project.id) } label: {
            VStack(alignment: .leading, spacing: 10) {
                IconTile(system: "folder.fill", color: .project(project.color), size: 38)
                Text(project.name).font(.sans(16, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1)
                Text(project.description?.isEmpty == false ? project.description! : "No description")
                    .font(.sans(13)).foregroundStyle(Palette.muted).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 12) {
                    Label("\(project.chatCount ?? 0)", systemImage: "bubble.left")
                    Label("\(project.taskCount ?? 0)", systemImage: "clock")
                    Spacer()
                    Text(Fmt.rel(project.updatedAt))
                }
                .font(.sans(12)).foregroundStyle(Palette.faint)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hover ? Palette.surface2 : Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .contextMenu {
            Button("Open chat") { app.openProject(project.id) }
            Button("Project settings") { app.go(.project(project.id)) }
            Button("New thread") { app.newChat(projectId: project.id) }
        }
    }
}

struct NewProjectSheet: View {
    @Environment(MacModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var instructions = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New project").font(.serif(28))
            Field(label: "Name") { TextField("", text: $name).syphField() }
            Field(label: "Description") { TextField("", text: $description).syphField() }
            Field(label: "Instructions") {
                TextArea(placeholder: "Added to the system prompt for every chat and task in this project.", text: $instructions, minHeight: 110)
            }
            if let error { InlineError(text: error) { self.error = nil } }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.syphGhost).keyboardShortcut(.cancelAction)
                Button("Create") { create() }.buttonStyle(.syphPrimary).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(Palette.bg)
    }

    private func create() {
        Task {
            do {
                guard let b = app.backend else { return }
                let p = try await b.createProject(name: name.trimmingCharacters(in: .whitespaces), description: description, instructions: instructions)
                await app.refresh()
                dismiss()
                app.openProject(p.id)
            } catch { self.error = error.localizedDescription }
        }
    }
}

/// A project's settings page.
struct ProjectDetailView: View {
    @Environment(MacModel.self) private var app
    var projectId: String
    @State private var p: ProjectDetail?
    @State private var threads: ProjectThreads?
    @State private var tab = "threads"
    @State private var instructions = ""
    @State private var saved = false
    @State private var confirmDelete = false
    @State private var error: String?

    var body: some View {
        Page {
            if let p {
                header(p)
                coordinatorCard(p)
                HStack(spacing: 10) {
                    Image(systemName: "folder").foregroundStyle(Palette.muted)
                    Text("Folder").font(.sans(13)).foregroundStyle(Palette.faint)
                    Text(p.folder ?? "").font(.mono(12)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    if let f = p.folder {
                        Button("Open folder") { NSWorkspace.shared.open(URL(fileURLWithPath: f)) }.buttonStyle(.syph(.ghost, small: true))
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Linked folders")
                    FolderList(projectId: projectId)
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Repositories")
                    ProjectRepos(projectId: projectId)
                }
                Tabs(items: [("threads", activeThreads.isEmpty ? "Threads" : "Threads (\(activeThreads.count))"), ("instructions", "Instructions"), ("files", "Files"), ("tasks", "Tasks")], selection: $tab)
                if let error { InlineError(text: error) { self.error = nil } }
                switch tab {
                case "instructions": instructionsTab
                case "files": filesTab(p)
                case "tasks": tasksTab(p)
                default: threadsTab
                }
            } else if let error {
                InlineError(text: error)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .task(id: "\(projectId)|\(app.tick)") { await load() }
        .confirmationDialog("Delete project \"\(p?.name ?? "")\" and its files? Chats are kept.", isPresented: $confirmDelete) {
            Button("Delete project", role: .destructive) { remove() }
        }
    }

    private var activeThreads: [ThreadSummary] { (threads?.threads ?? []).filter { $0.resolved != true } }

    private func header(_ p: ProjectDetail) -> some View {
        HStack(spacing: 12) {
            IconButton(system: "arrow.left", help: "Back to the chat", size: 14) { app.openProject(projectId) }
            IconTile(system: "folder.fill", color: .project(p.color), size: 38)
            VStack(alignment: .leading, spacing: 4) {
                Text(p.name).font(.serif(34)).lineLimit(1)
                HStack(spacing: 5) {
                    Image(systemName: "gearshape")
                    Text("Project settings" + (p.description.map { $0.isEmpty ? "" : " · \($0)" } ?? ""))
                }
                .font(.sans(13)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer()
            SlotButtons(slot: "project.header", context: SlotContext(projectId: projectId), style: .pill)
            IconButton(system: "trash", help: "Delete project") { confirmDelete = true }
            Button { app.newChat(projectId: projectId) } label: { Label("New thread", systemImage: "plus") }
                .buttonStyle(.syphGhost)
                .help("Start a thread yourself: a chat in this project that the coordinator can see")
            Button { app.openProject(projectId) } label: { Label("Open chat", systemImage: "bubble.left") }
                .buttonStyle(.syphPrimary)
        }
    }

    private func coordinatorCard(_ p: ProjectDetail) -> some View {
        let working = activeThreads.filter { $0.status == "running" || $0.threadState == "working" || $0.threadState == "queued" }.count
        let needsYou = activeThreads.filter { $0.threadState == "blocked" || $0.status == "waiting" }.count
        var line = working > 0 ? "\(working) working" : "Idle"
        if needsYou > 0 { line += " · \(needsYou) need\(needsYou == 1 ? "s" : "") you" }
        if let s = p.spend { line += " · \(Fmt.usd(s.today)) today, \(Fmt.usd(s.total)) in all" }
        return Panel {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left").foregroundStyle(Palette.muted)
                Text("Coordinator").font(.sans(14, weight: .semibold))
                Text(line).font(.sans(12.5)).foregroundStyle(Palette.faint)
                Spacer()
                if let s = threads?.coordinatorStatus { StatusDot(status: s, pulse: s == "running") }
            }
            Toggle(isOn: Binding(get: { p.coordinatorWake != false }, set: { setWake($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Follow up on finished threads").font(.sans(13.5, weight: .medium))
                    Text("The coordinator reads each finished thread and tells you the outcome (at most a few times an hour).")
                        .font(.sans(12)).foregroundStyle(Palette.faint)
                }
            }
            .toggleStyle(.switch)
        }
    }

    private var threadsTab: some View {
        VStack(spacing: 6) {
            if threads?.threads.isEmpty ?? true {
                Text("No threads yet. Ask the coordinator for some work and it starts one.").font(.sans(13.5)).foregroundStyle(Palette.faint)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            }
            ForEach(threads?.threads ?? []) { t in
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.branch").foregroundStyle(Palette.faint)
                    (Text(t.title).foregroundStyle(Palette.text) + Text(t.summary.map { " — \($0)" } ?? "").foregroundStyle(Palette.faint))
                        .font(.sans(13.5)).lineLimit(1)
                    Spacer()
                    StateBadge(state: t.status == "running" ? "running" : t.threadState)
                    Text(Fmt.usd(t.costUsd)).font(.sans(12)).foregroundStyle(Palette.faint)
                    Text(Fmt.rel(t.updatedAt)).font(.sans(12)).foregroundStyle(Palette.faint).frame(width: 80, alignment: .trailing)
                    IconButton(system: "trash", help: "Delete thread", size: 11) { deleteThread(t) }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .opacity(t.resolved == true ? 0.55 : 1)
                .contentShape(Rectangle())
                .onTapGesture { app.openChat(t.id) }
            }
        }
    }

    private var instructionsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Field(label: "Project instructions", hint: "Added to the system prompt for every chat and task in this project. Syph may propose edits in Evolve.") {
                TextArea(placeholder: "", text: $instructions, minHeight: 220)
            }
            Button(saved ? "Saved" : "Save") { saveInstructions() }.buttonStyle(.syph(.primary, small: true))
                .keyboardShortcut("s", modifiers: .command)
        }
        .frame(maxWidth: 720, alignment: .leading)
    }

    private func filesTab(_ p: ProjectDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Syph's file tools work inside this project's folder. Drop files there to share them. Click a file to preview it (Quick Look).")
                .font(.sans(12.5)).foregroundStyle(Palette.faint)
            if p.files.isEmpty { Text("No files yet.").font(.sans(13.5)).foregroundStyle(Palette.faint) }
            ForEach(Array(p.files.prefix(500)), id: \.self) { f in
                let abs = absolute(p, f)
                HStack(spacing: 10) {
                    Image(systemName: "doc").foregroundStyle(Palette.muted)
                    Text(f).font(.mono(12.5)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    IconButton(system: "eye", help: "Preview", size: 11) { FilePreviewer.shared.preview(abs) }
                    IconButton(system: "arrow.up.forward.app", help: "Open", size: 11) { NSWorkspace.shared.open(URL(fileURLWithPath: abs)) }
                    IconButton(system: "folder", help: "Show in Finder", size: 11) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: abs)]) }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { FilePreviewer.shared.preview(abs) }
                .onDrag { NSItemProvider(contentsOf: URL(fileURLWithPath: abs)) ?? NSItemProvider() }
            }
        }
    }

    private func tasksTab(_ p: ProjectDetail) -> some View {
        VStack(spacing: 6) {
            if p.tasks.isEmpty {
                Text("No tasks in this project. Create one in Tasks.").font(.sans(13.5)).foregroundStyle(Palette.faint).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(p.tasks) { t in
                HStack {
                    Text(t.name).font(.sans(13.5, weight: .medium))
                    Spacer()
                    Text(t.schedule).font(.mono(12)).foregroundStyle(Palette.muted).frame(width: 140, alignment: .leading)
                    HStack(spacing: 6) {
                        StatusDot(status: t.lastStatus)
                        Text(t.lastRun.map { Fmt.rel($0) } ?? "Never run").font(.sans(12)).foregroundStyle(Palette.muted)
                    }
                    .frame(width: 140, alignment: .leading)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { app.go(.tasks) }
            }
        }
    }

    private func absolute(_ p: ProjectDetail, _ rel: String) -> String {
        guard let folder = p.folder else { return rel }
        return (folder as NSString).appendingPathComponent(rel)
    }

    private func load() async {
        guard let b = app.backend else { return }
        do {
            let d = try await b.project(projectId)
            if p == nil || instructions == p?.instructions { instructions = d.instructions }
            p = d
            threads = try? await b.projectThreads(projectId)
        } catch {
            if p == nil { self.error = error.localizedDescription }
        }
    }

    private func saveInstructions() {
        attempt(app) {
            try await app.backend?.updateProject(projectId, ["instructions": .string(instructions)])
            saved = true
            p?.instructions = instructions
            try? await Task.sleep(for: .seconds(1.5))
            saved = false
        }
    }

    private func setWake(_ on: Bool) {
        p?.coordinatorWake = on
        attempt(app) { try await app.backend?.updateProject(projectId, ["coordinatorWake": .bool(on)]) }
    }

    private func deleteThread(_ t: ThreadSummary) {
        let alert = NSAlert()
        alert.messageText = "Delete thread \"\(t.title)\"?"
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        attempt(app) {
            try await app.backend?.deleteThread(t.id)
            await load()
            await app.refresh()
        }
    }

    private func remove() {
        attempt(app) {
            try await app.backend?.deleteProject(projectId)
            await app.refresh()
            app.go(.projects)
        }
    }
}

/// The project's linked repositories (ui/src/components/Repos.tsx, ProjectRepos).
struct ProjectRepos: View {
    @Environment(MacModel.self) private var app
    var projectId: String
    @State private var repos: [RepoStatus] = []
    @State private var adding = ""
    @State private var busy: String?
    @State private var output: String?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(repos) { r in
                HStack(spacing: 10) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right").foregroundStyle(Palette.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).font(.sans(13.5, weight: .medium))
                        RepoStateLine(repo: r)
                    }
                    Spacer()
                    if busy == r.path { ProgressView().controlSize(.small) }
                    IconButton(system: "arrow.down.circle", help: "Pull") { git(r, push: false) }
                    IconButton(system: "arrow.up.circle", help: "Push") { git(r, push: true) }
                    IconButton(system: "folder", help: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.path)]) }
                    IconButton(system: "xmark", help: "Unlink (the folder stays)") { unlink(r) }
                }
                .padding(10)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if repos.isEmpty { Text("No repos linked. Link one so every chat in this project can work on it.").font(.sans(13)).foregroundStyle(Palette.faint) }
            HStack(spacing: 8) {
                TextField("owner/name or a GitHub URL", text: $adding).syphField().frame(maxWidth: 360)
                    .onSubmit(link)
                Button("Link repo", action: link).buttonStyle(.syph(.tonal, small: true)).disabled(adding.trimmingCharacters(in: .whitespaces).isEmpty || busy != nil)
                if busy == "link" { ProgressView().controlSize(.small) }
            }
            if let output { CodeBox(text: output, label: "git") }
            if let error { InlineError(text: error) { self.error = nil } }
        }
        .task(id: "\(projectId)|\(app.tick)") { await load() }
    }

    private func load() async {
        repos = ((try? await app.backend?.repos(projectId: projectId, chatId: nil)) ?? []).filter { $0.scope == "project" }
    }

    private func link() {
        let repo = adding.trimmingCharacters(in: .whitespaces)
        guard !repo.isEmpty else { return }
        busy = "link"
        Task {
            defer { busy = nil }
            do {
                try await app.backend?.linkRepo(repo, scope: "project", projectId: projectId, chatId: nil)
                adding = ""
                await load()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func git(_ r: RepoStatus, push: Bool) {
        busy = r.path
        Task {
            defer { busy = nil }
            do {
                guard let b = app.backend else { return }
                let res = push ? try await b.pushRepo(r.path) : try await b.pullRepo(r.path)
                output = res.output
                await load()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func unlink(_ r: RepoStatus) {
        attempt(app) {
            try await app.backend?.unlinkRepo(r.path, projectId: projectId, chatId: nil)
            await load()
        }
    }
}
