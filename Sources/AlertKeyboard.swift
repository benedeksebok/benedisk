import AppKit

/// Keyboard handling for an NSAlert: arrows and Tab move between the checkbox and the buttons,
/// Enter presses the active element, Space toggles the checkbox from anywhere, Esc presses the `cancel` button.
/// With a text field, Tab goes around the field and the buttons; in the field Enter presses the default button
/// and all other keys edit the text.
final class AlertKeyboard {
    private let alert: NSAlert
    private let cancel: NSButton?
    private let confirm: NSButton?
    private let field: PromptField?
    private var active: NSView?

    init(_ alert: NSAlert, cancel: NSButton?, field: PromptField? = nil) {
        self.alert = alert
        self.cancel = cancel
        self.field = field
        confirm = alert.buttons.first { $0.keyEquivalent == "\r" }
        active = field ?? confirm
        field?.onFocus = { [weak self] in self.map { $0.setActive($0.field) } }  // also when clicked
    }

    func runModal() -> NSApplication.ModalResponse {
        let monitor = startMonitor()
        defer { monitor.map(NSEvent.removeMonitor) }
        return alert.runModal()
    }

    func beginSheet(for window: NSWindow, then action: @escaping (NSApplication.ModalResponse) -> Void) {
        let monitor = startMonitor()
        alert.beginSheetModal(for: window) { response in
            monitor.map(NSEvent.removeMonitor)
            action(response)
        }
    }

    private func startMonitor() -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [self] event in
            event.window === alert.window && handle(event) ? nil : event
        }
    }

    /// True if it handled the key.
    func handle(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        if let field, active === field {
            // While an input method is composing text, all keys belong to it.
            if (field.currentEditor() as? NSTextView)?.hasMarkedText() == true { return false }
            guard [48, 36, 76, 53].contains(event.keyCode) else { return false }
        }
        switch event.keyCode {
        case 125, 124: move(1)
        case 126, 123: move(-1)
        case 48: move(event.modifierFlags.contains(.shift) ? -1 : 1)
        // A held-down Enter or Space must not repeat (Enter would also answer the next question).
        case 36, 76: if !event.isARepeat { pressActive() }
        case 49: if !event.isARepeat { if field == nil { checkbox?.performClick(nil) } else { pressActive() } }
        case 53: cancel?.performClick(nil)
        default: return false
        }
        return true
    }

    private var checkbox: NSButton? { alert.showsSuppressionButton ? alert.suppressionButton : nil }

    private func pressActive() { (active === field ? confirm : active as? NSButton)?.performClick(nil) }

    private func move(_ step: Int) {
        // The system may rearrange the buttons, so the on-screen order is what counts.
        let buttons = alert.buttons.map { ($0, $0.convert($0.bounds, to: nil)) }
            .sorted { $0.1.midY != $1.1.midY ? $0.1.midY > $1.1.midY : $0.1.midX < $1.1.midX }.map(\.0)
        let items: [NSView] = [field, checkbox].compactMap { $0 } + buttons
        let current = active.flatMap { items.firstIndex(of: $0) } ?? 0
        let next = field == nil ? items[min(max(current + step, 0), items.count - 1)]
                                : items[(current + step + items.count) % items.count]
        setActive(next)
        alert.window.makeFirstResponder(next)
    }

    private func setActive(_ next: NSView?) {
        active = next
        // The button assigned to Enter is blue, so the active button is always clearly visible.
        let blue = field != nil && next === field ? confirm : next
        for button in alert.buttons { button.keyEquivalent = button === blue ? "\r" : button === cancel ? "\u{1b}" : "" }
    }
}

/// The text field of a dialog; tells when it gets the focus.
final class PromptField: NSTextField {
    var onFocus: () -> Void = {}
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocus() }
        return ok
    }
}
