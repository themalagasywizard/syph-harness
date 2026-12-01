import Foundation
import AppKit
import CoreSpotlight
import UniformTypeIdentifiers

/// Handoff: the chat open on the Mac is offered to the iPhone (and back), as an NSUserActivity.
enum Handoff {
    static let chatActivity = "app.syph.chat"

    @MainActor static let shared = HandoffState()

    static func fill(_ a: NSUserActivity, chatId: String, title: String) {
        a.title = title
        a.userInfo = ["chatId": chatId]
        a.isEligibleForHandoff = true
        a.isEligibleForSearch = false
        a.targetContentIdentifier = chatId
    }

    @MainActor
    static func continueActivity(_ a: NSUserActivity, app: MacModel) {
        if let id = a.userInfo?["chatId"] as? String { app.openChat(id) }
        app.showMainWindow()
    }
}

@MainActor
final class HandoffState {
    private(set) var current: String?
    func viewing(chatId: String, title: String?) { current = chatId }
}

/// Spotlight: chats are searchable from the Mac's Spotlight; a result opens the chat in Syph.
@MainActor
final class Spotlight {
    static let shared = Spotlight()
    private var lastIndexed: [String: String] = [:]
    private var pending: Task<Void, Never>?

    func index(_ app: MacModel) {
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let state = app.state, ProcessInfo.processInfo.environment["SYPH_SNAPSHOTS"] == nil else { return }
            var items: [CSSearchableItem] = []
            var now: [String: String] = [:]
            for c in state.chats where c.role != "thread" {
                let stamp = "\(c.title)|\(c.updatedAt ?? "")"
                now[c.id] = stamp
                guard lastIndexed[c.id] != stamp else { continue }
                let attrs = CSSearchableItemAttributeSet(contentType: .text)
                attrs.title = c.title
                let project = app.project(c.projectId)?.name
                attrs.contentDescription = [project.map { "Project: \($0)" }, c.summary].compactMap { $0 }.joined(separator: " · ")
                attrs.keywords = ["Syph", "chat"] + (project.map { [$0] } ?? [])
                if let d = Fmt.date(c.updatedAt) { attrs.contentModificationDate = d }
                items.append(CSSearchableItem(uniqueIdentifier: c.id, domainIdentifier: "chats", attributeSet: attrs))
            }
            let gone = lastIndexed.keys.filter { now[$0] == nil }
            lastIndexed = now
            if !items.isEmpty { CSSearchableIndex.default().indexSearchableItems(items) { _ in } }
            if !gone.isEmpty { CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: Array(gone)) { _ in } }
        }
    }

    static func open(_ a: NSUserActivity, app: MacModel) {
        if let id = a.userInfo?[CSSearchableItemActivityIdentifier] as? String { app.openChat(id) }
        app.showMainWindow()
    }
}
