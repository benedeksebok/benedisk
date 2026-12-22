import AppKit

/// Help: the list of keyboard shortcuts. When adding a shortcut, update this and the README table too.
final class HelpWindow: NSWindow {
    private static let columns: [[(title: String, rows: [(keys: String, text: String)])]] = [
        [
            ("Navigation", [
                ("Tab", "Switch between the two panels"),
                ("Enter", "Open"),
                ("Backspace  ⌘↑", "Enclosing folder"),
                ("←  →", "Top / bottom of list"),
                ("⌘[  ⌘]", "Back / forward"),
                ("⌘K", "Locations and favorites"),
                ("⌘D", "Add / remove favorite"),
                ("⇧⌘G", "Go to folder"),
                ("⌘=", "Same folder in other panel"),
                ("⌘U", "Swap panels"),
            ]),
            ("Tabs", [
                ("⌘T", "New tab"),
                ("⌘W", "Close tab"),
                ("⌃Tab  ⌃⇧Tab", "Next / previous tab"),
            ]),
            ("Selection", [
                ("⇧↑  ⇧↓", "Extend selection"),
                ("⌘ click", "Add / remove item"),
                ("⌘A", "Select all"),
            ]),
        ],
        [
            ("Files", [
                ("Space  F3  ⌘3", "Quick Look"),
                ("F4  ⌘4", "Edit"),
                ("F5  ⌘5", "Copy to other panel"),
                ("F6  ⌘6", "Move to other panel"),
                ("⇧F6  ⇧⌘6", "Rename"),
                ("⌃⌘R", "Batch rename"),
                ("F7  ⌘7", "New folder"),
                ("F8  ⌘8", "Move to Trash"),
                ("⌘X  ⌘C  ⌘V", "Cut / copy / paste"),
                ("⌥⌘C", "Copy path"),
                ("⌥⌘R", "Show in Finder"),
                ("⌥⌘T", "Open Terminal in folder"),
            ]),
            ("View and app", [
                ("⌘F", "Find files"),
                ("⇧⌘P", "Preview sidebar"),
                ("⇧⌘.", "Hidden files"),
                ("⌘R", "Refresh"),
                ("⌘S", "Save state"),
                ("F2  ⌘2  ⌘?", "Help"),
            ]),
        ],
    ]

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "Help – Keyboard Shortcuts"
        backgroundColor = Theme.bar
        isReleasedWhenClosed = false
        tabbingMode = .disallowed

        let columnViews = Self.columns.map(Self.column)
        let columns = NSStackView(views: columnViews)
        columns.alignment = .top
        columns.distribution = .fillEqually
        columns.spacing = 16

        let info = NSImageView(image: NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)!)
        info.contentTintColor = Theme.secondary
        let notes = makeLabel("Dragging with the mouse copies; hold ⌘ to move. More actions, such as ZIP: right-click.\nOn a MacBook the F keys also need fn: press ⌘ with the number instead (⌘5 = F5), or turn on View › Function Keys Without fn.", size: 11)
        notes.maximumNumberOfLines = 2
        notes.setContentCompressionResistancePriority(.required, for: .horizontal)
        // The system's own fn setting, for those who want standard function keys in every app.
        let settings = NSButton(title: "Keyboard Settings…", target: self, action: #selector(openKeyboardSettings))
        settings.bezelStyle = .rounded
        settings.toolTip = "Keyboard Shortcuts… › Function Keys › “Use F1, F2, etc. keys as standard function keys”"
        settings.setContentCompressionResistancePriority(.required, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let noteRow = NSStackView(views: [info, notes, spacer, settings])
        noteRow.spacing = 8
        let noteCard = RoundedView(Theme.background)
        noteCard.fill(noteRow, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))

        let stack = NSStackView(views: [columns, noteCard])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        noteCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        columns.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let content = ColorView(Theme.bar)
        content.fill(stack, insets: NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20))
        contentView = content
        setContentSize(content.fittingSize)
        center()
    }

    private typealias Section = (title: String, rows: [(keys: String, text: String)])

    /// One column: its sections as rounded cards, one below the other.
    private static func column(_ sections: [Section]) -> NSView {
        let stack = NSStackView(views: sections.map(card))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setHuggingPriority(.required, for: .vertical)  // a shorter column must not stretch its cards
        for v in stack.arrangedSubviews { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    /// A section: a title bar, then one row per shortcut, separated by faint lines.
    private static func card(_ section: Section) -> NSView {
        let card = RoundedView(Theme.background)
        let header = ColorView(Theme.tab)
        header.fill(label(section.title.uppercased(), 11, .bold, Theme.text), insets: NSEdgeInsets(top: 7, left: 12, bottom: 7, right: 12))
        var views: [NSView] = [header]
        for (i, row) in section.rows.enumerated() {
            if i > 0 { views.append(makeSeparator()) }
            let keys = NSStackView(views: row.keys.components(separatedBy: "  ").map(keycap))
            keys.spacing = 4
            // Fixed-width key column, so the descriptions line up in every card.
            let keyBox = NSView()
            keys.translatesAutoresizingMaskIntoConstraints = false
            keyBox.addSubview(keys)
            NSLayoutConstraint.activate([
                keyBox.widthAnchor.constraint(equalToConstant: 128),
                keys.leadingAnchor.constraint(equalTo: keyBox.leadingAnchor),
                keys.trailingAnchor.constraint(lessThanOrEqualTo: keyBox.trailingAnchor),
                keys.centerYAnchor.constraint(equalTo: keyBox.centerYAnchor),
                keyBox.heightAnchor.constraint(equalTo: keys.heightAnchor),
            ])
            let text = label(row.text, 12, .regular, Theme.text)
            text.setContentHuggingPriority(.init(1), for: .horizontal)
            let line = NSStackView(views: [keyBox, text])
            line.spacing = 10
            line.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
            line.heightAnchor.constraint(equalToConstant: 30).isActive = true
            views.append(line)
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 4, right: 0)
        stack.setHuggingPriority(.required, for: .vertical)
        for v in views { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        card.fill(stack)
        return card
    }

    /// A key drawn as a small keycap.
    private static func keycap(_ text: String) -> NSView {
        let cap = RoundedView(Theme.button, radius: 5)
        cap.fill(label(text, 11, .semibold, Theme.text), insets: NSEdgeInsets(top: 2, left: 6, bottom: 2, right: 6))
        return cap
    }

    private static func label(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSTextField {
        let l = makeLabel(text, size: size, weight: weight, color: color)
        l.setContentCompressionResistancePriority(.required, for: .horizontal)
        return l
    }

    /// System Settings › Keyboard, where the fn behavior is set (Keyboard Shortcuts… › Function Keys).
    @objc private func openKeyboardSettings() {
        let pane = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!
        if !NSWorkspace.shared.open(pane),
           let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { performClose(nil) } else { super.keyDown(with: event) }
    }
}

/// Solid background with rounded corners and a faint border; follows changes to the color settings.
private final class RoundedView: ColorView {
    private let radius: CGFloat
    init(_ color: NSColor, radius: CGFloat = 10) {
        self.radius = radius
        super.init(color)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        super.updateLayer()
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = Theme.separator.cgColor
    }
}
