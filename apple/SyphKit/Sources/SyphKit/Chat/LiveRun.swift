import Foundation

/// A tool call waiting for the user's yes or no.
struct PendingApproval: Equatable, Sendable {
    var id: String
    var tool: String
    var args: JSONValue?
}

/// A chat's current run as it streams in (`/api/chats/:id/stream`), folded into the answer being written.
/// Shared by the iPhone and Mac apps so both read the stream exactly the same way as the Windows app.
struct LiveRun: Equatable, Sendable {
    /// The answer so far: text, tool calls, plan and files.
    var turn: Turn
    /// When the run began.
    var started: Date
    /// A short status line from the harness ("Compacting context…").
    var note: String?
    var approval: PendingApproval?
    /// Messages the user sent while it worked.
    var steered: [String] = []
    var error: String?

    init(turn: Turn = Turn(id: "live", role: .assistant, content: "", toolCalls: []), started: Date = Date(), note: String? = nil, approval: PendingApproval? = nil, steered: [String] = [], error: String? = nil) {
        self.turn = turn
        self.started = started
        self.note = note
        self.approval = approval
        self.steered = steered
        self.error = error
    }

    /// Applies one event. Returns true when the event asks the user to approve something.
    @discardableResult
    mutating func apply(_ e: AgentEvent) -> Bool {
        var t = turn
        var asked = false
        switch e.type {
        case "run_start":
            t.model = e.model
            if let at = e.at { started = Date(timeIntervalSince1970: at / 1000) }
        case "token":
            t.content += e.text ?? ""
        case "tool_call":
            t.toolCalls = (t.toolCalls ?? []) + [ToolCallView(id: e.id ?? UUID().uuidString, name: e.name ?? "tool", args: e.args)]
        case "tool_result":
            t.toolCalls = t.toolCalls?.map { c in
                guard c.id == e.id else { return c }
                var c = c
                c.ok = e.ok; c.result = e.result; c.ms = e.ms
                return c
            }
        case "note":
            if e.reset == true { t.content = "" }
            if let text = e.text, !text.isEmpty { note = text }
        case "message":
            // A new step with tool calls replaces the text so far, unless it only asks you something (ask_user).
            if !t.content.isEmpty, case .array(let calls)? = e.message?["tool_calls"],
               calls.contains(where: { $0["function"]?["name"]?.string != "ask_user" }) { t.content = "" }
        case "steer":
            if let text = e.text, !steered.contains(text) { steered.append(text) }
        case "approval_request":
            approval = PendingApproval(id: e.id ?? "", tool: e.tool ?? "tool", args: e.args)
            asked = true
        case "approval_done":
            if approval?.id == e.id { approval = nil }
        case "plan":
            t.plan = e.steps
        case "files":
            // Each event carries the run's files so far; keep the latest copy of each path.
            var all = t.files ?? []
            for f in e.files ?? [] {
                if let i = all.firstIndex(where: { $0.path == f.path }) { all[i] = f } else { all.append(f) }
            }
            t.files = all
        case "error":
            error = e.error
        default: break
        }
        if e.type == "tool_result" { approval = nil }
        turn = t
        return asked
    }
}
