import SwiftUI
import AppKit
import CoreSpotlight
import QuickLook

/// The main window: the sidebar on the left, the page on the right, like the Windows app.
struct MainWindow: View {
    @Environment(MacModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @State private var columns = NavigationSplitViewVisibility.all
    @Bindable private var previewer = FilePreviewer.shared

    var body: some View {
        @Bindable var app = app
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 262, max: 340)
        } detail: {
            ZStack {
                Palette.bg.ignoresSafeArea()
                if app.ready {
                    Detail(route: app.route)
                        .id(app.route.navKey)
                } else {
                    StartupView()
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .background(Palette.bg)
        .sheet(isPresented: $app.searchOpen) { SearchPalette().environment(app) }
        .onAppear { app.openWindow = openWindow }
        .onOpenURL { DeepLink.open($0, app: app) }
        .onContinueUserActivity(Handoff.chatActivity) { Handoff.continueActivity($0, app: app) }
        .onContinueUserActivity(CSSearchableItemActionType) { Spotlight.open($0, app: app) }
        .quickLookPreview($previewer.url)
        .modifier(InterfaceModalHost())
    }
}

/// The page for a route.
struct Detail: View {
    var route: Route
    var body: some View {
        switch route {
        case .chat(let id): ChatScreen(chatId: id, projectId: nil)
        case .newChat(let projectId): ChatScreen(chatId: nil, projectId: projectId)
        case .projects: ProjectsView()
        case .project(let id): ProjectDetailView(projectId: id)
        case .tasks: TasksView()
        case .evolve: EvolveView()
        case .skills: SkillsView()
        case .connectors: ConnectorsView()
        case .settings(let section): SettingsView(section: section)
        case .phone: PhoneView()
        case .page(let ext, let id): InterfacePage(ext: ext, id: id)
        }
    }
}

/// While the engine starts (or if it can't).
struct StartupView: View {
    @Environment(MacModel.self) private var app

    var body: some View {
        VStack(spacing: 18) {
            if let error = app.error {
                SyphMark(size: 44, color: Palette.muted)
                Text("Syph couldn't start").font(.serif(32))
                Text(error).font(.sans(13)).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                    .textSelection(.enabled).frame(maxWidth: 560)
                HStack(spacing: 10) {
                    Button("Try again") { Task { await app.reconnect() } }.buttonStyle(.syphPrimary)
                    Button("Open the engine log") { NSWorkspace.shared.open(EngineHost.logURL) }.buttonStyle(.syphTonal)
                }
            } else {
                LivingMark(size: 56, mode: .loading)
                Text("Starting Syph…").font(.sans(14)).foregroundStyle(Palette.muted)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// syph://chat/<id>, syph://new?text=…, syph://projects, syph://tasks, syph://settings
enum DeepLink {
    @MainActor
    static func open(_ url: URL, app: MacModel) {
        guard url.scheme == "syph" else { return }
        let parts = ([url.host() ?? ""] + url.pathComponents.filter { $0 != "/" }).filter { !$0.isEmpty }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch parts.first {
        case "chat": if parts.count > 1 { app.openChat(parts[1]) } else { app.newChat() }
        case "new": app.newChat(draft: q.first { $0.name == "text" }?.value)
        case "projects": app.go(.projects)
        case "tasks": app.go(.tasks)
        case "settings": app.go(.settings(section: parts.count > 1 ? parts[1] : nil))
        case "phone": app.go(.phone)
        default: break
        }
        app.showMainWindow()
    }
}
