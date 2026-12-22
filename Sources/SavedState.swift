import Foundation

/// The state recorded with the “View › Save State” command.
///
/// The app keeps writing its settings while in use. Saving makes a copy of them,
/// and at launch the copy is restored, so the last saved state is always loaded.
/// If nothing has been saved yet, the app continues where it was last closed.
enum SavedState {
    private static let key = "savedState"
    static let windowFrame = "savedWindowFrame", sidebarWidth = "savedSidebarWidth"
    static let panelRatio = "savedPanelRatio", activeRight = "savedActiveRight"

    private static let keys = ["left", "right"].flatMap { side in ["tabs", "tab", "sort", "ascending"].map { "\(side).\($0)" } }
        + ["showHidden", "hidePreview"]

    static func value<T>(_ name: String) -> T? { UserDefaults.standard.dictionary(forKey: key)?[name] as? T }

    static func save(_ extra: [String: Any]) {
        var state = extra
        for k in keys { state[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set(state, forKey: key)
    }

    /// Call before the main window is created.
    static func restore() {
        guard let state = UserDefaults.standard.dictionary(forKey: key) else { return }
        for k in keys { UserDefaults.standard.set(state[k], forKey: k) }
    }
}
