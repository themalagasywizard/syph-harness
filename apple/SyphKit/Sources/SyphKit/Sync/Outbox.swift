import Foundation

/// Changes made on the phone without the computer that the computer hasn't seen yet.
struct PhoneOutbox: Codable, Sendable {
    /// A message for a chat that lives on the computer: the computer runs it when the phone syncs.
    struct Prompt: Codable, Hashable, Sendable {
        var id: String
        var chatId: String
        var text: String
        var model: String?
        var createdAt: String
    }
    struct NewProject: Codable, Hashable, Sendable {
        var id: String
        var name: String
        var description: String
        var instructions: String
        var color: String?
        var createdAt: String
    }

    var prompts: [Prompt] = []
    var projects: [NewProject] = []
    var deletedChatIds: [String] = []

    var count: Int { prompts.count + projects.count + deletedChatIds.count }
    var isEmpty: Bool { count == 0 }

    private static let lock = NSLock()
    private static var url: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("syph", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("phone-outbox.json")
    }

    static func load() -> PhoneOutbox {
        lock.lock(); defer { lock.unlock() }
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(PhoneOutbox.self, from: $0) } ?? PhoneOutbox()
    }

    static func update(_ change: (inout PhoneOutbox) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var box = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(PhoneOutbox.self, from: $0) } ?? PhoneOutbox()
        change(&box)
        if let d = try? JSONEncoder().encode(box) { try? d.write(to: url, options: .atomic) }
    }

    /// After a push: drop what the computer took (anything added meanwhile stays).
    static func remove(sent: PhoneOutbox) {
        let prompts = Set(sent.prompts.map(\.id)), projects = Set(sent.projects.map(\.id)), deleted = Set(sent.deletedChatIds)
        update { box in
            box.prompts.removeAll { prompts.contains($0.id) }
            box.projects.removeAll { projects.contains($0.id) }
            box.deletedChatIds.removeAll { deleted.contains($0) }
        }
    }
}
