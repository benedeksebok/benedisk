import Foundation

/// Creates and extracts ZIP files with macOS's built-in `bsdtar`. Call on a background thread.
final class ArchiveJob {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        if process?.isRunning == true { process?.terminate() }
    }

    /// Compresses items of a folder into the same folder. With one item the archive gets its name, with several it becomes “Archive.zip”.
    func compress(_ urls: [URL], in directory: URL) throws -> URL {
        let base = urls.count == 1 ? urls[0].lastPathComponent : "Archive"
        let temp = Self.temporary(in: directory)
        // Names are read from a file, so a name starting with “-” or “@” is not taken as an option.
        let list = FileManager.default.temporaryDirectory.appendingPathComponent("benedisk-\(UUID().uuidString).txt")
        defer {
            try? FileManager.default.removeItem(at: list)
            try? FileManager.default.removeItem(at: temp)
        }
        try Data(urls.map { $0.lastPathComponent + "\0" }.joined().utf8).write(to: list)
        try run(["-c", "--format", "zip", "--no-mac-metadata", "-f", temp.path, "-C", directory.path, "--null", "-T", list.path])
        return try Self.place(temp, named: base + ".zip", in: directory)
    }

    /// Extracts. If the archive holds a single item, that goes to the destination; otherwise a new folder named after the archive.
    func extract(_ archive: URL, into directory: URL) throws -> URL {
        let fm = FileManager.default
        let temp = Self.temporary(in: directory)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        try run(["-x", "-f", archive.path, "-C", temp.path])
        try? fm.removeItem(at: temp.appendingPathComponent("__MACOSX"))
        let content = try fm.contentsOfDirectory(atPath: temp.path)
        if content.count == 1 {
            return try Self.place(temp.appendingPathComponent(content[0]), named: content[0], in: directory)
        }
        return try Self.place(temp, named: archive.deletingPathExtension().lastPathComponent, in: directory)
    }

    private static func temporary(in directory: URL) -> URL {
        directory.appendingPathComponent(".benedisk-\(UUID().uuidString).part")
    }

    private static func place(_ source: URL, named name: String, in directory: URL) throws -> URL {
        var target = directory.appendingPathComponent(name)
        if FileOperation.info(target) != nil { target = FileOperation.uniqueURL(target) }
        try FileOperation.rename(source, to: target)
        return target
    }

    private func run(_ arguments: [String]) throws {
        let p = Process(), errors = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        p.arguments = arguments
        // Without UTF-8, file names with accented characters would break.
        p.environment = ["LC_ALL": "en_US.UTF-8", "PATH": "/usr/bin:/bin"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = errors
        lock.lock()
        if cancelled { lock.unlock(); throw CancellationError() }
        do { try p.run() } catch { lock.unlock(); throw error }
        process = p
        lock.unlock()
        let output = errors.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if isCancelled { throw CancellationError() }
        guard p.terminationStatus == 0 else {
            let text = String(decoding: output, as: UTF8.self)
            if text.localizedCaseInsensitiveContains("passphrase") { throw OperationError("This archive is password-protected; the app cannot extract it.") }
            let lines = text.split(separator: "\n").prefix(3).map { $0.replacingOccurrences(of: "bsdtar: ", with: "") }
            throw OperationError(lines.isEmpty ? "Unknown error (\(p.terminationStatus))." : lines.joined(separator: "\n"))
        }
    }
}
