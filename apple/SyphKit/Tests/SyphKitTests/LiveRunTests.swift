import Foundation
import XCTest
@testable import SyphKit

/// The stream reader shared by the iPhone and Mac apps folds events the way the Windows app does.
final class LiveRunTests: XCTestCase {
    func event(_ json: String) -> AgentEvent { try! JSONDecoder().decode(AgentEvent.self, from: Data(json.utf8)) }

    func testTokensToolsPlanAndFiles() {
        var run = LiveRun()
        run.apply(event(#"{"type":"run_start","runId":"r1","model":"m","strategy":"native","at":1764579600000}"#))
        XCTAssertEqual(run.turn.model, "m")
        XCTAssertEqual(run.started.timeIntervalSince1970, 1_764_579_600, accuracy: 0.01)
        run.apply(event(#"{"type":"token","text":"Hel"}"#))
        run.apply(event(#"{"type":"token","text":"lo"}"#))
        XCTAssertEqual(run.turn.content, "Hello")
        run.apply(event(#"{"type":"tool_call","id":"c1","name":"read_file","args":{"path":"a.md"}}"#))
        run.apply(event(#"{"type":"tool_result","id":"c1","name":"read_file","ok":true,"result":"x","ms":4}"#))
        XCTAssertEqual(run.turn.toolCalls?.first?.ok, true)
        XCTAssertEqual(run.turn.toolCalls?.first?.ms, 4)
        run.apply(event(#"{"type":"plan","steps":[{"text":"Read","status":"done"},{"text":"Write","status":"in_progress"}]}"#))
        XCTAssertEqual(run.turn.plan?.count, 2)
        run.apply(event(#"{"type":"files","files":[{"path":"/a/b.md","name":"b.md","action":"created","size":3}]}"#))
        run.apply(event(#"{"type":"files","files":[{"path":"/a/b.md","name":"b.md","action":"created","size":9}]}"#))
        XCTAssertEqual(run.turn.files?.count, 1)
        XCTAssertEqual(run.turn.files?.first?.size, 9)
    }

    func testANewStepWithToolsReplacesTheTextButAskUserKeepsIt() {
        var run = LiveRun()
        run.apply(event(#"{"type":"token","text":"Thinking out loud"}"#))
        run.apply(event(#"{"type":"message","message":{"role":"assistant","tool_calls":[{"function":{"name":"ask_user"}}]}}"#))
        XCTAssertEqual(run.turn.content, "Thinking out loud")
        run.apply(event(#"{"type":"message","message":{"role":"assistant","tool_calls":[{"function":{"name":"shell"}}]}}"#))
        XCTAssertEqual(run.turn.content, "")
    }

    func testApprovalsComeAndGo() {
        var run = LiveRun()
        XCTAssertTrue(run.apply(event(#"{"type":"approval_request","id":"a1","tool":"shell","args":{"command":"ls"}}"#)))
        XCTAssertEqual(run.approval?.tool, "shell")
        XCTAssertFalse(run.apply(event(#"{"type":"approval_done","id":"a1","allow":true}"#)))
        XCTAssertNil(run.approval)
        run.apply(event(#"{"type":"approval_request","id":"a2","tool":"shell"}"#))
        run.apply(event(#"{"type":"tool_result","id":"zz","ok":true}"#))
        XCTAssertNil(run.approval, "a tool result clears a stale approval, as on the desktop")
    }

    func testSteeringNotesAndErrors() {
        var run = LiveRun()
        run.apply(event(#"{"type":"steer","text":"use French"}"#))
        run.apply(event(#"{"type":"steer","text":"use French"}"#))
        XCTAssertEqual(run.steered, ["use French"])
        run.apply(event(#"{"type":"note","text":"Compacting context"}"#))
        XCTAssertEqual(run.note, "Compacting context")
        run.apply(event(#"{"type":"error","error":"Budget reached"}"#))
        XCTAssertEqual(run.error, "Budget reached")
        run.apply(event(#"{"type":"something_new"}"#))
        XCTAssertEqual(run.error, "Budget reached", "unknown events are ignored")
    }
}
