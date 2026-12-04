import AppIntents
import Foundation

// Shortcuts and Siri: ask Syph, start a chat, run a scheduled task. Each opens Syph (its engine runs there).

@MainActor
private func readyApp() async throws -> MacModel {
    let app = MacModel.shared
    await app.start()
    for _ in 0..<150 where !app.ready { try await Task.sleep(for: .milliseconds(200)) }
    guard app.ready else { throw SyphError(message: app.error ?? "Syph's engine didn't start.") }
    return app
}

struct AskSyphIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Syph"
    static let description = IntentDescription("Start a chat in Syph with a message, and send it.")
    static let openAppWhenRun = true

    @Parameter(title: "Message", inputOptions: String.IntentInputOptions(multiline: true))
    var message: String

    @MainActor
    func perform() async throws -> some IntentResult {
        let app = try await readyApp()
        app.newChat(draft: message, send: true)
        app.showMainWindow()
        return .result()
    }
}

struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "New Syph Chat"
    static let description = IntentDescription("Open Syph on a new chat.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let app = try await readyApp()
        app.newChat()
        app.showMainWindow()
        return .result()
    }
}

struct TaskEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Syph task"
    static let defaultQuery = TaskQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct TaskQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [TaskEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }
    @MainActor
    func suggestedEntities() async throws -> [TaskEntity] {
        let app = try await readyApp()
        return (try await app.backend?.tasks() ?? []).map { TaskEntity(id: $0.id, name: $0.name) }
    }
}

struct RunTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Run a Syph Task"
    static let description = IntentDescription("Run one of your scheduled Syph tasks now.")
    static let openAppWhenRun = true

    @Parameter(title: "Task")
    var task: TaskEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = try await readyApp()
        try await app.backend?.runTask(task.id)
        await app.refresh()
        return .result(dialog: "Started \(task.name).")
    }
}

struct SyphShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskSyphIntent(), phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) something"], shortTitle: "Ask Syph", systemImageName: "bubble.left")
        AppShortcut(intent: NewChatIntent(), phrases: ["New \(.applicationName) chat", "Start a chat in \(.applicationName)"], shortTitle: "New Chat", systemImageName: "plus.bubble")
        AppShortcut(intent: RunTaskIntent(), phrases: ["Run a \(.applicationName) task", "Run \(\.$task) in \(.applicationName)"], shortTitle: "Run Task", systemImageName: "clock")
    }
}
