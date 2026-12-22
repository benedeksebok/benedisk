import AppKit
import QuickLookUI

/// File search window: a result list that narrows as you type.
final class SearchWindowController: NSWindowController, NSSearchFieldDelegate, NSWindowDelegate {
    private enum Scope: Int { case folder, home, volume }

    private let onReveal: (FileItem) -> Void
    private let field = NSSearchField()
    private let scope = NSPopUpButton()
    private let hidden = NSButton(checkboxWithTitle: "Include hidden and system files", target: nil, action: nil)
    private let table = FileTableView()
    private let status = makeLabel("Type the name of the file, or part of it.", size: 11)
    private let spinner = NSProgressIndicator()

    private var folder = FileManager.default.homeDirectoryForCurrentUser
    private var results: [FileItem] = []
    private var query = SearchQuery("")
    private var search: FileSearch?
    private var summary: FileSearch.Summary?
    private var pending: DispatchWorkItem?
    private var sort: (key: SortKey, ascending: Bool)?
    private var quickLookItems: [URL] = []

    init(onReveal: @escaping (FileItem) -> Void) {
        self.onReveal = onReveal
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 520),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Find Files"
        window.minSize = NSSize(width: 620, height: 300)
        window.backgroundColor = Theme.bar
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.delegate = self
        buildLayout()
        window.center()
        window.setFrameAutosaveName("Search")
    }
    required init?(coder: NSCoder) { fatalError() }

    private func buildLayout() {
        field.placeholderString = "File name or part of it, e.g. invoice 2026 or *.pdf"
        field.font = .systemFont(ofSize: 14)
        field.controlSize = .large
        field.delegate = self
        scope.target = self
        scope.action = #selector(restart)
        hidden.target = self
        hidden.action = #selector(restart)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let columns: [(String, String, CGFloat)] = [("name", "Name", 260), ("folder", "Folder", 300), ("size", "Size", 78), ("modified", "Modified", 132)]
        for (id, title, width) in columns {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = width
            c.minWidth = 60
            c.headerCell.alignment = id == "size" ? .right : .left
            if id != "folder" { c.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: id == "name") }
            table.addTableColumn(c)
        }
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.style = .fullWidth
        ThemedHeaderView.install(on: table)
        table.rowHeight = 22
        table.intercellSpacing = NSSize(width: 8, height: 0)
        table.backgroundColor = Theme.background
        table.allowsMultipleSelection = false
        table.focusRingType = .none
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.onOpen = { [weak self] in self?.reveal() }
        table.onSpace = { [weak self] in self?.toggleQuickLook() }
        table.onSwitchPanel = { [weak self] in self.map { _ = $0.window?.makeFirstResponder($0.field) } }
        table.onCopy = { [weak self] in
            guard let item = self?.selected else { return NSSound.beep() }
            FileClipboard.write([item.url], cut: false)
        }
        let menu = NSMenu()
        for (title, action) in [("Show File in Panel", #selector(reveal)), ("Open", #selector(openFile)),
                                ("Quick Look", #selector(toggleQuickLook)), ("Show in Finder", #selector(revealInFinder))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        table.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.backgroundColor = Theme.background
        scroll.setContentHuggingPriority(.init(1), for: .vertical)

        let place = makeLabel("Where:")
        place.setContentCompressionResistancePriority(.required, for: .horizontal)
        scope.setContentHuggingPriority(.init(240), for: .horizontal)
        let options = NSStackView(views: [place, scope, hidden])
        options.spacing = 8
        let top = NSStackView(views: [field, options])
        top.orientation = .vertical
        top.alignment = .leading
        top.spacing = 8
        top.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 10, right: 12)
        top.setHuggingPriority(.required, for: .vertical)
        field.widthAnchor.constraint(equalTo: top.widthAnchor, constant: -24).isActive = true

        let bottom = NSStackView(views: [spinner, status])
        bottom.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        bottom.heightAnchor.constraint(equalToConstant: 28).isActive = true
        let stack = NSStackView(views: [top, scroll, bottom])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 0
        let content = ColorView(Theme.bar)
        content.frame = window!.contentLayoutRect
        content.fill(stack)
        for v in stack.arrangedSubviews { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        window!.contentView = content
    }

    /// Opens with the active panel's folder. Previous results are kept if the search location is the same.
    func show(in directory: URL) {
        let changed = directory.path != folder.path || scope.numberOfItems == 0
        folder = directory
        let old = max(0, scope.indexOfSelectedItem)
        scope.removeAllItems()
        scope.menu?.addItem(withTitle: "In this folder: \(FileManager.default.displayName(atPath: directory.path))", action: nil, keyEquivalent: "")
        scope.menu?.addItem(withTitle: "Home folder", action: nil, keyEquivalent: "")
        scope.menu?.addItem(withTitle: "Entire drive", action: nil, keyEquivalent: "")
        scope.selectItem(at: old)
        showWindow(nil)
        window?.makeFirstResponder(field)
        if changed, old != Scope.home.rawValue { restart() }
    }

    private var root: URL {
        switch Scope(rawValue: scope.indexOfSelectedItem) ?? .folder {
        case .folder: return folder
        case .home: return FileManager.default.homeDirectoryForCurrentUser
        case .volume: return (try? folder.resourceValues(forKeys: [.volumeURLKey]))?.volume ?? URL(fileURLWithPath: "/")
        }
    }

    // MARK: - Search

    func controlTextDidChange(_ obj: Notification) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.queryChanged() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func queryChanged() {
        let new = SearchQuery(field.stringValue), old = query
        // When narrowing, filtering the existing results is enough, and the running search continues with the new term.
        guard !new.isEmpty, search != nil || summary != nil, summary?.limited != true, new.narrows(old) else { return restart() }
        query = new
        search?.query = new
        setResults(results.filter { new.matches($0.name) })
    }

    @objc private func restart() {
        pending?.cancel()
        search?.cancel()
        search = nil
        summary = nil
        query = SearchQuery(field.stringValue)
        setResults([])
        guard !query.isEmpty else { return }

        let current = FileSearch(root: root, query: query, includeHidden: hidden.state == .on)
        search = current
        spinner.startAnimation(nil)
        updateStatus()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let summary = current.run { batch in
                DispatchQueue.main.async {
                    guard let self, self.search === current else { return }
                    // This batch may have been produced with the earlier, broader query.
                    self.setResults(self.results + batch.filter { self.query.matches($0.name) })
                }
            }
            DispatchQueue.main.async {
                guard let self, self.search === current else { return }
                self.search = nil
                self.summary = summary
                self.updateStatus()
            }
        }
    }

    private func setResults(_ items: [FileItem]) {
        let keep = selected?.url
        results = sort.map { items.sorted(by: $0.key, ascending: $0.ascending) } ?? items
        table.reloadData()
        if let keep, let row = results.firstIndex(where: { $0.url == keep }) {
            table.selectRowIndexes([row], byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        updateStatus()
    }

    private func updateStatus() {
        if search == nil { spinner.stopAnimation(nil) }
        if query.isEmpty { status.stringValue = "Type the name of the file, or part of it."; return }
        var parts = [results.isEmpty && search == nil ? "No results" : Format.count(results.count, "result")]
        if search != nil { parts.append("searching…") }
        if let s = summary {
            if s.limited { parts.append("only the first \(FileSearch.limit) are shown, refine your search") }
            if s.skipped > 0 { parts.append("\(s.skipped == 1 ? "1 folder is" : "\(s.skipped) folders are") unreadable") }
        }
        status.stringValue = parts.joined(separator: " · ")
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            guard !results.isEmpty else { return true }
            if table.selectedRow < 0 { table.select(0) }
            window?.makeFirstResponder(table)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if !field.stringValue.isEmpty { return false }
            window?.performClose(nil)
            return true
        default: return false
        }
    }

    override func cancelOperation(_ sender: Any?) { window?.performClose(nil) }

    func windowWillClose(_ notification: Notification) {
        // Do not keep running in the background once the window is closed; the next opening starts over.
        guard search != nil else { return }
        search?.cancel()
        search = nil
        query = SearchQuery("")
        field.stringValue = ""
        setResults([])
    }

    // MARK: - Results

    private var selected: FileItem? { results.indices.contains(table.selectedRow) ? results[table.selectedRow] : nil }

    @objc private func doubleClicked() { if table.clickedRow >= 0 { reveal() } }
    @objc private func reveal() { if let item = selected { onReveal(item) } }
    @objc private func openFile() { if let item = selected { NSWorkspace.shared.open(item.url) } }
    @objc private func revealInFinder() { if let item = selected { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } }
}

extension SearchWindowController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { results.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { FileRowView() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column else { return nil }
        let item = results[row], id = column.identifier.rawValue
        let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? FileCellView
            ?? FileCellView(identifier: column.identifier, showsIcon: id == "name", alignment: id == "size" ? .right : .left)
        cell.baseColor = id == "name" && !item.isHidden ? Theme.text : Theme.secondary
        switch id {
        case "name":
            cell.textField?.stringValue = item.name
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: item.url.path)
        case "folder":
            cell.textField?.stringValue = (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            cell.toolTip = item.url.path
        case "size": cell.textField?.stringValue = item.isDirectory ? "folder" : item.size.map(Format.size) ?? "–"
        default: cell.textField?.stringValue = item.modified.map(Format.listDate) ?? ""
        }
        return cell
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
        column?.identifier.rawValue == "name" ? results[row].name : nil
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        guard let d = tableView.sortDescriptors.first, let key = d.key.flatMap(SortKey.init) else { return }
        sort = (key, d.ascending)
        setResults(results)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? { results[row].url as NSURL }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible, panel.dataSource === self else { return }
        quickLookItems = selected.map { [$0.url] } ?? []
        panel.reloadData()
    }
}

extension SearchWindowController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    @objc private func toggleQuickLook() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { return panel.orderOut(nil) }
        guard selected != nil else { return NSSound.beep() }
        panel.makeKeyAndOrderFront(nil)
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        quickLookItems = selected.map { [$0.url] } ?? []
        panel.dataSource = self
        panel.delegate = self
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { quickLookItems.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { quickLookItems[index] as NSURL }
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, [125, 126].contains(event.keyCode) else { return false }
        table.keyDown(with: event)
        return true
    }
}
