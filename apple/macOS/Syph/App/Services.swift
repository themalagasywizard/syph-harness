import SwiftUI
import AppKit
import UserNotifications
import LocalAuthentication

/// Touch ID (or the Mac's password) before something that lowers Syph's guard: Always allow, YOLO mode.
enum Auth {
    @MainActor
    static func confirm(_ reason: String) async -> Bool {
        if ProcessInfo.processInfo.environment["SYPH_SNAPSHOTS"] != nil { return true }
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { return true }
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// Notifications: a request to approve (with Allow and Deny right on it) and finished runs, when
/// Syph isn't in front. Clicking one opens the chat.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private var announced = Set<String>()
    private var watching = Set<String>()

    @MainActor
    func setUp() {
        let c = UNUserNotificationCenter.current()
        let allow = UNNotificationAction(identifier: "ALLOW", title: "Allow", options: [])
        let deny = UNNotificationAction(identifier: "DENY", title: "Deny", options: [.destructive])
        c.setNotificationCategories([
            UNNotificationCategory(identifier: "approval", actions: [allow, deny], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "done", actions: [], intentIdentifiers: [], options: []),
        ])
        guard ProcessInfo.processInfo.environment["SYPH_SNAPSHOTS"] == nil else { return }
        c.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Compare chat states: a chat now waiting for approval, or one that just finished.
    @MainActor
    func stateChanged(from old: AppState?, to new: AppState, app: MacModel) {
        guard let old else { return }
        let before = Dictionary(uniqueKeysWithValues: old.chats.map { ($0.id, $0.status) })
        for c in new.chats {
            let was = before[c.id] ?? nil
            if c.status == "waiting" && was != "waiting" { watchForApproval(c, app: app) }
            if c.status == nil, was != nil, !NSApp.isActive {
                post(id: "done-\(c.id)-\(c.updatedAt ?? "")", title: c.title, body: "Syph finished.", category: "done", info: ["chatId": c.id])
            }
        }
        NSApp.dockTile.badgeLabel = {
            let n = new.chats.filter { $0.status == "waiting" }.count
            return n > 0 ? String(n) : nil
        }()
    }

    /// The approval itself comes on the chat's stream (replayed from the start of the run).
    @MainActor
    private func watchForApproval(_ c: ChatSummary, app: MacModel) {
        guard let b = app.backend, !watching.contains(c.id) else { return }
        watching.insert(c.id)
        final class Box: @unchecked Sendable { var pending: (id: String, tool: String, args: JSONValue?)? }
        let box = Box()
        let reader = Task {
            do {
                for try await e in b.follow(c.id) {
                    if e.type == "approval_request", let id = e.id { box.pending = (id, e.tool ?? "a tool", e.args) }
                    if e.type == "approval_done", e.id == box.pending?.id { box.pending = nil }
                }
            } catch {}
        }
        Task { @MainActor in
            // The stream replays the run so far at once; the last request without an answer is the one waiting.
            try? await Task.sleep(for: .milliseconds(1500))
            reader.cancel()
            watching.remove(c.id)
            if let p = box.pending { approvalShown(PendingApproval(id: p.id, tool: p.tool, args: p.args), chatId: c.id, title: c.title) }
        }
    }

    @MainActor
    func approvalShown(_ a: PendingApproval, chatId: String, title: String) {
        let viewing = NSApp.isActive && MacModel.shared.route.chatId == chatId
        guard !viewing else { return }
        let what = a.args?["command"]?.string.map { "Run: \($0)" } ?? "Use \(ApprovalCard.toolName(a.tool))"
        post(id: "approval-\(a.id)", title: "Syph is waiting: \(title)", body: what, category: "approval", info: ["chatId": chatId, "approvalId": a.id])
    }

    private func post(id: String, title: String, body: String, category: String, info: [String: String]) {
        guard !announced.contains(id), UserDefaults.standard.object(forKey: "syph.notify") as? Bool ?? true else { return }
        announced.insert(id)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = String(body.prefix(240))
        content.categoryIdentifier = category
        content.userInfo = info
        content.sound = category == "approval" ? .default : nil
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let chatId = info["chatId"] as? String
        let approvalId = info["approvalId"] as? String
        let action = response.actionIdentifier
        await MainActor.run {
            let app = MacModel.shared
            if let approvalId, action == "ALLOW" || action == "DENY" {
                Task { try? await app.backend?.resolveApproval(approvalId, allow: action == "ALLOW") }
                return
            }
            if let chatId { app.openChat(chatId) }
            app.showMainWindow()
        }
    }
}
