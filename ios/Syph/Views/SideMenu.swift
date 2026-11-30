import SwiftUI

/// The slide-out menu: new chat, the sections (Projects, Tasks, Evolve, Connectors), then the chat lists
/// (Pinned: projects and pinned chats; Recent: chats outside a project; Tasks: scheduled-task runs), settings.
struct SideMenu: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var confirmDelete: ChatSummary?

    private var allChats: [ChatSummary] { app.state?.chats ?? [] }
    private var projects: [Project] { app.state?.projects ?? [] }
    private var pinned: [ChatSummary] { allChats.filter { $0.pinned == true && $0.role != "coordinator" } }
    private var recent: [ChatSummary] { allChats.filter { $0.pinned != true && $0.projectId == nil && $0.role == nil && !$0.isTask } }
    private var taskChats: [ChatSummary] { allChats.filter { $0.pinned != true && $0.isTask } }
    private var matches: [ChatSummary] {
        allChats.filter { $0.role != "coordinator" && $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Search
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                TextField("Search chats", text: $query).submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.faint) }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(Palette.surface2, in: Capsule())
            .padding(.horizontal, 16)
            .padding(.top, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if query.isEmpty {
                        item("square.and.pencil", "New chat") { app.newChat() }
                            .padding(.bottom, 6)
                        item("square.stack.3d.up", "Projects", badge: app.state?.projects.count, quiet: true) { app.open(.projects) }
                        item("clock.arrow.2.circlepath", "Tasks") { app.open(.tasks) }
                        item("sparkles", "Evolve", badge: app.state?.pendingProposals) { app.open(.evolve) }
                        item("puzzlepiece.extension", "Connectors") { app.open(.connectors) }

                        section("Pinned")
                        if projects.isEmpty && pinned.isEmpty { empty("Projects and pinned chats show here.") }
                        ForEach(projects) { p in projectRow(p) }
                        ForEach(pinned) { c in chatRow(c) }

                        section("Recent")
                        if recent.isEmpty { empty("No chats yet.") }
                        ForEach(recent.prefix(60)) { c in chatRow(c) }

                        if !taskChats.isEmpty {
                            section("Tasks")
                            ForEach(taskChats.prefix(30)) { c in chatRow(c) }
                        }
                    } else {
                        if matches.isEmpty { empty("No matches.") }
                        ForEach(matches) { c in chatRow(c) }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.top, 14)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.immediately)

            Divider().overlay(Palette.stroke)
            Button { app.open(.settings) } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Palette.accentGradient).opacity(0.25)
                        SyphMark(size: 18, color: Palette.text)
                    }
                    .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Settings").font(.body.weight(.semibold)).foregroundStyle(Palette.text)
                        HStack(spacing: 5) {
                            StatusDot(status: app.loadError == nil ? "ok" : "error")
                            Text(app.connection == .demo ? "Demo" : app.connection.label).font(.caption).foregroundStyle(Palette.muted).lineLimit(1)
                        }
                    }
                    Spacer()
                    Image(systemName: "gearshape").foregroundStyle(Palette.muted)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.bg)
        .confirmationDialog("Delete \"\(confirmDelete?.title ?? "")\"?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Delete chat", role: .destructive) {
                guard let c = confirmDelete else { return }
                Task {
                    try? await app.backend.deleteChat(c.id)
                    if app.activeChatId == c.id { app.newChat() }
                    await app.refresh()
                }
            }
        }
    }

    private func item(_ icon: String, _ title: String, badge: Int? = nil, quiet: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptic.tap()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.body.weight(.medium)).frame(width: 24).foregroundStyle(Palette.text)
                Text(title).font(.body.weight(.medium)).foregroundStyle(Palette.text)
                Spacer()
                if let badge, badge > 0 {
                    Text("\(badge)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(quiet ? Palette.muted : Palette.bg)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(quiet ? AnyShapeStyle(Palette.surface3) : AnyShapeStyle(Palette.accent), in: Capsule())
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }

    private func section(_ title: String) -> some View {
        Text(title).sectionLabel().padding(.horizontal, 14).padding(.top, 22).padding(.bottom, 6)
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Palette.faint).padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func projectRow(_ p: Project) -> some View {
        Button {
            Haptic.tap()
            app.open(.project(p.id))
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "folder.fill").font(.footnote).foregroundStyle(Color(hex: p.color ?? "#888"))
                Text(p.name).font(.body).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }

    private func setPinned(_ c: ChatSummary, _ pin: Bool) {
        Task {
            try? await app.backend.patchChat(c.id, ["pinned": .bool(pin)])
            await app.refresh()
        }
    }

    private func chatRow(_ c: ChatSummary) -> some View {
        let active = app.activeChatId == c.id
        let color = app.project(c.projectId).map { Color(hex: $0.color ?? "#888") }
        return Button {
            Haptic.tap()
            app.openChat(c.id)
        } label: {
            HStack(spacing: 10) {
                if let color { Circle().fill(color).frame(width: 7, height: 7) }
                Text(c.title).font(.body).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: 4)
                if c.status != nil { StatusDot(status: c.status == "waiting" ? "waiting" : "running", pulse: true) }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(active ? Palette.surface2 : .clear, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .contextMenu {
            if c.pinned == true {
                Button { setPinned(c, false) } label: { Label("Unpin", systemImage: "pin.slash") }
            } else {
                Button { setPinned(c, true) } label: { Label("Pin", systemImage: "pin") }
            }
            Button(role: .destructive) { confirmDelete = c } label: { Label("Delete chat", systemImage: "trash") }
        }
    }
}
