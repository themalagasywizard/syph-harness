import SwiftUI

/// Evolve: Syph's proposed changes to itself, measured on evals, accepted or rolled back by you
/// (ui/src/views/Evolve.tsx).
struct EvolveView: View {
    @Environment(MacModel.self) private var app
    @State private var items: [Proposal] = []
    @State private var evals = EvalsResponse(cases: [], history: [])
    @State private var jobs: [Job] = []
    @State private var filter = "pending"
    @State private var model: String?
    @State private var busy: String?
    @State private var error: String?

    var body: some View {
        let running = jobs.first { $0.status == "running" }
        let history = evals.history.filter { model == nil || $0.model == model }
        let latest = history.last
        let first = history.first
        let pending = items.filter { $0.status == "pending" }
        let shown = items.filter { filter == "pending" ? $0.status == "pending" : $0.status != "pending" }
        Page {
            PageHeader(title: "Evolve", subtitle: "Syph proposes changes to its own skills, memory, prompts and code. Each one is measured on evals, and nothing changes until you accept it.")
            HStack(spacing: 10) {
                Text("Improving").font(.sans(13)).foregroundStyle(Palette.faint)
                ModelMenu(model: $model)
                Spacer()
                Button { start { try await app.backend?.runEvals(model: model) } } label: { Label("Run evals", systemImage: "flask") }
                    .buttonStyle(.syphTonal).disabled(running != nil)
                Button { start { try await app.backend?.evolve(model: model) } } label: { Label("Improve now", systemImage: "sparkles") }
                    .buttonStyle(.syphPrimary).disabled(running != nil)
            }
            if let j = jobs.first { JobLog(job: j) }
            if let error { InlineError(text: error) { self.error = nil } }
            HStack(alignment: .top, spacing: 12) {
                StatCard(title: "Eval score" + (history.isEmpty ? "" : " · last \(min(history.count, 12)) runs")) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(latest.map { Fmt.pct($0.score) } ?? "—").font(.serif(36))
                        if let latest, let first, latest.id != first.id {
                            let d = Int(((latest.score - first.score) * 100).rounded())
                            Label("\(d >= 0 ? "+" : "")\(d) pts", systemImage: "chart.line.uptrend.xyaxis").font(.sans(12.5)).foregroundStyle(d >= 0 ? Palette.ok : Palette.err)
                        }
                    }
                    Spark(data: history.suffix(12).map(\.score))
                    if let latest { Text("Held-out \(Fmt.pct(latest.heldOutScore)) · \(Fmt.rel(latest.startedAt))").font(.sans(12)).foregroundStyle(Palette.faint) }
                }
                StatCard(title: "Eval cases") {
                    Text("\(evals.cases.count)").font(.serif(36))
                    Text("\(evals.cases.filter { $0.heldOut == true }.count) held out from the reflector").font(.sans(12)).foregroundStyle(Palette.faint)
                }
                StatCard(title: "Changes accepted") {
                    Text("\(items.filter { $0.status == "accepted" }.count)").font(.serif(36))
                    Text("\(items.filter { $0.status == "rolled_back" }.count) rolled back · today \(Fmt.usd(app.state?.spend.evolve ?? 0)) spent on evolve").font(.sans(12)).foregroundStyle(Palette.faint)
                }
            }
            Tabs(items: [("pending", "Waiting for you (\(pending.count))"), ("history", "History (\(items.count - pending.count))")], selection: $filter)
            if shown.isEmpty {
                Text(filter == "pending" ? "Nothing waiting. Rate answers in chat, then press Improve now." : "No decisions yet.")
                    .font(.sans(13.5)).foregroundStyle(Palette.faint)
            }
            ForEach(shown) { p in ProposalCard(p: p, busy: busy == p.id, measuring: running != nil) { decide(p.id, $0) } }
        }
        .task(id: app.tick) { await load() }
        .task {
            // Follow a running job's log.
            while !Task.isCancelled {
                let was = jobs.first?.status
                if let j = try? await app.backend?.jobs() {
                    jobs = j.sorted { $0.startedAt > $1.startedAt }
                    if was == "running" && jobs.first?.status != "running" { await load() }
                }
                try? await Task.sleep(for: .seconds(jobs.first?.status == "running" ? 1.5 : 6))
            }
        }
        .onAppear { if model == nil { model = app.state?.config.defaults.chatModel } }
    }

    private func load() async {
        guard let b = app.backend else { return }
        if let p = try? await b.proposals() { items = p }
        if let e = try? await b.evals() { evals = e }
    }

    private func start(_ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                try await work()
                if let j = try? await app.backend?.jobs() { jobs = j.sorted { $0.startedAt > $1.startedAt } }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func decide(_ id: String, _ decision: String) {
        busy = id
        Task {
            do { try await app.backend?.decide(id, decision: decision, model: model) } catch { self.error = error.localizedDescription }
            busy = nil
            await load()
            await app.refresh()
        }
    }
}

private struct StatCard<Content: View>: View {
    var title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        Panel {
            Text(title).font(.sans(12.5)).foregroundStyle(Palette.faint)
            content()
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// The eval score trend.
private struct Spark: View {
    var data: [Double]
    var body: some View {
        if data.count < 2 {
            Text("Run evals twice to see a trend.").font(.sans(12)).foregroundStyle(Palette.faint).frame(height: 48)
        } else {
            GeometryReader { g in
                let lo = (data.min() ?? 0) - 0.02, hi = (data.max() ?? 1) + 0.02
                let pts = data.enumerated().map { i, v in
                    CGPoint(x: g.size.width * CGFloat(i) / CGFloat(data.count - 1), y: g.size.height - CGFloat((v - lo) / max(hi - lo, 0.0001)) * g.size.height)
                }
                ZStack {
                    Path { p in
                        p.addLines(pts)
                        p.addLine(to: CGPoint(x: g.size.width, y: g.size.height))
                        p.addLine(to: CGPoint(x: 0, y: g.size.height))
                        p.closeSubpath()
                    }
                    .fill(Palette.accent.opacity(0.08))
                    Path { p in p.addLines(pts) }.stroke(Palette.accent, lineWidth: 1.5)
                }
            }
            .frame(height: 48)
            .accessibilityLabel("Eval score trend")
        }
    }
}

private struct JobLog: View {
    var job: Job
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StatusDot(status: job.status == "running" ? "running" : job.status == "done" ? "ok" : "error", pulse: job.status == "running")
                Text(job.title).font(.sans(13.5, weight: .medium))
                Spacer()
                Text(job.status == "running" ? "Running…" : job.status == "done" ? "Done" : "Failed").font(.sans(12)).foregroundStyle(Palette.faint)
            }
            Text(job.log.suffix(14).joined(separator: "\n").isEmpty ? "Starting…" : job.log.suffix(14).joined(separator: "\n"))
                .font(.mono(11.5)).foregroundStyle(Palette.muted).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10).background(Palette.surface2, in: RoundedRectangle(cornerRadius: 9))
        }
        .padding(14)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.stroke))
    }
}

private struct ProposalCard: View {
    var p: Proposal
    var busy: Bool
    var measuring: Bool
    var decide: (String) -> Void

    var body: some View {
        Panel {
            HStack(spacing: 8) {
                Tag(text: p.kind)
                Text(p.title).font(.sans(14, weight: .semibold)).lineLimit(1)
                if p.status != "pending" {
                    Tag(text: p.status.replacingOccurrences(of: "_", with: " "), color: p.status == "accepted" ? Palette.ok : p.status == "rejected" ? Palette.faint : Palette.warn)
                }
                Spacer()
                Text("\(p.source == "reflector" ? "Reflector" : p.source == "agent" ? "From a chat" : "You") · \(Fmt.rel(p.createdAt))")
                    .font(.sans(12)).foregroundStyle(Palette.faint)
            }
            Text(p.reason).font(.sans(13.5)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            DiffView(text: p.diff)
            if let notes = p.gate?.notes, !notes.isEmpty { Text(notes.joined(separator: " ")).font(.sans(12)).foregroundStyle(Palette.faint) }
            HStack(spacing: 8) {
                gateLine
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if p.status == "pending" {
                    if p.gate == nil && p.kind != "ui" {
                        Button { decide("gate") } label: { Label("Measure", systemImage: "gauge.with.needle") }.buttonStyle(.syph(.ghost, small: true)).disabled(measuring || busy)
                    }
                    Button { decide("reject") } label: { Label("Reject", systemImage: "xmark") }.buttonStyle(.syph(.ghost, small: true)).disabled(busy)
                    Button { decide("accept") } label: { Label("Accept", systemImage: "checkmark") }.buttonStyle(.syph(.primary, small: true)).disabled(busy)
                }
                if p.status == "accepted" {
                    Button { decide("rollback") } label: { Label("Roll back", systemImage: "arrow.uturn.backward") }.buttonStyle(.syph(.ghost, small: true)).disabled(busy)
                }
            }
        }
    }

    static func gateText(_ g: GateResult) -> String {
        let d = (g.delta * 1000).rounded() / 10
        var text = "\(Fmt.pct(g.baseline)) → \(Fmt.pct(g.candidate)) (\(d >= 0 ? "+" : "")\(d.formatted()) pts)"
        if !g.regressions.isEmpty { text += ", \(g.regressions.count) regressed" }
        if !g.passed { text += " · did not pass" }
        return text
    }

    @ViewBuilder private var gateLine: some View {
        if let g = p.gate {
            Label(Self.gateText(g), systemImage: "chart.line.uptrend.xyaxis").font(.sans(12.5)).foregroundStyle(g.passed ? Palette.ok : Palette.err)
                .help(g.notes.joined(separator: " "))
        } else {
            Text("Not measured yet").font(.sans(12.5)).foregroundStyle(Palette.faint)
        }
    }
}

/// A unified diff, with added and removed lines tinted.
struct DiffView: View {
    var text: String
    var body: some View {
        let lines = text.components(separatedBy: "\n").filter { l in
            !(l.hasPrefix("---") || l.hasPrefix("+++") || l.hasPrefix("Index:") || (!l.isEmpty && l.allSatisfy { $0 == "=" }))
        }
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.prefix(400).enumerated()), id: \.offset) { _, l in
                    Text(l.isEmpty ? " " : l)
                        .font(.mono(11.5))
                        .foregroundStyle(l.hasPrefix("@@") ? Palette.accent : Palette.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .background(l.hasPrefix("+") ? Palette.addBg : l.hasPrefix("-") ? Palette.delBg : .clear)
                }
            }
            .padding(.vertical, 8)
            .textSelection(.enabled)
        }
        .frame(maxHeight: 360)
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
