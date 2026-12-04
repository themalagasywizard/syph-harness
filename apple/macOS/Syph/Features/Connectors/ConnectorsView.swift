import SwiftUI
import AppKit
import Combine

/// Connectors: apps Syph works in for you, with their keys, sign-ins and tools (ui/src/views/Connectors.tsx).
struct ConnectorsView: View {
    @Environment(MacModel.self) private var app
    @State private var items: [Connector]?

    var body: some View {
        Page(maxWidth: 860) {
            PageHeader(title: "Connectors", subtitle: "Apps Syph can work in for you. Reading runs freely; sending, creating or changing things asks you first unless YOLO is on. Keys and sign-ins stay on this Mac.") {
                Button { app.newChat(draft: "Create a connector for ") } label: { Label("Ask Syph to add one", systemImage: "plus.bubble") }
                    .buttonStyle(.syphPrimary)
            }
            VStack(spacing: 12) {
                ForEach(items ?? []) { c in ConnectorCard(c: c) { await load() } }
                if items?.count == 1 {
                    Text("Need another app? Ask in chat, for example \"connect my Notion\" or \"add a connector for the GitHub API\". Syph writes it, you approve it, then add the key here.")
                        .font(.sans(13.5)).foregroundStyle(Palette.faint).padding(.vertical, 20)
                }
            }
        }
        .task(id: app.tick) { await load() }
        // Coming back from the browser after signing in: look again.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await load() } }
    }

    private func load() async {
        if let c = try? await app.backend?.connectors() { items = c }
    }
}

private struct ConnectorCard: View {
    @Environment(MacModel.self) private var app
    var c: Connector
    var reload: () async -> Void
    @State private var open: Bool?
    @State private var guide: Bool?
    @State private var showTools = false
    @State private var values: [String: String] = [:]
    @State private var busy: String?
    @State private var error: String?
    @State private var waiting: URL?
    @State private var confirm = false

    private static let stateLabel = ["ready": "Connected", "needs_setup": "Needs keys", "needs_signin": "Needs sign-in", "error": "Error"]

    var body: some View {
        let isOpen = open ?? (c.state != "ready")
        Panel {
            HStack(alignment: .top, spacing: 12) {
                icon
                VStack(alignment: .leading, spacing: 4) {
                    Button { open = !isOpen } label: {
                        HStack(spacing: 8) {
                            Text(c.name).font(.sans(16, weight: .semibold)).foregroundStyle(Palette.text)
                            stateChip
                            if !c.builtin { Text("made by \(c.createdBy == "agent" ? "Syph" : "you")").font(.sans(12)).foregroundStyle(Palette.faint) }
                            Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.faint)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Text(c.description).font(.sans(13)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                SmallToggle(label: "Use \(c.name)", on: Binding(get: { c.enabled }, set: { v in act("toggle") { try await app.backend?.setConnectorEnabled(c.id, enabled: v) } }))
            }
            if isOpen { details }
        }
        .opacity(c.enabled ? 1 : 0.7)
        .onChange(of: c.state) { _, s in
            if s == "ready" { waiting = nil; guide = false }
        }
    }

    @ViewBuilder private var icon: some View {
        switch c.icon {
        case "google": Text("G").font(.sans(18, weight: .bold)).foregroundStyle(Palette.text).frame(width: 38, height: 38).background(Palette.surface3, in: RoundedRectangle(cornerRadius: 10))
        case "github": IconTile(system: "chevron.left.forwardslash.chevron.right", color: Palette.text, size: 38)
        default: IconTile(system: "powerplug", color: Palette.muted, size: 38)
        }
    }

    private var signedIn: Int { (c.accounts ?? []).filter(\.signedIn).count }

    private var stateChip: some View {
        let status: String
        if !c.enabled { status = "Off" }
        else if c.state == "ready" && signedIn > 1 { status = "Connected · \(signedIn) accounts" }
        else if c.state == "ready", let a = c.account { status = "Connected · \(a)" }
        else { status = Self.stateLabel[c.state] ?? c.state }
        let color: Color = !c.enabled ? Palette.faint : c.state == "ready" ? Palette.ok : c.state == "error" ? Palette.err : Palette.warn
        return HStack(spacing: 4) {
            if c.state == "ready" && c.enabled { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
            Text(status)
        }
        .font(.sans(11.5, weight: .medium)).foregroundStyle(color)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(color.opacity(0.12), in: Capsule())
    }

    private var many: Bool { c.multiAccount == true && !(c.accounts ?? []).isEmpty && (c.state == "ready" || c.state == "error") }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let setup = c.setup {
                let showGuide = guide ?? (c.state == "needs_setup")
                Button { guide = !showGuide } label: {
                    Label("How to set up \(c.name)", systemImage: showGuide ? "chevron.down" : "chevron.right").font(.sans(13))
                }
                .buttonStyle(.plain).foregroundStyle(Palette.accent)
                if showGuide {
                    MarkdownView(text: setup, size: 13.5)
                        .padding(12).background(Palette.surface2, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            if !c.fields.isEmpty { fields }
            if c.auth == "oauth2" { if many { accounts } else { signInRow } }
            if let e = c.error { InlineError(text: e) }
            if let error { InlineError(text: error) { self.error = nil } }
            footer
            if showTools {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(c.tools) { t in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(t.name).font(.mono(12))
                            Text(t.permission == "ask" ? "asks first" : t.permission == "deny" ? "blocked" : "runs freely")
                                .font(.sans(11, weight: .medium))
                                .foregroundStyle(t.permission == "ask" ? Palette.warn : t.permission == "deny" ? Palette.err : Palette.ok)
                            Text(t.description.components(separatedBy: ". ").first.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 } ?? "")
                                .font(.sans(12)).foregroundStyle(Palette.faint).lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private var dirty: Bool { values.values.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(c.fields) { f in
                Field(label: f.label + (f.required == true ? "" : " (optional)"), hint: f.help) {
                    let binding = Binding(get: { values[f.key] ?? "" }, set: { values[f.key] = $0 })
                    let placeholder = f.set ? "\(f.value ?? "••••") (saved)" : (f.placeholder ?? "")
                    Group {
                        if f.secret == true { SecureField(placeholder, text: binding) } else { TextField(placeholder, text: binding) }
                    }
                    .font(.mono(12.5)).syphField()
                    .onSubmit { if dirty { save() } }
                }
            }
            Button(busy == "save" ? "Saving…" : "Save") { save() }.buttonStyle(.syph(.tonal, small: true)).disabled(!dirty || busy != nil)
        }
    }

    private var waitingHint: some View {
        Group {
            if let waiting {
                HStack(spacing: 4) {
                    Text("Finish signing in in your browser. Nothing opened?").foregroundStyle(Palette.faint)
                    Link("Open the sign-in page", destination: waiting)
                }
                .font(.sans(12))
            }
        }
    }

    private var signInRow: some View {
        HStack(spacing: 8) {
            if c.state == "ready" || c.state == "error" {
                Text("Signed in" + (c.account.map { " as \($0)" } ?? "") + ".").font(.sans(13)).foregroundStyle(Palette.muted)
                Spacer()
                Button { signIn() } label: { Label("Sign in again", systemImage: "arrow.counterclockwise") }.buttonStyle(.syph(.ghost, small: true)).disabled(busy != nil)
                Button { act("disconnect") { try await app.backend?.disconnect(c.id) } } label: { Label("Disconnect", systemImage: "rectangle.portrait.and.arrow.right") }
                    .buttonStyle(.syph(.ghost, small: true)).disabled(busy != nil)
            } else {
                Button { signIn() } label: {
                    Label("Sign in with \(c.icon == "google" ? "Google" : c.name)", systemImage: "arrow.up.forward.square")
                }
                .buttonStyle(.syphPrimary).disabled(c.state == "needs_setup" || busy != nil)
                if c.state == "needs_setup" { Text("Save the client ID and secret first.").font(.sans(12)).foregroundStyle(Palette.faint) }
                waitingHint
            }
        }
    }

    private var accounts: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(c.accounts ?? []) { a in
                HStack(spacing: 8) {
                    Text(a.account).font(.sans(13.5, weight: .medium))
                    if a.default { Tag(text: "Default", color: Palette.ok) }
                    if !a.signedIn { Tag(text: "Needs sign-in", color: Palette.warn) }
                    Spacer()
                    if !a.signedIn { Button { signIn() } label: { Label("Sign in again", systemImage: "arrow.counterclockwise") }.buttonStyle(.syph(.ghost, small: true)) }
                    if !a.default {
                        Button { act("default") { try await app.backend?.setDefaultAccount(c.id, account: a.account) } } label: { Label("Make default", systemImage: "star") }
                            .buttonStyle(.syph(.ghost, small: true))
                    }
                    Button { act("disconnect") { try await app.backend?.disconnect(c.id, account: a.account) } } label: { Label("Remove", systemImage: "rectangle.portrait.and.arrow.right") }
                        .buttonStyle(.syph(.ghost, small: true)).help("Sign \(a.account) out of Syph")
                }
                .disabled(busy != nil)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 9))
            }
            HStack(spacing: 8) {
                Button { signIn() } label: { Label("Add another \(c.icon == "google" ? "Google " : "")account", systemImage: "plus") }
                    .buttonStyle(.syph(.tonal, small: true)).disabled(busy != nil)
                Text(signedIn > 1 ? "The agent uses the default unless you name an account." : "Connect a second mailbox, for example work and personal.")
                    .font(.sans(12)).foregroundStyle(Palette.faint)
            }
            waitingHint
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if !c.tools.isEmpty {
                Button { showTools.toggle() } label: {
                    Label("\(c.tools.count) tools for the agent", systemImage: showTools ? "chevron.down" : "chevron.right").font(.sans(13))
                }
                .buttonStyle(.plain).foregroundStyle(Palette.accent)
            } else {
                Text(c.state == "ready" ? "No tools loaded." : "Tools appear once it's connected.").font(.sans(12.5)).foregroundStyle(Palette.faint)
            }
            Spacer()
            if confirm {
                Text(c.builtin ? "Clear its keys and sign-in?" : "Delete this connector, its code and its keys?").font(.sans(12.5)).foregroundStyle(Palette.muted)
                Button("Cancel") { confirm = false }.buttonStyle(.syph(.ghost, small: true))
                Button { act("remove") { try await app.backend?.removeConnector(c.id); confirm = false } } label: { Label(c.builtin ? "Reset" : "Delete", systemImage: "trash") }
                    .buttonStyle(.syph(.danger, small: true)).disabled(busy != nil)
            } else {
                Button { confirm = true } label: { Label(c.builtin ? "Reset" : "Remove", systemImage: "trash") }.buttonStyle(.syph(.ghost, small: true))
            }
        }
    }

    private func act(_ name: String, _ work: @escaping @MainActor () async throws -> Void) {
        busy = name
        error = nil
        Task {
            do {
                try await work()
                await reload()
                await app.interface.load(app)
            } catch { self.error = error.localizedDescription }
            busy = nil
        }
    }

    private func save() {
        let v = values.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        act("save") {
            try await app.backend?.saveConnectorFields(c.id, values: v)
            values = [:]
        }
    }

    private func signIn() {
        act("signin") {
            guard let url = try await app.backend?.signIn(c.id) else { return }
            waiting = url
            NSWorkspace.shared.open(url)
        }
    }
}
