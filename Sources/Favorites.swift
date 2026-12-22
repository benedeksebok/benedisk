import AppKit

/// A favorite folder. The custom name appears only in the list; the folder name on disk does not change.
struct Favorite: Equatable {
    let path: String
    var customName: String?

    var url: URL { URL(fileURLWithPath: path) }
    var folderName: String { path == "/" ? "/" : FileManager.default.displayName(atPath: path) }
    var title: String { customName ?? folderName }
}

/// The list of favorites, shared by both panels.
enum Favorites {
    static let changed = Notification.Name("FavoritesChanged")
    private static let key = "favorites"

    static var all: [Favorite] {
        (UserDefaults.standard.array(forKey: key) ?? []).compactMap { entry in
            if let path = entry as? String { return Favorite(path: path) }  // up to version 1.2 only the path was saved
            guard let d = entry as? [String: String], let path = d["path"] else { return nil }
            return Favorite(path: path, customName: d["name"])
        }
    }

    private static func store(_ list: [Favorite]) {
        UserDefaults.standard.set(list.map { f in
            var d = ["path": f.path]
            d["name"] = f.customName
            return d
        }, forKey: key)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    static func contains(_ url: URL) -> Bool { all.contains { $0.path == url.path } }

    static func toggle(_ url: URL) {
        if contains(url) { remove(url.path) } else { store(all + [Favorite(path: url.path)]) }
    }

    static func remove(_ path: String) { store(all.filter { $0.path != path }) }

    /// An empty name restores the folder's original name.
    static func rename(_ path: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = all
        guard let i = list.firstIndex(where: { $0.path == path }) else { return }
        let old = list[i]
        list[i].customName = name.isEmpty || name == old.folderName ? nil : name
        if list[i] != old { store(list) }
    }
}

/// The “Edit Favorites” window: rename in place, remove with the – button at the end of the row.
final class FavoritesWindow: NSWindow, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let placeholder = makeLabel("No favorite folders yet.\nPress ⌘D to add the open folder.", size: 13)
    private var items: [Favorite] = []

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 360),
                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        title = "Edit Favorites"
        minSize = NSSize(width: 400, height: 220)
        backgroundColor = Theme.bar
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        delegate = self

        let column = NSTableColumn(identifier: .init("favorite"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.headerView = nil
        table.style = .fullWidth
        table.rowHeight = 46
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.backgroundColor = Theme.background
        table.selectionHighlightStyle = .none
        table.dataSource = self
        table.delegate = self

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = Theme.background
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        let hint = makeLabel("Click a name to rename it. This changes only the name shown in the list, not the folder's name.", size: 11)
        let bottom = NSStackView(views: [hint])
        bottom.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        bottom.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let stack = NSStackView(views: [scroll, bottom])
        stack.orientation = .vertical
        stack.distribution = .fill
        stack.spacing = 0
        let content = ColorView(Theme.bar)
        content.frame = contentLayoutRect
        content.fill(stack)
        for v in stack.arrangedSubviews { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        placeholder.alignment = .center
        placeholder.maximumNumberOfLines = 2
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        contentView = content
        center()
        setFrameAutosaveName("Favorites")
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: Favorites.changed, object: nil)
        reload()
    }

    @objc private func reload() {
        items = Favorites.all
        placeholder.isHidden = !items.isEmpty
        table.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let view = FavoriteRow(item)
        view.onRename = { Favorites.rename(item.path, to: $0) }
        view.onRemove = { [weak self] in
            self?.makeFirstResponder(nil)  // do not lose a rename left unfinished in another row
            Favorites.remove(item.path)
        }
        return view
    }

    func windowWillClose(_ notification: Notification) { makeFirstResponder(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { performClose(nil) } else { super.keyDown(with: event) }
    }
}

private final class FavoriteRow: NSView, NSTextFieldDelegate {
    var onRename: (String) -> Void = { _ in }
    var onRemove: () -> Void = {}
    private let item: Favorite
    private let name: NSTextField

    init(_ item: Favorite) {
        self.item = item
        name = NSTextField(string: item.title)
        super.init(frame: .zero)
        let exists = FileManager.default.fileExists(atPath: item.path)

        let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: item.path))
        name.isBordered = false
        name.drawsBackground = false
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.textColor = Theme.text
        name.lineBreakMode = .byTruncatingTail
        name.cell?.isScrollable = true
        name.placeholderString = item.folderName
        name.toolTip = "Click to rename"
        name.delegate = self
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let path = makeLabel((item.path as NSString).abbreviatingWithTildeInPath + (exists ? "" : " – not found"), size: 11,
                             color: exists ? Theme.secondary : Theme.warning)
        path.toolTip = item.path
        let remove = NSButton(image: NSImage(systemSymbolName: "minus.circle.fill", accessibilityDescription: "Remove \(item.title) from favorites")!,
                              target: self, action: #selector(removeClicked))
        remove.isBordered = false
        remove.symbolConfiguration = .init(pointSize: 16, weight: .regular)
        remove.contentTintColor = Theme.warning
        remove.toolTip = "Remove from favorites"

        for v in [icon, name, path, remove] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 26),
            icon.heightAnchor.constraint(equalToConstant: 26),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            name.trailingAnchor.constraint(equalTo: remove.leadingAnchor, constant: -10),
            name.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            path.leadingAnchor.constraint(equalTo: name.leadingAnchor, constant: 2),
            path.trailingAnchor.constraint(equalTo: name.trailingAnchor),
            path.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 1),
            remove.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            remove.centerYAnchor.constraint(equalTo: centerYAnchor),
            remove.widthAnchor.constraint(equalToConstant: 24),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func removeClicked() { onRemove() }

    func controlTextDidEndEditing(_ obj: Notification) {
        let text = name.stringValue
        if text.trimmingCharacters(in: .whitespaces).isEmpty { name.stringValue = item.folderName }
        // On the next run loop pass, because saving reloads the table and this row gets replaced too.
        DispatchQueue.main.async { [onRename] in onRename(text) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): window?.makeFirstResponder(nil)
        case #selector(NSResponder.cancelOperation(_:)):  // Esc: keeps the previous name
            name.abortEditing()
            name.stringValue = item.title
            window?.makeFirstResponder(nil)
        default: return false
        }
        return true
    }
}
