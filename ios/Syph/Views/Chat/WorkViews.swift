import SwiftUI
import UIKit

// How a run's work shows in the chat: one live line while it works, one quiet row once it's done
// (tap either for the full plan and tool timeline), so the answer itself comes first.

extension Turn {
    /// The tool calls the chat counts as steps: the plan and the question have their own cards.
    var workCalls: [ToolCallView] { (toolCalls ?? []).filter { $0.name != "update_plan" && $0.name != "ask_user" } }
    var hasWork: Bool { !workCalls.isEmpty || !(plan ?? []).isEmpty || !(steering ?? []).isEmpty }
}

/// "Reading report.pdf…  ·  3 steps  0:12", under the living mark while a run works.
struct LiveStatusLine: View {
    var turn: Turn
    var waiting: Bool
    var startedAt: Date?
    var mark: AnyView
    var onOpen: () -> Void

    private var status: String {
        if waiting { return "Waiting for you" }
        if let r = turn.toolCalls?.last(where: { $0.ok == nil }), r.name != "update_plan" { return ToolWords.doing(r) }
        if let step = turn.plan?.first(where: { $0.status == "in_progress" }) { return step.text }
        return turn.content.isEmpty ? "Thinking" : "Writing"
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                mark
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(.smooth, value: status)
                Spacer(minLength: 6)
                let n = turn.workCalls.count
                if n > 0 { Text("\(n) step\(n == 1 ? "" : "s")").font(.caption.monospacedDigit()).foregroundStyle(Palette.faint) }
                if let startedAt {
                    TimelineView(.periodic(from: .now, by: 1)) { tl in Text(Fmt.duration(tl.date.timeIntervalSince(startedAt))) }
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(Palette.faint)
                        .fixedSize()
                }
            }
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!turn.hasWork)
        .accessibilityLabel("\(status). Show the steps")
    }
}

/// "Worked 1 m 12 s · 9 steps ›" above a finished answer.
struct WorkSummaryRow: View {
    var turn: Turn
    var duration: TimeInterval?
    var settle = false
    var onOpen: () -> Void

    private var failed: Int { turn.workCalls.filter { $0.ok == false }.count }

    private var text: String {
        let n = turn.workCalls.count
        var parts = [duration.map { "Worked \(Fmt.duration($0))" } ?? "Worked"]
        if n > 0 { parts.append("\(n) step\(n == 1 ? "" : "s")") }
        else if let p = turn.plan, !p.isEmpty { parts.append("\(p.filter { $0.status == "done" }.count) of \(p.count) planned") }
        if failed > 0 { parts.append("\(failed) failed") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button { Haptic.tap(); onOpen() } label: {
            HStack(spacing: 8) {
                if settle { LivingMark(size: 18, mode: .idle, birth: false, color: Palette.muted, glow: false, settle: true) }
                else {
                    Image(systemName: failed > 0 ? "exclamationmark.circle" : "checkmark.circle")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(failed > 0 ? Palette.warn : Palette.faint)
                }
                Text(text).font(.footnote.weight(.medium)).foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1)
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(Palette.faint)
            }
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(text). Show the steps")
    }
}

/// The full story of a run: its plan, every tool call (tap one for its output) and what you said mid-run.
struct WorkSheet: View {
    @Environment(\.dismiss) private var dismiss
    var turn: Turn
    var streaming: Bool
    var duration: TimeInterval?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let plan = turn.plan, !plan.isEmpty { PlanChecklist(steps: plan, streaming: streaming) }
                    let calls = turn.workCalls
                    if !calls.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Steps").sectionLabel()
                            VStack(spacing: 0) {
                                ForEach(Array(calls.enumerated()), id: \.element.id) { i, c in
                                    ToolCallRow(call: c, step: i + 1, last: i == calls.count - 1)
                                }
                            }
                            .padding(10)
                            .background(Palette.surface2.opacity(0.75), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.stroke))
                        }
                    }
                    if let s = turn.steering, !s.isEmpty { SteeringList(items: s) }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Palette.bg)
            .navigationTitle(streaming ? "Working" : duration.map { "Worked \(Fmt.duration($0))" } ?? "Steps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Plain words for what a tool is doing, for the live line.
enum ToolWords {
    static func doing(_ c: ToolCallView) -> String {
        let target = c.args?.inlineSummary ?? ""
        let short = target.count > 40 ? String(target.prefix(40)) + "…" : target
        switch c.name {
        case "read_file": return short.isEmpty ? "Reading a file" : "Reading \(short)"
        case "write_file": return short.isEmpty ? "Writing a file" : "Writing \(short)"
        case "edit_file": return short.isEmpty ? "Editing a file" : "Editing \(short)"
        case "list_files": return "Looking through files"
        case "shell": return "Running a command"
        case "web_search": return short.isEmpty ? "Searching the web" : "Searching for \(short)"
        case "web_fetch", "fetch_url": return "Reading a web page"
        default: return "Running \(c.name.replacingOccurrences(of: "_", with: " "))"
        }
    }
}

/// Long-press "Select text": the answer in a text view where any part can be selected.
struct SelectTextSheet: View {
    @Environment(\.dismiss) private var dismiss
    var text: String
    var body: some View {
        NavigationStack {
            SelectableText(text: text)
                .background(Palette.bg)
                .navigationTitle("Select text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct SelectableText: UIViewRepresentable {
    var text: String
    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.isSelectable = true
        v.backgroundColor = .clear
        v.font = .preferredFont(forTextStyle: .body)
        v.adjustsFontForContentSizeCategory = true
        v.textColor = UIColor(Palette.text)
        v.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 32, right: 16)
        return v
    }
    func updateUIView(_ v: UITextView, context: Context) { if v.text != text { v.text = text } }
}
