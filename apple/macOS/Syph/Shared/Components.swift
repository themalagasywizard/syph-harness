import SwiftUI
import AppKit

// Small pieces shared by the Mac screens, styled like the Windows app (ui/src/styles.css): flat
// near-black surfaces, hairline borders, Geist text and Instrument Serif page titles.

/// A square icon button (the Windows `icon-btn`).
struct IconButton: View {
    var system: String
    var help: String
    var size: CGFloat = 13
    var active = false
    var action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(active ? Palette.text : enabled ? (hover ? Palette.text : Palette.muted) : Palette.faint)
                .frame(width: 28, height: 28)
                .background((hover || active) && enabled ? Palette.surface2 : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A rounded "pill" button with an icon and a label (the chat header's Project, Browser, Ask first…).
struct Pill: View {
    var system: String
    var title: String
    var active = false
    var tint: Color? = nil
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: system).font(.system(size: 12, weight: .medium))
                Text(title).font(.sans(13)).lineLimit(1)
            }
            .foregroundStyle(tint ?? (active || hover ? Palette.text : Palette.muted))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(active ? Palette.surface3 : hover ? Palette.surface2 : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// The big serif title at the top of a page, a line under it, and its buttons on the right.
struct PageHeader<Trailing: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.serif(40)).foregroundStyle(Palette.text)
                if let subtitle {
                    Text(subtitle).font(.sans(14)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 720, alignment: .leading)
                }
            }
            Spacer(minLength: 12)
            trailing().padding(.top, 10)
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A page: scrolls, with the Windows app's margins.
struct Page<Content: View>: View {
    var maxWidth: CGFloat = 1100
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content() }
                .padding(.horizontal, 32)
                .padding(.top, 28)
                .padding(.bottom, 40)
                .frame(maxWidth: maxWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .background(Palette.bg)
    }
}

/// A flat card: the surface colour with a hairline border.
struct Panel<Content: View>: View {
    var padding: CGFloat = 16
    var radius: CGFloat = 14
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.stroke))
    }
}

/// The Windows app's buttons: primary (light on dark), tonal and ghost.
struct SyphButtonStyle: ButtonStyle {
    enum Kind { case primary, tonal, ghost, danger }
    var kind: Kind = .tonal
    var small = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.sans(small ? 12.5 : 13.5, weight: .medium))
            .foregroundStyle(fg)
            .padding(.horizontal, small ? 11 : 16)
            .frame(height: small ? 28 : 36)
            .background(bg.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
            .overlay(Capsule().strokeBorder(kind == .ghost ? Palette.stroke : .clear))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
    private var fg: Color {
        switch kind {
        case .primary: return Palette.primaryInk
        case .danger: return Palette.err
        default: return Palette.text
        }
    }
    private var bg: Color {
        switch kind {
        case .primary: return Palette.primary
        case .tonal: return Palette.surface3
        case .ghost: return .clear
        case .danger: return Palette.err.opacity(0.12)
        }
    }
}

extension ButtonStyle where Self == SyphButtonStyle {
    static var syphPrimary: SyphButtonStyle { SyphButtonStyle(kind: .primary) }
    static var syphTonal: SyphButtonStyle { SyphButtonStyle(kind: .tonal) }
    static var syphGhost: SyphButtonStyle { SyphButtonStyle(kind: .ghost) }
    static var syphDanger: SyphButtonStyle { SyphButtonStyle(kind: .danger) }
    static func syph(_ kind: SyphButtonStyle.Kind, small: Bool = false) -> SyphButtonStyle { SyphButtonStyle(kind: kind, small: small) }
}

/// A text field styled like the Windows `.input`.
struct FieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.sans(13.5))
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.stroke))
    }
}

extension View {
    func syphField() -> some View { modifier(FieldStyle()) }
}

/// A multi-line text box with a placeholder.
struct TextArea: View {
    var placeholder: String
    @Binding var text: String
    var minHeight: CGFloat = 90
    var mono = false
    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder).font(mono ? .mono(12.5) : .sans(13.5)).foregroundStyle(Palette.faint)
                    .padding(.horizontal, 13).padding(.vertical, 10)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $text)
                .font(mono ? .mono(12.5) : .sans(13.5))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .frame(minHeight: minHeight)
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.stroke))
    }
}

/// A labelled form row.
struct Field<Content: View>: View {
    var label: String
    var hint: String? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.sans(12.5, weight: .medium)).foregroundStyle(Palette.muted)
            content()
            if let hint { Text(hint).font(.sans(12)).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// The small grey uppercase label above a group (the Windows `.section-label`).
struct SectionLabel: View {
    var text: String
    var body: some View {
        Text(text).font(.sans(12, weight: .medium)).foregroundStyle(Palette.faint)
    }
}

/// A count badge (Evolve's pending proposals).
struct CountBadge: View {
    var count: Int
    var body: some View {
        Text("\(count)").font(.sans(11, weight: .semibold)).foregroundStyle(Palette.text)
            .padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18)
            .background(Palette.surface3, in: Capsule())
    }
}

/// A thread or task state, as a coloured dot and words.
struct StateBadge: View {
    var state: String?
    var body: some View {
        let (text, color) = Self.describe(state)
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.sans(12)).foregroundStyle(color)
        }
    }
    static func describe(_ s: String?) -> (String, Color) {
        switch s {
        case "working", "running": return ("Working", Palette.accent)
        case "review_ready": return ("Ready for review", Palette.ok)
        case "blocked", "waiting": return ("Needs you", Palette.warn)
        case "done": return ("Done", Palette.muted)
        case "failed", "error": return ("Failed", Palette.err)
        case "stopped": return ("Stopped", Palette.muted)
        default: return (s?.replacingOccurrences(of: "_", with: " ").capitalized ?? "Idle", Palette.faint)
        }
    }
}

/// An error line that can be dismissed.
struct InlineError: View {
    var text: String
    var dismiss: (() -> Void)?
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.err).font(.system(size: 12))
            Text(text).font(.sans(13)).foregroundStyle(Palette.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let dismiss { IconButton(system: "xmark", help: "Dismiss", size: 10, action: dismiss) }
        }
        .padding(10)
        .background(Palette.err.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.err.opacity(0.25)))
    }
}

/// A note in the muted banner style (the Windows `.banner`).
struct Banner<Trailing: View>: View {
    var system: String
    var text: String
    var tint: Color = Palette.muted
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: system).foregroundStyle(tint).font(.system(size: 13))
            Text(text).font(.sans(13)).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.stroke))
    }
}

extension Banner where Trailing == EmptyView {
    init(system: String, text: String, tint: Color = Palette.muted) {
        self.init(system: system, text: text, tint: tint) { EmptyView() }
    }
}

/// Runs async work from a button and shows its error.
@MainActor
func attempt(_ app: MacModel, _ work: @escaping @MainActor () async throws -> Void) {
    Task { @MainActor in
        do { try await work() } catch { app.error = error.localizedDescription }
    }
}

extension Color {
    /// A project's colour, or the faint grey.
    static func project(_ hex: String?) -> Color { hex.map { Color(hex: $0) } ?? Palette.faint }
}

extension RemoteBackend {
    /// A route the kit has no typed call for (or whose answer the kit's call drops): JSON in, JSON out.
    func json<T: Decodable>(_ method: String, _ path: String, _ body: JSONValue? = nil, as: T.Type = T.self) async throws -> T {
        let data = try await raw(method, path, body: try body.map { try JSONEncoder().encode($0) })
        return try JSONDecoder().decode(T.self, from: data)
    }
}

/// What a change on the Skills page answers with: the proposal that made it (Undo rolls it back).
struct ProposalRef: Decodable, Hashable { var id: String; var title: String? }

/// An on/off switch styled small.
struct SmallToggle: View {
    var label: String
    @Binding var on: Bool
    var body: some View {
        Toggle(label, isOn: $on).toggleStyle(.switch).controlSize(.small).labelsHidden().help(label)
    }
}

/// A segmented tab bar like the Windows `.tabs`.
struct Tabs: View {
    var items: [(String, String)]
    @Binding var selection: String
    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.0) { item in
                Button { selection = item.0 } label: {
                    Text(item.1).font(.sans(13.5, weight: selection == item.0 ? .medium : .regular))
                        .foregroundStyle(selection == item.0 ? Palette.text : Palette.muted)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(selection == item.0 ? Palette.surface3 : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
