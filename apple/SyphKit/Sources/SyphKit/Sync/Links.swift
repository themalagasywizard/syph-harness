import Foundation

/// A chat that also lives on another computer (`ChatLink` in core/src/types.ts). Only the active copy
/// takes new messages; the other says where it continues.
struct ChatLink: Codable, Hashable, Sendable {
    var linkId: String
    var revision: Int
    /// "active" or "handed_off".
    var state: String?
    /// The computer it continues on, when handed off.
    var handedOffTo: String?
    var handedOffAt: String?
    /// The computer it came from.
    var origin: String?
}

/// A chat packed for another computer (`GET /api/link/export`). The phone carries the raw bytes, so
/// nothing the engine adds is lost on the way; this type is for showing what is being moved.
struct LinkBundle: Codable, Sendable {
    struct Origin: Codable, Sendable { var serverId: String; var computer: String; var chatId: String }
    struct ChatPart: Codable, Sendable { var title: String; var model: String?; var turns: [Turn] }
    struct ProjectPart: Codable, Sendable {
        struct Repo: Codable, Sendable { var name: String; var url: String }
        var linkId: String
        var name: String
        var description: String?
        var instructions: String?
        var color: String?
        var repos: [Repo]?
    }
    var version: Int
    var linkId: String
    var revision: Int
    var origin: Origin
    var chat: ChatPart
    var project: ProjectPart?
    var exportedAt: String
}

/// `POST /api/link/import`: where the chat landed on the receiving computer.
struct LinkImportResult: Codable, Sendable {
    var ok: Bool
    var chatId: String
    var linkId: String
    var revision: Int
    /// False when that computer already had every turn (a repeated move).
    var created: Bool
    var projectId: String?
    var reposToClone: [String]?
    var needsFolders: [String]?
}

/// A move the phone is carrying: exported from one computer, waiting to reach the other.
struct PendingMove: Codable, Hashable, Identifiable, Sendable {
    var id: String { linkId + ">" + toServerId }
    var linkId: String
    var title: String
    var fromServerId: String
    var fromName: String
    var toServerId: String
    var toName: String
    /// The bundle exactly as the first computer sent it.
    var bundle: Data
    var createdAt: Date
}

extension RemoteBackend {
    /// The chat packed for another computer, as raw JSON.
    func exportLink(chatId: String) async throws -> Data {
        try await raw("GET", "/link/export?chatId=\(chatId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? chatId)")
    }

    /// Brings in a chat packed on another computer.
    func importLink(_ bundle: Data) async throws -> LinkImportResult {
        let data = try await raw("POST", "/link/import", body: bundle)
        do { return try JSONDecoder().decode(LinkImportResult.self, from: data) }
        catch { throw SyphError(message: "Unexpected answer from Syph (\(error.localizedDescription)).") }
    }

    /// Tells this computer its copy now continues elsewhere.
    func markHandedOff(linkId: String, to computer: String) async throws {
        _ = try await raw("POST", "/link/handed-off", body: try JSONEncoder().encode(["linkId": linkId, "to": computer]))
    }

    /// Carry on with this computer's copy.
    func reclaim(chatId: String) async throws {
        _ = try await raw("POST", "/link/reclaim", body: try JSONEncoder().encode(["chatId": chatId]))
    }
}
