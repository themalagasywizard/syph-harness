import SwiftUI
import AppKit
import Carbon.HIToolbox

/// Quick Ask: ⌥Space from anywhere opens a small floating box. Type, press Return, and the question
/// goes to a new chat in Syph's window. Esc closes it. Turned off in Settings › This Mac.
@MainActor
final class QuickAsk {
    static let shared = QuickAsk()
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var panel: NSPanel?

    var enabled: Bool { UserDefaults.standard.object(forKey: "syph.quickAsk") as? Bool ?? true }

    /// (Re)register ⌥Space, or drop it when Quick Ask is off.
    func registerHotKey() {
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        guard enabled, ProcessInfo.processInfo.environment["SYPH_SNAPSHOTS"] == nil else { return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { QuickAsk.shared.toggle() } }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x5359_5048), id: 1) // "SYPH"
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), id, GetApplicationEventTarget(), 0, &hotKey)
    }

    func toggle() {
        if let panel, panel.isVisible { close(); return }
        show()
    }

    func show(text: String = "") {
        let p = panel ?? makePanel()
        panel = p
        p.contentView = NSHostingView(rootView: QuickAskView(initial: text, submit: { [weak self] t in self?.submit(t) }, cancel: { [weak self] in self?.close() })
            .environment(MacModel.shared))
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: f.midX - p.frame.width / 2, y: f.minY + f.height * 0.68))
        }
        NSApp.activate()
        p.makeKeyAndOrderFront(nil)
    }

    func close() { panel?.orderOut(nil) }

    private func submit(_ text: String) {
        close()
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let app = MacModel.shared
        Task {
            await app.start()
            app.newChat(draft: t, send: true)
            app.showMainWindow()
        }
    }

    private func makePanel() -> NSPanel {
        let p = QuickAskPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 64), styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = true
        p.isReleasedWhenClosed = false
        p.backgroundColor = .clear
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true
        return p
    }
}

private final class QuickAskPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

private struct QuickAskView: View {
    var initial: String
    var submit: (String) -> Void
    var cancel: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            SyphMark(size: 22, color: Palette.text)
            TextField("Ask Syph…", text: $text)
                .textFieldStyle(.plain)
                .font(.sans(20))
                .focused($focused)
                .onSubmit { submit(text) }
                .onExitCommand { cancel() }
            Text("↩").font(.sans(13)).foregroundStyle(Palette.faint)
        }
        .padding(.horizontal, 18)
        .frame(width: 640, height: 64)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke))
        .onAppear {
            text = initial
            focused = true
        }
    }
}
