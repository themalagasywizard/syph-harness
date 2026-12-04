import Foundation
import XCTest
@testable import SyphKit

/// Decodes every answer recorded from the real engine (contracts/fixtures/api) into the models the
/// iPhone and Mac apps use. If the engine changes a shape the apps rely on, this fails.
final class FixtureTests: XCTestCase {
    /// contracts/ at the repository root, found from this file's path.
    static let contracts = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("contracts")

    struct Route: Decodable { var name: String; var schema: String; var array: Bool? }
    struct Routes: Decodable { var routes: [Route] }

    func data(_ name: String) throws -> Data {
        try Data(contentsOf: Self.contracts.appendingPathComponent("fixtures/api/\(name).json"))
    }

    func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data(name)) }
        catch { XCTFail("\(name).json doesn't decode as \(T.self): \(error)"); throw error }
    }

    /// Every route in contracts/api/routes.json decodes into its Swift model.
    func testEveryRouteDecodes() throws {
        let routes = try JSONDecoder().decode(Routes.self, from: Data(contentsOf: Self.contracts.appendingPathComponent("api/routes.json"))).routes
        XCTAssertGreaterThan(routes.count, 20)
        for r in routes {
            let d = try data(r.name)
            func check<T: Decodable>(_ t: T.Type) {
                do {
                    if r.array == true { _ = try JSONDecoder().decode([T].self, from: d) } else { _ = try JSONDecoder().decode(T.self, from: d) }
                } catch { XCTFail("\(r.name).json doesn't decode as \(r.array == true ? "[\(T.self)]" : "\(T.self)"): \(error)") }
            }
            switch r.schema {
            case "AppState": check(AppState.self)
            case "ModelInfo": check(ModelInfo.self)
            case "Chat": check(Chat.self)
            case "ProjectDetail": check(ProjectDetail.self)
            case "ProjectThreads": check(ProjectThreads.self)
            case "SyphTask": check(SyphTask.self)
            case "Proposal": check(Proposal.self)
            case "EvalsResponse": check(EvalsResponse.self)
            case "Job": check(Job.self)
            case "Connector": check(Connector.self)
            case "FileRef": check(FileRef.self)
            case "GithubState": check(GithubState.self)
            case "RepoStatus": check(RepoStatus.self)
            case "UiState": check(UiState.self)
            case "SkillsResponse": check(SkillsResponse.self)
            case "KeyStatus": check(KeyStatus.self)
            case "FolderLink": check(FolderLink.self)
            case "TerminalState": check(TerminalState.self)
            case "ChatHit": check(ChatHit.self)
            case "Profile": check(Profile.self)
            case "PingResult": check(PingResult.self)
            case "SyncSnapshot": check(SyncSnapshot.self)
            case "LinkBundle": check(LinkBundle.self)
            default: XCTFail("No Swift model is mapped to \(r.schema) (route \(r.name)). Add it here and in SyphKit.")
            }
        }
    }

    func testDemoChatReadsLikeTheDesktop() throws {
        let chat = try decode(Chat.self, "chat")
        XCTAssertEqual(chat.title, "Summarise the market notes")
        let answer = try XCTUnwrap(chat.turns.last)
        XCTAssertEqual(answer.role, .assistant)
        XCTAssertEqual(answer.toolCalls?.count, 2)
        XCTAssertEqual(answer.plan?.map(\.status), ["done", "done", "done"])
        XCTAssertEqual(answer.files?.first?.name, "market-notes.md")

        let question = try decode(Chat.self, "chat-question")
        XCTAssertEqual(question.turns.last?.question?.options.count, 2)
        let credit = try decode(Chat.self, "chat-credit")
        XCTAssertEqual(credit.turns.last?.failure?.kind, "credits")
        let coordinator = try decode(Chat.self, "chat-coordinator")
        XCTAssertEqual(coordinator.role, "coordinator")
        XCTAssertEqual(coordinator.turns.last?.threadUpdate?.state, "review_ready")
    }

    func testStateListsProjectsChatsAndPins() throws {
        let s = try decode(AppState.self, "state")
        XCTAssertEqual(Set(s.projects.map(\.name)), ["Website relaunch", "Market research"])
        XCTAssertTrue(s.chats.contains { $0.pinned == true })
        XCTAssertTrue(s.chats.contains { $0.isTask })
        XCTAssertEqual(s.pendingProposals, 1)
    }

    func testLinkBundleCarriesTheChatAndItsMeta() throws {
        let b = try decode(LinkBundle.self, "link-export")
        XCTAssertEqual(b.version, 1)
        XCTAssertEqual(b.chat.turns.count, 2)
        XCTAssertEqual(b.origin.chatId, "c_demo_hello")
    }
}
