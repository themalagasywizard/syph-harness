import SwiftUI

/// Skills: step-by-step instructions Syph loads when a job calls for one. Every change here is a
/// proposal kept in Evolve, so each can be undone (ui/src/views/Skills.tsx).
struct SkillsView: View {
    @Environment(MacModel.self) private var app
    @State private var skills: [SkillInfo] = []
    @State private var audit: SkillAudit?
    @State private var filter = "all"
    @State private var query = ""
    @State private var editing: SkillEdit?
    @State private var loaded = false
    @State private var toast: (text: String, id: String)?
    @State private var toastTask: Task<Void, Never>?

    private static let tidyPrompt = "Review my skills: find duplicates, skills that contradict each other and ones that aren't useful, then propose merging, switching off or deleting them."

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = skills.filter { s in
            (filter == "all" || (filter == "on") == s.active) && (q.isEmpty || "\(s.name) \(s.description) \(s.body)".lowercased().contains(q))
        }
        Page {
            PageHeader(title: "Skills", subtitle: "Step-by-step instructions Syph loads when a job calls for one. Switch off what doesn't help, edit or delete it. Every change is kept in Evolve, so you can undo it.") {
                HStack(spacing: 8) {
                    Button { app.newChat(draft: Self.tidyPrompt, send: true) } label: { Label("Ask Syph to tidy", systemImage: "sparkles") }
                        .buttonStyle(.syphTonal)
                        .help("Syph reviews every skill and proposes merges and removals for you to approve in Evolve")
                    Button { editing = SkillEdit(skill: nil) } label: { Label("New skill", systemImage: "plus") }.buttonStyle(.syphPrimary)
                }
            }
            if let audit, audit.duplicates.count + audit.unused.count + audit.empty.count > 0 { auditCard(audit) }
            HStack {
                Tabs(items: [("all", "All (\(skills.count))"), ("on", "On (\(skills.filter(\.active).count))"), ("off", "Off (\(skills.filter { !$0.active }.count))")], selection: $filter)
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.faint)
                    TextField("Search skills", text: $query).textFieldStyle(.plain).font(.sans(13.5))
                }
                .padding(.horizontal, 12).frame(width: 240, height: 32)
                .background(Palette.surface2, in: Capsule())
            }
            if loaded && shown.isEmpty {
                Panel { Text(skills.isEmpty ? "No skills yet. Syph proposes them as it learns, or you can write one." : "No skills match.").font(.sans(14)).foregroundStyle(Palette.muted) }
            }
            VStack(spacing: 6) {
                ForEach(shown) { s in row(s) }
            }
        }
        .overlay(alignment: .bottom) { snackbar }
        .task(id: app.tick) { await load() }
        .sheet(item: $editing) { e in
            SkillSheet(skill: e.skill) { text, proposal in
                await load()
                await app.refresh()
                if let text, let proposal { show(text, proposal) }
            }
        }
    }

    private func row(_ s: SkillInfo) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(s.name).font(.sans(14, weight: .medium))
                    if !s.active { Tag(text: "Off", color: Palette.faint) }
                    if let p = s.pending, !p.isEmpty { Tag(text: "Change waiting", color: Palette.warn).help(p.map(\.title).joined(separator: "\n")) }
                }
                Text(s.description.isEmpty ? "No description" : s.description).font(.sans(13)).foregroundStyle(Palette.muted).lineLimit(2)
                HStack(spacing: 12) {
                    if let u = s.usage, u.uses > 0 {
                        Text("Used \(u.uses)×" + (u.lastUsed.map { ", last \(Fmt.rel($0))" } ?? ""))
                    } else { Text("Not used yet") }
                    if let v = s.versions, v > 1 { Text("\(v) versions") }
                    if let c = s.changedAt { Text("Changed \(Fmt.rel(c))") }
                    if let by = s.createdBy { Text("Made by \(Self.by(by))") }
                }
                .font(.sans(12)).foregroundStyle(Palette.faint)
            }
            Spacer()
            SmallToggle(label: "\(s.active ? "Turn off" : "Turn on") \(s.name)", on: Binding(get: { s.active }, set: { setActive(s, $0) }))
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .opacity(s.active ? 1 : 0.6)
        .contentShape(Rectangle())
        .onTapGesture { editing = SkillEdit(skill: s) }
    }

    static func by(_ who: String) -> String {
        ["agent": "Syph, from a chat", "reflector": "Evolve", "user": "you", "default": "Syph's defaults"][who] ?? who
    }

    private func auditCard(_ a: SkillAudit) -> some View {
        Panel {
            Text("Worth a look").font(.sans(15, weight: .semibold))
            ForEach(a.duplicates, id: \.skills) { d in
                HStack(spacing: 8) {
                    Image(systemName: "doc.on.doc").foregroundStyle(Palette.muted)
                    Text("\(d.skills.joined(separator: " and ")) look alike (\(Int((d.similarity * 100).rounded()))% overlap).").font(.sans(13))
                    Spacer()
                    Button("Ask Syph to merge") {
                        app.newChat(draft: "Compare the skills \(d.skills.joined(separator: " and ")). If they do the same job or contradict each other, propose merging them into one skill (propose_skill with replaces) and keep the better steps.", send: true)
                    }
                    .buttonStyle(.syph(.ghost, small: true))
                }
            }
            ForEach(a.unused, id: \.name) { u in
                HStack(spacing: 8) {
                    Image(systemName: "book").foregroundStyle(Palette.muted)
                    Text("\(u.name) hasn't been used in \(Int(u.ageDays)) days.").font(.sans(13))
                        .onTapGesture { if let s = skills.first(where: { $0.name == u.name }) { editing = SkillEdit(skill: s) } }
                    Spacer()
                    if let s = skills.first(where: { $0.name == u.name }), s.active {
                        Button("Turn off") { setActive(s, false) }.buttonStyle(.syph(.ghost, small: true))
                    }
                }
            }
            ForEach(a.empty, id: \.self) { n in
                HStack(spacing: 8) {
                    Image(systemName: "book").foregroundStyle(Palette.muted)
                    Text("\(n) is too short to help.").font(.sans(13))
                        .onTapGesture { if let s = skills.first(where: { $0.name == n }) { editing = SkillEdit(skill: s) } }
                }
            }
        }
    }

    @ViewBuilder private var snackbar: some View {
        if let toast {
            HStack(spacing: 12) {
                Text(toast.text).font(.sans(13.5))
                Button("Undo") { undo(toast.id) }.buttonStyle(.plain).foregroundStyle(Palette.accent).font(.sans(13.5, weight: .semibold))
                IconButton(system: "xmark", help: "Dismiss", size: 10) { self.toast = nil }
            }
            .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
            .background(Palette.surface3, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.stroke))
            .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func show(_ text: String, _ p: ProposalRef) {
        toastTask?.cancel()
        withAnimation(.smooth(duration: 0.2)) { toast = (text, p.id) }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.2)) { toast = nil }
        }
    }

    private func undo(_ id: String) {
        toast = nil
        attempt(app) {
            try await app.backend?.decide(id, decision: "rollback", model: nil)
            await load()
            await app.refresh()
        }
    }

    private func load() async {
        guard let r = try? await app.backend?.skills() else { return }
        skills = r.skills
        audit = r.audit
        loaded = true
    }

    private func setActive(_ s: SkillInfo, _ on: Bool) {
        if let i = skills.firstIndex(where: { $0.name == s.name }) { skills[i].active = on }
        Task {
            do {
                if let p = try await app.backend?.json("PUT", "/skills/\(Self.enc(s.name))", ["active": .bool(on)], as: ProposalRef.self) {
                    show("\(on ? "Turned on" : "Turned off") \(s.name).", p)
                }
            } catch { app.error = error.localizedDescription }
            await load()
            await app.refresh()
        }
    }

    static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s }
}

struct SkillEdit: Identifiable {
    let id = UUID()
    var skill: SkillInfo?
}

private struct SkillSheet: View {
    @Environment(MacModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var skill: SkillInfo?
    var done: (String?, ProposalRef?) async -> Void
    @State private var name = ""
    @State private var description = ""
    @State private var bodyText = ""
    @State private var active = true
    @State private var confirmDelete = false
    @State private var error: String?
    @State private var busy = false
    @State private var started = false

    private var changed: Bool {
        guard let skill else { return true }
        return description != skill.description || bodyText.trimmingCharacters(in: .whitespacesAndNewlines) != skill.body.trimmingCharacters(in: .whitespacesAndNewlines) || active != skill.active
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(skill?.name ?? "New skill").font(.serif(28))
                Spacer()
                if skill != nil {
                    Text(active ? "On" : "Off").font(.sans(13)).foregroundStyle(Palette.muted)
                    SmallToggle(label: active ? "Turn off" : "Turn on", on: $active)
                }
            }
            if let p = skill?.pending?.first {
                Banner(system: "exclamationmark.circle", text: "Syph has a change to this skill waiting in Evolve (\(p.title)). If you save here, that proposal will need to be made again.", tint: Palette.warn) {
                    Button("Open Evolve") { dismiss(); app.go(.evolve) }.buttonStyle(.syph(.ghost, small: true))
                }
            }
            if skill == nil {
                Field(label: "Name") {
                    TextField("weekly-report", text: Binding(get: { name }, set: { name = Self.slug($0) })).syphField()
                }
            }
            Field(label: "When to use it", hint: "This line is all Syph sees until it opens the skill, so say when it applies.") {
                TextField("Use when the user asks for the weekly report.", text: $description).syphField()
            }
            Field(label: "Steps") {
                TextArea(placeholder: "1. …\n2. …\n3. Check the result with a tool before saying it's done.", text: $bodyText, minHeight: 240, mono: true)
            }
            if let skill {
                let extra = (skill.files ?? []).filter { !$0.hasSuffix("/SKILL.md") }.map { $0.split(separator: "/").dropFirst(2).joined(separator: "/") }
                if !extra.isEmpty { Text("Also in this skill's folder: \(extra.joined(separator: ", "))").font(.sans(12)).foregroundStyle(Palette.faint) }
                HStack(spacing: 4) {
                    let v = skill.versions ?? 1
                    Text("\(v) version\(v == 1 ? "" : "s")" + (skill.createdBy.map { " · made by \(SkillsView.by($0))" } ?? "") + " ·")
                    Button("History in Evolve") { dismiss(); app.go(.evolve) }.buttonStyle(.plain).foregroundStyle(Palette.accent)
                }
                .font(.sans(12)).foregroundStyle(Palette.faint)
            }
            if let error { InlineError(text: error) { self.error = nil } }
            HStack {
                if let skill {
                    if confirmDelete {
                        Text("Delete \(skill.name)?").font(.sans(13))
                        Button("Keep") { confirmDelete = false }.buttonStyle(.syph(.ghost, small: true))
                        Button { remove(skill) } label: { Label("Delete", systemImage: "trash") }.buttonStyle(.syph(.danger, small: true)).disabled(busy)
                    } else {
                        Button { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }.buttonStyle(.syph(.ghost, small: true))
                    }
                }
                Spacer()
                if !confirmDelete {
                    Button("Cancel") { dismiss() }.buttonStyle(.syphGhost).keyboardShortcut(.cancelAction)
                    Button(skill == nil ? "Add skill" : "Save") { save() }.buttonStyle(.syphPrimary).keyboardShortcut(.defaultAction)
                        .disabled(busy || !changed || (skill == nil && (name.isEmpty || description.trimmingCharacters(in: .whitespaces).isEmpty)))
                }
            }
        }
        .padding(24)
        .frame(width: 640)
        .background(Palette.bg)
        .onAppear {
            guard !started else { return }
            started = true
            name = skill?.name ?? ""
            description = skill?.description ?? ""
            bodyText = skill?.body ?? ""
            active = skill?.active ?? true
        }
    }

    static func slug(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "[^a-z0-9-]+", with: "-", options: .regularExpression)
    }

    private func run(_ work: @escaping @MainActor () async throws -> (String?, ProposalRef?)) {
        busy = true
        error = nil
        Task {
            do {
                let (text, p) = try await work()
                await done(text, p)
                dismiss()
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func save() {
        run {
            guard let b = app.backend else { return (nil, nil) }
            guard let skill else {
                let p = try await b.json("POST", "/skills", ["name": .string(name), "description": .string(description), "body": .string(bodyText)], as: ProposalRef.self)
                return ("Added \((p.title ?? name).replacingOccurrences(of: "Add skill ", with: "")).", p)
            }
            guard changed else { return (nil, nil) }
            let edited = description != skill.description || bodyText.trimmingCharacters(in: .whitespacesAndNewlines) != skill.body.trimmingCharacters(in: .whitespacesAndNewlines)
            let patch: JSONValue = edited ? ["description": .string(description), "body": .string(bodyText), "active": .bool(active)] : ["active": .bool(active)]
            let p = try await b.json("PUT", "/skills/\(SkillsView.enc(skill.name))", patch, as: ProposalRef.self)
            return ("Saved \(skill.name).", p)
        }
    }

    private func remove(_ skill: SkillInfo) {
        run {
            guard let b = app.backend else { return (nil, nil) }
            let p = try await b.json("DELETE", "/skills/\(SkillsView.enc(skill.name))", as: ProposalRef.self)
            return ("Deleted \(skill.name).", p)
        }
    }
}
