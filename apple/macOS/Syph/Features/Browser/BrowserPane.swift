import SwiftUI
import AppKit
import WebKit

/// The browser beside the chat: an address bar, back/forward/reload, and the shared web view.
/// "Syph is using the browser" shows while the agent drives it.
struct BrowserPane: View {
    @Environment(MacModel.self) private var app
    @State private var address = ""
    @FocusState private var editing: Bool
    private var b: BrowserController { BrowserController.shared }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                IconButton(system: "chevron.left", help: "Back") { b.webView.goBack() }.disabled(!b.canGoBack)
                IconButton(system: "chevron.right", help: "Forward") { b.webView.goForward() }.disabled(!b.canGoForward)
                IconButton(system: b.loading ? "xmark" : "arrow.clockwise", help: b.loading ? "Stop" : "Reload") {
                    if b.loading { b.webView.stopLoading() } else { b.webView.reload() }
                }
                HStack(spacing: 6) {
                    Image(systemName: b.url.hasPrefix("https") ? "lock.fill" : "globe").font(.system(size: 11)).foregroundStyle(Palette.faint)
                    TextField("Search or enter an address", text: $address)
                        .textFieldStyle(.plain)
                        .font(.sans(12.5))
                        .focused($editing)
                        .onSubmit { b.userOpen(address); editing = false }
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                IconButton(system: "safari", help: "Open in your browser") {
                    if let u = URL(string: b.url), !b.url.isEmpty { NSWorkspace.shared.open(u) }
                }
                IconButton(system: "xmark", help: "Close the browser") {
                    b.visible = false
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            if b.agentActive {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text("Syph is using the browser").font(.sans(12)).foregroundStyle(Palette.muted)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Palette.accent.opacity(0.12))
            }
            Divider().overlay(Palette.stroke)
            ZStack {
                WebHost()
                if !b.open || b.url.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "globe").font(.system(size: 28)).foregroundStyle(Palette.faint)
                        Text("Open a page, or ask Syph to check one.").font(.sans(13)).foregroundStyle(Palette.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.bg)
                }
            }
            if !b.consoleErrors.isEmpty {
                DisclosureGroup {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(b.consoleErrors.enumerated()), id: \.offset) { _, e in
                                Text(e).font(.mono(11)).foregroundStyle(Palette.err).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .frame(maxHeight: 120)
                } label: {
                    Label("\(b.consoleErrors.count) console error\(b.consoleErrors.count == 1 ? "" : "s")", systemImage: "exclamationmark.triangle")
                        .font(.sans(12)).foregroundStyle(Palette.err)
                }
                .padding(10)
                .background(Palette.surface)
            }
        }
        .background(Palette.bg)
        .onAppear { address = b.url }
        .onChange(of: b.url) { _, u in if !editing { address = u } }
    }
}

/// Hosts the shared WKWebView while the pane is on screen; it goes back off screen when the pane closes.
private struct WebHost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        DispatchQueue.main.async { BrowserController.shared.host(in: v) }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        if BrowserController.shared.webView.superview === nsView { BrowserController.shared.host(in: nil) }
    }
}
