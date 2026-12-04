import Foundation

/// Where the main window is: the same places as the Windows app's routes (ui/src/App.tsx).
enum Route: Hashable {
    /// A chat; nil is a new chat (optionally in a project).
    case chat(String?)
    case newChat(projectId: String?)
    case projects
    case project(String)
    case tasks
    case evolve
    case skills
    case connectors
    case settings(section: String?)
    case phone
    /// A page Syph added to the sidebar (Interface).
    case page(ext: String, id: String)

    var chatId: String? {
        if case .chat(let id) = self { return id }
        return nil
    }

    /// The sidebar row this route lights up.
    var navKey: String {
        switch self {
        case .chat(let id): return "chat:\(id ?? "new")"
        case .newChat: return "chat:new"
        case .projects, .project: return "projects"
        case .tasks: return "tasks"
        case .evolve: return "evolve"
        case .skills: return "skills"
        case .connectors: return "connectors"
        case .settings: return "settings"
        case .phone: return "phone"
        case .page(let ext, let id): return "page:\(ext)/\(id)"
        }
    }
}
