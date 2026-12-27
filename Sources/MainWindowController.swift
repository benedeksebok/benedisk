import AppKit
import QuickLookUI
import UniformTypeIdentifiers

final class MainWindowController: NSWindowController {
    private let left = PanelView(defaultsKey: "left")
    private let right = PanelView(defaultsKey: "right")
    private let sidebar = PreviewSidebar()
    private let panels = NSSplitView()
    private let outer = OuterSplitView()
    private var active: PanelView
    private var other: PanelView { active === left ? right : left }
    private var isBusy = false
    private var jobs: [FileJob] = []
    private let jobRows = NSStackView()
    private var isQuitting = false
    private var sidebarWidth: CGFloat = 310
    private var previewUpdate: DispatchWorkItem?
    private var quickLookItems: [URL] = []
    private weak var notice: NSView?
    /// Blurs what is behind the window; visible only in the Liquid Glass themes.
    private let backdrop = NSVisualEffectView()
    private var functionButtons: [NSButton] = []
    private lazy var colorsWindow = ColorsWindow()
    private let openWith = OpenWithMenu()
    private lazy var favoritesWindow = FavoritesWindow()
    private var batchSheet: BatchRenameSheet?
    private lazy var searchWindow = SearchWindowController { [weak self] in self?.reveal($0) }

    init() {
        active = left
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1360, height: 800),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "BeneDisk"
        window.minSize = NSSize(width: 900, height: 480)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Theme.header
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        buildLayout()
        buildToolbar()
        applyMaterials()
        NotificationCenter.default.addObserver(self, selector: #selector(applyMaterials), name: Theme.changed, object: nil)
        window.center()
        window.setFrameAutosaveName("Main")
        if let frame: String = SavedState.value(SavedState.windowFrame) { window.setFrame(NSRectFromString(frame), display: false) }
        // Keep a saved window from hanging off the screen.
        if let screen = (window.screen ?? NSScreen.main)?.visibleFrame, !screen.contains(window.frame) {
            var f = window.frame
            f.size.width = min(f.width, screen.width)
            f.size.height = min(f.height, screen.height)
            f.origin.x = min(max(f.minX, screen.minX), screen.maxX - f.width)
            f.origin.y = min(max(f.minY, screen.minY), screen.maxY - f.height)
            window.setFrame(f, display: false)
        }
        window.layoutIfNeeded()
        outer.setPosition(outer.bounds.width - 310, ofDividerAt: 0)
        panels.setPosition(panels.bounds.width / 2, ofDividerAt: 0)
        outer.autosaveName = "Outer"
        panels.autosaveName = "Panels"

        window.delegate = self
        left.delegate = self
        right.delegate = self
        let d = UserDefaults.standard
        setHidden(d.bool(forKey: "showHidden"))
        restoreDividers()
        sidebar.isHidden = d.bool(forKey: "hidePreview")
        openWith.files = { [weak self] in self?.active.selectedItems.filter { !$0.isDirectory }.map(\.url) ?? [] }
        openWith.onError = { [weak self] in self?.showError($0, $1) }
        let menu = makeContextMenu()
        left.table.menu = menu
        right.table.menu = menu
        let first = SavedState.value(SavedState.activeRight) == true ? right : left
        right.isActive = false
        window.initialFirstResponder = first.table
        window.makeFirstResponder(first.table)
        if sidebar.isHidden { restoreDividers() }

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(self, selector: #selector(locationsChanged), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(locationsChanged), name: Favorites.changed, object: nil)
        // Closing the main window quits the app, even while the search window is open.
        NotificationCenter.default.addObserver(NSApp!, selector: #selector(NSApplication.terminate(_:)), name: NSWindow.willCloseNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: NSApplication.didBecomeActiveNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Layout

    private func buildLayout() {
        for split in [panels, outer] {
            split.isVertical = true
            split.dividerStyle = .thin
        }
        panels.addArrangedSubview(left)
        panels.addArrangedSubview(right)
        outer.addArrangedSubview(panels)
        outer.addArrangedSubview(sidebar)
        // When the window is resized the panels stretch and the sidebar keeps its width.
        outer.setHoldingPriority(.init(260), forSubviewAt: 1)
        NSLayoutConstraint.activate([
            left.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),
            right.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),
            sidebar.widthAnchor.constraint(greaterThanOrEqualToConstant: 230),
            sidebar.widthAnchor.constraint(lessThanOrEqualToConstant: 600),
        ])

        let buttons: [(String, Selector)] = [
            ("F3 View", #selector(toggleQuickLook)), ("F4 Edit", #selector(editFile)),
            ("F5 Copy", #selector(copyFiles)), ("F6 Move", #selector(moveFiles)),
            ("F7 New Folder", #selector(newFolder)), ("F8 Delete", #selector(deleteFiles)),
        ]
        functionButtons = buttons.map { title, action in
            let b = NSButton(title: title, target: self, action: action)
            let key = title.prefix(2)  // "F5" → also ⌘5
            b.toolTip = "\(title.dropFirst(3)) (\(key) or ⌘\(key.dropFirst()))"
            b.refusesFirstResponder = true
            b.setContentHuggingPriority(.init(1), for: .horizontal)
            return b
        }
        let bar = NSStackView(views: functionButtons)
        bar.distribution = .fillEqually
        bar.spacing = 6
        bar.setHuggingPriority(.required, for: .vertical)
        bar.edgeInsets = NSEdgeInsets(top: 7, left: 8, bottom: 7, right: 8)

        jobRows.orientation = .vertical
        jobRows.spacing = 0
        jobRows.setHuggingPriority(.required, for: .vertical)
        jobRows.isHidden = true

        let stack = NSStackView(views: [outer, makeSeparator(), jobRows, bar])
        stack.orientation = .vertical
        stack.distribution = .fill
        stack.spacing = 0
        outer.setContentHuggingPriority(.init(1), for: .vertical)
        let content = ColorView(Theme.barSurface)
        content.frame = window!.contentLayoutRect
        backdrop.material = .sidebar
        backdrop.blendingMode = .behindWindow
        content.fill(backdrop)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        for v in stack.arrangedSubviews { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        window!.contentView = content
        // In Liquid Glass the content view also reaches under the title bar, but the layout always starts below it.
        let guide = window!.contentLayoutGuide as! NSLayoutGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: guide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    /// Switches the main window between solid colors and Liquid Glass.
    @objc private func applyMaterials() {
        guard let window else { return }
        let glass = Theme.isGlass
        backdrop.isHidden = !glass
        sidebar.backdrop.isHidden = !glass
        outer.needsDisplay = true
        if window.styleMask.contains(.fullSizeContentView) != glass {
            let frame = window.frame
            if glass { window.styleMask.insert(.fullSizeContentView) } else { window.styleMask.remove(.fullSizeContentView) }
            window.setFrame(frame, display: true)
        }
        for button in functionButtons {
            if #available(macOS 26.0, *), glass {
                button.bezelStyle = .glass
                button.borderShape = .capsule
                button.bezelColor = nil
            } else {
                if #available(macOS 26.0, *) { button.borderShape = .automatic }
                button.bezelStyle = .rounded
                // The plain color, not the dynamic one: a button does not redraw when it gets the same color object again.
                button.bezelColor = Theme.current(.button)
            }
        }
    }

    private func buildToolbar() {
        let toolbar = NSToolbar(identifier: "Main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window!.toolbar = toolbar
        window!.toolbarStyle = .unifiedCompact
    }

    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        let entries: [(String, Selector)?] = [
            ("Cut", #selector(cutToClipboard)), ("Copy", #selector(copyToClipboard)),
            ("Paste", #selector(pasteFromClipboard)), nil,
            ("Open", #selector(openFiles)), ("Open in New Tab", #selector(openInNewTab)),
            ("Quick Look", #selector(toggleQuickLook)),
            ("Show in Finder", #selector(revealInFinder)), nil,
            ("Copy to Other Panel…", #selector(copyFiles)), ("Move to Other Panel…", #selector(moveFiles)),
            ("Rename…", #selector(renameFile)), ("Batch Rename…", #selector(batchRename)),
            ("Copy Path", #selector(copyPath)), nil,
            ("Compress to ZIP", #selector(compress)), ("Extract Here", #selector(extractHere)),
            ("Extract to Other Panel", #selector(extractToOther)), nil,
            ("Move to Trash…", #selector(deleteFiles)),
        ]
        for e in entries {
            if let e { menu.addItem(withTitle: e.0, action: e.1, keyEquivalent: "").target = self }
            else { menu.addItem(.separator()) }
        }
        menu.insertItem(makeOpenWithItem(), at: menu.indexOfItem(withTitle: "Open") + 1)
        return menu
    }

    /// The "Open With" submenu item, for the context menu and the File menu; each gets its own submenu.
    func makeOpenWithItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Open With", action: #selector(openWithMenu), keyEquivalent: "")
        item.target = self
        item.submenu = NSMenu(title: "Open With")
        item.submenu!.delegate = openWith
        return item
    }
    /// Only so that menu validation can disable the "Open With" item; the submenu does the work.
    @objc func openWithMenu() {}

    // MARK: - Saving state

    @objc func saveState() {
        guard let window else { return }
        SavedState.save([
            SavedState.windowFrame: NSStringFromRect(window.frame),
            SavedState.sidebarWidth: Double(sidebar.isHidden ? sidebarWidth : sidebar.frame.width),
            SavedState.panelRatio: Double(left.frame.width / max(1, panels.frame.width)),
            SavedState.activeRight: active === right,
        ])
        showNotice("State saved")
    }

    private func restoreDividers() {
        guard let width: Double = SavedState.value(SavedState.sidebarWidth),
              let ratio: Double = SavedState.value(SavedState.panelRatio) else { return }
        sidebarWidth = width
        window?.layoutIfNeeded()
        if !sidebar.isHidden { outer.setPosition(outer.bounds.width - width, ofDividerAt: 0) }
        outer.layoutSubtreeIfNeeded()
        panels.setPosition(panels.bounds.width * ratio, ofDividerAt: 0)
    }

    /// Brief feedback in the middle of the window that fades out on its own.
    private func showNotice(_ text: String) {
        guard let content = window?.contentView else { return }
        notice?.removeFromSuperview()  // so quick successive notices do not overlap
        let label = makeLabel("✓ " + text, size: 14, weight: .semibold, color: Theme.selectedText)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        let insets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
        let box: NSView
        if #available(macOS 26.0, *), Theme.isGlass {
            let glass = NSGlassEffectView(), inner = NSView()
            inner.fill(label, insets: insets)
            glass.contentView = inner
            glass.cornerRadius = 20
            glass.tintColor = Theme.accent
            box = glass
        } else {
            box = ColorView(Theme.accent)
            box.layer?.cornerRadius = 10
            box.fill(label, insets: insets)
        }
        notice = box
        box.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(box)
        NSLayoutConstraint.activate([
            box.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            box.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; box.animator().alphaValue = 0 }, completionHandler: box.removeFromSuperview)
        }
    }

    // MARK: - View

    @objc func goBack() { active.goBack(); window?.toolbar?.validateVisibleItems() }
    @objc func goForward() { active.goForward(); window?.toolbar?.validateVisibleItems() }
    @objc func goUp() { active.goUp() }
    @objc func refresh() { left.refresh(); right.refresh() }
    @objc func openFiles() { active.openSelection() }
    @objc private func locationsChanged() { left.locationsChanged(); right.locationsChanged() }

    @objc func toggleHidden() { setHidden(!left.showHidden) }
    private func setHidden(_ on: Bool) {
        left.showHidden = on
        right.showHidden = on
        UserDefaults.standard.set(on, forKey: "showHidden")
    }

    @objc func togglePreview() {
        let ratio = left.frame.width / max(1, panels.frame.width)
        let hide = !sidebar.isHidden
        if hide { sidebarWidth = sidebar.frame.width }
        sidebar.isHidden = hide
        outer.layoutSubtreeIfNeeded()
        if !hide { outer.setPosition(outer.bounds.width - sidebarWidth, ofDividerAt: 0) }
        outer.layoutSubtreeIfNeeded()
        panels.setPosition(panels.bounds.width * ratio, ofDividerAt: 0)
        UserDefaults.standard.set(sidebar.isHidden, forKey: "hidePreview")
        updatePreview()
    }

    @objc func newTab() { active.newTab() }
    @objc func nextTab() { active.stepTab(1) }
    @objc func previousTab() { active.stepTab(-1) }
    @objc func openInNewTab() {
        if let item = active.selectedItems.first, item.isDirectory { active.newTab(item.url) }
    }
    /// ⌘W: closes another window if that is key; here it closes the tab, or the main window at the last tab.
    @objc func closeTab() {
        if let key = NSApp.keyWindow, key !== window { key.performClose(nil) }
        else if active.tabCount > 1 { active.closeTab() }
        else { window?.performClose(nil) }
    }
    @objc func openLocations() { active.openLocations() }
    @objc func editColors() { colorsWindow.makeKeyAndOrderFront(nil) }
    @objc func editFavorites() { favoritesWindow.makeKeyAndOrderFront(nil) }
    func panelEditFavorites(_ panel: PanelView) { editFavorites() }
    @objc func toggleFavorite() { panelToggleFavorite(active) }
    func panelToggleFavorite(_ panel: PanelView) {
        Favorites.toggle(panel.directory)
        showNotice(Favorites.contains(panel.directory) ? "Folder added" : "Folder removed")
    }

    @objc func showSearch() { searchWindow.show(in: active.directory) }
    private func reveal(_ item: FileItem) {
        guard !isBlocked else { return NSSound.beep() }
        if item.isHidden { setHidden(true) }
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(active.table)
        active.navigate(to: item.url.deletingLastPathComponent(), select: item.name)
    }

    /// Focus moves with the contents, so work continues in the same folder.
    @objc func swapPanels() {
        guard !isBlocked else { return NSSound.beep() }
        left.exchangeContents(with: right)
        window?.makeFirstResponder(other.table)
    }

    @objc func samePath() { other.navigate(to: active.directory) }

    @objc func goToFolder() {
        prompt("Go to Folder", info: "Folder path:", value: active.directory.path, button: "Go") { [self] text in
            let url = URL(fileURLWithPath: (text as NSString).expandingTildeInPath)
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) else {
                return showError("No such folder", url.path)
            }
            if dir.boolValue { active.navigate(to: url) }
            else { active.navigate(to: url.deletingLastPathComponent(), select: url.lastPathComponent) }
        }
    }

    private func updatePreview() {
        previewUpdate?.cancel()
        // While scrolling with the arrow keys, do not start a preview for every row.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let items = self.active.selectedItems
            if !self.sidebar.isHidden { self.sidebar.show(items) }
            if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible,
               panel.dataSource === self, items.map(\.url) != self.quickLookItems {
                self.quickLookItems = items.map(\.url)
                panel.reloadData()
            }
        }
        previewUpdate = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    // MARK: - File operations

    /// Operations sent to the background do not block the others.
    private var isBlocked: Bool { isBusy || jobs.contains { !$0.isBackground } || window?.attachedSheet != nil }

    private func start(_ job: FileJob) {
        jobs.append(job)
        job.onBackground = { [weak self, unowned job] in self?.sendToBackground(job) }
        job.onForeground = { [weak self, unowned job] in self?.bringToForeground(job) }
        // Do not flash the sheet for quick operations.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, let window = self.window, self.jobs.contains(job), !job.isBackground else { return }
            // If another sheet (e.g. an error message) opened meanwhile, the operation continues in the background.
            if window.attachedSheet != nil { self.sendToBackground(job) } else { window.beginSheet(job.sheet) }
        }
    }

    private func sendToBackground(_ job: FileJob) {
        guard !job.isBackground else { return }
        job.isBackground = true
        if job.sheet.sheetParent != nil { window?.endSheet(job.sheet) }
        jobRows.addArrangedSubview(job.row)
        job.row.widthAnchor.constraint(equalTo: jobRows.widthAnchor).isActive = true
        jobRows.isHidden = false
    }

    private func bringToForeground(_ job: FileJob) {
        guard !isBlocked, let window else { return NSSound.beep() }
        removeRow(job)
        job.isBackground = false
        window.beginSheet(job.sheet)
    }

    private func removeRow(_ job: FileJob) {
        job.row.removeFromSuperview()
        jobRows.isHidden = jobRows.arrangedSubviews.isEmpty
    }

    private func finish(_ job: FileJob) {
        if job.sheet.sheetParent != nil { window?.endSheet(job.sheet) }
        removeRow(job)
        jobs.removeAll { $0 === job }
        refresh()
        if isQuitting, jobs.isEmpty { NSApp.reply(toApplicationShouldTerminate: true) }
    }

    /// On quit, running operations are stopped first so no half-written file is left behind.
    func shouldTerminate() -> NSApplication.TerminateReply {
        if jobs.isEmpty { return .terminateNow }
        // If a question is open (e.g. a name conflict), it has to be answered first.
        if NSApp.modalWindow != nil { NSSound.beep(); return .terminateCancel }
        let alert = NSAlert()
        alert.messageText = jobs.count == 1 ? "A file operation is still in progress" : "\(jobs.count) file operations are still in progress"
        alert.informativeText = "Quitting will stop it. Files that are already finished will be kept."
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Stop and Quit").hasDestructiveAction = true
        alert.buttons[0].keyEquivalent = "\r"
        guard AlertKeyboard(alert, cancel: alert.buttons[0]).runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        if jobs.isEmpty { return .terminateNow }  // finished in the meantime
        isQuitting = true
        jobs.forEach { $0.cancel() }
        return .terminateLater
    }

    /// Call on the worker thread. A background operation's question waits for an open sheet to close, so it does not interrupt typing.
    private func resolveConflict(_ job: FileJob, _ source: URL, _ target: URL, _ kind: ConflictKind) -> (ConflictChoice, Bool) {
        while true {
            let answer: (ConflictChoice, Bool)? = DispatchQueue.main.sync {
                if job.isCancelled { return (.cancel, false) }
                if NSApp.modalWindow != nil || job.isBackground && window?.attachedSheet != nil {
                    job.show("Name conflict – waiting for an answer")
                    return nil
                }
                return Self.askConflict(source, target, kind)
            }
            if let answer { return answer }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    // Clipboard
    @objc func cutToClipboard() { active.copyToPasteboard(cut: true) }
    @objc func copyToClipboard() { active.copyToPasteboard() }
    @objc func pasteFromClipboard() { active.pasteFromPasteboard() }

    @objc func copyFiles() { confirmTransfer(.copy) }
    @objc func moveFiles() { confirmTransfer(.move) }

    private func confirmTransfer(_ kind: FileOperation.Kind) {
        let items = active.selectedItems
        guard !isBlocked, !items.isEmpty else { return NSSound.beep() }
        let what = items.count == 1 ? "“\(items[0].name)”" : "\(items.count) items"
        let verb = kind == .copy ? "Copy" : "Move"
        prompt("\(verb) \(what)", info: "Destination folder:", value: other.directory.path, button: verb) { [self] text in
            let target = URL(fileURLWithPath: (text as NSString).expandingTildeInPath)
            var dir: ObjCBool = false
            guard text.hasPrefix("/") || text.hasPrefix("~"),
                  FileManager.default.fileExists(atPath: target.path, isDirectory: &dir), dir.boolValue else {
                return showError("The destination folder does not exist", text)
            }
            transfer(items.map(\.url), to: target, kind: kind)
        }
    }

    @discardableResult
    private func transfer(_ urls: [URL], to target: URL, kind: FileOperation.Kind) -> Bool {
        guard !isBlocked else { NSSound.beep(); return false }
        let operation = FileOperation(kind)
        let job = FileJob(title: kind == .copy ? "Copying…" : "Moving…") { operation.cancel() }
        operation.progress = { name, done, total in job.update(name, done, total) }
        operation.resolve = { [self] source, target, kind in resolveConflict(job, source, target, kind) }
        start(job)

        DispatchQueue.global(qos: .userInitiated).async {
            operation.run(urls, into: target)
            DispatchQueue.main.async { [self] in
                finish(job)
                guard !isQuitting else { return }
                report(operation.failures, title: kind == .copy ? "Some items could not be copied" : "Some items could not be moved")
                if job.isBackground, operation.failures.isEmpty, !operation.wasCancelled {
                    showNotice(kind == .copy ? "Copy finished" : "Move finished")
                }
            }
        }
        return true
    }

    // MARK: - ZIP

    @objc func compress() {
        let panel = active, urls = panel.selectedItems.map(\.url), directory = panel.directory
        guard !urls.isEmpty else { return NSSound.beep() }
        runArchive("Compressing…", noun: "Compression", name: urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items", panel: panel) {
            [try $0.compress(urls, in: directory)]
        }
    }
    @objc func extractHere() { extract(to: active) }
    @objc func extractToOther() { extract(to: other) }

    private func extract(to panel: PanelView) {
        let archives = active.selectedItems.filter(Self.isZip).map(\.url), directory = panel.directory
        guard !archives.isEmpty else { return NSSound.beep() }
        runArchive("Extracting…", noun: "Extraction", name: archives.count == 1 ? archives[0].lastPathComponent : "\(archives.count) archives", panel: panel) { job in
            try archives.map { archive in
                do { return try job.extract(archive, into: directory) }
                catch let e as CancellationError { throw e }
                catch { throw OperationError("\(archive.lastPathComponent): \(error.localizedDescription)") }
            }
        }
    }

    private static func isZip(_ item: FileItem) -> Bool { !item.isDirectory && item.url.pathExtension.lowercased() == "zip" }

    private func runArchive(_ title: String, noun: String, name: String, panel: PanelView, work: @escaping (ArchiveJob) throws -> [URL]) {
        guard !isBlocked else { return NSSound.beep() }
        let archive = ArchiveJob(), directory = panel.directory
        let job = FileJob(title: title) { archive.cancel() }
        job.update(name, 0, 0)
        start(job)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try work(archive) }
            DispatchQueue.main.async { [self] in
                finish(job)
                guard !isQuitting else { return }
                switch result {
                case .success(let created):
                    // A background operation must not move a selection that is now elsewhere.
                    if job.isBackground { showNotice("\(noun) finished") }
                    else if let last = created.last, panel.directory.path == directory.path {
                        panel.navigate(to: directory, select: last.lastPathComponent)
                    }
                case .failure(is CancellationError): break
                case .failure(let error): showError("\(noun) failed", error.localizedDescription)
                }
            }
        }
    }

    private static func askConflict(_ source: URL, _ target: URL, _ kind: ConflictKind) -> (ConflictChoice, Bool) {
        let alert = NSAlert()
        func describe(_ url: URL) -> String {
            let i = FileItem(url: url)
            return [i.size.map(Format.size), i.modified.map(Format.listDate)].compactMap { $0 }.joined(separator: ", ")
        }
        alert.messageText = "“\(target.lastPathComponent)” already exists in the destination folder"
        var choices: [(String, ConflictChoice)] = [("Keep Both", .keepBoth), ("Skip", .skip), ("Cancel", .cancel)]
        switch kind {
        case .file:
            alert.informativeText = "New: \(describe(source))\nExisting: \(describe(target))\n\nReplacing cannot be undone."
            choices.insert(("Replace", .replace), at: 0)
        case .folder:
            alert.informativeText = "Replacing deletes the existing folder and everything in it; this cannot be undone.\n\nMerging keeps the files already in the destination folder; you will be asked about each file with the same name."
            choices.insert(contentsOf: [("Replace", .replace), ("Merge", .merge)], at: 0)
        case .mismatch:
            alert.informativeText = "One is a file and the other is a folder, so it cannot be replaced."
        }
        for (title, _) in choices { alert.addButton(withTitle: title) }
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        if kind != .mismatch {  // an accidental Enter must not replace
            alert.buttons[0].keyEquivalent = ""
            alert.buttons[0].hasDestructiveAction = true
            alert.buttons[1].keyEquivalent = "\r"
        }
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Apply to all similar conflicts"
        let index = AlertKeyboard(alert, cancel: alert.buttons.last).runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        let choice = choices.indices.contains(index) ? choices[index].1 : .cancel
        return (choice, alert.suppressionButton?.state == .on)
    }

    @objc func newFolder() {
        guard !isBlocked else { return NSSound.beep() }
        let panel = active
        prompt("New Folder", info: "Folder name:", value: "", button: "Create") { [self] name in
            guard isValid(name) else { return }
            do {
                try FileManager.default.createDirectory(at: panel.directory.appendingPathComponent(name), withIntermediateDirectories: false)
                panel.navigate(to: panel.directory, select: name)
            } catch { showError("The folder could not be created", error.localizedDescription) }
        }
    }

    @objc func renameFile() {
        let panel = active
        if panel.selectedItems.count > 1 { return batchRename() }
        guard !isBlocked, panel.selectedItems.count == 1, let item = panel.selectedItems.first else { return NSSound.beep() }
        prompt("Rename", info: "New name:", value: item.name, button: "Rename", selectStem: !item.isDirectory) { [self] name in
            guard name != item.name, isValid(name) else { return }
            let target = item.url.deletingLastPathComponent().appendingPathComponent(name)
            do {
                // With a name that differs only in case, the file would “conflict” with itself.
                if name.lowercased() == item.name.lowercased() { try FileManager.default.moveItem(at: item.url, to: target) }
                else { try FileOperation.rename(item.url, to: target) }
                panel.navigate(to: panel.directory, select: name)
            } catch { showError("Rename failed", error.localizedDescription) }
        }
    }

    @objc func batchRename() {
        let panel = active, items = panel.selectedItems, directory = panel.directory
        guard !isBlocked, !items.isEmpty, let window else { return NSSound.beep() }
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let sheet = BatchRenameSheet(items, existing: existing) { [self] names in
            if let sheet = batchSheet { window.endSheet(sheet.window) }
            batchSheet = nil
            guard let names else { return }
            do {
                try BatchRename.apply(in: directory, old: items.map(\.name), new: names)
                panel.navigate(to: directory, select: names.first)
            } catch {
                refresh()
                DispatchQueue.main.async { self.showError("Rename failed; all files kept their original names", error.localizedDescription) }
            }
        }
        batchSheet = sheet
        window.beginSheet(sheet.window)
    }

    private func isValid(_ name: String) -> Bool {
        if name.isEmpty || name == "." || name == ".." || name.contains("/") {
            showError("Invalid name", "The name cannot be empty and cannot contain “/”.")
            return false
        }
        return true
    }

    @objc func deleteFiles() {
        let items = active.selectedItems
        guard !isBlocked, !items.isEmpty, let window else { return NSSound.beep() }
        let alert = NSAlert()
        alert.messageText = items.count == 1 ? "Move “\(items[0].name)” to the Trash?" : "Move \(items.count) items to the Trash?"
        alert.informativeText = items.count == 1 ? "" : items.prefix(6).map(\.name).joined(separator: "\n") + (items.count > 6 ? "\n…" : "")
        alert.addButton(withTitle: "Move to Trash")
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\u{1b}"
        AlertKeyboard(alert, cancel: cancel).beginSheet(for: window) { [self] response in
            guard response == .alertFirstButtonReturn else { return }
            isBusy = true
            DispatchQueue.global(qos: .userInitiated).async {
                var failures: [FileOperation.Failure] = [], withoutTrash: [URL] = []
                for item in items {
                    do { try FileManager.default.trashItem(at: item.url, resultingItemURL: nil) }
                    catch where PermanentDelete.isNeeded(after: error) { withoutTrash.append(item.url) }
                    catch { failures.append(.init(url: item.url, message: error.localizedDescription)) }
                }
                DispatchQueue.main.async { [self] in
                    isBusy = false
                    refresh()
                    if withoutTrash.isEmpty { report(failures, title: "Some items could not be deleted") }
                    else { confirmPermanentDelete(withoutTrash, earlier: failures) }
                }
            }
        }
    }

    /// On a volume without a Trash (e.g. a network share) only permanent deletion is possible, so it asks separately.
    /// `earlier`: errors from moving the other items to the Trash; these are reported at the end as well.
    func confirmPermanentDelete(_ urls: [URL], earlier: [FileOperation.Failure] = []) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = urls.count == 1 ? "Delete “\(urls[0].lastPathComponent)” permanently?" : "Delete \(urls.count) items permanently?"
        let names = urls.count == 1 ? "" : "\n\n" + urls.prefix(6).map(\.lastPathComponent).joined(separator: "\n") + (urls.count > 6 ? "\n…" : "")
        alert.informativeText = "This volume has no Trash, so items can only be deleted immediately. This cannot be undone." + names
        alert.addButton(withTitle: "Delete Permanently").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        // An accidental Enter must not delete.
        alert.buttons[0].keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"
        let title = "Some items could not be deleted"
        AlertKeyboard(alert, cancel: alert.buttons[1]).beginSheet(for: window) { [self] response in
            alert.window.orderOut(nil)
            guard response == .alertFirstButtonReturn else { return report(earlier, title: title) }
            let delete = PermanentDelete()
            let job = FileJob(title: "Deleting…") { delete.cancel() }
            delete.progress = { job.update($0, 0, 0) }
            start(job)
            DispatchQueue.global(qos: .userInitiated).async {
                delete.run(urls)
                DispatchQueue.main.async { [self] in
                    finish(job)
                    guard !isQuitting else { return }
                    let failures = earlier + delete.failures
                    report(failures, title: title)
                    if job.isBackground, failures.isEmpty, !delete.isCancelled { showNotice("Delete finished") }
                }
            }
        }
    }

    @objc func editFile() {
        guard let item = active.selectedItems.first, !item.isDirectory else { return NSSound.beep() }
        // Text files (including source code and config) open in the default text editor, anything else in its own app.
        let type = (try? item.url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        if type == nil || type!.conforms(to: .text) || type == .data,
           let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) {
            NSWorkspace.shared.open([item.url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    @objc func revealInFinder() {
        let urls = active.selectedItems.map(\.url)
        NSWorkspace.shared.activateFileViewerSelecting(urls.isEmpty ? [active.directory] : urls)
    }

    /// A new Terminal window in the active panel's folder.
    @objc func openTerminal() {
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            return showError("The Terminal app could not be found", "")
        }
        NSWorkspace.shared.open([active.directory], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            guard let error else { return }
            DispatchQueue.main.async { self?.showError("Terminal could not be opened", error.localizedDescription) }
        }
    }

    @objc func copyPath() {
        let paths = active.selectedItems.map(\.url.path)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString((paths.isEmpty ? [active.directory.path] : paths).joined(separator: "\n"), forType: .string)
    }

    // MARK: - Dialogs

    private func prompt(_ title: String, info: String, value: String, button: String, selectStem: Bool = false,
                        then action: @escaping (String) -> Void) {
        guard !isBlocked, let window else { return NSSound.beep() }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        let field = PromptField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = value
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        AlertKeyboard(alert, cancel: cancel, field: field).beginSheet(for: window) { response in
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            alert.window.orderOut(nil)
            // On the next run loop pass, so an error message can open as a new sheet.
            if response == .alertFirstButtonReturn { DispatchQueue.main.async { action(text) } }
        }
        // When renaming, leave the extension unselected.
        if selectStem {
            DispatchQueue.main.async {
                let stem = (value as NSString).deletingPathExtension
                field.currentEditor()?.selectedRange = NSRange(location: 0, length: (stem as NSString).length)
            }
        }
    }

    func showError(_ title: String, _ text: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = text
        alert.beginSheetModal(for: window)
    }

    private func report(_ failures: [FileOperation.Failure], title: String) {
        guard !failures.isEmpty else { return }
        let lines = failures.prefix(8).map { "\($0.url.lastPathComponent): \($0.message)" }
        showError(title, lines.joined(separator: "\n") + (failures.count > 8 ? "\n… and \(failures.count - 8) more" : ""))
    }
}

extension MainWindowController: NSWindowDelegate {
    /// With an operation running, the quit question comes first and the window stays open until then.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if jobs.isEmpty { return true }
        NSApp.terminate(nil)
        return false
    }
}

// MARK: - Panels

extension MainWindowController: PanelDelegate {
    func panelDidActivate(_ panel: PanelView) {
        active = panel
        left.isActive = panel === left
        right.isActive = panel === right
        window?.subtitle = panel.directory.path
        updatePreview()
    }
    func panelSelectionChanged(_ panel: PanelView) {
        guard panel === active else { return }
        window?.subtitle = panel.directory.path
        updatePreview()
    }
    func panelSwitch(from panel: PanelView) { window?.makeFirstResponder((panel === left ? right : left).table) }
    func panelToggleQuickLook(_ panel: PanelView) { toggleQuickLook() }
    func panel(_ panel: PanelView, transfer urls: [URL], to directory: URL, kind: FileOperation.Kind) -> Bool {
        transfer(urls, to: directory, kind: kind)
    }
}

// MARK: - Quick Look (Space)

extension MainWindowController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    @objc func toggleQuickLook() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { return panel.orderOut(nil) }
        guard !active.selectedItems.isEmpty else { return NSSound.beep() }
        panel.makeKeyAndOrderFront(nil)
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        quickLookItems = active.selectedItems.map(\.url)
        panel.dataSource = self
        panel.delegate = self
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { quickLookItems.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { quickLookItems[index] as NSURL }

    /// The up and down arrows step through the list even with Quick Look open, as in Finder.
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, [125, 126].contains(event.keyCode) else { return false }
        active.table.keyDown(with: event)
        return true
    }
    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        active.iconFrameOnScreen(for: item.previewItemURL)
    }
}

// MARK: - Menu, toolbar, dividers

extension MainWindowController: NSMenuItemValidation, NSToolbarItemValidation {
    private func isEnabled(_ action: Selector?) -> Bool {
        if window?.attachedSheet != nil { return false }
        if action == #selector(closeTab) || action == #selector(showSearch) { return true }
        // From the search window, files in the panel behind it must not be deleted or moved by accident.
        if let key = NSApp.keyWindow, key !== window, !(key is QLPreviewPanel) { return false }
        switch action {
        case #selector(goBack): return active.canGoBack
        case #selector(goForward): return active.canGoForward
        case #selector(openFiles): return !active.table.selectedRowIndexes.isEmpty
        case #selector(pasteFromClipboard): return FileClipboard.hasFiles
        case #selector(copyFiles), #selector(moveFiles), #selector(deleteFiles), #selector(toggleQuickLook),
             #selector(cutToClipboard), #selector(copyToClipboard):
            return !active.selectedItems.isEmpty
        case #selector(renameFile), #selector(compress): return !active.selectedItems.isEmpty
        case #selector(batchRename): return active.selectedItems.count > 1
        case #selector(extractHere), #selector(extractToOther):
            return !active.selectedItems.isEmpty && active.selectedItems.allSatisfy(Self.isZip)
        case #selector(newTab): return active.canAddTab
        case #selector(openInNewTab): return active.canAddTab && active.selectedItems.count == 1 && active.selectedItems[0].isDirectory
        case #selector(nextTab), #selector(previousTab): return active.tabCount > 1
        case #selector(openWithMenu): return !active.selectedItems.isEmpty && !active.selectedItems.contains(where: \.isDirectory)
        case #selector(editFile): return active.selectedItems.first.map { !$0.isDirectory } ?? false
        default: return true
        }
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleHidden) { item.state = left.showHidden ? .on : .off }
        if item.action == #selector(toggleFavorite) {
            item.title = Favorites.contains(active.directory) ? "Remove Folder from Favorites" : "Add Folder to Favorites"
        }
        if item.action == #selector(togglePreview) { item.state = sidebar.isHidden ? .off : .on }
        return isEnabled(item.action)
    }
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool { isEnabled(item.action) }
}

extension MainWindowController: NSToolbarDelegate {
    private static let toolbarItems: [(id: String, symbol: String, title: String, action: Selector)] = [
        ("back", "chevron.left", "Back", #selector(goBack)),
        ("forward", "chevron.right", "Forward", #selector(goForward)),
        ("search", "magnifyingglass", "Find Files (⌘F)", #selector(showSearch)),
        ("terminal", "terminal", "Open Terminal in This Folder (⌥⌘T)", #selector(openTerminal)),
        ("refresh", "arrow.clockwise", "Refresh (⌘R)", #selector(refresh)),
        ("hidden", "eye", "Hidden Files (⇧⌘.)", #selector(toggleHidden)),
        ("preview", "sidebar.right", "Preview Sidebar (⇧⌘P)", #selector(togglePreview)),
    ]
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("back"), .init("forward"), .flexibleSpace, .init("search"), .init("terminal"), .init("refresh"), .init("hidden"), .init("preview")]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let spec = Self.toolbarItems.first(where: { $0.id == id.rawValue }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.image = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: spec.title)
        item.label = spec.title
        item.toolTip = spec.title
        item.isBordered = true
        item.isNavigational = spec.id == "back" || spec.id == "forward"
        item.target = self
        item.action = spec.action
        return item
    }
}

/// Separates the file panels from the preview sidebar. In the Liquid Glass themes the sidebar has rounded corners,
/// which a straight divider line would cut across, so it is not drawn there.
private final class OuterSplitView: NSSplitView {
    override var dividerColor: NSColor { Theme.isGlass ? .clear : super.dividerColor }
}
