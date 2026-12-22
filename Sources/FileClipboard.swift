import AppKit

/// Files on the system clipboard. macOS has no notion of a “cut” file, so the app keeps track of it:
/// a cut lasts until the clipboard contents change. Pasted into another app, the file is only copied.
enum FileClipboard {
    static let changed = Notification.Name("FileClipboardChanged")
    private static var cutCount = -1
    private static var cutPaths: Set<String> = []

    static var isCut: Bool { !cutPaths.isEmpty && cutCount == NSPasteboard.general.changeCount }
    static func isCut(_ url: URL) -> Bool { !cutPaths.isEmpty && cutPaths.contains(url.path) && isCut }

    static func write(_ urls: [URL], cut: Bool) {
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(urls.map { $0 as NSURL })
        cutPaths = cut ? Set(urls.map(\.path)) : []
        cutCount = board.changeCount
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// After pasting cut files: they are no longer at their original location.
    static func clear() {
        NSPasteboard.general.clearContents()
        cutPaths = []
        NotificationCenter.default.post(name: changed, object: nil)
    }

    static var hasFiles: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    static func urls(_ board: NSPasteboard = .general) -> [URL] {
        (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}
