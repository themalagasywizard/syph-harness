import Foundation
import Observation

/// The app-wide choices the scenes depend on (theme, menu bar item), kept in UserDefaults.
///
/// Not `@AppStorage` on the App. MenuBarExtra writes its `isInserted` binding back while the scenes
/// update; through @AppStorage every write (even of the same value) re-ran the App's body, which updated
/// the menu bar extra again, so the main thread never left that loop and Syph stayed on "Starting Syph…".
/// The binding in SyphMacApp only sets a value that really changed.
@MainActor @Observable
final class Prefs {
    static let shared = Prefs()
    private let defaults = UserDefaults.standard

    var theme: String {
        didSet { if theme != oldValue { defaults.set(theme, forKey: "syph.theme") } }
    }
    var menuBar: Bool {
        didSet { if menuBar != oldValue { defaults.set(menuBar, forKey: "syph.menuBar") } }
    }

    private init() {
        theme = defaults.string(forKey: "syph.theme") ?? "system"
        menuBar = defaults.object(forKey: "syph.menuBar") as? Bool ?? true
    }
}
