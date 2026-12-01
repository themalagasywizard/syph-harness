import SwiftUI

/// Tasks: prompts that run on a schedule, and the long jobs with a contract (ui/src/views/Tasks.tsx).
struct TasksView: View {
    @Environment(MacModel.self) private var app
    @State private var tasks: [SyphTask] = []
    @State private var editing: TaskEdit?
    @State private var loaded = false

    var body: some View {
        Page {
            PageHeader(title: "Tasks", subtitle: "Prompts that run on a schedule while Syph is open. Each run is saved as a chat and can become an eval.") {
                Button { editing = TaskEdit(draft: TaskDraft()) } label: { Label("New task", systemImage: "plus") }
                    .buttonStyle(.syphPrimary)
            }
            OngoingContracts()
            if loaded && tasks.isEmpty {
                Panel { Text("No tasks yet. A task runs a prompt on a schedule, for example a morning digest of a project's notes.").font(.sans(14)).foregroundStyle(Palette.muted) }
            } else if !tasks.isEmpty {
                VStack(spacing: 0) {
                    HStack {
                        Text("Task").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Schedule").frame(width: 190, alignment: .leading)
                        Text("Last run").frame(width: 150, alignment: .leading)
                        Text("Next run").frame(width: 110, alignment: .leading)
                        Spacer().frame(width: 44)
                    }
                    .font(.sans(12, weight: .medium)).foregroundStyle(Palette.faint)
                    .padding(.horizontal, 14).padding(.bottom, 8)
                    ForEach(tasks) { t in row(t) }
                }
            }
        }
        .task(id: app.tick) { await load() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await load()
            }
        }
        .sheet(item: $editing) { e in TaskSheet(original: e.draft) { await load() } }
    }

    private func row(_ t: SyphTask) -> some View {
        let proj = app.project(t.projectId)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(t.name).font(.sans(14, weight: .medium)).lineLimit(1)
                Text((proj.map { "\($0.name) · " } ?? "") + Fmt.model(t.model ?? app.state?.config.defaults.taskModel))
                    .font(.sans(12)).foregroundStyle(Palette.faint).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(t.schedule).font(.mono(12)).foregroundStyle(Palette.muted)
                Text(t.scheduleText ?? Cron.describe(t.schedule)).font(.sans(12)).foregroundStyle(Palette.faint).lineLimit(1)
            }
            .frame(width: 190, alignment: .leading)
            HStack(spacing: 6) {
                StatusDot(status: t.lastStatus, pulse: t.lastStatus == "running")
                Text(t.lastStatus == "running" ? "Running…" : t.lastRun.map { Fmt.rel($0) } ?? "Never").font(.sans(12.5)).foregroundStyle(Palette.muted)
                if let c = t.lastChatId { IconButton(system: "bubble.left", help: "Open result", size: 11) { app.openChat(c) } }
            }
            .frame(width: 150, alignment: .leading)
            Text(t.enabled ? (t.nextRun.map { Fmt.rel($0) } ?? "—") : "Paused").font(.sans(12.5)).foregroundStyle(Palette.faint)
                .frame(width: 110, alignment: .leading)
            SmallToggle(label: "Enable \(t.name)", on: Binding(get: { t.enabled }, set: { setEnabled(t, $0) })).frame(width: 44)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.bottom, 6)
        .opacity(t.enabled ? 1 : 0.55)
        .contentShape(Rectangle())
        .onTapGesture { editing = TaskEdit(draft: TaskDraft(t)) }
        .contextMenu {
            Button("Run now") { run(t) }
            Button("Edit…") { editing = TaskEdit(draft: TaskDraft(t)) }
            if let c = t.lastChatId { Button("Open last result") { app.openChat(c) } }
        }
    }

    private func load() async {
        if let t = try? await app.backend?.tasks() { tasks = t }
        loaded = true
    }

    private func setEnabled(_ t: SyphTask, _ on: Bool) {
        if let i = tasks.firstIndex(where: { $0.id == t.id }) { tasks[i].enabled = on }
        attempt(app) {
            try await app.backend?.patchTask(t.id, ["enabled": .bool(on)])
            await load()
        }
    }

    private func run(_ t: SyphTask) {
        attempt(app) {
            try await app.backend?.runTask(t.id)
            await load()
        }
    }
}

struct TaskEdit: Identifiable {
    let id = UUID()
    var draft: TaskDraft
}

private struct TaskSheet: View {
    @Environment(MacModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var original: TaskDraft
    var saved: () async -> Void
    @State private var t = TaskDraft()
    @State private var error: String?
    @State private var started = false

    var body: some View {
        let desc = Cron.describe(t.schedule)
        VStack(alignment: .leading, spacing: 14) {
            Text(original.id == nil ? "New task" : "Edit task").font(.serif(28))
            Field(label: "Name") { TextField("Morning digest", text: $t.name).syphField() }
            Field(label: "Prompt") { TextArea(placeholder: "What should Syph do each time?", text: $t.prompt, minHeight: 110) }
            Field(label: "Schedule", hint: desc) {
                TextField("", text: $t.schedule).font(.mono(13)).syphField()
            }
            HStack(spacing: 6) {
                ForEach(Cron.presets, id: \.1) { p in
                    Button(p.0) { t.schedule = p.1 }.buttonStyle(.syph(t.schedule == p.1 ? .tonal : .ghost, small: true))
                }
            }
            HStack(alignment: .top, spacing: 12) {
                Field(label: "Project") {
                    Picker("", selection: $t.projectId) {
                        Text("None").tag(String?.none)
                        ForEach(app.projects) { p in Text(p.name).tag(Optional(p.id)) }
                    }
                    .labelsHidden()
                }
                Field(label: "Model") {
                    ModelMenu(model: Binding(get: { t.model ?? app.state?.config.defaults.taskModel }, set: { t.model = $0 }))
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            if t.projectId != nil {
                Text("Each run is a thread of the project's coordinator, which posts a short summary when it ends.").font(.sans(12)).foregroundStyle(Palette.faint)
            }
            if let error { InlineError(text: error) { self.error = nil } }
            HStack {
                if original.id != nil {
                    IconButton(system: "trash", help: "Delete task") { remove() }
                    Button { runNow() } label: { Label("Run now", systemImage: "play.fill") }.buttonStyle(.syphGhost)
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.syphGhost).keyboardShortcut(.cancelAction)
                Button("Save") { save(desc) }.buttonStyle(.syphPrimary).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(Palette.bg)
        .onAppear {
            guard !started else { return }
            started = true
            t = original
        }
    }

    private func save(_ desc: String) {
        if t.name.trimmingCharacters(in: .whitespaces).isEmpty || t.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            error = "Give the task a name and a prompt."
            return
        }
        if desc.hasPrefix("Invalid") { error = desc; return }
        finish { try await app.backend?.saveTask(t) }
    }

    private func runNow() {
        guard let id = original.id else { return }
        finish { try await app.backend?.runTask(id) }
    }

    private func remove() {
        guard let id = original.id else { return }
        finish { try await app.backend?.deleteTask(id) }
    }

    private func finish(_ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                try await work()
                await saved()
                await app.refresh()
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: Ongoing contracts

private struct OngoingContract: Decodable, Identifiable {
    struct Check: Decodable, Hashable { var text: String }
    struct Contract: Decodable { var goal: String?; var doneWhen: [Check]?; var scope: [String]? }
    struct Progress: Decodable { var contract: Contract?; var done: [String]?; var current: String?; var blocked: [String]?; var updatedAt: String? }
    var chatId: String
    var title: String
    var running: Bool?
    var progress: Progress
    var id: String { chatId }
}

/// Long tasks with an approved contract: what they promise and how far they've got. Folds away.
private struct OngoingContracts: View {
    @Environment(MacModel.self) private var app
    @AppStorage("syph.contractsOpen") private var open = true
    @State private var items: [OngoingContract] = []
    @State private var expanded: String?

    var body: some View {
        Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button { withAnimation(.smooth(duration: 0.2)) { open.toggle() } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 11, weight: .semibold))
                            Image(systemName: "flag")
                            Text("Ongoing contracts").font(.sans(14, weight: .medium))
                            CountBadge(count: items.count)
                            let running = items.filter { $0.running == true }.count
                            if running > 0 { Text("\(running) running").font(.sans(12)).foregroundStyle(Palette.faint) }
                        }
                        .foregroundStyle(Palette.text).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if open {
                        ForEach(items) { x in item(x) }
                    }
                }
            }
        }
        .task(id: app.tick) {
            while !Task.isCancelled {
                if let r = try? await app.backend?.json("GET", "/contracts", as: [Lenient<OngoingContract>].self) {
                    items = r.compactMap(\.value).filter { $0.progress.contract != nil }
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func item(_ x: OngoingContract) -> some View {
        let c = x.progress.contract
        let done = x.progress.done ?? []
        let isOpen = expanded == x.chatId
        var sub = "\(x.running == true ? "Running" : "Idle") · \(done.count) step\(done.count == 1 ? "" : "s") done"
        if let cur = x.progress.current { sub += " · now: \(cur)" }
        if let u = x.progress.updatedAt { sub += " · \(Fmt.rel(u))" }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if x.running == true { ProgressView().controlSize(.small) } else { Image(systemName: "flag").foregroundStyle(Palette.muted) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(c?.goal ?? x.title).font(.sans(13.5, weight: .medium)).lineLimit(1)
                    Text(sub).font(.sans(12)).foregroundStyle(Palette.faint).lineLimit(1)
                }
                Spacer()
                IconButton(system: "bubble.left", help: "Open the chat", size: 11) { app.openChat(x.chatId) }
            }
            .contentShape(Rectangle())
            .onTapGesture { expanded = isOpen ? nil : x.chatId }
            if isOpen {
                VStack(alignment: .leading, spacing: 5) {
                    if let dw = c?.doneWhen, !dw.isEmpty {
                        Text("Done when").font(.sans(12)).foregroundStyle(Palette.faint)
                        ForEach(dw, id: \.text) { d in Label(d.text, systemImage: "circle").font(.sans(12.5)) }
                    }
                    if !done.isEmpty {
                        Text("Done so far").font(.sans(12)).foregroundStyle(Palette.faint)
                        ForEach(Array(done.suffix(6).enumerated()), id: \.offset) { _, d in Label(d, systemImage: "checkmark.circle").font(.sans(12.5)) }
                    }
                    if let b = x.progress.blocked?.last { Text("Blocked: \(b)").font(.sans(12)).foregroundStyle(Palette.err) }
                    if let s = c?.scope, !s.isEmpty { Text("Scope: \(s.joined(separator: ", "))").font(.sans(12)).foregroundStyle(Palette.faint) }
                }
                .padding(.leading, 26)
            }
        }
        .padding(12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
