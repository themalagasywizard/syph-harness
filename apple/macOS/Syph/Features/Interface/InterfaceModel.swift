import SwiftUI
import AppKit
import Observation

// Interface changes Syph made to itself (core/src/ui-ext.ts, ui/src/ext.tsx): buttons in a few places of
// the app and pages in the sidebar, declared in ~/.syph/ui/*.json. The Mac draws them natively; pages run
// in a sandboxed web view. Safe mode (Settings → Interface, or the menu bar) hides them all.

/// What a button does. Mirrors `UiAction` in ui/src/ext.tsx.
indirect enum UiAction: Decodable, Hashable {
    struct FormField: Decodable, Hashable { var key: String; var label: String; var placeholder: String?; var required: Bool?; var multiline: Bool? }
    case prompt(text: String, newChat: Bool)
    case draft(text: String)
    case link(url: String)
    case picker(title: String, label: String, detail: String?, empty: String?, then: UiAction?)
    case form(title: String, fields: [FormField], submit: String?, then: UiAction?)
    case cloneRepo(url: String, then: UiAction?)
    case unknown

    private enum K: String, CodingKey { case type, text, newChat, url, title, label, detail, empty, then, fields, submit }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let then = try? c.decodeIfPresent(UiAction.self, forKey: .then)
        switch try c.decode(String.self, forKey: .type) {
        case "prompt": self = .prompt(text: try c.decode(String.self, forKey: .text), newChat: (try? c.decode(Bool.self, forKey: .newChat)) ?? false)
        case "draft": self = .draft(text: try c.decode(String.self, forKey: .text))
        case "link": self = .link(url: try c.decode(String.self, forKey: .url))
        case "picker": self = .picker(title: (try? c.decode(String.self, forKey: .title)) ?? "Pick one", label: (try? c.decode(String.self, forKey: .label)) ?? "{name}", detail: try? c.decode(String.self, forKey: .detail), empty: try? c.decode(String.self, forKey: .empty), then: then ?? nil)
        case "form": self = .form(title: (try? c.decode(String.self, forKey: .title)) ?? "", fields: (try? c.decode([FormField].self, forKey: .fields)) ?? [], submit: try? c.decode(String.self, forKey: .submit), then: then ?? nil)
        case "clone_repo": self = .cloneRepo(url: try c.decode(String.self, forKey: .url), then: then ?? nil)
        default: self = .unknown
        }
    }
}

struct UiElement: Decodable, Hashable, Identifiable {
    var id: String
    var slot: String
    var type: String
    var label: String
    var icon: String?
    var tooltip: String?
    var html: String?
    var action: UiAction?
    var whenConnector: String?
    var whenProject: Bool
    var liveKey: String?

    private enum K: String, CodingKey { case id, slot, type, label, icon, tooltip, html, action, when, live }
    private struct When: Decodable { var connector: String?; var project: Bool? }
    private struct Live: Decodable { var key: String }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        slot = (try? c.decode(String.self, forKey: .slot)) ?? ""
        type = (try? c.decode(String.self, forKey: .type)) ?? "button"
        label = (try? c.decode(String.self, forKey: .label)) ?? id
        icon = try? c.decode(String.self, forKey: .icon)
        tooltip = try? c.decode(String.self, forKey: .tooltip)
        html = try? c.decode(String.self, forKey: .html)
        action = try? c.decode(UiAction.self, forKey: .action)
        let w = try? c.decode(When.self, forKey: .when)
        whenConnector = w?.connector
        whenProject = w?.project ?? false
        liveKey = (try? c.decode(Live.self, forKey: .live))?.key
    }
}

struct UiExtensionSpec: Decodable, Hashable {
    var id: String
    var name: String?
    var description: String?
    var elements: [UiElement]
    private enum K: String, CodingKey { case id, name, description, elements }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        name = try? c.decode(String.self, forKey: .name)
        description = try? c.decode(String.self, forKey: .description)
        // One bad element doesn't hide the others.
        elements = ((try? c.decode([Lenient<UiElement>].self, forKey: .elements)) ?? []).compactMap(\.value)
    }
}

struct UiItemFull: Decodable, Identifiable, Hashable {
    var id: String
    var file: String
    var enabled: Bool
    var spec: UiExtensionSpec?
    var error: String?
    private enum K: String, CodingKey { case id, file, enabled, spec, error }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        file = (try? c.decode(String.self, forKey: .file)) ?? ""
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        spec = try? c.decode(UiExtensionSpec.self, forKey: .spec)
        error = try? c.decode(String.self, forKey: .error)
    }
}

/// Decodes a value or nothing, so one bad entry in a list doesn't fail the list.
struct Lenient<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

struct SlotContext {
    var projectId: String?
    var chatId: String?
    var send: ((String) -> Void)? = nil
    var setDraft: ((String) -> Void)? = nil
}

@MainActor @Observable
final class InterfaceModel {
    var items: [UiItemFull] = []
    var safeMode = false
    var readyConnectors: Set<String> = []
    /// Values pages push up (a running timer, say), kept across restarts.
    var live: [String: [String: JSONValue]] = InterfaceModel.loadLive()
    /// The step a button is waiting on (a picker, a form, a clone in progress).
    var modal: Modal?
    /// Safe mode for this launch only (the menu bar's "Open in safe mode").
    var safeThisLaunch = false

    enum Modal: Identifiable {
        case picker(ext: String, el: UiElement, step: Int, title: String, label: String, detail: String?, empty: String?, then: UiAction?, vars: [String: String], ctx: SlotContextBox)
        case form(ext: String, el: UiElement, step: Int, title: String, fields: [UiAction.FormField], submit: String?, then: UiAction?, vars: [String: String], ctx: SlotContextBox)
        case busy(text: String, error: String?, done: String?, path: String?)
        var id: String {
            switch self {
            case .picker(let ext, let el, let step, _, _, _, _, _, _, _): return "p:\(ext)/\(el.id)/\(step)"
            case .form(let ext, let el, let step, _, _, _, _, _, _): return "f:\(ext)/\(el.id)/\(step)"
            case .busy(let t, let e, let d, _): return "b:\(t)\(e ?? "")\(d ?? "")"
            }
        }
    }

    var safe: Bool { safeMode || safeThisLaunch }

    func load(_ app: MacModel) async {
        guard let b = app.backend else { return }
        struct Resp: Decodable { var safeMode: Bool; var items: [Lenient<UiItemFull>] }
        if let data = try? await b.raw("GET", "/ui"), let r = try? JSONDecoder().decode(Resp.self, from: data) {
            safeMode = r.safeMode
            items = r.items.compactMap(\.value)
        }
        if let cs = try? await b.connectors() {
            readyConnectors = Set(cs.filter { $0.enabled && $0.state == "ready" }.map(\.id))
        }
    }

    struct Placed: Identifiable {
        var ext: String
        var el: UiElement
        var id: String { "\(ext)/\(el.id)" }
    }

    var sidebarPages: [Placed] {
        guard !safe else { return [] }
        return items.flatMap { u -> [Placed] in
            guard u.enabled, let s = u.spec else { return [] }
            return s.elements.filter { $0.type == "page" }.map { Placed(ext: s.id, el: $0) }
        }
    }

    func buttons(in slot: String, ctx: SlotContext) -> [Placed] {
        guard !safe else { return [] }
        return items.flatMap { u -> [Placed] in
            guard u.enabled, let s = u.spec else { return [] }
            return s.elements.filter { $0.slot == slot && $0.type == "button" }
                .filter { ($0.whenConnector == nil || readyConnectors.contains($0.whenConnector!)) && (!$0.whenProject || ctx.projectId != nil) }
                .map { Placed(ext: s.id, el: $0) }
        }
    }

    func page(ext: String, id: String) -> UiElement? {
        items.first { $0.spec?.id == ext && $0.enabled }?.spec?.elements.first { $0.id == id && $0.type == "page" }
    }

    // MARK: Running a button

    func run(_ ext: String, _ el: UiElement, ctx: SlotContext, app: MacModel) {
        let p = app.project(ctx.projectId)
        let vars: [String: String] = [
            "project.id": ctx.projectId ?? "", "project.name": p?.name ?? "", "project.path": p?.folder ?? "",
            "chat.id": ctx.chatId ?? "", "today": String(ISO8601DateFormatter().string(from: Date()).prefix(10)),
        ]
        exec(ext, el, el.action, step: 0, vars: vars, ctx: SlotContextBox(ctx), app: app)
    }

    func exec(_ ext: String, _ el: UiElement, _ action: UiAction?, step: Int, vars: [String: String], ctx: SlotContextBox, app: MacModel) {
        guard let action else { modal = nil; return }
        switch action {
        case .prompt(let text, let newChat):
            modal = nil
            let t = Self.fill(text, vars)
            if let send = ctx.value.send, !newChat { send(t) } else { app.newChat(projectId: ctx.value.projectId, draft: t, send: true) }
        case .draft(let text):
            modal = nil
            let t = Self.fill(text, vars)
            if let set = ctx.value.setDraft { set(t) } else { app.newChat(projectId: ctx.value.projectId, draft: t) }
        case .link(let url):
            modal = nil
            let u = Self.fill(url, vars, url: true)
            if u.hasPrefix("#/") { Self.openHash(u, app: app) } else if let link = URL(string: u) { NSWorkspace.shared.open(link) }
        case .picker(let title, let label, let detail, let empty, let then):
            modal = .picker(ext: ext, el: el, step: step, title: title, label: label, detail: detail, empty: empty, then: then, vars: vars, ctx: ctx)
        case .form(let title, let fields, let submit, let then):
            modal = .form(ext: ext, el: el, step: step, title: title, fields: fields, submit: submit, then: then, vars: vars, ctx: ctx)
        case .cloneRepo(let url, let then):
            let u = Self.fill(url, vars, url: true)
            modal = .busy(text: "Cloning \(u)…", error: nil, done: nil, path: nil)
            Task {
                do {
                    struct R: Decodable { struct Repo: Decodable { var name: String; var url: String; var path: String }; var repo: Repo; var already: Bool }
                    let body = try JSONSerialization.data(withJSONObject: ["step": step, "vars": vars, "projectId": ctx.value.projectId.map { $0 as Any } ?? NSNull()] as [String: Any])
                    let data = try await app.backend?.raw("POST", "/ui/\(ext)/\(el.id)/clone", body: body) ?? Data()
                    let r = try JSONDecoder().decode(R.self, from: data)
                    var next = vars
                    next["repo.path"] = r.repo.path
                    next["repo.name"] = r.repo.name
                    next["repo.url"] = r.repo.url
                    if let then { exec(ext, el, then, step: step + 1, vars: next, ctx: ctx, app: app); return }
                    modal = .busy(text: "", error: nil, done: "\(r.already ? "Already connected" : "Connected"): \(r.repo.name)", path: r.repo.path)
                } catch {
                    modal = .busy(text: "Cloning \(u)", error: error.localizedDescription, done: nil, path: nil)
                }
            }
        case .unknown:
            modal = nil
        }
    }

    /// The rows a picker step lists, worked out by the engine.
    func source(ext: String, el: UiElement, step: Int, vars: [String: String], projectId: String?, app: MacModel) async throws -> [[String: JSONValue]] {
        struct R: Decodable { var items: [[String: JSONValue]] }
        let body = try JSONSerialization.data(withJSONObject: ["step": step, "vars": vars, "projectId": projectId.map { $0 as Any } ?? NSNull()] as [String: Any])
        let data = try await app.backend?.raw("POST", "/ui/\(ext)/\(el.id)/source", body: body) ?? Data()
        return try JSONDecoder().decode(R.self, from: data).items
    }

    static func fill(_ t: String, _ vars: [String: String], url: Bool = false) -> String {
        let whole = t.range(of: "^\\{[\\w.]+\\}$", options: .regularExpression) != nil
        var out = ""
        var rest = Substring(t)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            out += rest[..<open]
            let key = String(rest[rest.index(after: open)..<close])
            if key.range(of: "^[\\w.]+$", options: .regularExpression) != nil {
                let v = vars[key] ?? ""
                out += url && !whole ? (v.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? v) : v
            } else {
                out += rest[open...close]
            }
            rest = rest[rest.index(after: close)...]
        }
        return out + rest
    }

    static func text(of value: JSONValue?) -> String {
        guard let value else { return "" }
        if case .string(let s) = value { return s }
        if case .null = value { return "" }
        return value.compact
    }

    static func openHash(_ hash: String, app: MacModel) {
        let parts = hash.dropFirst(2).split(separator: "/").map(String.init)
        switch parts.first {
        case "chat": if parts.count > 1 { app.openChat(parts[1]) } else { app.newChat() }
        case "projects": if parts.count > 1 { app.go(.project(parts[1])) } else { app.go(.projects) }
        case "tasks": app.go(.tasks)
        case "skills": app.go(.skills)
        case "evolve": app.go(.evolve)
        case "connectors": app.go(.connectors)
        case "settings": app.go(.settings(section: parts.count > 1 ? parts[1] : nil))
        default: break
        }
    }

    // MARK: Live values

    func setLive(_ key: String, _ value: [String: JSONValue]) {
        guard live[key] != value else { return }
        live[key] = value
        if let data = try? JSONEncoder().encode(live) { UserDefaults.standard.set(data, forKey: "syph.ext.live") }
    }

    private static func loadLive() -> [String: [String: JSONValue]] {
        guard let data = UserDefaults.standard.data(forKey: "syph.ext.live") else { return [:] }
        return (try? JSONDecoder().decode([String: [String: JSONValue]].self, from: data)) ?? [:]
    }

    /// What a live button shows now: a countdown, a stopwatch, or a label.
    func liveText(_ el: UiElement, now: Date) -> String? {
        guard let key = el.liveKey, let v = live[key] else { return nil }
        func num(_ k: String) -> Double? { if case .number(let n)? = v[k] { return n }; return nil }
        let running: Bool = { if case .bool(let b)? = v["running"] { return b }; return false }()
        let ms = now.timeIntervalSince1970 * 1000
        if let d = num("deadline"), running { return Self.clock(d - ms) }
        if let s = num("startedAt"), running { return Self.clock((num("elapsedBefore") ?? 0) + (ms - s)) }
        if let r = num("remaining") { return Self.clock(r) }
        if let e = num("elapsed") { return Self.clock(e) }
        if case .string(let l)? = v["label"], !l.isEmpty { return l }
        return nil
    }

    static func clock(_ ms: Double) -> String {
        let s = max(0, Int((ms / 1000).rounded()))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }
}

/// Holds a SlotContext (with its closures) inside the Modal enum.
final class SlotContextBox {
    let value: SlotContext
    init(_ v: SlotContext) { value = v }
}

/// Lucide icon names (core/src/ui-ext.ts UI_ICONS) drawn as SF Symbols.
enum InterfaceIcons {
    static func symbol(_ name: String?) -> String {
        let map: [String: String] = [
            "github": "chevron.left.forwardslash.chevron.right", "git-branch": "arrow.triangle.branch", "git-pull-request": "arrow.triangle.pull",
            "folder-git": "folder.badge.gearshape", "folder": "folder", "folder-open": "folder", "file-text": "doc.text", "file-plus": "doc.badge.plus",
            "plug": "powerplug", "link": "link", "rocket": "paperplane", "sparkles": "sparkles", "search": "magnifyingglass", "play": "play",
            "zap": "bolt", "database": "cylinder", "cloud": "cloud", "mail": "envelope", "calendar": "calendar", "terminal": "terminal",
            "wrench": "wrench", "star": "star", "bookmark": "bookmark", "globe": "globe", "download": "arrow.down.circle", "upload": "arrow.up.circle",
            "refresh-cw": "arrow.clockwise", "plus": "plus", "list": "list.bullet", "layout-dashboard": "square.grid.2x2", "bot": "cpu",
            "code": "chevron.left.forwardslash.chevron.right", "box": "shippingbox", "bar-chart": "chart.bar", "presentation": "rectangle.on.rectangle",
            "table": "tablecells", "image": "photo", "message-square": "message", "send": "paperplane", "clipboard": "doc.on.clipboard",
            "check-square": "checkmark.square", "bug": "ladybug", "book-open": "book", "users": "person.2", "shopping-cart": "cart", "dollar-sign": "dollarsign",
        ]
        return map[name ?? ""] ?? "sparkles"
    }
}
