import Foundation

/// Permanent deletion on a volume without a Trash (e.g. a network share). Run on a background thread.
/// For a symbolic link it deletes only the link itself, not its target.
final class PermanentDelete: NSObject, FileManagerDelegate {
    /// The name of the file being deleted.
    var progress: (String) -> Void = { _ in }
    private(set) var failures: [FileOperation.Failure] = []

    private let lock = NSLock()
    private var cancelRequested = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelRequested }
    func cancel() { lock.lock(); cancelRequested = true; lock.unlock() }

    func run(_ urls: [URL]) {
        let manager = FileManager()
        manager.delegate = self
        for url in urls {
            if isCancelled { return }
            do { try manager.removeItem(at: url) }
            catch { if !isCancelled { failures.append(.init(url: url, message: error.localizedDescription)) } }
        }
    }

    // Called for every item of a folder, so deleting a large folder can be stopped too.
    func fileManager(_ fileManager: FileManager, shouldRemoveItemAt url: URL) -> Bool {
        if isCancelled { return false }
        progress(url.lastPathComponent)
        return true
    }

    /// True if moving to the Trash failed because the volume has no Trash.
    static func isNeeded(after error: Error) -> Bool { (error as? CocoaError)?.code == .featureUnsupported }
}
