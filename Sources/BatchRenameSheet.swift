import AppKit

/// The batch rename dialog, with a live preview.
final class BatchRenameSheet: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let sources: [BatchRename.Source]
    private let existing: [String]
    private let onFinish: ([String]?) -> Void
    private var newNames: [String] = []
    private var problems: [Int: String] = [:]

    private let find = NSTextField(), replacement = NSTextField(), template = NSTextField(string: "[N]")
    private let start = NSTextField(string: "1"), step = NSTextField(string: "1"), digits = NSTextField(string: "2")
    private let matchCase = NSButton(checkboxWithTitle: "Match case", target: nil, action: nil)
    private let table = NSTableView()
    private let status = makeLabel()
    private let confirm = NSButton(title: "Rename", target: nil, action: nil)

    /// `onFinish`: the new names, or nil if cancelled.
    init(_ items: [FileItem], existing: [String], onFinish: @escaping ([String]?) -> Void) {
        sources = items.map { .init(name: $0.name, isDirectory: $0.isDirectory) }
        self.existing = existing
        self.onFinish = onFinish
        super.init()

        for f in [find, replacement, template, start, step, digits] {
            f.delegate = self
            f.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        for f in [start, step, digits] { f.widthAnchor.constraint(equalToConstant: 56).isActive = true }
        matchCase.target = self
        matchCase.action = #selector(refresh)

        func row(_ views: [NSView]) -> NSStackView { let s = NSStackView(views: views); s.spacing = 8; return s }
        func fieldLabel(_ text: String) -> NSTextField {
            let l = makeLabel(text, color: Theme.text)
            l.setContentCompressionResistancePriority(.required, for: .horizontal)
            return l
        }
        let grid = NSGridView(views: [
            [fieldLabel("Find:"), find],
            [fieldLabel("Replace with:"), replacement],
            [NSGridCell.emptyContentView, matchCase],
            [fieldLabel("Name pattern:"), template],
            [NSGridCell.emptyContentView, makeLabel("[N] = original name, [C] = counter. For example: Vacation [C]. The extension is kept.", size: 11)],
            [fieldLabel("Counter:"), row([fieldLabel("start"), start, fieldLabel("step"), step, fieldLabel("digits"), digits])],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .none
        for i in 0..<grid.numberOfRows { grid.row(at: i).yPlacement = .center }
        grid.rowSpacing = 10
        grid.setContentHuggingPriority(.required, for: .vertical)

        for (id, title) in [("old", "Current Name"), ("new", "New Name")] {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = 290
            table.addTableColumn(c)
        }
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.style = .fullWidth
        ThemedHeaderView.install(on: table)
        table.rowHeight = 20
        table.backgroundColor = Theme.background
        table.selectionHighlightStyle = .none
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.backgroundColor = Theme.background
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelled))
        cancel.keyEquivalent = "\u{1b}"
        confirm.target = self
        confirm.action = #selector(confirmed)
        confirm.keyEquivalent = "\r"
        status.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = row([status, cancel, confirm])

        let stack = NSStackView(views: [makeLabel("Rename \(Format.count(items.count, "item"))", size: 14, weight: .semibold, color: Theme.text), grid, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 14
        let content = NSView()
        content.fill(stack, insets: NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20))
        for v in [grid, scroll, buttons] { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        content.widthAnchor.constraint(greaterThanOrEqualToConstant: 640).isActive = true
        window.contentView = content
        window.setContentSize(NSSize(width: 640, height: 520))
        // Tab order between the fields.
        let order = [find, replacement, template, start, step, digits]
        window.autorecalculatesKeyViewLoop = false
        for (a, b) in zip(order, order.dropFirst() + [find]) { a.nextKeyView = b }
        window.initialFirstResponder = find
        refresh()
    }

    @objc private func refresh() {
        func number(_ f: NSTextField, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            min(max(Int(f.stringValue.trimmingCharacters(in: .whitespaces)) ?? fallback, range.lowerBound), range.upperBound)
        }
        let rename = BatchRename(find: find.stringValue, replacement: replacement.stringValue, matchCase: matchCase.state == .on,
                                 template: template.stringValue, start: number(start, 1, 0...999_999_999),
                                 step: number(step, 1, 1...1_000_000), digits: number(digits, 2, 1...10))
        newNames = rename.newNames(for: sources)
        problems = BatchRename.problems(old: sources, new: newNames, existing: existing)
        let changed = zip(sources, newNames).filter { $0.name != $1 }.count
        confirm.isEnabled = problems.isEmpty && changed > 0
        if let first = problems.min(by: { $0.key < $1.key }) {
            status.stringValue = "\(problems.count == 1 ? "1 invalid name" : "\(problems.count) invalid names"): \(first.value)"
            status.textColor = Theme.warning
        } else {
            status.stringValue = changed == 0 ? "No names change yet" : (changed == 1 ? "1 name changes" : "\(changed) names change")
            status.textColor = Theme.secondary
        }
        table.reloadData()
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): confirm.performClick(nil)
        case #selector(NSResponder.cancelOperation(_:)): cancelled()
        default: return false
        }
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { sources.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column else { return nil }
        let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? FileCellView
            ?? FileCellView(identifier: column.identifier, showsIcon: false, alignment: .left)
        let isNew = column.identifier.rawValue == "new"
        cell.textField?.stringValue = isNew ? newNames[row] : sources[row].name
        cell.baseColor = !isNew ? Theme.secondary : problems[row] != nil ? Theme.warning
            : newNames[row] == sources[row].name ? Theme.secondary : Theme.text
        cell.toolTip = isNew ? problems[row] : nil
        return cell
    }

    @objc private func cancelled() { onFinish(nil) }
    @objc private func confirmed() { onFinish(newNames) }
}
