import SwiftUI
import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = Notifier.shared
        NSApp.servicesProvider = ServiceProvider.shared
        NSUpdateDynamicServices()
        MainActor.assumeIsolated {
            QuickAsk.shared.registerHotKey()
            Snapshots.begin()
            if ProcessInfo.processInfo.arguments.contains("--safe") { MacModel.shared.interface.safeThisLaunch = true }
        }
    }

    /// Closing the window keeps Syph running in the menu bar, so tasks keep their schedule (like the tray on Windows).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { MacModel.shared.showMainWindow() } }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { MacModel.shared.shutdown() }
    }
}

/// Services menu: "Ask Syph" with the selected text, "Link Folder to Syph" with a folder in Finder.
final class ServiceProvider: NSObject {
    static let shared = ServiceProvider()

    @objc func askSyph(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pboard.string(forType: .string), !text.isEmpty else { return }
        MainActor.assumeIsolated {
            let app = MacModel.shared
            app.newChat(draft: text)
            app.showMainWindow()
        }
    }

    @objc func linkFolder(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard let folder = urls.first else { return }
        MainActor.assumeIsolated {
            let app = MacModel.shared
            Task {
                guard let b = app.backend else { return }
                do {
                    let c = try await b.createChat(projectId: nil, model: app.state?.config.defaults.chatModel)
                    try await b.linkFolder(folder.path, access: "write", projectId: nil, chatId: c.id)
                    await app.refresh()
                    app.openChat(c.id)
                    app.showMainWindow()
                } catch { app.error = error.localizedDescription }
            }
        }
    }
}
