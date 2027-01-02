import AppKit

/// The question on a name conflict: one panel for files and folders, with the buttons in the order known from Total Commander.
/// Arrows move in the button grid, Tab goes through the buttons, Enter or Space presses the active one, Esc cancels.
final class ConflictPanel: NSPanel {
    private enum Action: Int { case overwrite, overwriteAll, skip, cancel, overwriteAllOlder, skipAll, rename, append }
    private static let titles = ["Overwrite", "Overwrite all", "Skip", "Cancel", "Overwrite all older", "Skip all", "Rename", "Append"]
    private static let columns = 3

    private var buttons: [NSButton] = []
    private var selected = Action.overwrite.rawValue

    /// Runs `work` on the main thread and waits for it; call it on a worker thread. Unlike DispatchQueue.main.sync it does not
    /// block the main queue while a panel opened by `work` is on screen: without that queue the text cursor does not blink.
    static func onMainThread<T>(_ work: @escaping () -> T) -> T {
        var result: T!
        let done = DispatchSemaphore(value: 0)
        RunLoop.main.perform(inModes: [.default, .modalPanel]) { result = work(); done.signal() }
        CFRunLoopWakeUp(CFRunLoopGetMain())
        done.wait()
        return result
    }

    /// Shows the panel and waits for the answer. Main thread only.
    static func ask(_ source: URL, _ target: URL, _ kind: ConflictKind, over parent: NSWindow?) -> ConflictChoice {
        let panel = ConflictPanel(source, target, kind)
        while true {
            panel.place(over: parent)
            let response = NSApp.runModal(for: panel)
            panel.orderOut(nil)
            switch Action(rawValue: response.rawValue) {
            case .overwrite: return .overwrite
            case .overwriteAll: return .overwriteAll
            case .overwriteAllOlder: return .overwriteAllOlder
            case .skip: return .skip
            case .skipAll: return .skipAll
            case .append: return .append
            case .rename: if let name = askName(target) { return .rename(name) }  // cancelled: back to the question
            case .cancel, nil: return .cancel
            }
        }
    }

    init(_ source: URL, _ target: URL, _ kind: ConflictKind) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 520, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = "Name Conflict"

        buttons = Self.titles.enumerated().map { index, title in
            let button = NSButton(title: title, target: self, action: #selector(press(_:)))
            button.tag = index
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
            return button
        }
        if kind == .mismatch {
            for action in [Action.overwrite, .overwriteAll, .overwriteAllOlder] { buttons[action.rawValue].isEnabled = false }
        }
        buttons[Action.append.rawValue].isEnabled = kind == .folder || kind == .file && FileOperation.canAppend(source, to: target)

        let rows = stride(from: 0, to: buttons.count, by: Self.columns).map { start in
            (start..<start + Self.columns).map { $0 < buttons.count ? buttons[$0] : NSGridCell.emptyContentView }
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        for column in 0..<grid.numberOfColumns { grid.column(at: column).xPlacement = .fill }

        let heading = Self.text("“\(target.lastPathComponent)” already exists in the destination folder", bold: true)
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.widthAnchor.constraint(equalToConstant: 48).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 48).isActive = true
        let texts = NSStackView(views: [heading, Self.text(Self.details(source, target, kind), bold: false)])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 8
        let top = NSStackView(views: [icon, texts])
        top.alignment = .top
        top.spacing = 14
        let stack = NSStackView(views: [top, grid])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        let content = NSView()
        content.fill(stack, insets: NSEdgeInsets(top: 18, left: 20, bottom: 20, right: 20))
        top.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        contentView = content
        select((kind == .mismatch ? Action.skip : .overwrite).rawValue)
    }

    private static func text(_ string: String, bold: Bool) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: string)
        label.font = bold ? .boldSystemFont(ofSize: 13) : .systemFont(ofSize: 12)
        label.isSelectable = false
        label.preferredMaxLayoutWidth = 400
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    private static func details(_ source: URL, _ target: URL, _ kind: ConflictKind) -> String {
        func describe(_ url: URL) -> String {
            let i = FileItem(url: url)
            return [i.size.map(Format.size), i.modified.map(Format.listDate)].compactMap { $0 }.joined(separator: ", ")
        }
        let both = "New: \(describe(source))\nExisting: \(describe(target))\n\n"
        switch kind {
        case .file:
            return both + "Overwriting cannot be undone."
        case .folder:
            return both + "Overwrite replaces the files with the same name in the existing folder and keeps its other files; this cannot be undone. Append adds the new files and asks about each file with the same name. Skip all adds only the new files."
        case .mismatch:
            return both + "One is a file and the other is a folder, so it cannot be overwritten."
        }
    }

    /// The new name, or nil if cancelled. Asks again until the name is valid and free.
    private static func askName(_ target: URL) -> String? {
        let directory = target.deletingLastPathComponent()
        var value = FileOperation.uniqueURL(target).lastPathComponent, info = "New name:"
        while true {
            let alert = NSAlert()
            alert.messageText = "Rename"
            alert.informativeText = info
            let field = PromptField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
            field.stringValue = value
            field.cell?.isScrollable = true
            field.cell?.wraps = false
            alert.accessoryView = field
            alert.addButton(withTitle: "Rename")
            let cancel = alert.addButton(withTitle: "Cancel")
            cancel.keyEquivalent = "\u{1b}"
            alert.window.initialFirstResponder = field
            // As in the other rename dialog: the name is selected without the extension (a folder has none).
            let name = value as NSString
            let length = FileItem(url: target).isDirectory ? name.length : (name.deletingPathExtension as NSString).length
            RunLoop.main.perform(inModes: [.modalPanel]) { field.currentEditor()?.selectedRange = NSRange(location: 0, length: length) }
            guard AlertKeyboard(alert, cancel: cancel, field: field).runModal() == .alertFirstButtonReturn else { return nil }
            value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty || value == "." || value == ".." || value.contains("/") {
                info = "The name cannot be empty and cannot contain “/”. New name:"
            } else if FileOperation.info(directory.appendingPathComponent(value)) != nil {
                info = "“\(value)” already exists too. New name:"
            } else { return value }
        }
    }

    // MARK: - Window and keyboard

    override var canBecomeKey: Bool { true }

    private func place(over parent: NSWindow?) {
        contentView?.layoutSubtreeIfNeeded()
        setContentSize(contentView?.fittingSize ?? frame.size)
        guard let parent, parent.isVisible, !parent.isMiniaturized else { return center() }
        setFrameOrigin(NSPoint(x: parent.frame.midX - frame.width / 2, y: parent.frame.midY - frame.height / 2))
    }

    @objc private func press(_ sender: NSButton) { NSApp.stopModal(withCode: .init(rawValue: sender.tag)) }

    private func select(_ index: Int) {
        selected = index
        // The button assigned to Enter is blue, so the active button is always clearly visible.
        for button in buttons { button.keyEquivalent = button.tag == index ? "\r" : "" }
        makeFirstResponder(buttons[index])
    }

    /// Goes on in steps of `step` to the next enabled button, if there is one.
    private func move(_ step: Int, wrap: Bool = false) {
        var index = selected + step
        if wrap { index = (index + buttons.count) % buttons.count }
        while buttons.indices.contains(index), !buttons[index].isEnabled {
            index += step
            if wrap { index = (index + buttons.count) % buttons.count }
        }
        if buttons.indices.contains(index) { select(index) }
    }

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return super.sendEvent(event) }
        switch event.keyCode {
        case 124: move(1)
        case 123: move(-1)
        case 125: move(Self.columns)
        case 126: move(-Self.columns)
        case 48: move(event.modifierFlags.contains(.shift) ? -1 : 1, wrap: true)
        // A held-down Enter must not answer the next question too.
        case 36, 76, 49: if !event.isARepeat { buttons[selected].performClick(nil) }
        case 53: if !event.isARepeat { buttons[Action.cancel.rawValue].performClick(nil) }
        default: super.sendEvent(event)
        }
    }
}
