import SwiftUI

/// ⌘K: find chats (by title and by what was said in them), projects, settings and pages, then press
/// Return to go there. Arrow keys move the selection (ui/src/components/Search.tsx).
struct SearchPalette: View {
    @Environment(MacModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [ChatHit] = []
    @State private var selected = 0
    @FocusState private var focused: Bool

    struct Result: Identifiable {
        var id: String
        var group: String
        var icon: String
        var title: String
        var sub: String?
        var route: Route
    }

    private var words: [String] { query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init) }
    private func matches(_ hay: String) -> Bool { let h = hay.lowercased(); return words.allSatisfy { h.contains($0) } }

    private var results: [Result] {
        guard !words.isEmpty else { return [] }
        var out: [Result] = []
        var seen = Set<String>()
        for c in (app.state?.chats ?? []) where c.role != "thread" && matches(c.title) {
            seen.insert(c.id)
            out.append(Result(id: "c" + c.id, group: "Chats", icon: c.role == "coordinator" ? "folder" : "bubble.left", title: c.title, sub: app.project(c.projectId)?.name, route: .chat(c.id)))
        }
        for h in hits where !seen.contains(h.id) {
            out.append(Result(id: "h" + h.id, group: "Chats", icon: "text.magnifyingglass", title: h.title, sub: h.snippet, route: .chat(h.id)))
        }
        out = Array(out.prefix(12))
        for p in app.projects where matches(p.name) {
            out.append(Result(id: "p" + p.id, group: "Projects", icon: "folder", title: p.name, sub: p.description, route: .project(p.id)))
        }
        for s in SettingsView.sections where matches("\(s.title) \(s.group) \(s.id)") {
            out.append(Result(id: "s" + s.id, group: "Settings", icon: "gearshape", title: s.title, sub: s.group, route: .settings(section: s.id)))
        }
        let pages: [(String, String, Route)] = [("Projects", "folder", .projects), ("Tasks", "clock", .tasks), ("Evolve", "dna", .evolve), ("Skills", "book", .skills), ("Connectors", "powerplug", .connectors), ("Connect phone", "iphone", .phone), ("Settings", "gearshape", .settings(section: nil))]
        for (name, icon, r) in pages where matches(name) {
            out.append(Result(id: "g" + name, group: "Go to", icon: icon, title: name, sub: nil, route: r))
        }
        return out
    }

    var body: some View {
        let list = results
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.faint)
                TextField("Search chats, projects and settings", text: $query)
                    .textFieldStyle(.plain).font(.sans(17))
                    .focused($focused)
                    .onSubmit { pick(list) }
                    .onKeyPress(.downArrow) { selected = min(selected + 1, max(list.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
                    .onExitCommand { dismiss() }
                Text("esc").font(.sans(11)).foregroundStyle(Palette.faint)
            }
            .padding(.horizontal, 16).frame(height: 52)
            Divider().overlay(Palette.stroke)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if query.isEmpty {
                            Text("Type to search every chat, including what was said in it.").font(.sans(13)).foregroundStyle(Palette.faint).padding(16)
                        } else if list.isEmpty {
                            Text("Nothing found.").font(.sans(13)).foregroundStyle(Palette.faint).padding(16)
                        }
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, r in
                            if i == 0 || list[i - 1].group != r.group {
                                SectionLabel(text: r.group).padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 2)
                            }
                            Button { selected = i; pick(list) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: r.icon).frame(width: 18).foregroundStyle(Palette.muted)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(r.title).font(.sans(14)).foregroundStyle(Palette.text).lineLimit(1)
                                        if let s = r.sub, !s.isEmpty { Text(s).font(.sans(12)).foregroundStyle(Palette.faint).lineLimit(1) }
                                    }
                                    Spacer()
                                    if i == selected { Text("↩").font(.sans(12)).foregroundStyle(Palette.faint) }
                                }
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(i == selected ? Palette.surface3 : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(i)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: selected) { _, s in proxy.scrollTo(s) }
            }
            .frame(height: 380)
        }
        .frame(width: 600)
        .background(Palette.surface)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selected = 0 }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { hits = []; return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            hits = (try? await app.backend?.searchChats(q)) ?? []
        }
    }

    private func pick(_ list: [Result]) {
        guard list.indices.contains(selected) else { return }
        let r = list[selected]
        dismiss()
        if case .project(let id) = r.route { app.openProject(id) } else { app.go(r.route) }
    }
}
