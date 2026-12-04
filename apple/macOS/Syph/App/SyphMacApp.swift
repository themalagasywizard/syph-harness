import SwiftUI
import AppKit

/// Syph for the Mac: the same engine as the Windows app (bundled, started by `EngineHost`), drawn natively.
/// One main window (sidebar + page), a menu bar item, a Settings window and a quick-ask panel.
@main
struct SyphMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = MacModel.shared
    @State private var prefs = Prefs.shared

    init() {
        BundledFonts.register()
    }

    var body: some Scene {
        Window("Syph", id: "main") {
            MainWindow()
                .environment(app)
                .preferredColorScheme(Theme.scheme(prefs.theme))
                .frame(minWidth: 760, minHeight: 520)
                .task { await app.start() }
        }
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { SyphCommands(app: app) }

        Settings {
            SettingsWindow()
                .environment(app)
                .preferredColorScheme(Theme.scheme(prefs.theme))
        }

        MenuBarExtra(isInserted: Binding(get: { prefs.menuBar }, set: { if prefs.menuBar != $0 { prefs.menuBar = $0 } })) {
            MenuBarMenu().environment(app)
        } label: {
            Image("MenuBarIcon")
        }
    }
}

enum Theme {
    static func scheme(_ v: String) -> ColorScheme? {
        switch v {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }
}
