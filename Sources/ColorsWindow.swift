import AppKit

/// The “Colors” window. It uses the system colors itself, so it stays readable even with badly chosen colors.
final class ColorsWindow: NSWindow, NSWindowDelegate, NSTextFieldDelegate {
    private static let groups: [(title: String, slots: [Theme.Slot])] = [
        ("Backgrounds", [.background, .bar, .header, .tab, .button, .separator]),
        ("Text", [.text, .secondary, .warning]),
        ("Selection", [.accent, .selectedText, .inactiveSelection]),
    ]
    private var wells: [Theme.Slot: NSColorWell] = [:]
    private var resets: [Theme.Slot: NSButton] = [:]
    private var rows: [Theme.Slot: NSGridRow] = [:]
    private let themes = NSPopUpButton()
    private let hexField = NSTextField()
    private let resetAll = NSButton(title: "Restore Theme Defaults", target: nil, action: nil)

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 380, height: 520), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "Colors"
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        delegate = self

        let grid = NSGridView()
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        for (i, group) in Self.groups.enumerated() {
            let header = NSTextField(labelWithString: group.title)
            header.font = .systemFont(ofSize: 13, weight: .semibold)
            grid.addRow(with: [header]).topPadding = i == 0 ? 0 : 12
            for slot in group.slots {
                let well = NSColorWell()
                well.target = self
                well.action = #selector(colorChanged)
                well.setAccessibilityLabel(slot.title)
                well.widthAnchor.constraint(equalToConstant: 52).isActive = true
                well.heightAnchor.constraint(equalToConstant: 24).isActive = true
                let reset = NSButton(image: NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: "\(slot.title): theme default")!,
                                     target: self, action: #selector(resetOne))
                reset.isBordered = false
                reset.toolTip = "Restore theme default"
                wells[slot] = well
                resets[slot] = reset
                let row = grid.addRow(with: [NSTextField(labelWithString: slot.title), well, reset])
                row.yPlacement = .center
                rows[slot] = row
            }
        }
        grid.column(at: 0).width = 230

        let themeLabel = NSTextField(labelWithString: "Theme:")
        themeLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        themes.addItems(withTitles: Theme.Preset.available.map(\.title))
        themes.target = self
        themes.action = #selector(themeChanged)
        themes.setAccessibilityLabel("Theme")
        let themeRow = NSStackView(views: [themeLabel, themes])

        resetAll.target = self
        resetAll.action = #selector(resetEverything)
        let stack = NSStackView(views: [themeRow, grid, resetAll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        let content = NSView()
        content.fill(stack, insets: NSEdgeInsets(top: 18, left: 22, bottom: 18, right: 22))
        contentView = content
        syncControls()
        center()
        buildHexView()
    }

    /// The hex code shown at the bottom of the system color panel. After typing, Enter applies the color.
    private func buildHexView() {
        let title = NSTextField(labelWithString: "HEX:")
        title.textColor = .secondaryLabelColor
        hexField.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        hexField.alignment = .center
        hexField.delegate = self
        hexField.toolTip = "For example #2563D1. Enter: apply, Esc: discard"
        hexField.widthAnchor.constraint(equalToConstant: 110).isActive = true
        hexField.setAccessibilityLabel("Hex code of the selected color")
        let row = NSStackView(views: [title, hexField])
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 32))
        view.addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            row.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        NSColorPanel.shared.accessoryView = view
        NotificationCenter.default.addObserver(self, selector: #selector(updateHex), name: NSColorPanel.colorDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateHex), name: NSWindow.didBecomeKeyNotification, object: NSColorPanel.shared)
        updateHex()
    }

    /// Opacity (the last two digits) is shown only for translucent colors; for the others the app does not store it.
    @objc private func updateHex() {
        guard let color = NSColorPanel.shared.color.usingColorSpace(.sRGB) else { return hexField.stringValue = "–" }
        let hex = Theme.hex(color), slot = wells.first { $0.value.isActive }?.key
        hexField.stringValue = "#" + (slot?.allowsAlpha == true && !hex.hasSuffix("FF") ? hex : String(hex.prefix(6)))
    }

    private func applyHex() {
        guard var color = Theme.color(hex: hexField.stringValue) else { return NSSound.beep() }
        if wells.first(where: { $0.value.isActive })?.key.allowsAlpha == false { color = color.withAlphaComponent(1) }
        NSColorPanel.shared.color = color  // the panel also passes it on to the color being edited
        updateHex()
        hexField.selectText(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): applyHex()
        case #selector(NSResponder.cancelOperation(_:)):
            updateHex()
            hexField.selectText(nil)
        default: return false
        }
        return true
    }

    /// Leaving the field without Enter discards the typed code, so it does not land on another color selected meanwhile.
    func controlTextDidEndEditing(_ notification: Notification) { updateHex() }

    // It cannot be named `update`: NSWindow already has a method with that name.
    private func syncControls(except changing: NSColorWell? = nil) {
        themes.selectItem(at: Theme.Preset.available.firstIndex(of: Theme.preset)!)
        for (slot, well) in wells where well !== changing { well.color = Theme.current(slot) }
        for (slot, reset) in resets { reset.isHidden = !Theme.isCustom(slot) }
        resetAll.isEnabled = Theme.hasCustom
        for (slot, row) in rows { row.isHidden = slot.isMaterial }
        resizeToFit()
    }

    /// Follows the number of visible rows; the top edge stays in place.
    private func resizeToFit() {
        guard let size = contentView?.fittingSize, size != contentLayoutRect.size else { return }
        let top = frame.maxY
        setContentSize(size)
        setFrameTopLeftPoint(NSPoint(x: frame.minX, y: top))
    }

    @objc private func themeChanged() {
        wells.values.forEach { $0.deactivate() }
        Theme.select(Theme.Preset.available[themes.indexOfSelectedItem])
        syncControls()
    }

    @objc private func colorChanged(_ sender: NSColorWell) {
        guard let slot = wells.first(where: { $0.value === sender })?.key else { return }
        Theme.set(slot, sender.color)
        syncControls(except: sender)
    }

    @objc private func resetOne(_ sender: NSButton) {
        guard let slot = resets.first(where: { $0.value === sender })?.key else { return }
        wells[slot]?.deactivate()
        Theme.set(slot, nil)
        syncControls()
    }

    @objc private func resetEverything() {
        wells.values.forEach { $0.deactivate() }
        Theme.resetAll()
        syncControls()
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        NSColorPanel.shared.showsAlpha = true  // the divider and the inactive selection may be translucent
        super.makeKeyAndOrderFront(sender)
    }

    func windowWillClose(_ notification: Notification) {
        wells.values.forEach { $0.deactivate() }
        NSColorPanel.shared.orderOut(nil)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { performClose(nil) } else { super.keyDown(with: event) }
    }
}
