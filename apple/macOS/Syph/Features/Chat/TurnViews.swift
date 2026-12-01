import SwiftUI
import AppKit

/// The user's message: a bubble on the right, with its attachments.
struct UserTurn: View {
    var turn: Turn
    var canEdit: Bool
    var edit: () -> Void
    @State private var hover = false

    var body: some View {
        HStack {
            Spacer(minLength: 80)
            VStack(alignment: .trailing, spacing: 6) {
                if let a = turn.attachments, !a.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(a) { att in
                            Label(att.name, systemImage: att.kind == "image" ? "photo" : "doc")
                                .font(.sans(12)).foregroundStyle(Palette.muted)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(Palette.surface2, in: Capsule())
                                .onTapGesture { FilePreviewer.shared.preview(att.path) }
                        }
                    }
                }
                if !turn.content.isEmpty {
                    Text(turn.content)
                        .font(.sans(14.5))
                        .foregroundStyle(Palette.text)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                if canEdit && hover {
                    Button(action: edit) { Label("Edit", systemImage: "pencil").font(.sans(11.5)) }
                        .buttonStyle(.plain).foregroundStyle(Palette.faint)
                        .help("Put this message back in the box to edit and send again")
                }
            }
        }
        .onHover { hover = $0 }
    }
}

/// An answer: the mark, its tool calls, plan and files, the text, and the actions under it.
struct AssistantTurn: View {
    @Environment(ChatModel.self) private var chat
    var turn: Turn
    var streaming = false
    var last = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Group {
                if streaming {
                    LivingMark(size: 26, mode: turn.content.isEmpty ? .loading : .streaming, beat: turn.content.count, birth: false, glow: false)
                } else {
                    LivingMark(size: 26, mode: .idle, birth: false, glow: false, settle: chat.justFinished == turn.id)
                }
            }
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 12) {
                if let plan = turn.plan, !plan.isEmpty { PlanCard(steps: plan) }
                if let calls = turn.toolCalls, !calls.isEmpty { ToolCalls(calls: calls, durationMs: turn.durationMs, streaming: streaming) }
                if streaming, let note = chat.note, turn.content.isEmpty {
                    Text(note).font(.sans(13)).foregroundStyle(Palette.muted)
                }
                if let files = turn.files, !files.isEmpty {
                    VStack(spacing: 8) { ForEach(files.filter { $0.final != false }) { FileCard(file: $0) } }
                }
                if !turn.content.isEmpty {
                    MarkdownView(text: turn.content, size: 14.5, files: turn.files ?? chat.files, streaming: streaming)
                        .textSelection(.enabled)
                }
                if let q = turn.question { QuestionCard(question: q, enabled: last && !chat.running) }
                if let f = turn.failure { FailureCard(failure: f) }
                if streaming, let a = chat.approval { ApprovalCard(approval: a) }
                if streaming, !chat.steered.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(chat.steered, id: \.self) { s in
                            Label(s, systemImage: "arrowshape.turn.up.right").font(.sans(12.5)).foregroundStyle(Palette.muted)
                        }
                    }
                }
                if streaming {
                    LiveTimer(started: chat.liveStarted ?? Date())
                } else {
                    TurnActions(turn: turn)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// "Working · 0:42" under a running answer.
struct LiveTimer: View {
    var started: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(spacing: 8) {
                Text("Working").font(.sans(12)).foregroundStyle(Palette.muted)
                Text(Fmt.duration(max(0, ctx.date.timeIntervalSince(started)))).font(.mono(11.5)).foregroundStyle(Palette.faint)
            }
        }
    }
}

/// Thumbs, copy, retry and the model, under a finished answer.
struct TurnActions: View {
    @Environment(ChatModel.self) private var chat
    var turn: Turn

    var body: some View {
        HStack(spacing: 2) {
            IconButton(system: turn.rating == "up" ? "hand.thumbsup.fill" : "hand.thumbsup", help: "Good answer", size: 12, active: turn.rating == "up") {
                chat.rate(turn, turn.rating == "up" ? nil : "up")
            }
            IconButton(system: turn.rating == "down" ? "hand.thumbsdown.fill" : "hand.thumbsdown", help: "Bad answer", size: 12, active: turn.rating == "down") {
                chat.rate(turn, turn.rating == "down" ? nil : "down")
            }
            IconButton(system: "doc.on.doc", help: "Copy", size: 12) { Clipboard.copy(turn.content) }
            IconButton(system: "arrow.clockwise", help: "Ask again", size: 12) { Task { await chat.retry() } }
                .disabled(chat.running)
            if let m = turn.model {
                Text(m.replacingOccurrences(of: "openrouter:", with: "")).font(.mono(11.5)).foregroundStyle(Palette.faint).padding(.leading, 8)
            }
            if let ms = turn.durationMs, ms > 0 {
                Text(Fmt.duration(ms / 1000)).font(.mono(11.5)).foregroundStyle(Palette.faint).padding(.leading, 6)
            }
            if let cost = turn.usage?.costUsd, cost > 0 {
                Text(Fmt.usd(cost, digits: 4)).font(.mono(11.5)).foregroundStyle(Palette.faint).padding(.leading, 6)
            }
        }
    }
}

/// "Used 2 tools", folded; each call opens to its arguments and result.
struct ToolCalls: View {
    var calls: [ToolCallView]
    var durationMs: Double?
    var streaming: Bool
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.smooth(duration: 0.18)) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0))
                    Image(systemName: "wrench.and.screwdriver").font(.system(size: 12))
                    Text(streaming && calls.last?.ok == nil ? "Using \(calls.last?.name ?? "a tool")…" : "Used \(calls.count) tool\(calls.count == 1 ? "" : "s")")
                        .font(.sans(13, weight: .medium))
                    if let ms = durationMs, !streaming { Text(Fmt.duration(ms / 1000)).font(.sans(12)).foregroundStyle(Palette.faint) }
                    Spacer()
                    Text(summary).font(.mono(11.5)).foregroundStyle(Palette.faint).lineLimit(1)
                }
                .foregroundStyle(Palette.text)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(calls) { ToolCallRow(call: $0) }
                }
                .padding(.leading, 18)
            }
        }
    }

    private var summary: String {
        var counts: [(String, Int)] = []
        for c in calls {
            if let i = counts.firstIndex(where: { $0.0 == c.name }) { counts[i].1 += 1 } else { counts.append((c.name, 1)) }
        }
        return counts.map { $0.1 > 1 ? "\($0.0) ×\($0.1)" : $0.0 }.joined(separator: ", ")
    }
}

struct ToolCallRow: View {
    var call: ToolCallView
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: call.ok == nil ? "circle.dotted" : call.ok == true ? "checkmark.circle" : "xmark.circle")
                        .foregroundStyle(call.ok == nil ? Palette.accent : call.ok == true ? Palette.ok : Palette.err).font(.system(size: 12))
                    Text(call.name).font(.mono(12.5)).foregroundStyle(Palette.text)
                    Text(call.args?.inlineSummary ?? "").font(.mono(12)).foregroundStyle(Palette.faint).lineLimit(1)
                    Spacer()
                    if let ms = call.ms { Text("\(Int(ms)) ms").font(.mono(11)).foregroundStyle(Palette.faint) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    if let a = call.args { CodeBox(text: a.pretty, label: "Arguments") }
                    if let r = call.result { CodeBox(text: r, label: "Result") }
                }
            }
        }
        .padding(10)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.stroke))
    }
}

/// Monospaced text in a box, with copy; long text shows its start until asked for the rest.
struct CodeBox: View {
    var text: String
    var label: String?
    @State private var all = false
    var body: some View {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let long = lines.count > 40
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let label { Text(label).font(.sans(11.5, weight: .medium)).foregroundStyle(Palette.faint) }
                Spacer()
                IconButton(system: "doc.on.doc", help: "Copy", size: 11) { Clipboard.copy(text) }
            }
            ScrollView(.horizontal) {
                Text(long && !all ? lines.prefix(40).joined(separator: "\n") : text)
                    .font(.mono(12)).foregroundStyle(Palette.text).textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if long {
                Button(all ? "Show less" : "Show all \(lines.count) lines") { all.toggle() }.buttonStyle(.plain).font(.sans(12)).foregroundStyle(Palette.accent)
            }
        }
        .padding(10)
        .background(Palette.bg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// The run's plan, ticked off as it goes.
struct PlanCard: View {
    var steps: [PlanStep]
    var body: some View {
        Panel(padding: 12, radius: 12) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.clipboard").font(.system(size: 12))
                Text("Plan").font(.sans(13, weight: .medium))
                Spacer()
                Text("\(steps.filter { $0.status == "done" }.count)/\(steps.count)").font(.mono(11.5)).foregroundStyle(Palette.faint)
            }
            .foregroundStyle(Palette.text)
            ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: s.status == "done" ? "checkmark.circle.fill" : s.status == "doing" || s.status == "in_progress" ? "circle.dotted" : "circle")
                        .foregroundStyle(s.status == "done" ? Palette.ok : s.status == "doing" || s.status == "in_progress" ? Palette.accent : Palette.faint)
                        .font(.system(size: 12))
                    Text(s.text).font(.sans(13)).foregroundStyle(s.status == "done" ? Palette.muted : Palette.text)
                        .strikethrough(s.status == "done", color: Palette.faint)
                }
            }
        }
    }
}

/// A file the run created or changed: Preview (Quick Look), open, show in Finder, copy the path.
struct FileCard: View {
    var file: FileRef
    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                .resizable().frame(width: 30, height: 30)
                .padding(5)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(file.name).font(.sans(14, weight: .medium)).foregroundStyle(Palette.text).lineLimit(1)
                    Text(actionLabel).font(.sans(10, weight: .semibold)).foregroundStyle(Palette.muted)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.stroke))
                }
                Text(file.path).font(.mono(11.5)).foregroundStyle(Palette.faint).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button { FilePreviewer.shared.preview(file.path) } label: { Label("Preview", systemImage: "eye").font(.sans(13)) }
                .buttonStyle(.syph(.tonal, small: true))
            IconButton(system: "arrow.up.forward.square", help: "Open in its app") { NSWorkspace.shared.open(URL(fileURLWithPath: file.path)) }
            IconButton(system: "folder", help: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)]) }
            IconButton(system: "doc.on.doc", help: "Copy the path") { Clipboard.copy(file.path) }
        }
        .padding(12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.stroke))
        .onDrag { NSItemProvider(contentsOf: URL(fileURLWithPath: file.path)) ?? NSItemProvider() }
    }
    private var actionLabel: String {
        switch file.action {
        case "created": return "NEW"
        case "modified": return "UPDATED"
        case "deleted": return "DELETED"
        default: return file.action.uppercased()
        }
    }
}

/// Syph asked something: the options as buttons; or type your own answer.
struct QuestionCard: View {
    @Environment(ChatModel.self) private var chat
    var question: UserQuestion
    var enabled: Bool

    var body: some View {
        Panel(padding: 14, radius: 12) {
            HStack(spacing: 8) {
                Image(systemName: "questionmark.circle").foregroundStyle(Palette.muted)
                Text(question.question).font(.sans(14, weight: .medium)).foregroundStyle(Palette.text)
            }
            FlowLayout(spacing: 8) {
                ForEach(question.options, id: \.self) { o in
                    Button(o) {
                        Task {
                            if question.kind == "model" { await chat.pickModel(o, pendingStart: question.pendingStart == true) }
                            else { await chat.send(o) }
                        }
                    }
                    .buttonStyle(.syph(.tonal, small: true))
                    .disabled(!enabled)
                }
            }
            if enabled { Text("Or type your own answer below.").font(.sans(12)).foregroundStyle(Palette.faint) }
        }
    }
}

/// The run stopped for want of credit, or a provider failed.
struct FailureCard: View {
    @Environment(MacModel.self) private var app
    @Environment(ChatModel.self) private var chat
    var failure: TurnFailure

    var body: some View {
        Panel(padding: 14, radius: 12) {
            HStack(spacing: 8) {
                Image(systemName: failure.kind == "credits" ? "creditcard.trianglebadge.exclamationmark" : "exclamationmark.triangle")
                    .foregroundStyle(Palette.warn)
                Text(title).font(.sans(14, weight: .medium))
            }
            Text(detail).font(.sans(13)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if failure.provider == "openrouter" && failure.kind == "credits" {
                    Button("Add credit") { NSWorkspace.shared.open(URL(string: "https://openrouter.ai/settings/credits")!) }.buttonStyle(.syph(.primary, small: true))
                }
                Button("Try again") { Task { await chat.retry() } }.buttonStyle(.syph(.tonal, small: true))
                Button("Settings") { app.go(.settings(section: "providers")) }.buttonStyle(.syph(.ghost, small: true))
            }
        }
    }
    private var title: String {
        failure.kind == "credits" ? "Out of credit on \(Fmt.providerLabel(failure.provider))" : "\(Fmt.providerLabel(failure.provider)) couldn't answer"
    }
    private var detail: String {
        if failure.kind == "credits" {
            if let a = failure.affordable { return "Your balance covers about \(Int(a)) tokens, not enough for this answer. Add credit, or pick a cheaper model." }
            return "Add credit, or pick a cheaper model, then try again."
        }
        return "Try again, or pick another model."
    }
}

/// A thread's news, posted in its coordinator's chat.
struct ThreadUpdateCard: View {
    @Environment(MacModel.self) private var app
    @Environment(ChatModel.self) private var chat
    var update: ThreadUpdate

    var body: some View {
        let current = chat.threads?.threads.first { $0.id == update.threadId }
        Panel(padding: 14, radius: 12) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch").foregroundStyle(Palette.muted).font(.system(size: 12))
                Text(update.title).font(.sans(14, weight: .semibold))
                Spacer()
                StateBadge(state: current?.threadState ?? update.state)
            }
            Text(update.summary).font(.sans(13.5)).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            if let needs = update.needs, !needs.isEmpty {
                Text(needs).font(.sans(13)).foregroundStyle(Palette.warn)
            }
            HStack(spacing: 14) {
                if let n = update.filesChanged, n > 0 { Label("\(n) file\(n == 1 ? "" : "s")", systemImage: "doc").font(.sans(12)).foregroundStyle(Palette.faint) }
                if let c = update.costUsd { Text(Fmt.usd(c)).font(.sans(12)).foregroundStyle(Palette.faint) }
                Spacer()
                if current?.resolved != true {
                    Button { Task { try? await app.backend?.resolveThread(update.threadId, resolved: true); await chat.loadExtras() } } label: {
                        Label("Resolve", systemImage: "checkmark").font(.sans(13))
                    }.buttonStyle(.plain).foregroundStyle(Palette.text)
                }
                Button { app.openChat(update.threadId) } label: {
                    Label("Open thread", systemImage: "arrow.up.forward.square").font(.sans(13))
                }.buttonStyle(.plain).foregroundStyle(Palette.muted)
            }
        }
    }
}

/// Lays children out in rows, wrapping like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
