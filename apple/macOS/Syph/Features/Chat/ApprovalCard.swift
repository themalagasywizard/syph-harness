import SwiftUI

/// Syph wants to run something that asks first: what it is, and Allow / Deny / Always allow.
/// The same request shows as a notification with Allow and Deny when Syph isn't in front (Notifier).
struct ApprovalCard: View {
    @Environment(ChatModel.self) private var chat
    var approval: PendingApproval

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised").foregroundStyle(Palette.warn)
                Text("Syph wants to use \(Self.toolName(approval.tool))").font(.sans(14, weight: .medium))
            }
            if let cmd = approval.args?["command"]?.string {
                Text(cmd).font(.mono(12.5)).foregroundStyle(Palette.text).textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.bg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                if let cwd = approval.args?["cwd"]?.string { Text("in \(cwd)").font(.mono(11.5)).foregroundStyle(Palette.faint) }
            } else if let args = approval.args {
                Text(args.pretty).font(.mono(12)).foregroundStyle(Palette.muted).lineLimit(8).textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.bg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            HStack(spacing: 8) {
                Button("Allow") { chat.answer(true) }.buttonStyle(.syph(.primary, small: true)).keyboardShortcut(.return, modifiers: [.command])
                Button("Deny") { chat.answer(false) }.buttonStyle(.syph(.tonal, small: true)).keyboardShortcut(.escape, modifiers: [])
                Button { chat.allowAlways() } label: { Label("Always allow", systemImage: "touchid") }
                    .buttonStyle(.syph(.ghost, small: true))
                    .help("Run \(Self.toolName(approval.tool)) without asking from now on. Asks for Touch ID or your password.")
                Spacer()
                Text("⌘↩ allow · esc deny").font(.sans(11)).foregroundStyle(Palette.faint)
            }
        }
        .padding(14)
        .background(Palette.warn.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.warn.opacity(0.35)))
    }

    static func toolName(_ t: String) -> String {
        switch t {
        case "shell": return "the terminal"
        case "write_file": return "write a file"
        case "edit_file": return "edit a file"
        case "delete_file": return "delete a file"
        default: return t.replacingOccurrences(of: "_", with: " ")
        }
    }
}
