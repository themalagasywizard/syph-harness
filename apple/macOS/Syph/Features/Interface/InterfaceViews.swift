import SwiftUI
import AppKit
import WebKit

/// Buttons Syph added to one place in the app.
struct SlotButtons: View {
    enum Style { case pill, chip, nav }
    @Environment(MacModel.self) private var app
    var slot: String
    var context: SlotContext
    var style: Style

    var body: some View {
        let buttons = app.interface.buttons(in: slot, ctx: context)
        if !buttons.isEmpty {
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                HStack(spacing: 6) {
                    ForEach(buttons) { b in
                        let label = app.interface.liveText(b.el, now: tl.date) ?? b.el.label
                        let icon = InterfaceIcons.symbol(b.el.icon)
                        switch style {
                        case .pill:
                            Pill(system: icon, title: label) { app.interface.run(b.ext, b.el, ctx: context, app: app) }
                                .help(b.el.tooltip ?? "\(b.el.label) (added by Syph)")
                        case .chip:
                            Button { app.interface.run(b.ext, b.el, ctx: context, app: app) } label: {
                                Label(label, systemImage: icon).font(.sans(13.5)).foregroundStyle(Palette.muted)
                                    .padding(.horizontal, 14).frame(height: 34)
                                    .overlay(Capsule().strokeBorder(Palette.stroke)).contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(b.el.tooltip ?? b.el.label)
                        case .nav:
                            NavRow(system: icon, title: label, active: false) { app.interface.run(b.ext, b.el, ctx: context, app: app) }
                                .help(b.el.tooltip ?? b.el.label)
                        }
                    }
                }
            }
        }
    }
}

/// The step a button is waiting on: a list to pick from, a form, or a clone in progress.
struct InterfaceModalHost: ViewModifier {
    @Environment(MacModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var ui = app.interface
        content.sheet(item: $ui.modal) { m in
            Group {
                switch m {
                case .picker(let ext, let el, let step, let title, let label, let detail, let empty, let then, let vars, let ctx):
                    PickerStep(ext: ext, el: el, step: step, title: title, label: label, detail: detail, empty: empty, then: then, vars: vars, ctx: ctx)
                case .form(let ext, let el, let step, let title, let fields, let submit, let then, let vars, let ctx):
                    FormStep(ext: ext, el: el, step: step, title: title, fields: fields, submit: submit, then: then, vars: vars, ctx: ctx)
                case .busy(let text, let error, let done, let path):
                    VStack(alignment: .leading, spacing: 14) {
                        if let done { Text(done).font(.sans(16, weight: .semibold)) } else {
                            HStack(spacing: 10) { if error == nil { ProgressView().controlSize(.small) }; Text(text).font(.sans(15, weight: .medium)) }
                        }
                        if let path { Text("Saved at \(path)").font(.mono(12)).foregroundStyle(Palette.muted).textSelection(.enabled) }
                        if let error { InlineError(text: error) }
                        if error != nil || done != nil {
                            HStack { Spacer(); Button("OK") { app.interface.modal = nil }.buttonStyle(.syphPrimary) }
                        }
                    }
                    .padding(24).frame(width: 460)
                }
            }
            .environment(app)
            .background(Palette.bg)
        }
    }
}

private struct PickerStep: View {
    @Environment(MacModel.self) private var app
    var ext: String; var el: UiElement; var step: Int; var title: String; var label: String; var detail: String?; var empty: String?
    var then: UiAction?; var vars: [String: String]; var ctx: SlotContextBox
    @State private var items: [[String: JSONValue]]?
    @State private var error: String?
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text(title).font(.sans(16, weight: .semibold)); Spacer(); IconButton(system: "xmark", help: "Close") { app.interface.modal = nil } }
            TextField("Search", text: $query).syphField()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let error { InlineError(text: error) }
                    if items == nil && error == nil { ProgressView().padding() }
                    let rows = shown
                    if items != nil && rows.isEmpty { Text(query.isEmpty ? (empty ?? "Nothing to show.") : "Nothing matches.").font(.sans(13)).foregroundStyle(Palette.faint).padding() }
                    ForEach(Array(rows.prefix(300).enumerated()), id: \.offset) { _, r in
                        Button {
                            var next = vars
                            for (k, v) in r.item { next[k] = InterfaceModel.text(of: v) }
                            app.interface.exec(ext, el, then, step: step + 1, vars: next, ctx: ctx, app: app)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.label.isEmpty ? "(untitled)" : r.label).font(.sans(13.5, weight: .medium)).foregroundStyle(Palette.text)
                                if !r.detail.isEmpty { Text(r.detail).font(.sans(12)).foregroundStyle(Palette.muted).lineLimit(1) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 360)
            Text("Added by Syph: \(el.label)").font(.sans(11.5)).foregroundStyle(Palette.faint)
        }
        .padding(20)
        .frame(width: 520)
        .task {
            do { items = try await app.interface.source(ext: ext, el: el, step: step, vars: vars, projectId: ctx.value.projectId, app: app) }
            catch { self.error = error.localizedDescription }
        }
    }

    private var shown: [(item: [String: JSONValue], label: String, detail: String)] {
        (items ?? []).map { it in
            let strings = it.mapValues { InterfaceModel.text(of: $0) }
            return (it, InterfaceModel.fill(label, strings), detail.map { InterfaceModel.fill($0, strings) } ?? "")
        }
        .filter { query.isEmpty || "\($0.label) \($0.detail)".localizedCaseInsensitiveContains(query) }
    }
}

private struct FormStep: View {
    @Environment(MacModel.self) private var app
    var ext: String; var el: UiElement; var step: Int; var title: String; var fields: [UiAction.FormField]; var submit: String?
    var then: UiAction?; var vars: [String: String]; var ctx: SlotContextBox
    @State private var values: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.sans(16, weight: .semibold))
            ForEach(fields, id: \.key) { f in
                Field(label: f.label + (f.required == true ? "" : " (optional)")) {
                    if f.multiline == true {
                        TextArea(placeholder: f.placeholder ?? "", text: binding(f.key))
                    } else {
                        TextField(f.placeholder ?? "", text: binding(f.key)).syphField()
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { app.interface.modal = nil }.buttonStyle(.syphGhost)
                Button(submit ?? "Continue") {
                    var next = vars
                    for (k, v) in values { next[k] = v }
                    app.interface.exec(ext, el, then, step: step + 1, vars: next, ctx: ctx, app: app)
                }
                .buttonStyle(.syphPrimary)
                .disabled(fields.contains { $0.required == true && (values[$0.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty })
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 480)
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
    }
}

/// A page Syph added to the sidebar: its HTML in a sandboxed web view. It can only suggest a message
/// (postMessage {syph: "draft", text}) and keep live values ({syph: "ext-state", key, value}).
struct InterfacePage: View {
    @Environment(MacModel.self) private var app
    var ext: String
    var id: String

    var body: some View {
        VStack(spacing: 0) {
            if app.interface.safe {
                EmptyState(icon: "shield", title: "Safe mode is on", message: "Pages Syph added are hidden. Turn safe mode off in Settings → Interface.")
                    .frame(maxHeight: .infinity)
            } else if let page = app.interface.page(ext: ext, id: id) {
                PageWebView(html: page.html ?? "", live: app.interface.live) { msg in
                    guard let syph = msg["syph"] as? String else { return }
                    if syph == "draft", let text = msg["text"] as? String { app.newChat(draft: String(text.prefix(4000))) }
                    if syph == "ext-state", let key = msg["key"] as? String, let value = msg["value"] as? [String: Any],
                       let data = try? JSONSerialization.data(withJSONObject: value),
                       let v = try? JSONDecoder().decode([String: JSONValue].self, from: data) {
                        app.interface.setLive(key, v)
                    }
                }
                .navigationTitle(page.label)
                .navigationSubtitle("Added by Syph")
            } else {
                EmptyState(icon: "questionmark.square.dashed", title: "This page is gone", message: "It was removed or switched off.")
                    .frame(maxHeight: .infinity)
            }
        }
        .background(Palette.bg)
    }
}

private struct PageWebView: NSViewRepresentable {
    var html: String
    var live: [String: [String: JSONValue]]
    var onMessage: ([String: Any]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let ucc = WKUserContentController()
        // In Windows the page is an iframe and posts to its parent; here parent is the page itself, so relay those.
        ucc.addUserScript(WKUserScript(source: """
        window.addEventListener('message', (e) => {
          const d = e.data;
          if (d && typeof d === 'object' && (d.syph === 'draft' || d.syph === 'ext-state')) window.webkit.messageHandlers.syph.postMessage(d);
        });
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.add(context.coordinator, name: "syph")
        config.userContentController = ucc
        let v = WKWebView(frame: .zero, configuration: config)
        v.navigationDelegate = context.coordinator
        v.loadHTMLString(html, baseURL: nil)
        return v
    }

    func updateNSView(_ v: WKWebView, context: Context) { context.coordinator.parent = self }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: PageWebView
        init(_ p: PageWebView) { parent = p }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            if let d = message.body as? [String: Any] { parent.onMessage(d) }
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let data = try? JSONEncoder().encode(parent.live), let json = String(data: data, encoding: .utf8) else { return }
            webView.evaluateJavaScript("window.postMessage({ syph: 'ext-state', values: \(json) }, '*')")
        }
        /// The page stays put: links open in the default browser.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .other || action.request.url?.absoluteString == "about:blank" { decisionHandler(.allow); return }
            if let u = action.request.url { NSWorkspace.shared.open(u) }
            decisionHandler(.cancel)
        }
    }
}

/// Settings → Interface: what Syph added, each with a switch; safe mode; reset.
struct InterfaceSettings: View {
    @Environment(MacModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { app.interface.safeMode }, set: { on in setSafe(on) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Safe mode").font(.sans(14, weight: .medium))
                    Text("Hide every button and page Syph added to its own interface.").font(.sans(12.5)).foregroundStyle(Palette.muted)
                }
            }
            .toggleStyle(.switch)
            if app.interface.items.isEmpty {
                Text("Syph hasn't changed its interface yet. Ask it to add a button or a page, and it shows here.").font(.sans(13)).foregroundStyle(Palette.faint)
            }
            ForEach(app.interface.items) { u in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(u.spec?.name ?? u.id).font(.sans(14, weight: .medium))
                        if let d = u.spec?.description, !d.isEmpty { Text(d).font(.sans(12.5)).foregroundStyle(Palette.muted) }
                        if let e = u.error { Text(e).font(.sans(12)).foregroundStyle(Palette.err) }
                        Text(u.file).font(.mono(11)).foregroundStyle(Palette.faint)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { u.enabled }, set: { on in setEnabled(u.id, on) })).toggleStyle(.switch).labelsHidden()
                    IconButton(system: "trash", help: "Remove") { remove(u.id) }
                }
                .padding(12)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if !app.interface.items.isEmpty {
                Button("Reset the interface") { reset() }.buttonStyle(.syph(.danger, small: true))
                    .help("Move every change aside (kept as a backup) and turn safe mode off.")
            }
        }
    }

    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) {
        Task {
            let data = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
            _ = try? await app.backend?.raw(method, path, body: data)
            await app.interface.load(app)
        }
    }
    private func setSafe(_ on: Bool) { call("PUT", "/ui/safe", ["on": on]) }
    private func setEnabled(_ id: String, _ on: Bool) { call("POST", "/ui/\(id)/enabled", ["enabled": on]) }
    private func remove(_ id: String) { call("DELETE", "/ui/\(id)") }
    private func reset() { call("POST", "/ui/reset", [:]) }
}
