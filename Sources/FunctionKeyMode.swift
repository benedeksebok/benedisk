import AppKit
import IOKit.hidsystem

/// While the app is in the foreground, F1–F12 work as function keys even without fn.
///
/// macOS stores the keyboard's fn mode system-wide (the IOHIDSystem `HIDFKeyMode` parameter).
/// It is switched on activation and restored to the original value when the app goes to the background or quits.
/// The original value is also written to UserDefaults, so if the app crashes, the user's own setting
/// is restored at the next launch (or when the app goes to the background).
enum FunctionKeyMode {
    static let enabledKey = "functionKeysWithoutFn"
    private static let originalKey = "functionKeyModeOriginal"
    private static let parameter = "HIDFKeyMode" as CFString

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            if newValue && NSApp.isActive { activate() } else { restore() }
        }
    }

    static func install() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            if isEnabled { activate() }
        }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in restore() }
        center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in restore() }
        // Undo a switch left behind by an earlier crash.
        restore()
    }

    /// 1 = standard function keys, 0 = special features (brightness, volume…).
    private static func activate() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: originalKey) == nil, let current = read(), current != 1 else { return }
        defaults.set(Int(current), forKey: originalKey)
        if !write(1) { defaults.removeObject(forKey: originalKey) }
    }

    private static func restore() {
        let defaults = UserDefaults.standard
        guard let original = defaults.object(forKey: originalKey) as? Int else { return }
        if write(UInt32(original)) { defaults.removeObject(forKey: originalKey) }
    }

    private static func withConnection<T>(_ body: (io_connect_t) -> T?) -> T? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else { return nil }
        defer { IOServiceClose(connect) }
        return body(connect)
    }

    private static func read() -> UInt32? {
        withConnection { connect in
            var value: UInt32 = 0, size: IOByteCount = 0
            let ok = IOHIDGetParameter(connect, parameter, IOByteCount(MemoryLayout<UInt32>.size), &value, &size)
            return ok == KERN_SUCCESS ? value : nil
        }
    }

    @discardableResult
    private static func write(_ value: UInt32) -> Bool {
        withConnection { connect in
            var value = value
            return IOHIDSetParameter(connect, parameter, &value, IOByteCount(MemoryLayout<UInt32>.size)) == KERN_SUCCESS
        } ?? false
    }
}
