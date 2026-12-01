import Foundation
import AppKit
import WebKit
import Observation

/// The in-app browser: one WKWebView the agent and the user share. It answers the same commands as the
/// Windows app's WebContentsView (desktop/main.cjs; contracts/shell/messages.json), so the agent's browser
/// tools work the same on both. The page shows in a pane beside the chat; while that pane is closed, the
/// view lives in an off-screen window so screenshots and scripts still work.
@MainActor @Observable
final class BrowserController: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WKUIDelegate {
    static let shared = BrowserController()

    // The state the engine and the pane read (BrowserState in core/src/browser.ts).
    var open = false
    var url = ""
    var title = ""
    var loading = false
    var canGoBack = false
    var canGoForward = false
    var agentActive = false
    var consoleErrors: [String] = []
    /// The pane beside the chat is showing.
    var visible = false

    @ObservationIgnored var onState: (([String: Any]) -> Void)?
    @ObservationIgnored private var loadWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    @ObservationIgnored private lazy var parking: NSWindow = {
        let w = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1280, height: 820), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.ignoresMouseEvents = true
        w.isExcludedFromWindowsMenu = true
        w.collectionBehavior = [.transient, .ignoresCycle]
        // On screen as far as WebKit knows (so pages render and screenshots work), but placed out of sight.
        w.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        w.orderFrontRegardless()
        return w
    }()

    @ObservationIgnored lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let ucc = WKUserContentController()
        // Console errors and uncaught exceptions come back to Syph, like Chromium's console in Windows.
        let hook = """
        (() => {
          const send = (m) => { try { window.webkit.messageHandlers.syphConsole.postMessage(String(m).slice(0, 300)); } catch (_) {} };
          const orig = console.error;
          console.error = function (...a) { send(a.map((x) => (x && x.stack) || String(x)).join(' ')); return orig.apply(this, a); };
          window.addEventListener('error', (e) => send((e.message || 'Error') + (e.filename ? ' (' + e.filename + ':' + e.lineno + ')' : '')));
          window.addEventListener('unhandledrejection', (e) => send('Unhandled promise rejection: ' + ((e.reason && e.reason.message) || e.reason)));
        })();
        """
        ucc.addUserScript(WKUserScript(source: hook, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.add(WeakHandler(self), name: "syphConsole")
        config.userContentController = ucc
        let v = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820), configuration: config)
        v.navigationDelegate = self
        v.uiDelegate = self
        v.isInspectable = true
        v.allowsBackForwardNavigationGestures = true
        v.autoresizingMask = [.width, .height]
        parking.contentView?.addSubview(v)
        return v
    }()

    func stateDict() -> [String: Any] {
        ["open": open, "url": url, "title": title, "loading": loading, "canGoBack": canGoBack, "canGoForward": canGoForward,
         "agentActive": agentActive, "consoleErrors": consoleErrors, "devtoolsOpen": false, "native": true]
    }

    private func emit() { onState?(stateDict()) }

    private func syncNav() {
        let v = webView
        if let u = v.url?.absoluteString, u != "about:blank" { url = u }
        if let t = v.title, !t.isEmpty { title = t }
        canGoBack = v.canGoBack
        canGoForward = v.canGoForward
        loading = v.isLoading
        emit()
    }

    /// Put the web view into the visible pane (or back into the off-screen window when nil).
    func host(in container: NSView?) {
        let v = webView
        v.removeFromSuperview()
        let target = container ?? parking.contentView!
        v.frame = target.bounds
        target.addSubview(v)
    }

    static func normalize(_ raw: String?) -> String {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "" }
        if s.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil { return s }
        if s.range(of: "^(localhost|127\\.0\\.0\\.1|\\[::1\\])(:\\d+)?(/|$)", options: [.regularExpression, .caseInsensitive]) != nil { return "http://\(s)" }
        if s.range(of: "^:\\d+", options: .regularExpression) != nil { return "http://localhost\(s)" }
        return "https://\(s)"
    }

    // MARK: Commands (same answers as desktop/main.cjs handleBrowserCommand)

    func handle(_ cmd: [String: Any], fromAgent: Bool) async -> [String: Any] {
        let action = cmd["action"] as? String ?? ""
        if action == "state" { return stateDict() }
        if action == "close" {
            open = false
            agentActive = false
            visible = false
            emit()
            return ["ok": true, "state": stateDict()]
        }
        if fromAgent { agentActive = true; emit() }
        defer { if fromAgent { agentActive = false; emit() } }
        let v = webView
        switch action {
        case "open", "navigate":
            let target = Self.normalize(cmd["url"] as? String)
            open = true
            if fromAgent { visible = true; MacModel.shared.showBrowser() }
            emit()
            if !target.isEmpty, let u = URL(string: target) {
                consoleErrors = []
                url = target
                emit()
                v.load(URLRequest(url: u))
                await waitForLoad()
                syncNav()
            }
            return ["ok": true, "url": url, "title": title, "consoleErrors": consoleErrors]
        case "back":
            if v.canGoBack { v.goBack() }
            return ["ok": true]
        case "forward":
            if v.canGoForward { v.goForward() }
            return ["ok": true]
        case "reload":
            consoleErrors = []
            v.reload()
            return ["ok": true]
        case "devtools":
            return ["ok": true, "devtoolsOpen": false, "note": "On the Mac, right-click the page and choose Inspect Element (Safari's Web Inspector)."]
        case "external":
            if let u = URL(string: url), !url.isEmpty { NSWorkspace.shared.open(u) }
            return ["ok": true]
        case "screenshot":
            if !visible { open = true; visible = true; MacModel.shared.showBrowser(); try? await Task.sleep(for: .milliseconds(250)) }
            let config = WKSnapshotConfiguration()
            guard let image = try? await v.takeSnapshot(configuration: config),
                  let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                return ["ok": false, "error": "Couldn't take a screenshot of the page."]
            }
            return ["ok": true, "base64": png.base64EncodedString(), "width": rep.pixelsWide, "height": rep.pixelsHigh, "url": url, "title": title]
        case "inspect":
            guard let script = Self.inspectScript else { return ["ok": false, "error": "The inspect script is missing from the app."] }
            var out = (await run(script)) as? [String: Any] ?? [:]
            if out.isEmpty { return ["ok": false, "error": "Couldn't read the page."] }
            out["ok"] = true
            out["consoleErrors"] = consoleErrors
            return out
        case "click":
            let sel = Self.jsString(cmd["selector"] as? String ?? "")
            let res = await run("""
            (() => {
              const el = document.querySelector(\(sel));
              if (!el) return { ok: false, error: 'Element not found: ' + \(sel) };
              el.scrollIntoView({ behavior: 'instant', block: 'center' });
              el.click();
              return { ok: true, tag: el.tagName.toLowerCase(), text: (el.textContent || '').trim().slice(0, 60) };
            })()
            """)
            try? await Task.sleep(for: .milliseconds(250))
            syncNav()
            return res as? [String: Any] ?? ["ok": false, "error": "The click didn't run."]
        case "type":
            let sel = Self.jsString(cmd["selector"] as? String ?? "")
            let txt = Self.jsString(cmd["text"] as? String ?? "")
            let res = await run("""
            (() => {
              const el = document.querySelector(\(sel));
              if (!el) return { ok: false, error: 'Element not found: ' + \(sel) };
              el.focus();
              if ('value' in el) {
                el.value = \(txt);
                el.dispatchEvent(new Event('input', { bubbles: true }));
                el.dispatchEvent(new Event('change', { bubbles: true }));
              }
              return { ok: true, tag: el.tagName.toLowerCase() };
            })()
            """)
            return res as? [String: Any] ?? ["ok": false, "error": "Typing didn't run."]
        case "scroll":
            let y = (cmd["y"] as? Double) ?? Double(cmd["y"] as? Int ?? 0)
            let res = await run("""
            (() => {
              window.scrollTo({ top: \(y.isFinite ? y : 0), behavior: 'instant' });
              return { ok: true, scrollY: window.scrollY, maxScroll: document.documentElement.scrollHeight - window.innerHeight };
            })()
            """)
            return res as? [String: Any] ?? ["ok": false, "error": "Scrolling didn't run."]
        default:
            return ["ok": false, "error": "Unknown browser action: \(action)"]
        }
    }

    /// Navigation from the pane's own address bar and buttons.
    func userOpen(_ raw: String) {
        let target = Self.normalize(raw)
        guard let u = URL(string: target), !target.isEmpty else { return }
        open = true
        consoleErrors = []
        url = target
        webView.load(URLRequest(url: u))
        emit()
    }

    private func run(_ js: String) async -> Any? {
        await withCheckedContinuation { cont in
            webView.evaluateJavaScript(js) { result, _ in cont.resume(returning: Self.plain(result)) }
        }
    }

    /// WebKit hands back NSNumber/NSString/NSDictionary; make it JSON-safe.
    nonisolated private static func plain(_ v: Any?) -> Any? {
        guard let v else { return nil }
        if JSONSerialization.isValidJSONObject(["v": v]) { return v }
        return String(describing: v)
    }

    /// Wait until the page finishes loading (or fails, or 15 seconds pass).
    private func waitForLoad(timeout: Double = 15) async {
        let id = UUID()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            loadWaiters[id] = cont
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeout))
                self.loadWaiters.removeValue(forKey: id)?.resume()
            }
        }
        try? await Task.sleep(for: .milliseconds(350))
    }

    private func finishLoad() {
        let w = loadWaiters
        loadWaiters = [:]
        w.values.forEach { $0.resume() }
    }

    static let inspectScript: String? = {
        guard let url = Bundle.main.url(forResource: "inspect", withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return text.split(separator: "\n").filter { !$0.hasPrefix("//") }.joined(separator: "\n")
    }()

    static func jsString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        let arr = String(data: data, encoding: .utf8) ?? "[\"\"]"
        return String(arr.dropFirst().dropLast())
    }

    // MARK: WebKit delegates

    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        MainActor.assumeIsolated { self.loading = true; self.emit() }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated {
            self.loading = false
            self.syncNav()
            self.finishLoad()
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { self.failed(error) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { self.failed(error) }
    }

    private func failed(_ error: Error) {
        let ns = error as NSError
        loading = false
        if ns.code != NSURLErrorCancelled {
            let failing = (ns.userInfo[NSURLErrorFailingURLStringErrorKey] as? String) ?? url
            consoleErrors = Array((consoleErrors + ["Load failed (\(ns.code)): \(ns.localizedDescription) — \(failing)"]).suffix(20))
        }
        syncNav()
        finishLoad()
    }

    /// Links that open a new window load in the same view.
    nonisolated func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let u = navigationAction.request.url { webView.load(URLRequest(url: u)) }
        return nil
    }

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let text = message.body as? String else { return }
        MainActor.assumeIsolated {
            self.consoleErrors = Array((self.consoleErrors + [text]).suffix(20))
            self.emit()
        }
    }
}

/// WKUserContentController keeps its handlers alive; this keeps the controller from being retained by it.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}
