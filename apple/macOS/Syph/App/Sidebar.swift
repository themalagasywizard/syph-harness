import SwiftUI
import AppKit

/// The sidebar, as on Windows (ui/src/components/Sidebar.tsx): New chat, Search, the five pages, then
/// Pinned (projects and pinned chats), Recent and Tasks, with Connect phone and Settings at the bottom.
struct Sidebar: View {
    @Environment(MacModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                SyphMark(size: 20, color: Palette.text)
                Text("syph").font(.sans(19, weight: .semibold)).foregroundStyle(Palette.text)
                Spacer()
                if app.engine.isExternal {
                    Image(systemName: "bolt.horizontal.circle").foregroundStyle(Palette.faint)
                        .help("Using the engine already running on this Mac (port 7337), not the one inside the app.")
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 14)

            Button { app.newChat() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus").font(.system(size: 14, weight: .medium))
                    Text("New chat").font(.sans(14))
                    Spacer()
                    Text("⌘N").font(.sans(11)).foregroundStyle(Palette.faint)
                }
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Palette.surface2, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)

            Button { app.searchOpen = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 13))
                    Text("Search").font(.sans(13.5))
                    Spacer()
                    Text("⌘K").font(.sans(11)).padding(.horizontal, 5).padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.stroke))
                }
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Palette.surface2.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.top, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    NavRow(system: "folder", title: "Projects", active: app.route.navKey == "projects") { app.go(.projects) }
                    NavRow(system: "clock", title: "Tasks", active: app.route.navKey == "tasks") { app.go(.tasks) }
                    NavRow(system: "book", title: "Skills", active: app.route.navKey == "skills") { app.go(.skills) }
                    NavRow(system: "point.3.connected.trianglepath.dotted", title: "Evolve", active: app.route.navKey == "evolve", badge: app.pendingProposals) { app.go(.evolve) }
                    NavRow(system: "powerplug", title: "Connectors", active: app.route.navKey == "connectors") { app.go(.connectors) }
                    ForEach(app.interface.sidebarPages) { p in
                        NavRow(system: InterfaceIcons.symbol(p.el.icon), title: p.el.label, active: app.route.navKey == "page:\(p.ext)/\(p.el.id)") {
                            app.go(.page(ext: p.ext, id: p.el.id))
                        }
                    }
                    SlotButtons(slot: "sidebar", context: SlotContext(projectId: nil, chatId: nil), style: .nav)

                    SidebarSection(title: "Pinned")
                    if app.projects.isEmpty && app.pinnedChats.isEmpty {
                        Text("Projects and pinned chats show here.").font(.sans(12.5)).foregroundStyle(Palette.faint).padding(.horizontal, 12).padding(.vertical, 4)
                    }
                    ForEach(app.projects) { p in
                        ProjectRow(project: p, active: isOpen(p))
                    }
                    ForEach(app.pinnedChats) { c in ChatRow(chat: c) }

                    SidebarSection(title: "Recent")
                    if app.recentChats.isEmpty {
                        Text("No chats yet.").font(.sans(12.5)).foregroundStyle(Palette.faint).padding(.horizontal, 12).padding(.vertical, 4)
                    }
                    ForEach(app.recentChats) { c in ChatRow(chat: c) }

                    if !app.taskChats.isEmpty {
                        SidebarSection(title: "Tasks")
                        ForEach(app.taskChats) { c in ChatRow(chat: c) }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 14)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)

            VStack(spacing: 2) {
                NavRow(system: "iphone", title: "Connect phone", active: app.route.navKey == "phone") { app.go(.phone) }
                NavRow(system: "gearshape", title: "Settings", active: app.route.navKey == "settings") { app.go(.settings(section: nil)) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .overlay(alignment: .top) { Divider().overlay(Palette.stroke) }
        }
        .background(Palette.surface)
    }

    private func isOpen(_ p: Project) -> Bool {
        if case .project(let id) = app.route, id == p.id { return true }
        if let id = app.route.chatId, id == app.coordinator(of: p.id)?.id { return true }
        return false
    }
}

struct SidebarSection: View {
    var title: String
    var body: some View {
        Text(title).font(.sans(12, weight: .medium)).foregroundStyle(Palette.faint)
            .padding(.horizontal, 12).padding(.top, 16).padding(.bottom, 4)
    }
}

/// A page in the sidebar.
struct NavRow: View {
    var system: String
    var title: String
    var active: Bool
    var badge: Int = 0
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: system).font(.system(size: 14)).frame(width: 18)
                Text(title).font(.sans(14)).lineLimit(1)
                Spacer(minLength: 4)
                if badge > 0 { CountBadge(count: badge) }
            }
            .foregroundStyle(active ? Palette.text : Palette.text.opacity(0.86))
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(active ? Palette.surface3 : hover ? Palette.surface2 : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct ProjectRow: View {
    @Environment(MacModel.self) private var app
    var project: Project
    var active: Bool
    @State private var hover = false

    var body: some View {
        Button { app.openProject(project.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: "folder").font(.system(size: 12.5)).foregroundStyle(Color.project(project.color)).frame(width: 16)
                Text(project.name).font(.sans(13.5)).lineLimit(1).foregroundStyle(Palette.text)
                Spacer(minLength: 0)
                if app.state?.chats.contains(where: { $0.projectId == project.id && $0.status != nil }) == true {
                    StatusDot(status: "running", pulse: true)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(active ? Palette.surface3 : hover ? Palette.surface2 : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .contextMenu {
            Button("Open project settings") { app.go(.project(project.id)) }
            Button("New chat in \(project.name)") { app.newChat(projectId: project.id) }
        }
    }
}

struct ChatRow: View {
    @Environment(MacModel.self) private var app
    var chat: ChatSummary
    @State private var hover = false
    @State private var renaming = false
    @State private var newTitle = ""

    var body: some View {
        let active = app.route.chatId == chat.id
        Button { app.openChat(chat.id) } label: {
            HStack(spacing: 10) {
                Circle().fill(Color.project(app.project(chat.projectId)?.color)).frame(width: 6, height: 6).frame(width: 16)
                Text(chat.title).font(.sans(13.5)).lineLimit(1).foregroundStyle(Palette.text)
                Spacer(minLength: 0)
                if chat.link?.state == "handed_off" {
                    Image(systemName: "arrow.up.forward.app").font(.system(size: 11)).foregroundStyle(Palette.faint)
                        .help("Continues on \(chat.link?.handedOffTo ?? "another computer")")
                }
                if hover {
                    Button { Task { await app.togglePin(chat) } } label: {
                        Image(systemName: chat.pinned == true ? "pin.slash" : "pin").font(.system(size: 11)).foregroundStyle(Palette.muted)
                    }.buttonStyle(.plain).help(chat.pinned == true ? "Unpin" : "Pin")
                    Button { Task { await app.delete(chat: chat.id) } } label: {
                        Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Palette.muted)
                    }.buttonStyle(.plain).help("Delete chat")
                } else if let s = chat.status {
                    StatusDot(status: s == "waiting" ? "waiting" : "running", pulse: true)
                        .help(s == "waiting" ? "Waiting for your approval" : "Working")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(active ? Palette.surface3 : hover ? Palette.surface2 : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .contextMenu {
            Button(chat.pinned == true ? "Unpin" : "Pin") { Task { await app.togglePin(chat) } }
            Button("Rename…") { newTitle = chat.title; renaming = true }
            Button("Copy link") { Clipboard.copy("syph://chat/\(chat.id)") }
            Divider()
            Button("Delete", role: .destructive) { Task { await app.delete(chat: chat.id) } }
        }
        .alert("Rename chat", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Rename") { Task { await app.rename(chat.id, to: newTitle) } }
            Button("Cancel", role: .cancel) {}
        }
    }
}
