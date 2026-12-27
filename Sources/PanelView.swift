import AppKit

protocol PanelDelegate: AnyObject {
    func panelDidActivate(_ panel: PanelView)
    func panelSelectionChanged(_ panel: PanelView)
    func panelSwitch(from panel: PanelView)
    func panelToggleQuickLook(_ panel: PanelView)
    func panelToggleFavorite(_ panel: PanelView)
    func panelEditFavorites(_ panel: PanelView)
    /// True if the operation started.
    @discardableResult
    func panel(_ panel: PanelView, transfer urls: [URL], to directory: URL, kind: FileOperation.Kind) -> Bool
}

/// A file panel: location picker, path, file list, status bar.
final class PanelView: ColorView {
    weak var delegate: PanelDelegate?
    let table = FileTableView()
    private(set) var directory: URL
    private(set) var items: [FileItem] = []

    var showHidden = false { didSet { if showHidden != oldValue { rebuild(keeping: selectedNames) } } }
    var isActive = false { didSet { updateActiveLook() } }
    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    /// The selected items, without the “..” row.
    var selectedItems: [FileItem] {
        table.selectedRowIndexes.compactMap { $0 < items.count && !items[$0].isParent ? items[$0] : nil }
    }

    private struct Tab {
        var directory: URL
        var back: [URL] = []
        var forward: [URL] = []
        var selected: String?
    }
    private var tabs: [Tab]
    private var tabIndex: Int
    private let tabBar = TabBar()
    var tabCount: Int { tabs.count }
    var canAddTab: Bool { tabs.count < TabBar.limit }

    private let defaultsKey: String
    private static let editFavoritesTag = 1
    private let locations = NSPopUpButton()
    private let freeSpace = makeLabel(size: 11)
    private let pathControl = NSPathControl()
    private let status = makeLabel(size: 11)
    private let message = makeLabel(size: 13)
    private let activeLine = ColorView(Theme.accent)

    private var allItems: [FileItem] = []
    private var sortKey: SortKey
    private var ascending: Bool
    private var backStack: [URL] = []
    private var forwardStack: [URL] = []
    private var generation = 0
    private var watcher: DispatchSourceFileSystemObject?
    private var refreshPending = false
    private var selectAfterLoad: String?

    private var selectedNames: Set<String> {
        Set(table.selectedRowIndexes.compactMap { $0 < items.count ? items[$0].name : nil })
    }

    init(defaultsKey: String) {
        self.defaultsKey = defaultsKey
        let d = UserDefaults.standard
        let home = FileManager.default.homeDirectoryForCurrentUser
        let saved = d.stringArray(forKey: defaultsKey + ".tabs") ?? [d.string(forKey: defaultsKey + ".path") ?? home.path]
        tabs = (saved.isEmpty ? [home.path] : saved).prefix(TabBar.limit).map { Tab(directory: URL(fileURLWithPath: $0)) }
        tabIndex = min(max(0, d.integer(forKey: defaultsKey + ".tab")), tabs.count - 1)
        directory = tabs[tabIndex].directory
        sortKey = d.string(forKey: defaultsKey + ".sort").flatMap(SortKey.init) ?? .name
        ascending = d.object(forKey: defaultsKey + ".ascending") as? Bool ?? true
        super.init(Theme.panelSurface)
        buildLayout()
        load(directory)
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Layout

    private func buildLayout() {
        // Pull-down mode: the list always opens below the button. Menu item 0 is the button title and is not shown in the list.
        locations.pullsDown = true
        (locations.cell as? NSPopUpButtonCell)?.altersStateOfSelectedItem = false
        locations.menu?.delegate = self
        locations.target = self
        locations.action = #selector(locationChosen)
        locations.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        locations.toolTip = "Locations, drives and favorites (⌘K)"

        let top = NSStackView(views: [locations, freeSpace])
        top.spacing = 10
        top.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 10)
        top.distribution = .fill
        top.heightAnchor.constraint(equalToConstant: 34).isActive = true
        locations.setContentHuggingPriority(.required, for: .horizontal)

        pathControl.pathStyle = .standard
        pathControl.isEditable = false
        pathControl.focusRingType = .none
        pathControl.backgroundColor = .clear
        pathControl.font = .systemFont(ofSize: 12)
        pathControl.target = self
        pathControl.action = #selector(pathClicked)
        pathControl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let pathBar = ColorView(Theme.barSurface)
        pathBar.fill(pathControl, insets: NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8))

        pathBar.heightAnchor.constraint(equalToConstant: 28).isActive = true

        tabBar.onSelect = { [weak self] in self?.focus(); self?.selectTab($0) }
        tabBar.onClose = { [weak self] in self?.closeTab($0) }
        tabBar.onNew = { [weak self] in self?.focus(); self?.newTab() }

        configureTable()
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = Theme.background
        scroll.setContentHuggingPriority(.init(1), for: .vertical)

        message.alignment = .center
        message.maximumNumberOfLines = 4
        message.lineBreakMode = .byWordWrapping
        message.isHidden = true
        message.translatesAutoresizingMaskIntoConstraints = false

        let statusBar = ColorView(Theme.barSurface)
        statusBar.fill(status, insets: NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10))
        activeLine.heightAnchor.constraint(equalToConstant: 2).isActive = true

        let stack = NSStackView(views: [activeLine, top, tabBar, pathBar, scroll, statusBar])
        stack.orientation = .vertical
        stack.distribution = .fill
        stack.spacing = 0
        stack.alignment = .leading
        fill(stack)
        addSubview(message)  // inside the scroll view the table would cover it
        for v in stack.arrangedSubviews { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            message.widthAnchor.constraint(equalTo: scroll.widthAnchor, constant: -40),
        ])
        rebuildLocations()
    }

    private func configureTable() {
        let columns: [(SortKey, String, CGFloat, CGFloat)] = [
            (.name, "Name", 260, 120), (.size, "Size", 78, 60), (.modified, "Modified", 132, 90),
        ]
        for (key, title, width, minWidth) in columns {
            let c = NSTableColumn(identifier: .init(key.rawValue))
            c.title = title
            c.width = width
            c.minWidth = minWidth
            c.headerCell.alignment = key == .size ? .right : .left
            c.sortDescriptorPrototype = NSSortDescriptor(key: key.rawValue, ascending: key == .name)
            c.resizingMask = key == .name ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            table.addTableColumn(c)
        }
        table.sortDescriptors = [NSSortDescriptor(key: sortKey.rawValue, ascending: ascending)]
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.style = .fullWidth
        ThemedHeaderView.install(on: table)
        table.rowHeight = 22
        table.intercellSpacing = NSSize(width: 8, height: 0)
        table.backgroundColor = Theme.background
        table.allowsMultipleSelection = true
        table.focusRingType = .none
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: false)

        table.onActivate = { [weak self] in self.map { $0.delegate?.panelDidActivate($0) } }
        table.onOpen = { [weak self] in self?.openSelection() }
        table.onUp = { [weak self] in self?.goUp() }
        table.onSwitchPanel = { [weak self] in self.map { $0.delegate?.panelSwitch(from: $0) } }
        table.onSpace = { [weak self] in self.map { $0.delegate?.panelToggleQuickLook($0) } }
        table.onCopy = { [weak self] in self?.copyToPasteboard() }
        table.selectsFirstRowOnFocus = true
        table.onCut = { [weak self] in self?.copyToPasteboard(cut: true) }
        NotificationCenter.default.addObserver(self, selector: #selector(clipboardChanged), name: FileClipboard.changed, object: nil)
        table.onPaste = { [weak self] in self?.pasteFromPasteboard() }
    }

    private func updateActiveLook() {
        activeLine.color = isActive ? Theme.accent : Theme.barSurface
    }

    private func focus() { window?.makeFirstResponder(table) }

    // MARK: - Tabs

    private func saveTab() {
        tabs[tabIndex] = Tab(directory: directory, back: backStack, forward: forwardStack, selected: selectedNames.first)
    }

    private func restoreTab(_ index: Int) {
        tabIndex = index
        backStack = tabs[index].back
        forwardStack = tabs[index].forward
        selectAfterLoad = tabs[index].selected
        load(tabs[index].directory, fresh: true)
    }

    /// A new tab after the current one; by default with the same folder.
    func newTab(_ url: URL? = nil) {
        guard canAddTab else { return NSSound.beep() }
        saveTab()
        tabs.insert(Tab(directory: url ?? directory), at: tabIndex + 1)
        restoreTab(tabIndex + 1)
    }

    func selectTab(_ index: Int) {
        guard index != tabIndex, tabs.indices.contains(index) else { return }
        saveTab()
        restoreTab(index)
    }

    func stepTab(_ delta: Int) { selectTab((tabIndex + delta + tabs.count) % tabs.count) }

    func closeTab(_ index: Int? = nil) {
        let index = index ?? tabIndex
        guard tabs.count > 1, tabs.indices.contains(index) else { return }
        tabs.remove(at: index)
        if index == tabIndex { return restoreTab(min(index, tabs.count - 1)) }
        if index < tabIndex { tabIndex -= 1 }
        tabsChanged()
    }

    /// Swaps the full contents of the two panels: tabs, history, selected item and sorting.
    func exchangeContents(with other: PanelView) {
        saveTab()
        other.saveTab()
        swap(&tabs, &other.tabs)
        swap(&tabIndex, &other.tabIndex)
        swap(&sortKey, &other.sortKey)
        swap(&ascending, &other.ascending)
        for panel in [self, other] {
            let d = UserDefaults.standard
            d.set(panel.sortKey.rawValue, forKey: panel.defaultsKey + ".sort")
            d.set(panel.ascending, forKey: panel.defaultsKey + ".ascending")
            panel.restoreTab(panel.tabIndex)
            panel.table.sortDescriptors = [NSSortDescriptor(key: panel.sortKey.rawValue, ascending: panel.ascending)]
        }
    }

    private func tabsChanged() {
        tabBar.update(tabs.map(\.directory), selected: tabIndex)
        UserDefaults.standard.set(tabs.map(\.directory.path), forKey: defaultsKey + ".tabs")
        UserDefaults.standard.set(tabIndex, forKey: defaultsKey + ".tab")
    }

    // MARK: - Navigation

    func navigate(to url: URL, select name: String? = nil) {
        guard url.path != directory.path else { selectAfterLoad = name; return refresh() }
        backStack.append(directory)
        forwardStack = []
        selectAfterLoad = name
        load(url)
    }

    func goBack() {
        guard let url = backStack.popLast() else { return }
        forwardStack.append(directory)
        selectAfterLoad = directory.lastPathComponent
        load(url)
    }

    func goForward() {
        guard let url = forwardStack.popLast() else { return }
        backStack.append(directory)
        load(url)
    }

    func goUp() {
        guard directory.path != "/" else { return }
        navigate(to: directory.deletingLastPathComponent(), select: directory.lastPathComponent)
    }

    func refresh() { load(directory) }

    func openSelection() {
        if table.selectedRowIndexes.count == 1, table.selectedRow < items.count {
            let item = items[table.selectedRow]
            if item.isParent { return goUp() }
            if item.isDirectory { return navigate(to: item.url) }
        }
        for item in selectedItems where !item.isDirectory { NSWorkspace.shared.open(item.url) }
    }

    private func load(_ url: URL, fresh: Bool = false) {
        let isNewDirectory = fresh || url.path != directory.path || allItems.isEmpty
        directory = url
        generation += 1
        let current = generation
        if isNewDirectory {
            watcher?.cancel(); watcher = nil
            allItems = []; items = []
            table.reloadData()
            show(message: "Loading…", after: 0.3, generation: current)
        }
        pathControl.url = url
        for item in pathControl.pathItems {
            let title = NSMutableAttributedString(attributedString: item.attributedTitle)
            title.addAttribute(.foregroundColor, value: Theme.secondary, range: NSRange(location: 0, length: title.length))
            item.attributedTitle = title
        }
        tabs[tabIndex].directory = url
        tabsChanged()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try FileItem.list(url) }
            let space = Self.freeSpaceText(url)
            let fd = isNewDirectory ? Darwin.open(url.path, O_EVTONLY) : -1
            DispatchQueue.main.async {
                guard let self, self.generation == current else { if fd >= 0 { close(fd) }; return }
                self.freeSpace.stringValue = space
                self.selectCurrentLocation()
                switch result {
                case .success(let list):
                    // The selection may have moved during loading, so it is read only here.
                    let keep = isNewDirectory ? [] : self.selectedNames
                    let oldRow = isNewDirectory ? 0 : self.table.selectedRow
                    self.message.isHidden = true
                    self.allItems = list
                    if fd >= 0 { self.watch(fd) }
                    var names = keep
                    if let n = self.selectAfterLoad { names = [n] }
                    self.rebuild(keeping: names, fallbackRow: oldRow)
                case .failure(let error):
                    if fd >= 0 { close(fd) }
                    self.allItems = []
                    self.rebuild(keeping: [])
                    self.show(message: Self.describe(error), after: 0, generation: current)
                }
                self.selectAfterLoad = nil
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        let e = error as NSError
        if e.code == NSFileReadNoPermissionError {
            return "No permission to open this folder.\nSystem Settings › Privacy & Security › Full Disk Access"
        }
        if e.code == NSFileReadNoSuchFileError || e.code == NSFileNoSuchFileError { return "This folder no longer exists." }
        return "The folder could not be opened.\n\(e.localizedDescription)"
    }

    private func show(message text: String, after delay: Double, generation expected: Int) {
        let apply = { [weak self] in
            guard let self, self.generation == expected, self.allItems.isEmpty else { return }
            self.message.stringValue = text
            self.message.isHidden = false
        }
        if delay == 0 { return apply() }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            if self?.isLoading(expected) == true { apply() }
        }
    }
    private func isLoading(_ g: Int) -> Bool { generation == g && items.isEmpty && message.isHidden }

    /// The system reports changes in the folder (new, deleted, renamed files).
    private func watch(_ fd: Int32) {
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, !self.refreshPending else { return }
            self.refreshPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self.refreshPending = false
                self.refresh()
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    /// Filtering, sorting and restoring the selection.
    private func rebuild(keeping names: Set<String>, fallbackRow: Int = 0) {
        var list = allItems.filter { showHidden || !$0.isHidden }.sorted(by: sortKey, ascending: ascending)
        if directory.path != "/" { list.insert(FileItem(parentOf: directory), at: 0) }
        items = list
        table.reloadData()
        var rows = IndexSet(items.indices.filter { names.contains(items[$0].name) })
        if rows.isEmpty, !items.isEmpty { rows = [min(max(0, fallbackRow), items.count - 1)] }
        table.selectRowIndexes(rows, byExtendingSelection: false)
        if selectAfterLoad != nil || names.isEmpty, let first = rows.first { table.scrollRowToVisible(first) }
        selectionChanged()
    }

    private func selectionChanged() {
        let selected = selectedItems
        let visible = items.filter { !$0.isParent }
        let folders = visible.filter(\.isDirectory).count
        if selected.count > 1 {
            let bytes = selected.compactMap(\.size).reduce(0, +)
            status.stringValue = "\(selected.count) of \(visible.count) selected · files: \(Format.size(bytes))\(Self.packageNote(selected))"
        } else {
            let bytes = visible.compactMap(\.size).reduce(0, +)
            status.stringValue = "\(Format.count(folders, "folder")), \(Format.count(visible.count - folders, "file")) · \(Format.size(bytes))\(Self.packageNote(visible))"
        }
        delegate?.panelSelectionChanged(self)
    }

    /// Notes that the size of packages is not included in the total.
    private static func packageNote(_ items: [FileItem]) -> String {
        let count = items.filter(\.isPackage).count
        return count == 0 ? "" : " (excluding \(Format.count(count, "package")))"
    }

    // MARK: - Locations

    private func rebuildLocations() {
        let menu = locations.menu!
        menu.removeAllItems()
        menu.addItem(NSMenuItem())
        let favorites = Favorites.all
        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser
        func add(_ title: String, _ url: URL, symbol: String) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = url
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }  // the system would hide it by default
            menu.addItem(item)
        }
        let volumes = fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey], options: [.skipHiddenVolumes]) ?? []
        for v in volumes {
            let name = (try? v.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? v.lastPathComponent
            add(name, v, symbol: v.path == "/" ? "internaldrive" : "externaldrive")
        }
        menu.addItem(.separator())
        add("Home", home, symbol: "house")
        add("Desktop", home.appendingPathComponent("Desktop"), symbol: "menubar.dock.rectangle")
        add("Documents", home.appendingPathComponent("Documents"), symbol: "doc")
        add("Downloads", home.appendingPathComponent("Downloads"), symbol: "arrow.down.circle")
        add("Applications", URL(fileURLWithPath: "/Applications"), symbol: "app")

        var clouds: [(String, URL)] = []
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if fm.fileExists(atPath: iCloud.path) { clouds.append(("iCloud Drive", iCloud)) }
        let storage = home.appendingPathComponent("Library/CloudStorage")
        for name in ((try? fm.contentsOfDirectory(atPath: storage.path)) ?? []).sorted() where !name.hasPrefix(".") {
            // The Google Drive folder name includes the email address: “GoogleDrive-name@…”.
            let title = name.split(separator: "-").first.map(String.init) ?? name
            clouds.append((title == "GoogleDrive" ? "Google Drive" : title, storage.appendingPathComponent(name)))
        }
        if !clouds.isEmpty { menu.addItem(.separator()) }
        clouds.forEach { add($0.0, $0.1, symbol: "cloud") }

        menu.addItem(.separator())
        for favorite in favorites {
            add(favorite.title, favorite.url, symbol: "star.fill")
            menu.items.last?.toolTip = favorite.path
        }
        // Items without a URL: managing favorites, see locationChosen().
        menu.addItem(withTitle: Favorites.contains(directory) ? "Remove Folder from Favorites" : "Add Folder to Favorites",
                     action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Edit Favorites…", action: nil, keyEquivalent: "").tag = Self.editFavoritesTag
        selectCurrentLocation()
    }

    /// Selects the most specific location that contains the current folder.
    private func selectCurrentLocation() {
        let best = locations.itemArray
            .compactMap { item in (item.representedObject as? URL).map { (item, $0.path) } }
            .filter { directory.path == $0.1 || directory.path.hasPrefix($0.1 == "/" ? "/" : $0.1 + "/") }
            .max { $0.1.count < $1.1.count }
        for item in locations.itemArray { item.state = item === best?.0 ? .on : .off }
        guard let label = locations.item(at: 0) else { return }
        label.title = best?.0.title ?? ""
        label.image = best?.0.image
        locations.synchronizeTitleAndSelectedItem()
    }

    private static func freeSpaceText(_ url: URL) -> String {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey]
        guard let v = try? url.resourceValues(forKeys: keys), let total = v.volumeTotalCapacity, total > 0 else { return "" }
        let important = v.volumeAvailableCapacityForImportantUsage ?? 0
        let free = important > 0 ? important : Int64(v.volumeAvailableCapacity ?? 0)
        return "\(Format.size(free)) free of \(Format.size(Int64(total)))"
    }

    func locationsChanged() { rebuildLocations() }

    /// Opens the location menu from the keyboard.
    func openLocations() { locations.performClick(nil) }

    @objc private func locationChosen() {
        focus()
        guard let url = locations.selectedItem?.representedObject as? URL else {
            if locations.selectedItem?.tag == Self.editFavoritesTag { delegate?.panelEditFavorites(self) }
            else { delegate?.panelToggleFavorite(self) }
            return
        }
        navigate(to: url)
    }

    @objc private func pathClicked() {
        guard let url = pathControl.clickedPathItem?.url else { return }
        window?.makeFirstResponder(table)
        navigate(to: url)
    }

    @objc private func doubleClicked() {
        if table.clickedRow >= 0 { openSelection() }
    }

    // MARK: - Clipboard

    func copyToPasteboard(cut: Bool = false) {
        let urls = selectedItems.map(\.url)
        guard !urls.isEmpty else { return NSSound.beep() }
        FileClipboard.write(urls, cut: cut)
    }

    /// Pastes into the open folder: cut files are moved, others are copied.
    func pasteFromPasteboard() {
        let urls = FileClipboard.urls(), cut = FileClipboard.isCut
        guard !urls.isEmpty else { return NSSound.beep() }
        // Pasting cut files into the same folder does nothing.
        if cut, urls.allSatisfy({ $0.deletingLastPathComponent().path == directory.path }) { return NSSound.beep() }
        let started = delegate?.panel(self, transfer: urls, to: directory, kind: cut ? .move : .copy) ?? false
        if started, cut { FileClipboard.clear() }
    }

    @objc private func clipboardChanged() {
        table.enumerateAvailableRowViews { view, row in
            guard row < items.count else { return }
            let alpha = Self.alpha(items[row])
            for case let cell as FileCellView in view.subviews { cell.alphaValue = alpha }
        }
    }

    /// Cut items appear dimmed.
    private static func alpha(_ item: FileItem) -> CGFloat { !item.isParent && FileClipboard.isCut(item.url) ? 0.4 : 1 }

    /// The on-screen frame of the row's icon, for the Quick Look opening animation.
    func iconFrameOnScreen(for url: URL) -> NSRect {
        guard let row = items.firstIndex(where: { $0.url == url }), table.rows(in: table.visibleRect).contains(row),
              let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? FileCellView,
              let icon = cell.imageView, let window else { return .zero }
        return window.convertToScreen(icon.convert(icon.bounds, to: nil))
    }
}

// MARK: - Table

extension PanelView: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { FileRowView() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column, let key = SortKey(rawValue: column.identifier.rawValue) else { return nil }
        let item = items[row]
        let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? FileCellView
            ?? FileCellView(identifier: column.identifier, showsIcon: key == .name, alignment: key == .size ? .right : .left)
        switch key {
        case .name:
            cell.textField?.stringValue = item.name
            cell.imageView?.image = item.isParent
                ? NSImage(systemSymbolName: "arrow.turn.left.up", accessibilityDescription: "Enclosing folder")
                : NSWorkspace.shared.icon(forFile: item.url.path)
            cell.baseColor = item.isHidden ? Theme.secondary : Theme.text
        case .size:
            cell.textField?.stringValue = item.isParent ? "" : item.isDirectory ? "folder" : item.size.map(Format.size) ?? "–"
            cell.baseColor = Theme.secondary
        case .modified:
            cell.textField?.stringValue = item.modified.map(Format.listDate) ?? ""
            cell.baseColor = Theme.secondary
        }
        cell.alphaValue = Self.alpha(item)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { selectionChanged() }

    func tableView(_ tableView: NSTableView, selectionIndexesForProposedSelection proposed: IndexSet) -> IndexSet {
        guard proposed.count > 1, items.first?.isParent == true else { return proposed }
        return proposed.subtracting([0])
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
        column?.identifier.rawValue == SortKey.name.rawValue ? items[row].name : nil
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        guard let d = tableView.sortDescriptors.first, let key = d.key.flatMap(SortKey.init) else { return }
        sortKey = key
        ascending = d.ascending
        UserDefaults.standard.set(key.rawValue, forKey: defaultsKey + ".sort")
        UserDefaults.standard.set(ascending, forKey: defaultsKey + ".ascending")
        rebuild(keeping: selectedNames)
    }

    // Dragging copies by default and moves with ⌘ held down.
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        items[row].isParent ? nil : items[row].url as NSURL
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        let urls = FileClipboard.urls(info.draggingPasteboard)
        guard !urls.isEmpty, window?.attachedSheet == nil else { return [] }
        if operation == .on, row >= 0, row < items.count, items[row].isDirectory, !urls.contains(items[row].url) {
            tableView.setDropRow(row, dropOperation: .on)
        } else {
            if info.draggingSource as? NSTableView === tableView { return [] }
            tableView.setDropRow(-1, dropOperation: .on)
        }
        let mask = info.draggingSourceOperationMask
        if mask == .generic || mask == .move { return .move }
        return mask.contains(.copy) ? .copy : []
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        let urls = FileClipboard.urls(info.draggingPasteboard)
        let mask = info.draggingSourceOperationMask
        let target = row >= 0 && row < items.count ? items[row].url : directory
        let kind: FileOperation.Kind = mask == .generic || mask == .move ? .move : .copy
        DispatchQueue.main.async { self.delegate?.panel(self, transfer: urls, to: target, kind: kind) }
        return true
    }
}

extension PanelView: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) { rebuildLocations() }
}
