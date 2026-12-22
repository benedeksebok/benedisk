import AppKit
import UniformTypeIdentifiers

/// The "Open With" submenu: the apps that can open every selected file, the default app first,
/// plus "Other…" to pick any app. With "Set as default" ticked, the chosen app also becomes
/// the default app for the selected files' types, so Open (Enter, double-click) uses it from then on.
final class OpenWithMenu: NSObject, NSMenuDelegate {
    /// The files the menu works on; asked each time the menu opens.
    var files: () -> [URL] = { [] }
    var onError: (String, String) -> Void = { _, _ in }

    private let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private var setAsDefault: Bool { checkbox.state == .on }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let urls = files()
        guard !urls.isEmpty else { return }

        let defaults = Set(urls.compactMap { NSWorkspace.shared.urlForApplication(toOpen: $0)?.standardizedFileURL })
        let apps = Self.applications(for: urls)
        // Show the default app first only if every file has the same one.
        let common = defaults.count == 1 ? defaults.first : nil
        let ordered = apps.filter { $0 == common } + apps.filter { $0 != common }
        for app in ordered {
            let name = Self.displayName(app) + (app == common ? " (default)" : "")
            let item = menu.addItem(withTitle: name, action: #selector(openWithApp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = app
            item.image = Self.icon(app)
            if app == common, ordered.count > 1 { menu.addItem(.separator()) }
        }
        if ordered.isEmpty { menu.addItem(withTitle: "No Suitable Application", action: nil, keyEquivalent: "").isEnabled = false }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Other…", action: #selector(openWithOther), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(checkboxItem(for: urls))
    }

    /// A checkbox inside the menu, so ticking it does not close the menu.
    private func checkboxItem(for urls: [URL]) -> NSMenuItem {
        checkbox.state = .off  // never carried over from an earlier menu, so a default is not changed by accident
        let kinds = Set(urls.map { $0.pathExtension.isEmpty ? Self.typeName(of: $0) : "." + $0.pathExtension.lowercased() })
        checkbox.title = kinds.count == 1 ? "Set as default for \(kinds.first!) files" : "Set as default for these file types"
        checkbox.font = .menuFont(ofSize: 0)
        checkbox.sizeToFit()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: checkbox.frame.width + 34, height: checkbox.frame.height + 6))
        checkbox.setFrameOrigin(NSPoint(x: 14, y: 3))
        checkbox.removeFromSuperview()
        view.addSubview(checkbox)
        let item = NSMenuItem()
        item.view = view
        return item
    }

    @objc private func openWithApp(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? URL else { return }
        open(with: app)
    }

    @objc private func openWithOther() {
        let wantsDefault = setAsDefault
        let panel = NSOpenPanel()
        panel.title = "Choose an Application"
        panel.prompt = "Open"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        let box = NSButton(checkboxWithTitle: "Set as default for these file types", target: nil, action: nil)
        box.state = wantsDefault ? .on : .off
        box.sizeToFit()
        panel.accessoryView = box
        panel.isAccessoryViewDisclosed = true
        guard panel.runModal() == .OK, let app = panel.url else { return }
        open(with: app, setDefault: box.state == .on)
    }

    private func open(with app: URL, setDefault: Bool? = nil) {
        let urls = files()
        guard !urls.isEmpty else { return }
        if setDefault ?? setAsDefault { makeDefault(app, for: urls) }
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { [onError] _, error in
            guard let error else { return }
            DispatchQueue.main.async { onError("\(Self.displayName(app)) could not open the file", error.localizedDescription) }
        }
    }

    private func makeDefault(_ app: URL, for urls: [URL]) {
        var types: [UTType] = []
        for url in urls {
            guard let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType, !types.contains(type) else { continue }
            types.append(type)
        }
        for type in types {
            NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type) { [onError] error in
                guard let error else { return }
                DispatchQueue.main.async {
                    onError("\(Self.displayName(app)) could not be set as the default for \(type.localizedDescription ?? type.identifier)",
                            error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Applications

    /// Apps that can open every one of the files, each app once, sorted by name.
    static func applications(for urls: [URL]) -> [URL] {
        var common: [URL]?
        for url in urls {
            let apps = NSWorkspace.shared.urlsForApplications(toOpen: url).map(\.standardizedFileURL)
            common = common.map { previous in previous.filter(apps.contains) } ?? apps
        }
        // The same app can be installed in several places (for example a copy in a build folder): keep the first one.
        var seen = Set<String>(), result: [URL] = []
        for app in common ?? [] {
            let id = Bundle(url: app)?.bundleIdentifier ?? app.path
            if seen.insert(id).inserted { result.append(app) }
        }
        return result.sorted { displayName($0).localizedStandardCompare(displayName($1)) == .orderedAscending }
    }

    static func displayName(_ app: URL) -> String {
        let name = FileManager.default.displayName(atPath: app.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private static func icon(_ app: URL) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: app.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    private static func typeName(of url: URL) -> String {
        (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.localizedDescription ?? "these"
    }
}
