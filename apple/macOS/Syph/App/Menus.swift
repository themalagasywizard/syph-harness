import SwiftUI
import AppKit
import ServiceManagement

/// The menu bar's commands: New Chat, Quick Ask, Search, the pages, the browser, and help.
struct SyphCommands: Commands {
    var app: MacModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Chat") { app.newChat(); app.showMainWindow() }.keyboardShortcut("n")
            Button("New Project…") { app.go(.projects); app.showMainWindow() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Quick Ask (⌥Space)") { QuickAsk.shared.show() }
        }
        CommandGroup(after: .textEditing) {
            Button("Search…") { app.searchOpen = true; app.showMainWindow() }.keyboardShortcut("k")
        }
        CommandMenu("Go") {
            Button("Chat") { app.go(app.route.chatId.map { .chat($0) } ?? .chat(nil)) }.keyboardShortcut("1")
            Button("Projects") { app.go(.projects) }.keyboardShortcut("2")
            Button("Tasks") { app.go(.tasks) }.keyboardShortcut("3")
            Button("Evolve") { app.go(.evolve) }.keyboardShortcut("4")
            Button("Skills") { app.go(.skills) }.keyboardShortcut("5")
            Button("Connectors") { app.go(.connectors) }.keyboardShortcut("6")
            Button("Connect Phone") { app.go(.phone) }.keyboardShortcut("7")
            Divider()
            Button("Browser") {
                let b = BrowserController.shared
                b.visible.toggle()
                if b.visible && !b.open { b.open = true }
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .help) {
            Button("Syph on GitHub") { NSWorkspace.shared.open(URL(string: "https://github.com/themalagasywizard/syph-harness")!) }
            Button("Show the Engine Log") { NSWorkspace.shared.activateFileViewerSelecting([EngineHost.logURL]) }
            Button("Restart the Engine") { Task { await app.reconnect() } }
        }
    }
}

/// The menu bar item: what's running, what needs you, and quick ways in. Syph keeps running here
/// when the window is closed, so scheduled tasks keep their times (like the tray icon on Windows).
struct MenuBarMenu: View {
    @Environment(MacModel.self) private var app

    var body: some View {
        let chats = app.state?.chats ?? []
        let waiting = chats.filter { $0.status == "waiting" }
        let running = chats.filter { $0.status == "running" }
        Button("Open Syph") { app.showMainWindow() }
        Button("New Chat") { app.newChat(); app.showMainWindow() }
        Button("Quick Ask…") { QuickAsk.shared.show() }
        if !waiting.isEmpty {
            Divider()
            Section("Needs you") {
                ForEach(waiting.prefix(6)) { c in Button(c.title) { app.openChat(c.id); app.showMainWindow() } }
            }
        }
        if !running.isEmpty {
            Divider()
            Section("Working") {
                ForEach(running.prefix(6)) { c in Button(c.title) { app.openChat(c.id); app.showMainWindow() } }
            }
        }
        let recent = app.recentChats.prefix(5)
        if !recent.isEmpty {
            Divider()
            Section("Recent") {
                ForEach(Array(recent)) { c in Button(c.title) { app.openChat(c.id); app.showMainWindow() } }
            }
        }
        Divider()
        Button("Tasks") { app.go(.tasks); app.showMainWindow() }
        Button("Connect Phone") { app.go(.phone); app.showMainWindow() }
        Button("Settings…") { app.go(.settings(section: nil)); app.showMainWindow() }
        Divider()
        Button("Quit Syph") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

/// The app's Settings window (⌘,): the Mac's own options and a way into the full settings page.
struct SettingsWindow: View {
    @Environment(MacModel.self) private var app

    var body: some View {
        TabView {
            Form {
                MacSettings()
                ThemePicker()
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }
            VStack(alignment: .leading, spacing: 14) {
                Text("Models, keys, approvals, budgets, connectors and the rest live on Syph's Settings page, the same as on Windows.")
                    .font(.sans(13.5)).foregroundStyle(Palette.muted)
                HStack {
                    Button("Open Settings in Syph") { app.go(.settings(section: nil)); app.showMainWindow() }.buttonStyle(.syphPrimary)
                    Button("Models and keys") { app.go(.settings(section: "providers")); app.showMainWindow() }.buttonStyle(.syphTonal)
                }
                Spacer()
            }
            .padding(24)
            .tabItem { Label("Syph", systemImage: "slider.horizontal.3") }
        }
        .frame(width: 620, height: 460)
    }
}
