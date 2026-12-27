import AppKit

/// The panel's table: handles the Total Commander-style keys and leaves everything else to NSTableView.
final class FileTableView: NSTableView {
    var onActivate: () -> Void = {}
    var onOpen: () -> Void = {}
    var onUp: () -> Void = {}
    var onSwitchPanel: () -> Void = {}
    var onSpace: () -> Void = {}
    var onCut: () -> Void = {}
    var onCopy: () -> Void = {}
    var onPaste: () -> Void = {}
    /// When the table gets the focus with nothing selected, the first row (“..”) is selected.
    var selectsFirstRowOnFocus = false
    private var focusedByClick = false

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            // A click changes the selection only after the focus, so that case is handled in mouseDown.
            focusedByClick = isClickInside(NSApp.currentEvent)
            if !focusedByClick { selectFirstRowIfNeeded() }
            onActivate()
        }
        return ok
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if focusedByClick { selectFirstRowIfNeeded() }
        focusedByClick = false
    }

    private func isClickInside(_ event: NSEvent?) -> Bool {
        guard let event, event.type == .leftMouseDown, event.window === window else { return false }
        return visibleRect.contains(convert(event.locationInWindow, from: nil))
    }

    private func selectFirstRowIfNeeded() {
        if selectsFirstRowOnFocus, selectedRowIndexes.isEmpty { select(0) }
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (event.keyCode, mods) {
        case (49, []): if !event.isARepeat { onSpace() }
        case (36, []), (76, []), (125, .command): onOpen()
        case (51, []), (126, .command): onUp()
        case (48, []), (48, .shift): onSwitchPanel()
        case (115, []), (123, []): select(0)                  // Home, ←
        case (119, []), (124, []): select(numberOfRows - 1)  // End, →
        case (116, []): select(max(0, selectedRow - pageSize))
        case (121, []): select(min(numberOfRows - 1, selectedRow + pageSize))
        default: super.keyDown(with: event)
        }
    }

    private var pageSize: Int { max(1, rows(in: visibleRect).length - 2) }

    func select(_ row: Int) {
        guard row >= 0, row < numberOfRows else { return }
        selectRowIndexes([row], byExtendingSelection: false)
        scrollRowToVisible(row)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let hadFocus = window?.firstResponder === self
        window?.makeFirstResponder(self)
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        // On empty space file operations have nothing to act on, but pasting still works there.
        if row < 0 {
            deselectAll(nil)
            if !hadFocus { selectFirstRowIfNeeded() }
        }
        else if !selectedRowIndexes.contains(row) { selectRowIndexes([row], byExtendingSelection: false) }
        return menu
    }

    @objc func cut(_ sender: Any?) { onCut() }
    @objc func copy(_ sender: Any?) { onCopy() }
    @objc func paste(_ sender: Any?) { onPaste() }
}

final class FileRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        (isEmphasized ? Theme.accent : Theme.inactiveSelection).setFill()
        bounds.fill()
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override var isSelected: Bool { didSet { updateColors() } }
    override var isEmphasized: Bool { didSet { updateColors() } }
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        updateColors()
    }
    func updateColors() {
        for case let cell as FileCellView in subviews { cell.highlighted = isSelected && isEmphasized }
    }
}

final class FileCellView: NSTableCellView {
    private let label = makeLabel(size: 13)
    private let icon = NSImageView()
    private let showsIcon: Bool
    var baseColor = Theme.text { didSet { updateColor() } }
    var highlighted = false { didSet { updateColor() } }

    init(identifier: NSUserInterfaceItemIdentifier, showsIcon: Bool, alignment: NSTextAlignment) {
        self.showsIcon = showsIcon
        super.init(frame: .zero)
        self.identifier = identifier
        label.alignment = alignment
        if !showsIcon { label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular) }
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        var leading = leadingAnchor
        if showsIcon {
            icon.translatesAutoresizingMaskIntoConstraints = false
            addSubview(icon)
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 16),
                icon.heightAnchor.constraint(equalToConstant: 16),
            ])
            leading = icon.trailingAnchor
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leading, constant: showsIcon ? 7 : 2),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        textField = label
        imageView = showsIcon ? icon : nil
    }
    required init?(coder: NSCoder) { fatalError() }

    private func updateColor() { label.textColor = highlighted ? Theme.selectedText : baseColor }
}

/// Column header in the app's colors; NSTableHeaderView handles clicks and resizing.
final class ThemedHeaderView: NSTableHeaderView {
    static func install(on table: NSTableView) {
        let header = ThemedHeaderView(frame: table.headerView?.frame ?? NSRect(x: 0, y: 0, width: 100, height: 28))
        table.headerView = header
        table.cornerView = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.background.setFill()
        bounds.fill()
        guard let table = tableView else { return }
        let sort = table.sortDescriptors.first
        for (i, column) in table.tableColumns.enumerated() where !column.isHidden {
            let rect = headerRect(ofColumn: i)
            let isSorted = sort?.key != nil && sort?.key == column.sortDescriptorPrototype?.key
            let style = NSMutableParagraphStyle()
            style.alignment = column.headerCell.alignment
            style.lineBreakMode = .byTruncatingTail
            let title = NSAttributedString(string: column.title, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: isSorted ? .bold : .medium),
                .foregroundColor: Theme.text, .paragraphStyle: style,
            ])
            let height = title.size().height
            var text = NSRect(x: rect.minX + 8, y: rect.midY - height / 2, width: rect.width - 16, height: height)
            if isSorted {
                text.size.width -= 14
                drawArrow(up: sort!.ascending, at: NSPoint(x: rect.maxX - 13, y: rect.midY))
            }
            if text.width > 0 { title.draw(in: text) }
            Theme.separator.setFill()
            NSRect(x: rect.maxX - 1, y: rect.minY + 6, width: 1, height: rect.height - 12).fill(using: .sourceOver)
        }
        Theme.separator.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
    }

    private func drawArrow(up: Bool, at center: NSPoint) {
        let d: CGFloat = (up ? 1 : -1) * (isFlipped ? 1 : -1) * 2
        let path = NSBezierPath()
        path.move(to: NSPoint(x: center.x - 4, y: center.y + d))
        path.line(to: NSPoint(x: center.x, y: center.y - d))
        path.line(to: NSPoint(x: center.x + 4, y: center.y + d))
        path.lineWidth = 1.3
        path.lineCapStyle = .round
        Theme.secondary.setStroke()
        path.stroke()
    }
}
