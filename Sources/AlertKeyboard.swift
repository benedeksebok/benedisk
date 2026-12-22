import AppKit

/// Keyboard handling for an NSAlert: arrows and Tab move between the checkbox and the buttons,
/// Enter presses the active element, Space toggles the checkbox from anywhere, Esc presses the `cancel` button.
final class AlertKeyboard {
    private let alert: NSAlert
    private let cancel: NSButton?
    private var active: NSButton?

    init(_ alert: NSAlert, cancel: NSButton?) {
        self.alert = alert
        self.cancel = cancel
        active = alert.buttons.first { $0.keyEquivalent == "\r" }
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
        switch event.keyCode {
        case 125, 124: move(1)
        case 126, 123: move(-1)
        case 48: move(event.modifierFlags.contains(.shift) ? -1 : 1)
        // A held-down Enter or Space must not repeat (Enter would also answer the next question).
        case 36, 76: if !event.isARepeat { active?.performClick(nil) }
        case 49: if !event.isARepeat { checkbox?.performClick(nil) }
        case 53: cancel?.performClick(nil)
        default: return false
        }
        return true
    }

    private var checkbox: NSButton? { alert.showsSuppressionButton ? alert.suppressionButton : nil }

    private func move(_ step: Int) {
        // The system may rearrange the buttons, so the on-screen order is what counts.
        let buttons = alert.buttons.map { ($0, $0.convert($0.bounds, to: nil)) }
            .sorted { $0.1.midY != $1.1.midY ? $0.1.midY > $1.1.midY : $0.1.midX < $1.1.midX }.map(\.0)
        let items = (checkbox.map { [$0] } ?? []) + buttons
        let current = active.flatMap { items.firstIndex(of: $0) } ?? 0
        let next = items[min(max(current + step, 0), items.count - 1)]
        active = next
        // The button assigned to Enter is blue, so the active button is always clearly visible.
        for button in alert.buttons { button.keyEquivalent = button === next ? "\r" : button === cancel ? "\u{1b}" : "" }
        alert.window.makeFirstResponder(next)
    }
}
