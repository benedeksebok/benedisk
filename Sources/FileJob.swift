import AppKit

/// Display of a running file operation: as a sheet (`sheet`) in the foreground, as a row at the bottom of the window (`row`) in the background.
/// `update` can be called from any thread, everything else only from the main thread.
final class FileJob: NSObject {
    let title: String
    let sheet = JobSheet(contentRect: NSRect(x: 0, y: 0, width: 420, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
    let row = NSStackView()
    var onBackground: () -> Void = {}
    var onForeground: () -> Void = {}
    var isBackground = false
    private(set) var isCancelled = false

    private let bars = [NSProgressIndicator(), NSProgressIndicator()]
    private let labels = [makeLabel("Preparing…"), makeLabel("Preparing…")]
    private var cancelButtons: [NSButton] = []
    private let onCancel: () -> Void
    private let lock = NSLock()
    private var lastUpdate = Date.distantPast

    init(title: String, onCancel: @escaping () -> Void) {
        self.title = title
        self.onCancel = onCancel
        super.init()
        for bar in bars {
            bar.isIndeterminate = true
            bar.startAnimation(nil)
        }
        cancelButtons = (0..<2).map { _ in NSButton(title: "Stop", target: self, action: #selector(cancel)) }
        buildSheet()
        buildRow()
    }

    private func buildSheet() {
        let background = NSButton(title: "Background", target: self, action: #selector(toBackground))
        background.toolTip = "The operation continues at the bottom of the window while you keep using the app (Enter)"
        let buttons = NSStackView(views: [background, cancelButtons[0]])
        let stack = NSStackView(views: [makeLabel(title, size: 13, weight: .semibold, color: Theme.text), bars[0], labels[0], buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        let content = NSView()
        content.fill(stack, insets: NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20))
        content.widthAnchor.constraint(equalToConstant: 420).isActive = true
        bars[0].widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        labels[0].widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        sheet.contentView = content
        sheet.buttons = [background, cancelButtons[0]]
        sheet.select(0)
    }

    private func buildRow() {
        let name = makeLabel(title, weight: .semibold, color: Theme.text)
        name.setContentCompressionResistancePriority(.required, for: .horizontal)
        name.setContentHuggingPriority(.required, for: .horizontal)
        labels[1].setContentHuggingPriority(.init(1), for: .horizontal)
        bars[1].widthAnchor.constraint(equalToConstant: 200).isActive = true
        let foreground = NSButton(title: "Foreground", target: self, action: #selector(toForeground))
        for button in [foreground, cancelButtons[1]] {
            button.controlSize = .small
            button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            button.refusesFirstResponder = true  // keep focus on the file list
        }
        for view in [foreground, cancelButtons[1], name, bars[1], labels[1]] { row.addArrangedSubview(view) }
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 5, left: 12, bottom: 5, right: 12)
        row.setHuggingPriority(.required, for: .vertical)
    }

    @objc private func toBackground() {
        sheet.select(0)  // when brought back, Stop should not be the active button
        onBackground()
    }
    @objc private func toForeground() { onForeground() }

    @objc func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        cancelButtons.forEach { $0.isEnabled = false }
        show("Stopping…")
        onCancel()
    }

    func show(_ text: String) { labels.forEach { $0.stringValue = text } }

    func update(_ name: String, _ done: Int64, _ total: Int64) {
        lock.lock()
        let due = Date().timeIntervalSince(lastUpdate) > 0.05
        if due { lastUpdate = Date() }
        lock.unlock()
        guard due else { return }
        DispatchQueue.main.async { [self] in
            guard !isCancelled else { return }
            if total > 0 {
                for bar in bars {
                    if bar.isIndeterminate { bar.stopAnimation(nil); bar.isIndeterminate = false }
                    bar.maxValue = Double(total)
                    bar.doubleValue = Double(done)
                }
            }
            show(total > 0 ? "\(Format.size(done)) of \(Format.size(total)) – \(name)" : name)
        }
    }
}

/// The progress sheet. Arrows and Tab move between the buttons, Enter presses the active one, Esc always the last one (Stop).
final class JobSheet: NSWindow {
    var buttons: [NSButton] = []
    private var selected = 0

    func select(_ index: Int) {
        selected = min(max(index, 0), buttons.count - 1)
        // The button assigned to Enter is blue, so the active button is always clearly visible.
        for (i, button) in buttons.enumerated() { button.keyEquivalent = i == selected ? "\r" : "" }
        makeFirstResponder(buttons[selected])
    }

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return super.sendEvent(event) }
        switch event.keyCode {
        case 124, 125: select(selected + 1)
        case 123, 126: select(selected - 1)
        case 48: select(selected + (event.modifierFlags.contains(.shift) ? -1 : 1))
        // An Enter held down from starting the operation must not press the button right away.
        case 36, 76: if !event.isARepeat { buttons[selected].performClick(nil) }
        case 53: buttons.last?.performClick(nil)
        default: super.sendEvent(event)
        }
    }
}
