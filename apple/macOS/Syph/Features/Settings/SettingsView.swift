import SwiftUI
import AppKit
import ServiceManagement

/// Settings: folded sections, each with a one-line summary, as on Windows (ui/src/views/Settings.tsx),
/// plus a "This Mac" section for the menu bar, login item, Quick Ask and the engine.
struct SettingsView: View {
    @Environment(MacModel.self) private var app
    var section: String?
    @AppStorage("syph.settingsOpen") private var openList = ""
    @State private var raw: JSONValue = .null
    @State private var profileRef: String?
    @State private var profile: JSONValue?
    @State private var exported: String?
    @State private var usageBump = 0

    struct SettingsSection: Identifiable { var id: String; var group: String; var title: String }
    static let sections: [SettingsSection] = [
        .init(id: "providers", group: "Models", title: "Model providers"),
        .init(id: "defaults", group: "Models", title: "Default models"),
        .init(id: "profile", group: "Models", title: "Model profile"),
        .init(id: "approvals", group: "Running", title: "Tool approvals"),
        .init(id: "long", group: "Running", title: "Long tasks"),
        .init(id: "budgets", group: "Running", title: "Daily budgets"),
        .init(id: "connectors", group: "Apps and devices", title: "Connectors"),
        .init(id: "extensions", group: "Apps and devices", title: "Extensions and MCP"),
        .init(id: "phone", group: "Apps and devices", title: "Phone"),
        .init(id: "mac", group: "Apps and devices", title: "This Mac"),
        .init(id: "appearance", group: "Syph", title: "Appearance"),
        .init(id: "evolve", group: "Syph", title: "Self-improvement"),
        .init(id: "data", group: "Syph", title: "Data"),
    ]

    private var open: Set<String> { Set(openList.split(separator: ",").map(String.init)) }
    private func setOpen(_ s: Set<String>) { openList = s.sorted().joined(separator: ",") }
    private var cfg: JSONValue { raw["config"] ?? .null }

    var body: some View {
        ScrollViewReader { proxy in
            Page(maxWidth: 820) {
                if let state = app.state {
                    PageHeader(title: "Settings", subtitle: "Stored in \(state.homePath). Open a section to change it.") {
                        let all = open.count >= Self.sections.count
                        Button { setOpen(all ? [] : Set(Self.sections.map(\.id))) } label: {
                            Label(all ? "Fold all" : "Open all", systemImage: all ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        }
                        .buttonStyle(.syph(.ghost, small: true))
                    }
                    ForEach(Array(Self.sections.enumerated()), id: \.element.id) { i, s in
                        VStack(alignment: .leading, spacing: 8) {
                            if i == 0 || Self.sections[i - 1].group != s.group { SectionLabel(text: s.group).padding(.top, 8) }
                            sectionView(s, state)
                        }
                        .id(s.id)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .onAppear {
                if let section {
                    setOpen(open.union([section]))
                    Task { try? await Task.sleep(for: .milliseconds(150)); withAnimation { proxy.scrollTo(section, anchor: .top) } }
                }
            }
        }
        .task(id: app.tick) { await loadRaw() }
        .task(id: profileRef) { await loadProfile() }
    }

    private func sectionView(_ s: SettingsSection, _ state: AppState) -> some View {
        let isOpen = open.contains(s.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.smooth(duration: 0.18)) { setOpen(isOpen ? open.subtracting([s.id]) : open.union([s.id])) }
            } label: {
                HStack(spacing: 12) {
                    Text(s.title).font(.sans(14.5, weight: .medium)).foregroundStyle(Palette.text).frame(width: 170, alignment: .leading)
                    Text(summary(s.id, state)).font(.sans(12.5)).foregroundStyle(Palette.faint).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.faint)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .padding(.horizontal, 16).padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                Divider().overlay(Palette.stroke)
                VStack(alignment: .leading, spacing: 10) { content(s.id, state) }
                    .padding(16)
            }
        }
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke))
    }

    // MARK: Summaries

    private static func short(_ m: String?) -> String {
        guard let m, !m.isEmpty else { return "not set" }
        return String(m.split(whereSeparator: { $0 == ":" || $0 == "/" }).last ?? Substring(m))
    }
    private static func onOff(_ v: Bool?) -> String { v == true ? "on" : "off" }

    private func summary(_ id: String, _ state: AppState) -> String {
        let c = state.config
        let agent = cfg["agent"]
        switch id {
        case "providers":
            return "OpenRouter \(c.hasOpenRouterKey ? "key set" : "no key") · MiniMax \(c.hasMiniMaxKey == true ? "key set" : "no key") · Gemini \(c.hasGeminiKey == true ? "key set" : "no key") · ChatGPT \(cfg["hasChatGpt"]?.bool == true ? "signed in" : "not signed in") · Local"
        case "defaults":
            return "Chat \(Self.short(c.defaults.chatModel)) · Frontend \(Self.short(c.defaults.frontendModel ?? c.defaults.chatModel)) · Tasks \(Self.short(c.defaults.taskModel))"
        case "profile":
            guard let p = profile else { return "How Syph runs each model" }
            return "\(Self.short(profileRef)) · \(p["strategy"]?.string ?? "") · \(p["nativeTools"]?.bool == true ? "native tools" : "text tools")"
        case "approvals":
            return "YOLO \(Self.onOff(c.approval.yolo)) · Terminal \(cfg["approval"]?["terminal"]?.string == "auto" ? "auto" : "asks") · YOLO for Tasks \(Self.onOff(c.approval.yoloTasks))"
        case "long":
            let steps = agent?["longSteps"]?.number ?? 0, usd = agent?["maxUsdPerLongRun"]?.number ?? 0
            return "Long tasks: \(steps > 0 ? "\(Int(steps)) steps" : "no step cap"), \(usd > 0 ? "$\(usd.formatted())" : "no spend cap") · Checkpoints \(Self.onOff(agent?["gitCheckpoints"]?.bool))"
        case "budgets":
            return "\(Fmt.usd(state.spend.chat)) of \(Fmt.usd(c.budgets.dailyUsd.chat)) chat today · Tasks \(Fmt.usd(c.budgets.dailyUsd.tasks)) · Evolve \(Fmt.usd(c.budgets.dailyUsd.evolve))"
        case "connectors": return "Google Workspace, API keys and other apps"
        case "extensions": return "\(state.extensions.count) extension\(state.extensions.count == 1 ? "" : "s") · \(state.mcp.count) MCP server\(state.mcp.count == 1 ? "" : "s")"
        case "phone": return "Pair the Syph iPhone app with a QR code"
        case "mac": return "Menu bar \(Self.onOff(UserDefaults.standard.object(forKey: "syph.menuBar") as? Bool ?? true)) · Open at login \(Self.onOff(SMAppService.mainApp.status == .enabled)) · Quick Ask ⌥Space"
        case "appearance":
            let theme = UserDefaults.standard.string(forKey: "syph.theme") ?? "system"
            return "\(theme == "system" ? "Match the system" : theme.capitalized) theme · \(app.interface.items.count) interface change\(app.interface.items.count == 1 ? "" : "s")\(app.interface.safeMode ? " · safe mode on" : "")"
        case "evolve": return "Kill switch \(Self.onOff(c.killSwitch)) · Auto-accept memory \(Self.onOff(c.approval.autoAccept.memory)), skills \(Self.onOff(c.approval.autoAccept.skill))"
        case "data": return exported ?? "Export good answers as fine-tuning data"
        default: return ""
        }
    }

    // MARK: Bodies

    @ViewBuilder private func content(_ id: String, _ state: AppState) -> some View {
        let c = state.config
        switch id {
        case "providers": providers(c)
        case "defaults":
            ForEach([("chatModel", "Chat", "New chats and project coordinators start with this model (keep fast/cheap, e.g. MiniMax)."),
                     ("frontendModel", "Frontend threads", "Coordinator automatically routes website, landing page, and UI worker threads here (e.g. Gemini 4 Neon)."),
                     ("taskModel", "Tasks", "Scheduled tasks use this unless they pick one."),
                     ("reflectorModel", "Reflector", "Proposes improvements. Use your strongest model."),
                     ("judgeModel", "Judge", "Scores eval answers. Ideally a different family from the chat model.")], id: \.0) { k, label, hint in
                Row(name: label, sub: hint) {
                    ModelPicker(model: Binding(get: { cfg["defaults"]?[k]?.string }, set: { m in
                        guard let m else { return }
                        var d = c.defaults.json
                        if case .object(var o) = d { o[k] = .string(m); d = .object(o) }
                        patch(["defaults": d])
                    }))
                }
            }
        case "profile": profileBody(state)
        case "approvals":
            Row(name: "YOLO mode", sub: "Run shell commands and other ask-first tools in chats without asking. Also lets any tool waiting for you run. Turning it on asks for Touch ID.") {
                SmallToggle(label: "YOLO mode", on: Binding(get: { c.approval.yolo == true }, set: { v in Task { await app.setYolo(v) } }))
            }
            Row(name: "Run terminal commands automatically", sub: "Run commands in your workspace and writable linked folders without asking each time. Read-only folders still ask.") {
                SmallToggle(label: "Run terminal commands automatically", on: Binding(get: { cfg["approval"]?["terminal"]?.string == "auto" }, set: { patch(["approval": ["terminal": .string($0 ? "auto" : "ask")]]) }))
            }
            Row(name: "YOLO for scheduled Tasks", sub: "Tasks run with nobody watching, so they decline ask-first tools unless this is on.") {
                SmallToggle(label: "YOLO for scheduled Tasks", on: Binding(get: { c.approval.yoloTasks == true }, set: { patch(["approval": ["yoloTasks": .bool($0)]]) }))
            }
        case "long": longBody()
        case "budgets":
            ForEach([("chat", state.spend.chat, c.budgets.dailyUsd.chat), ("tasks", state.spend.tasks, c.budgets.dailyUsd.tasks), ("evolve", state.spend.evolve, c.budgets.dailyUsd.evolve)], id: \.0) { k, spent, budget in
                Row(name: k.capitalized, sub: "\(Fmt.usd(spent, digits: 3)) spent today") {
                    NumberBox(value: budget, step: 0.5) { v in
                        var d: [String: JSONValue] = ["chat": .number(c.budgets.dailyUsd.chat), "tasks": .number(c.budgets.dailyUsd.tasks), "evolve": .number(c.budgets.dailyUsd.evolve)]
                        d[k] = .number(v)
                        patch(["budgets": ["dailyUsd": .object(d)]])
                    }
                }
            }
        case "connectors":
            Row(name: "Google Workspace and other apps", sub: "Sign in to Google, add API keys, and remove connectors Syph created.") {
                Button("Open Connectors") { app.go(.connectors) }.buttonStyle(.syph(.tonal, small: true))
            }
        case "extensions":
            if state.extensions.isEmpty && state.mcp.isEmpty {
                Text("No extensions yet. Syph can write them as proposals; MCP servers go in config.json under mcpServers.").font(.sans(13)).foregroundStyle(Palette.faint)
            }
            ForEach(state.extensions, id: \.name) { x in
                Row(name: x.name, sub: x.ok ? "Tools: \(x.tools.isEmpty ? "none" : x.tools.joined(separator: ", "))" : (x.error ?? "")) {
                    Text(x.ok ? "● Loaded" : "○ Off").font(.sans(12)).foregroundStyle(x.ok ? Palette.ok : Palette.faint)
                }
            }
            ForEach(state.mcp, id: \.name) { m in
                Row(name: "MCP · \(m.name)", sub: m.error ?? "\(m.tools.count) tools") {
                    Text(m.error == nil ? "● Connected" : "○ Error").font(.sans(12)).foregroundStyle(m.error == nil ? Palette.ok : Palette.err)
                }
            }
        case "phone": PhonePairing()
        case "mac": MacSettings()
        case "appearance":
            ThemePicker()
            InterfaceSettings()
        case "evolve":
            Row(name: "Auto-accept memory", sub: "Only when evals improve and nothing regresses.") {
                SmallToggle(label: "Auto-accept memory", on: Binding(get: { c.approval.autoAccept.memory }, set: { patch(["approval": ["autoAccept": ["memory": .bool($0), "skill": .bool(c.approval.autoAccept.skill)]]]) }))
            }
            Row(name: "Auto-accept skills", sub: "Prompts, profiles and code always wait for you.") {
                SmallToggle(label: "Auto-accept skills", on: Binding(get: { c.approval.autoAccept.skill }, set: { patch(["approval": ["autoAccept": ["memory": .bool(c.approval.autoAccept.memory), "skill": .bool($0)]]]) }))
            }
            Row(name: "Samples per eval case", sub: "More samples smooth out randomness but cost more.") {
                NumberBox(value: Double(c.evolve.samplesPerCase), step: 1, range: 1...5) { v in
                    var e = cfg["evolve"] ?? [:]
                    if case .object(var o) = e { o["samplesPerCase"] = .number(v); e = .object(o) }
                    patch(["evolve": e])
                }
            }
            Row(name: "Kill switch", sub: "Pause all Tasks and the improvement loop. Chat keeps working.") {
                SmallToggle(label: "Kill switch", on: Binding(get: { c.killSwitch }, set: { patch(["killSwitch": .bool($0)]) }))
            }
        case "data":
            Row(name: "Export training data", sub: exported ?? "SFT (good answers) and DPO (up vs down pairs) as JSONL, for fine-tuning a local model.") {
                Button { exportData() } label: { Label("Export", systemImage: "square.and.arrow.down") }.buttonStyle(.syph(.tonal, small: true))
            }
            Row(name: "Data folder", sub: state.homePath) {
                Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: state.homePath)) }.buttonStyle(.syph(.ghost, small: true))
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private func providers(_ c: Config) -> some View {
        ProviderCard(icon: "cloud", title: "OpenRouter", text: "Hundreds of hosted models through one key. Used for DeepSeek by default.", on: c.hasOpenRouterKey, onText: "Key set", offText: "No key") {
            ProviderKey(provider: "openrouter", placeholder: "sk-or-v1-…", link: ("openrouter.ai/keys", "https://openrouter.ai/keys"),
                        hint: ". Syph checks it with OpenRouter, then saves it to the .env in your Syph data folder, where its own file tools can't read it.") { changed() }
            if c.hasOpenRouterKey { UsageCard(provider: "openrouter", bump: usageBump) }
        }
        ProviderCard(icon: "bolt", title: "MiniMax", text: "MiniMax M3.1 Flash and M3 with your MiniMax subscription or API key. Pick them as minimax:MiniMax-M3.1-Flash.", on: c.hasMiniMaxKey == true, onText: "Key set", offText: "No key") {
            ProviderKey(provider: "minimax", placeholder: "Your MiniMax API key", link: ("platform.minimax.io", "https://platform.minimax.io/console/plan"),
                        hint: ": the key on your subscription's plan page, or a pay-as-you-go API key. Syph checks it with MiniMax, saves it to the .env in your Syph data folder, and the first time makes MiniMax M3.1 Flash your chat and tasks model.") { changed() }
            if c.hasMiniMaxKey == true {
                UsageCard(provider: "minimax", bump: usageBump)
                if c.defaults.chatModel != Self.minimaxDefault || c.defaults.taskModel != Self.minimaxDefault {
                    Button("Use MiniMax M3.1 Flash for chats and tasks") { setDefaults(chat: Self.minimaxDefault) }.buttonStyle(.syph(.ghost, small: true))
                }
            }
        }
        ProviderCard(icon: "sparkles", title: "Google Gemini", text: "Use your Google AI Studio key (including Google AI Pro monthly credits) for high-craft frontend worker threads and studio image generation.", on: c.hasGeminiKey == true, onText: "Key set", offText: "No key") {
            ProviderKey(provider: "gemini", placeholder: "AIza…", link: ("aistudio.google.com/apikey", "https://aistudio.google.com/apikey"),
                        hint: " (linked to your Google AI Pro monthly credits). Syph checks it with Google, saves it in your .env, and routes frontend website threads & studio image generation to Gemini while keeping everyday chats on your cheap default model.") { changed() }
            if c.hasGeminiKey == true {
                UsageCard(provider: "gemini", bump: usageBump)
                HStack(spacing: 8) {
                    Text("Monthly credit (USD)").font(.sans(12.5)).foregroundStyle(Palette.faint)
                    NumberBox(value: cfg["budgets"]?["geminiMonthlyCreditUsd"]?.number ?? 10, step: 1, range: 0...100000) { v in
                        attempt(app) { _ = try await app.backend?.raw("PUT", "/usage/gemini", body: try JSONEncoder().encode(["creditUsd": v])); usageBump += 1; await loadRaw() }
                    }
                    Button("Reset month") {
                        attempt(app) { _ = try await app.backend?.raw("PUT", "/usage/gemini", body: try JSONEncoder().encode(["usedUsd": 0.0])); usageBump += 1 }
                    }
                    .buttonStyle(.syph(.ghost, small: true))
                    if c.defaults.frontendModel != Self.geminiDefault {
                        Button("Use for frontend threads") {
                            var d = c.defaults.json
                            if case .object(var o) = d { o["frontendModel"] = .string(Self.geminiDefault); d = .object(o) }
                            patch(["defaults": d])
                        }
                        .buttonStyle(.syph(.ghost, small: true))
                    }
                }
            }
        }
        ProviderCard(icon: "person.crop.circle.badge.checkmark", title: "ChatGPT subscription", text: "GPT-6.2 Astra, GPT-6.2 Sol and the other Codex models with your ChatGPT Plus or Pro plan, no API key. Pick them as chatgpt:gpt-6.2-astra.", on: cfg["hasChatGpt"]?.bool == true, onText: "Signed in", offText: "Not signed in") {
            ChatGptConnect { changed() }
            if cfg["hasChatGpt"]?.bool == true {
                UsageCard(provider: "chatgpt", bump: usageBump)
                if c.defaults.chatModel != Self.chatgptDefault || c.defaults.taskModel != Self.chatgptDefault {
                    Button("Use GPT-6.2 Sol for chats and tasks") { setDefaults(chat: Self.chatgptDefault) }.buttonStyle(.syph(.ghost, small: true))
                }
            }
        }
        ForEach([("ollama", "Ollama", "Local models on this Mac or your network.", "cpu"), ("lmstudio", "OpenAI-compatible", "LM Studio, llama.cpp, vLLM or any /v1 endpoint.", "server.rack")], id: \.0) { name, title, desc, icon in
            ProviderCard(icon: icon, title: title, text: desc, on: nil, onText: "", offText: "") {
                Field(label: "Base URL", hint: "Use models from here as \(name):<model>.") {
                    CommitField(value: c.providers.first { $0.name == name }?.baseUrl ?? "", mono: true) { v in
                        let list: [JSONValue] = c.providers.map { p in
                            var o: [String: JSONValue] = ["name": .string(p.name), "baseUrl": .string(p.name == name ? v : p.baseUrl)]
                            if let k = p.apiKeyEnv { o["apiKeyEnv"] = .string(k) }
                            return .object(o)
                        }
                        patch(["providers": .array(list)])
                    }
                }
            }
        }
    }

    static let minimaxDefault = "minimax:MiniMax-M3.1-Flash"
    static let geminiDefault = "gemini:gemini-4-neon"
    static let chatgptDefault = "chatgpt:gpt-6.2-sol"

    @ViewBuilder private func profileBody(_ state: AppState) -> some View {
        Text("How Syph runs a model. The improvement loop may propose changes to these too.").font(.sans(12.5)).foregroundStyle(Palette.faint)
        Row(name: "Model", sub: nil) { ModelPicker(model: Binding(get: { profileRef }, set: { profileRef = $0 })) }
        if let p = profile {
            let strategy = p["strategy"]?.string ?? ""
            Row(name: "Strategy", sub: state.strategies.first { $0.name == strategy }?.description) {
                Picker("", selection: Binding(get: { strategy }, set: { saveProfile(["strategy": .string($0)]) })) {
                    ForEach(state.strategies, id: \.name) { s in Text(s.name).tag(s.name) }
                }
                .labelsHidden().frame(width: 200)
            }
            if strategy == "cascade" {
                Row(name: "Escalate to", sub: "Used when a check of this model's answer fails.") {
                    ModelPicker(model: Binding(get: { p["escalateTo"]?.string }, set: { if let m = $0 { saveProfile(["escalateTo": .string(m)]) } }))
                }
            }
            Row(name: "Few-shot examples", sub: "Good past answers shown to the model for similar requests.") {
                NumberBox(value: p["fewShot"]?.number ?? 0, step: 1, range: 0...5) { saveProfile(["fewShot": .number($0)]) }
            }
            Row(name: "Context window", sub: (p["contextWindowSet"]?.bool == true ? "Your limit, in tokens. " : "The model's full window, read from the provider. ") + "Older turns are summarised past 60%.") {
                HStack(spacing: 6) {
                    if p["contextWindowSet"]?.bool == true {
                        Button("Use maximum") { saveProfile(["contextWindowSet": .bool(false)]) }.buttonStyle(.syph(.ghost, small: true))
                    }
                    NumberBox(value: p["contextWindow"]?.number ?? 8192, step: 1024, range: 2048...10_000_000) { saveProfile(["contextWindow": .number($0), "contextWindowSet": .bool(true)]) }
                }
            }
            Row(name: "Native tool calling", sub: "Turn off for local models that don't support tools; Syph uses a text protocol instead.") {
                SmallToggle(label: "Native tool calling", on: Binding(get: { p["nativeTools"]?.bool == true }, set: { saveProfile(["nativeTools": .bool($0)]) }))
            }
        }
    }

    @ViewBuilder private func longBody() -> some View {
        let agent = cfg["agent"] ?? [:]
        ForEach(Self.longRows, id: \.key) { r in
            Row(name: r.name, sub: r.sub) {
                NumberBox(value: agent[r.key]?.number ?? 0, step: r.key.hasPrefix("maxUsd") ? 0.1 : 1, range: r.min...r.max) { v in setAgent(r.key, .number(v)) }
            }
        }
        Row(name: "Git checkpoints", sub: "After each finished plan step, save the linked repo's state on a side ref (refs/syph/checkpoints). Never touches your branch, never pushes.") {
            SmallToggle(label: "Git checkpoints", on: Binding(get: { agent["gitCheckpoints"]?.bool == true }, set: { setAgent("gitCheckpoints", .bool($0)) }))
        }
        Row(name: "Load app tools on demand", sub: "Connector and MCP tools are sent to the model only once a chat asks for them, which saves tokens on every step.") {
            SmallToggle(label: "Load app tools on demand", on: Binding(get: { agent["lazyTools"]?.bool == true }, set: { setAgent("lazyTools", .bool($0)) }))
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Commands scheduled Tasks may run").font(.sans(13.5, weight: .medium))
            Text("One per line, matched at the start (for example npm test). Everything else that asks first is declined in Tasks unless YOLO for Tasks is on.").font(.sans(12)).foregroundStyle(Palette.faint)
            CommitArea(value: (cfg["approval"]?["taskCommands"]?.array ?? []).compactMap(\.string).joined(separator: "\n")) { v in
                patch(["approval": ["taskCommands": .array(v.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { .string($0) })]])
            }
        }
        let allowed = (cfg["approval"]?["allowCommands"]?.array ?? []).compactMap(\.string)
        if !allowed.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Always-allowed commands").font(.sans(13.5, weight: .medium))
                Text("Chosen with “Always allow” in chat. They run without asking.").font(.sans(12)).foregroundStyle(Palette.faint)
                FlowLayout(spacing: 6) {
                    ForEach(allowed, id: \.self) { cmd in
                        HStack(spacing: 4) {
                            Text(cmd).font(.mono(11.5)).lineLimit(1)
                            Button { patch(["approval": ["allowCommands": .array(allowed.filter { $0 != cmd }.map { .string($0) })]]) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                                .buttonStyle(.plain).help("Stop allowing \(cmd)")
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4).background(Palette.surface2, in: Capsule())
                    }
                }
            }
        }
    }

    struct LongRow { var key: String; var name: String; var sub: String; var min: Double; var max: Double }
    static let longRows: [LongRow] = [
        .init(key: "shortSteps", name: "Steps for a quick request", sub: "Past this, Syph is asked to plan the rest. A plan of three or more steps, or an approved contract, makes it a long task.", min: 5, max: 500),
        .init(key: "maxUsdPerRun", name: "Spend for a quick request (USD)", sub: "0 means no cap.", min: 0, max: 50),
        .init(key: "maxMinutes", name: "Minutes for a quick request", sub: "0 means no cap.", min: 0, max: 600),
        .init(key: "longSteps", name: "Steps for a long task", sub: "0 means no cap: it keeps going until the work is done.", min: 0, max: 100000),
        .init(key: "longMinutes", name: "Minutes for a long task", sub: "0 means no cap. Runs can go for hours.", min: 0, max: 100000),
        .init(key: "maxUsdPerLongRun", name: "Spend for a long task (USD)", sub: "0 means no cap. The daily chat budget below still applies: raise it for long runs.", min: 0, max: 1000),
        .init(key: "reviewAfterErrors", name: "Review a run after this many failed calls", sub: "Syph works out what it was missing and proposes a fix (a tool, a skill, a rule) in Evolve. 0 turns this off.", min: 0, max: 100),
        .init(key: "maxThreads", name: "Max concurrent project threads", sub: "How many worker threads a project coordinator can run at the same time.", min: 1, max: 10),
        .init(key: "coordinatorWakesPerHour", name: "Max coordinator auto-wakeups per hour", sub: "How many times per hour the coordinator can automatically wake to follow up on finished threads.", min: 0, max: 60),
    ]

    // MARK: Actions

    private func loadRaw() async {
        if let r = try? await app.backend?.json("GET", "/state", as: JSONValue.self) { raw = r }
        if profileRef == nil { profileRef = app.state?.config.defaults.chatModel }
    }

    private func loadProfile() async {
        guard let profileRef else { return }
        profile = try? await app.backend?.json("GET", "/profiles/\(SkillsView.enc(profileRef))", as: JSONValue.self)
    }

    private func patch(_ p: JSONValue) {
        attempt(app) {
            try await app.backend?.updateSettings(p)
            await app.refresh()
            await loadRaw()
        }
    }

    private func setAgent(_ key: String, _ v: JSONValue) {
        var a = cfg["agent"] ?? [:]
        if case .object(var o) = a { o[key] = v; a = .object(o) } else { a = .object([key: v]) }
        patch(["agent": a])
    }

    private func setDefaults(chat model: String) {
        var d = app.state?.config.defaults.json ?? [:]
        if case .object(var o) = d { o["chatModel"] = .string(model); o["taskModel"] = .string(model); d = .object(o) }
        patch(["defaults": d])
    }

    private func saveProfile(_ change: [String: JSONValue]) {
        guard let profileRef, case .object(var o)? = profile else { return }
        for (k, v) in change { o[k] = v }
        profile = .object(o)
        attempt(app) { _ = try await app.backend?.raw("PUT", "/profiles/\(SkillsView.enc(profileRef))", body: try JSONEncoder().encode(JSONValue.object(o))) }
    }

    private func changed() {
        usageBump += 1
        Task {
            await app.refresh()
            await app.loadModels()
            await loadRaw()
        }
    }

    private func exportData() {
        attempt(app) {
            guard let r = try await app.backend?.exportData() else { return }
            exported = "\(r.sftCount) SFT and \(r.dpoCount) DPO examples written next to \(r.sft)"
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.sft)])
        }
    }
}

extension JSONValue {
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    var number: Double? { if case .number(let n) = self { return n }; return nil }
    var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
}

/// A settings row: name and explanation on the left, the control on the right.
struct Row<Control: View>: View {
    var name: String
    var sub: String?
    @ViewBuilder var control: () -> Control
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.sans(13.5, weight: .medium))
                if let sub, !sub.isEmpty { Text(sub).font(.sans(12)).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.vertical, 4)
    }
}

/// A model picker as a field (the Windows ModelPicker, not compact).
struct ModelPicker: View {
    @Binding var model: String?
    var body: some View {
        ModelMenu(model: $model)
            .padding(.horizontal, 10).frame(minWidth: 220, minHeight: 32, alignment: .leading)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.stroke))
    }
}

/// A number box that saves when you press Return or leave it.
struct NumberBox: View {
    var value: Double
    var step: Double = 1
    var range: ClosedRange<Double> = 0...1_000_000
    var commit: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 2) {
            TextField("", text: $text)
                .multilineTextAlignment(.trailing)
                .font(.mono(12.5))
                .focused($focused)
                .onSubmit(save)
                .frame(width: 80)
                .syphField()
            Stepper("", value: Binding(get: { Double(text) ?? value }, set: { v in text = Self.fmt(v); save() }), in: range, step: step).labelsHidden()
        }
        .onAppear { text = Self.fmt(value) }
        .onChange(of: value) { _, v in if !focused { text = Self.fmt(v) } }
        .onChange(of: focused) { _, f in if !f { save() } }
    }

    static func fmt(_ v: Double) -> String { v.rounded() == v ? String(Int(v)) : String(v) }

    private func save() {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")) else { text = Self.fmt(value); return }
        let c = min(max(v, range.lowerBound), range.upperBound)
        text = Self.fmt(c)
        if c != value { commit(c) }
    }
}

/// A text field that saves when you press Return or leave it.
struct CommitField: View {
    var value: String
    var mono = false
    var commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        TextField("", text: $text)
            .font(mono ? .mono(12.5) : .sans(13.5))
            .focused($focused)
            .onSubmit { if text != value { commit(text) } }
            .syphField()
            .onAppear { text = value }
            .onChange(of: focused) { _, f in if !f && text != value { commit(text) } }
    }
}

/// A multi-line box that saves when you leave it.
struct CommitArea: View {
    var value: String
    var commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        TextEditor(text: $text)
            .font(.mono(12.5))
            .scrollContentBackground(.hidden)
            .focused($focused)
            .frame(minHeight: 64)
            .padding(6)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.stroke))
            .onAppear { text = value }
            .onChange(of: focused) { _, f in if !f && text != value { commit(text) } }
    }
}

private struct ProviderCard<Content: View>: View {
    var icon: String
    var title: String
    var text: String
    var on: Bool?
    var onText: String
    var offText: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(system: icon, color: Palette.muted, size: 34)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title).font(.sans(15, weight: .semibold))
                    Spacer()
                    if let on { Text(on ? "● \(onText)" : "○ \(offText)").font(.sans(12)).foregroundStyle(on ? Palette.ok : Palette.faint) }
                }
                Text(text).font(.sans(13)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                content()
            }
        }
        .padding(14)
        .background(Palette.surface2.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Add, check, replace or remove a provider key. The engine only ever returns a masked form of it.
struct ProviderKey: View {
    @Environment(MacModel.self) private var app
    var provider: String
    var placeholder: String
    var link: (String, String)
    var hint: String
    var onChange: () -> Void
    @State private var status: KeyStatus?
    @State private var editing = false
    @State private var value = ""
    @State private var busy: String?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("API key").font(.sans(12.5, weight: .medium)).foregroundStyle(Palette.muted)
            if let status {
                if status.set && !editing {
                    HStack(spacing: 8) {
                        Text(status.masked ?? "••••").font(.mono(12.5))
                        Text(status.source == "environment" ? "From the .env next to Syph or the environment" : "Saved in Settings").font(.sans(12)).foregroundStyle(Palette.faint)
                        Spacer()
                        Button { run("check") { try await app.backend?.checkProviderKey(provider) } } label: { Label(busy == "check" ? "Checking…" : "Check", systemImage: "arrow.clockwise") }
                            .buttonStyle(.syph(.ghost, small: true)).disabled(busy != nil)
                        Button("Replace") { editing = true }.buttonStyle(.syph(.ghost, small: true)).disabled(busy != nil)
                        if status.source == "settings" {
                            Button { run("remove") { try await app.backend?.removeProviderKey(provider) } } label: { Label("Remove", systemImage: "trash") }
                                .buttonStyle(.syph(.danger, small: true)).disabled(busy != nil)
                        }
                    }
                    if let check = status.check { CheckLine(check: check) }
                } else {
                    HStack(spacing: 8) {
                        SecureField(placeholder, text: $value).font(.mono(12.5)).syphField().onSubmit(save)
                        Button(busy == "save" ? "Checking…" : "Save key", action: save).buttonStyle(.syph(.tonal, small: true))
                            .disabled(value.trimmingCharacters(in: .whitespaces).isEmpty || busy != nil)
                        if status.set { Button("Cancel") { editing = false; value = ""; error = nil }.buttonStyle(.syph(.ghost, small: true)) }
                    }
                    (Text("Get one at ") + Text((try? AttributedString(markdown: "[\(link.0)](\(link.1))")) ?? AttributedString(link.0)) + Text(hint))
                        .font(.sans(12)).foregroundStyle(Palette.faint).tint(Palette.accent)
                }
            }
            if let error { InlineError(text: error) { self.error = nil } }
        }
        .task {
            status = try? await app.backend?.providerKey(provider)
            editing = status?.set != true
        }
    }

    private func save() {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, busy == nil else { return }
        run("save") { try await app.backend?.saveProviderKey(provider, key: key) }
    }

    private func run(_ kind: String, _ work: @escaping @MainActor () async throws -> KeyStatus?) {
        busy = kind
        error = nil
        Task {
            do {
                let s = try await work()
                status = s
                if kind != "check" {
                    value = ""
                    editing = s?.set != true
                    onChange()
                }
            } catch { self.error = error.localizedDescription }
            busy = nil
        }
    }
}

private struct CheckLine: View {
    var check: KeyCheck
    var body: some View {
        if !check.ok {
            Text(check.error ?? "The key didn't work.").font(.sans(12.5)).foregroundStyle(Palette.err)
        } else {
            let parts = ["Key works"] + [check.usage.map { "\(Fmt.usd($0)) used" }, check.limitRemaining.map { "\(Fmt.usd($0)) left on this key" }, check.freeTier == true ? "free tier" : nil].compactMap { $0 }
            Label(parts.joined(separator: " · "), systemImage: "checkmark").font(.sans(12.5)).foregroundStyle(Palette.ok)
        }
    }
}

/// Sign in with a ChatGPT Plus/Pro account (the Codex CLI's OAuth flow).
private struct ChatGptConnect: View {
    @Environment(MacModel.self) private var app
    var onChange: () -> Void
    struct Status: Decodable { var connected: Bool; var email: String?; var plan: String?; var pending: Bool?; var manual: Bool?; var authUrl: String?; var error: String? }
    @State private var status: Status?
    @State private var busy = false
    @State private var pasted = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Account").font(.sans(12.5, weight: .medium)).foregroundStyle(Palette.muted)
            if let s = status {
                if s.connected && s.pending != true {
                    HStack(spacing: 8) {
                        Label("Signed in" + (s.email.map { " as \($0)" } ?? "") + (s.plan.map { " · \($0.capitalized)" } ?? ""), systemImage: "checkmark").font(.sans(12.5)).foregroundStyle(Palette.ok)
                        Spacer()
                        Button { signIn() } label: { Label("Sign in again", systemImage: "person.badge.key") }.buttonStyle(.syph(.ghost, small: true)).disabled(busy)
                        Button { act({ try await app.backend?.json("DELETE", "/chatgpt", as: Status.self) }, done: true) } label: { Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right") }
                            .buttonStyle(.syph(.danger, small: true)).disabled(busy)
                    }
                } else if s.pending == true {
                    HStack(spacing: 8) {
                        Text("Finish signing in in your browser.").font(.sans(12.5)).foregroundStyle(Palette.muted)
                        if let u = s.authUrl, let url = URL(string: u) { Link("Open the sign-in page again", destination: url).font(.sans(12.5)) }
                        Spacer()
                        Button { act({ try await app.backend?.json("POST", "/chatgpt/cancel", [:], as: Status.self) }) } label: { Label("Cancel", systemImage: "xmark") }
                            .buttonStyle(.syph(.ghost, small: true)).disabled(busy)
                    }
                    HStack(spacing: 8) {
                        TextField("http://localhost:1455/auth/callback?code=…", text: $pasted).font(.mono(12)).syphField()
                        Button("Finish") {
                            let u = pasted
                            act({ try await app.backend?.json("POST", "/chatgpt/complete", ["url": .string(u)], as: Status.self) }, done: true)
                            pasted = ""
                        }
                        .buttonStyle(.syph(.tonal, small: true)).disabled(pasted.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                    }
                    Text(s.manual == true
                         ? "Another app (likely the Codex CLI) is using port 1455, so Syph can't catch the sign-in on its own. After you sign in, copy the whole address from the browser's address bar and paste it here."
                         : "If the browser shows a page that can't be reached after you sign in, copy its whole address and paste it here.")
                        .font(.sans(12)).foregroundStyle(Palette.faint)
                    if let e = s.error { Text(e).font(.sans(12.5)).foregroundStyle(Palette.err) }
                } else {
                    Button { signIn() } label: { Label("Sign in with ChatGPT", systemImage: "person.badge.key") }.buttonStyle(.syph(.tonal, small: true)).disabled(busy)
                    Text("Uses your ChatGPT Plus or Pro plan the way the Codex CLI does, so replies count against your plan's limits instead of an API bill. OpenAI tolerates this but doesn't officially support it, so it can stop working at any time; your other providers are unaffected. Tokens are kept in the secrets folder of your Syph data folder.")
                        .font(.sans(12)).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let error { InlineError(text: error) { self.error = nil } }
        }
        .task { status = (try? await app.backend?.json("GET", "/chatgpt", as: Status.self)) ?? Status(connected: false) }
        .task(id: status?.pending) {
            guard status?.pending == true else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let s = try? await app.backend?.json("GET", "/chatgpt", as: Status.self) else { continue }
                status = s
                if s.connected && s.pending != true { onChange(); return }
            }
        }
    }

    private func signIn() {
        act({
            let s = try await app.backend?.json("POST", "/chatgpt/login", [:], as: Status.self)
            if let u = s?.authUrl, let url = URL(string: u) { NSWorkspace.shared.open(url) }
            return s
        })
    }

    private func act(_ work: @escaping @MainActor () async throws -> Status?, done: Bool = false) {
        busy = true
        error = nil
        Task {
            do {
                if let s = try await work() { status = s }
                if done { onChange() }
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

/// The provider's usage meters, with a refresh.
struct UsageCard: View {
    @Environment(MacModel.self) private var app
    var provider: String
    var bump = 0
    @State private var usage: ProviderUsage?
    @State private var fresh = 0

    var body: some View {
        Group {
            if let usage {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(provider == "minimax" || provider == "chatgpt" ? "Plan usage" : provider == "gemini" ? "Monthly free credit" : "Balance").font(.sans(12)).foregroundStyle(Palette.faint)
                        Spacer()
                        IconButton(system: "arrow.clockwise", help: "Refresh", size: 11) { fresh += 1 }
                    }
                    if usage.meters.isEmpty {
                        Text(usage.error ?? (provider == "chatgpt" ? "Shown after your first reply from a ChatGPT model." : "Nothing to show.")).font(.sans(12)).foregroundStyle(Palette.faint)
                    }
                    ForEach(usage.meters, id: \.label) { m in MeterView(m: m) }
                    if provider == "minimax", let u = URL(string: "https://platform.minimax.io/console/usage") { Link("See usage on MiniMax", destination: u).font(.sans(12)) }
                    if provider == "gemini", let u = URL(string: "https://aistudio.google.com/usage") { Link("Check Google AI Studio billing", destination: u).font(.sans(12)) }
                }
                .padding(12)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .task(id: "\(bump)|\(fresh)") { usage = try? await app.backend?.usage(provider, model: nil, fresh: bump + fresh > 0) }
    }
}

struct MeterView: View {
    var m: UsageMeter
    var body: some View {
        let f = m.fraction
        let color = f >= 0.95 ? Palette.err : f >= 0.8 ? Palette.warn : Palette.ok
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(m.label).font(.sans(12.5))
                Spacer()
                Text("\(Int((f * 100).rounded()))% used").font(.sans(12)).foregroundStyle(Palette.faint)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.surface3)
                    Capsule().fill(color).frame(width: max(3, g.size.width * f))
                }
            }
            .frame(height: 5)
            Text(amount + (m.resetsAt.map { " · resets \(Fmt.resetsIn($0))" } ?? "")).font(.sans(11.5)).foregroundStyle(Palette.faint)
        }
    }
    private var amount: String {
        let left = max(0, m.total - m.used)
        switch m.unit {
        case "percent": return "\(Int(left.rounded()))% left"
        case "usd": return "\(Fmt.usd(left)) left of \(Fmt.usd(m.total))"
        default: return "\(Int(left).formatted()) of \(Int(m.total).formatted()) requests left"
        }
    }
}

/// Light, dark or the system's.
struct ThemePicker: View {
    @AppStorage("syph.theme") private var theme = "system"
    var body: some View {
        Row(name: "Theme", sub: "Match the system, or keep Syph light or dark.") {
            Picker("", selection: $theme) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 220)
        }
    }
}

/// The Mac's own settings: menu bar item, login item, Quick Ask, notifications and the engine.
struct MacSettings: View {
    @Environment(MacModel.self) private var app
    @AppStorage("syph.menuBar") private var menuBar = true
    @AppStorage("syph.quickAsk") private var quickAsk = true
    @AppStorage("syph.notify") private var notify = true
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Row(name: "Show in the menu bar", sub: "Start a chat, see what's running and approve tools from the menu bar. Syph keeps running when its window is closed.") {
                SmallToggle(label: "Show in the menu bar", on: $menuBar)
            }
            Row(name: "Open at login", sub: "Start Syph when you log in, so scheduled Tasks run without opening it.") {
                SmallToggle(label: "Open at login", on: Binding(get: { loginItem }, set: { setLogin($0) }))
            }
            if let loginError { InlineError(text: loginError) { self.loginError = nil } }
            Row(name: "Quick Ask with ⌥Space", sub: "A small floating box from anywhere: type, press Return, and the answer opens in Syph.") {
                SmallToggle(label: "Quick Ask", on: Binding(get: { quickAsk }, set: { quickAsk = $0; QuickAsk.shared.registerHotKey() }))
            }
            Row(name: "Notifications", sub: "Tell me when a chat finishes while Syph is in the background, and when a tool needs my approval (you can allow it from the notification).") {
                SmallToggle(label: "Notifications", on: $notify)
            }
            Row(name: "Engine", sub: app.engine.statusText) {
                HStack(spacing: 6) {
                    Button("Show log") { NSWorkspace.shared.activateFileViewerSelecting([EngineHost.logURL]) }.buttonStyle(.syph(.ghost, small: true))
                    Button("Restart") { Task { await app.reconnect() } }.buttonStyle(.syph(.ghost, small: true))
                }
            }
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "macOS didn't allow it: \(error.localizedDescription). You can add Syph under System Settings › General › Login Items."
        }
        loginItem = SMAppService.mainApp.status == .enabled
    }
}
