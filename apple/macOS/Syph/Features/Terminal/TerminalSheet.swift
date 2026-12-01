import SwiftUI
import AppKit

/// Every command Syph ran in this chat (zsh on the Mac), with its output, live while it runs, and Stop.
struct TerminalSheet: View {
    @Environment(MacModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var chatId: String
    @State private var state: TerminalState?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Terminal").font(.serif(28))
                if let s = state {
                    Text(s.shell).font(.mono(12)).foregroundStyle(Palette.faint)
                    if s.session {
                        Button("End session approvals") { Task { try? await app.backend?.endTerminalSession(chatId); await load() } }
                            .buttonStyle(.syph(.ghost, small: true))
                            .help("Commands in this chat were allowed for the session; ask again from now on.")
                    }
                }
                Spacer()
                IconButton(system: "xmark", help: "Close") { dismiss() }
            }
            if let error { InlineError(text: error) { self.error = nil } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if state?.entries.isEmpty ?? true {
                        Text("No commands yet. When Syph runs one in this chat, it shows here with its output.").font(.sans(13)).foregroundStyle(Palette.faint)
                    }
                    ForEach((state?.entries ?? []).reversed()) { e in TerminalEntryView(entry: e) { stop(e) } }
                }
            }
        }
        .padding(24)
        .frame(width: 760, height: 560)
        .background(Palette.bg)
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(state?.entries.contains { $0.status == "running" } == true ? 1 : 4))
            }
        }
    }

    private func load() async {
        do { state = try await app.backend?.terminal(chatId) } catch { self.error = error.localizedDescription }
    }

    private func stop(_ e: TerminalEntry) {
        Task { try? await app.backend?.stopCommand(e.id); await load() }
    }
}

struct TerminalEntryView: View {
    var entry: TerminalEntry
    var stop: () -> Void
    @State private var open = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(color).font(.system(size: 12))
                Text((entry.shell == "powershell" ? "PS> " : entry.shell == "cmd" ? "cmd> " : "$ ") + entry.command)
                    .font(.mono(12.5)).foregroundStyle(Palette.text).lineLimit(open ? nil : 1).textSelection(.enabled)
                Spacer(minLength: 6)
                if entry.background == true { Tag(text: "background") }
                if entry.status == "running" {
                    Button("Stop", action: stop).buttonStyle(.syph(.danger, small: true))
                } else if let code = entry.exitCode {
                    Text("exit \(code.string ?? code.compact)").font(.mono(11)).foregroundStyle(Palette.faint)
                }
                IconButton(system: open ? "chevron.up" : "chevron.down", help: open ? "Fold" : "Unfold", size: 11) { open.toggle() }
            }
            Text(entry.cwd).font(.mono(11)).foregroundStyle(Palette.faint).lineLimit(1).truncationMode(.middle)
            if open && !entry.output.isEmpty {
                ScrollView {
                    Text(entry.output).font(.mono(11.5)).foregroundStyle(Palette.muted).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 260)
                .padding(10)
                .background(Palette.bg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.stroke))
    }

    private var icon: String {
        switch entry.status {
        case "running": return "circle.dotted"
        case "done": return "checkmark.circle"
        case "timeout": return "clock.badge.exclamationmark"
        case "stopped": return "stop.circle"
        default: return "xmark.circle"
        }
    }
    private var color: Color {
        switch entry.status {
        case "running": return Palette.accent
        case "done": return Palette.ok
        case "stopped": return Palette.muted
        default: return Palette.err
        }
    }
}
