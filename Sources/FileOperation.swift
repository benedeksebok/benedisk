import Darwin
import Foundation

enum ConflictKind {
    case file      // a file (or package) with the same name: can be replaced
    case folder    // both are folders: the contents are merged
    case mismatch  // a file and a folder with the same name: can only be renamed or skipped
}

/// Overwriting a folder overwrites the files in it that have the same name; its other files are kept.
/// Appending adds a file's contents to the end of the existing file. For a folder it adds the new files
/// and asks about each one with the same name. “Skip” leaves out a whole folder; “skip all” goes into folders too,
/// adds the files that are missing there and skips the existing ones.
enum ConflictChoice: Equatable {
    case overwrite, overwriteAll, overwriteAllOlder, skip, skipAll, rename(String), append, cancel
}

struct OperationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
    init(errno code: Int32) { message = String(cString: strerror(code)) }
}

/// Copy and move, run on a background thread.
///
/// The copy is first made under a temporary name in the destination folder and gets its final name only at the end.
/// That way no half-written file is left after a cancel or an error, and the original being replaced is kept.
final class FileOperation {
    enum Kind { case copy, move }
    struct Failure { let url: URL; let message: String }
    private struct Cancelled: Error {}

    let kind: Kind
    /// Called on a name conflict (on the worker thread). After an “all” answer it is not called for the later ones.
    var resolve: (_ source: URL, _ target: URL, _ kind: ConflictKind) -> ConflictChoice = { _, _, _ in .skip }
    /// The name of the file being copied, the bytes done and the total bytes.
    var progress: (String, Int64, Int64) -> Void = { _, _, _ in }

    private(set) var failures: [Failure] = []
    private(set) var wasCancelled = false

    private let lock = NSLock()
    private var cancelRequested = false
    private var remembered: ConflictChoice?
    private var skipsMismatches = false
    private var countsProgress = true
    fileprivate var total: Int64 = 0
    fileprivate var done: Int64 = 0
    fileprivate var lastErrno: Int32 = 0

    init(_ kind: Kind) { self.kind = kind }

    func cancel() { lock.lock(); cancelRequested = true; lock.unlock() }
    fileprivate var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelRequested }

    func run(_ sources: [URL], into directory: URL) {
        let targetDevice = Self.info(directory, follow: true)?.st_dev
        for s in sources where kind == .copy || Self.info(s)?.st_dev != targetDevice {
            if isCancelled { break }
            total += Self.byteCount(s, isCancelled: { self.isCancelled })
        }
        for source in sources {
            do { try process(source, into: directory) }
            catch is Cancelled { wasCancelled = true; return }
            catch { failures.append(Failure(url: source, message: error.localizedDescription)) }
        }
    }

    // MARK: - Processing one item

    /// `rule`: what to do with conflicts inside a folder that is being overwritten.
    private func process(_ source: URL, into directory: URL, rule: ConflictChoice? = nil) throws {
        if isCancelled { throw Cancelled() }
        guard let src = Self.info(source) else { throw OperationError(errno: errno) }
        let isFolder = Self.isFolder(src)
        if isFolder, Self.isInside(directory, folder: src) {
            throw OperationError("A folder cannot be copied or moved into itself.")
        }

        var target = directory.appendingPathComponent(source.lastPathComponent)
        var replace = false

        if let dst = Self.info(target) {
            let sameEntry = src.st_dev == dst.st_dev && src.st_ino == dst.st_ino
                && Self.sameDirectory(source.deletingLastPathComponent(), directory)
            if sameEntry {
                if kind == .move { throw OperationError("The item is already in this folder.") }
                target = Self.uniqueURL(target)
            } else {
                let sourcePackage = Self.isPackage(source), targetPackage = Self.isPackage(target)
                let conflict: ConflictKind
                if isFolder != Self.isFolder(dst) || sourcePackage != targetPackage { conflict = .mismatch }
                else { conflict = isFolder && !sourcePackage ? .folder : .file }

                switch decide(source, target, conflict, rule) {
                case .cancel: throw Cancelled()
                case .skipAll where conflict == .folder: return try merge(source, into: target, rule: .skipAll)
                case .skip, .skipAll: return
                case .rename(let name): target = directory.appendingPathComponent(name)
                case .append where conflict == .folder: return try merge(source, into: target, rule: nil)
                case .append: return try append(source, to: target)
                case .overwrite where conflict == .folder, .overwriteAll where conflict == .folder:
                    return try merge(source, into: target, rule: .overwriteAll)
                case .overwriteAllOlder where conflict == .folder:
                    return try merge(source, into: target, rule: .overwriteAllOlder)
                case .overwriteAllOlder where !Self.isOlder(dst, than: src): return
                case .overwrite, .overwriteAll, .overwriteAllOlder:
                    if conflict == .mismatch { return }
                    if Self.isInside(source, folder: dst) {
                        throw OperationError("“\(target.lastPathComponent)” cannot be replaced, because it contains the item being copied or moved.")
                    }
                    replace = true
                }
            }
        }
        try transfer(source, to: target, replace: replace)
    }

    /// An earlier “all” answer, else the `rule` of the folder being overwritten, else asks.
    private func decide(_ source: URL, _ target: URL, _ kind: ConflictKind, _ rule: ConflictChoice?) -> ConflictChoice {
        let active = remembered ?? rule
        // A file and a folder cannot overwrite each other, so there an “overwrite all” answer does not help.
        if let active, kind != .mismatch || active == .skipAll { return active }
        if kind == .mismatch, skipsMismatches { return .skip }
        let choice = resolve(source, target, kind)
        switch choice {
        case .skipAll where active != nil: skipsMismatches = true  // the other files are still overwritten
        case .overwriteAll, .overwriteAllOlder, .skipAll: remembered = choice
        default: break
        }
        return choice
    }

    private func merge(_ source: URL, into target: URL, rule: ConflictChoice?) throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: source.path).sorted() {
            let child = source.appendingPathComponent(name)
            // Finder's view settings are not worth asking about.
            if name == ".DS_Store" {
                if kind == .move { unlink(child.path) }
                continue
            }
            do { try process(child, into: target, rule: rule) }
            catch let e as Cancelled { throw e }
            catch { failures.append(Failure(url: child, message: error.localizedDescription)) }
        }
        // Removes only an empty folder, so skipped items are kept.
        if kind == .move { rmdir(source.path) }
    }

    private func transfer(_ source: URL, to target: URL, replace: Bool) throws {
        progress(source.lastPathComponent, done, total)
        if kind == .move {
            do { return try Self.install(source, as: target, replace: replace) }
            catch let e as RenameError where e.code == EXDEV {}  // another volume: copy, then delete
        }

        let temp = target.deletingLastPathComponent().appendingPathComponent(".benedisk-\(UUID().uuidString).part")
        do {
            try copy(source, to: temp)
            try Self.install(temp, as: target, replace: replace)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        if kind == .move {
            do { try FileManager.default.removeItem(at: source) }
            catch { throw OperationError("The copy was made, but the original could not be deleted: \(error.localizedDescription)") }
        }
    }

    /// Both must be regular files, not folders, packages or links.
    static func canAppend(_ source: URL, to target: URL) -> Bool {
        [source, target].allSatisfy { info($0).map { $0.st_mode & S_IFMT == S_IFREG } ?? false }
    }

    /// Adds the contents of `source` to the end of `target`. Works on a copy, so a cancel or an error leaves `target` as it was.
    private func append(_ source: URL, to target: URL) throws {
        guard Self.canAppend(source, to: target) else { throw OperationError("Only a file can be appended to a file.") }
        // Overwriting a locked file fails too, and a locked temporary copy could not be written or deleted.
        if let s = Self.info(target), s.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND) != 0 { throw OperationError(errno: EPERM) }
        progress(source.lastPathComponent, done, total)
        let temp = target.deletingLastPathComponent().appendingPathComponent(".benedisk-\(UUID().uuidString).part")
        do {
            countsProgress = false  // only the appended bytes are in the total
            defer { countsProgress = true }
            try copy(target, to: temp)
            let input = try FileHandle(forReadingFrom: source), output = try FileHandle(forWritingTo: temp)
            defer { try? input.close(); try? output.close() }
            try output.seekToEnd()
            while let data = try autoreleasepool(invoking: { try input.read(upToCount: 4 << 20) }), !data.isEmpty {
                if isCancelled { throw Cancelled() }
                try output.write(contentsOf: data)
                done += Int64(data.count)
                progress(source.lastPathComponent, done, total)
            }
            try output.close()
            try Self.install(temp, as: target, replace: true)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        if kind == .move {
            do { try FileManager.default.removeItem(at: source) }
            catch { throw OperationError("The contents were appended, but the original could not be deleted: \(error.localizedDescription)") }
        }
    }

    private func copy(_ source: URL, to temp: URL) throws {
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        let callback: copyfile_callback_t = { what, stage, state, src, _, context in
            let op = Unmanaged<FileOperation>.fromOpaque(context!).takeUnretainedValue()
            if op.isCancelled { return COPYFILE_QUIT }
            if stage == COPYFILE_ERR || what == COPYFILE_RECURSE_ERROR {
                op.lastErrno = errno
                return COPYFILE_QUIT
            }
            guard op.countsProgress else { return COPYFILE_CONTINUE }
            let url = src.map { URL(fileURLWithPath: String(cString: $0)) }
            if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS {
                var copied: off_t = 0
                copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
                op.progress(url?.lastPathComponent ?? "", op.done + copied, op.total)
            } else if what == COPYFILE_RECURSE_FILE, stage == COPYFILE_FINISH, let url {
                op.done += FileOperation.info(url).map { Int64($0.st_size) } ?? 0
                op.progress(url.lastPathComponent, op.done, op.total)
            }
            return COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(self).toOpaque())

        lastErrno = 0
        // On APFS this makes an instant clone, elsewhere a regular copy.
        let result = copyfile(source.path, temp.path, state, copyfile_flags_t(COPYFILE_CLONE | COPYFILE_RECURSIVE))
        let code = errno
        if isCancelled { throw Cancelled() }
        if result != 0 { throw OperationError(errno: lastErrno != 0 ? lastErrno : code) }
    }

    // MARK: - Helpers

    private struct RenameError: LocalizedError {
        let code: Int32
        var errorDescription: String? { String(cString: strerror(code)) }
    }

    /// Renames to the final name. Never replaces anything it was not asked to; on error it restores the old file.
    private static func install(_ source: URL, as target: URL, replace: Bool) throws {
        guard replace else { return try rename(source, to: target) }
        let backup = target.deletingLastPathComponent().appendingPathComponent(".benedisk-\(UUID().uuidString).old")
        try rename(target, to: backup)
        do { try rename(source, to: target) }
        catch {
            try? rename(backup, to: target)
            throw error
        }
        try FileManager.default.removeItem(at: backup)
    }

    static func rename(_ source: URL, to target: URL) throws {
        // A copy of a locked (uchg) file is locked too, so it has to be unlocked for the rename.
        let isTemp = source.lastPathComponent.hasPrefix(".benedisk-")
        let flags = info(source)?.st_flags ?? 0
        let locked = UInt32(UF_IMMUTABLE | UF_APPEND)
        let unlock = isTemp && flags & locked != 0
        if unlock { lchflags(source.path, flags & ~locked) }

        var result = renamex_np(source.path, target.path, UInt32(RENAME_EXCL))
        if result != 0, errno == ENOTSUP || errno == EINVAL {  // e.g. exFAT, SMB
            if info(target) != nil { throw RenameError(code: EEXIST) }
            result = Darwin.rename(source.path, target.path)
        }
        if result != 0 { throw RenameError(code: errno) }
        if unlock { lchflags(target.path, flags) }
    }

    static func info(_ url: URL, follow: Bool = false) -> stat? {
        var s = stat()
        return (follow ? stat(url.path, &s) : lstat(url.path, &s)) == 0 ? s : nil
    }

    private static func isFolder(_ s: stat) -> Bool { s.st_mode & S_IFMT == S_IFDIR }
    private static func isOlder(_ a: stat, than b: stat) -> Bool {
        (a.st_mtimespec.tv_sec, a.st_mtimespec.tv_nsec) < (b.st_mtimespec.tv_sec, b.st_mtimespec.tv_nsec)
    }
    private static func isPackage(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
    }
    private static func sameDirectory(_ a: URL, _ b: URL) -> Bool {
        guard let x = info(a, follow: true), let y = info(b, follow: true) else { return false }
        return x.st_dev == y.st_dev && x.st_ino == y.st_ino
    }

    /// True if `directory` is the folder itself or any of its subfolders.
    private static func isInside(_ directory: URL, folder: stat) -> Bool {
        var path = directory.resolvingSymlinksInPath().path
        while true {
            if let s = info(URL(fileURLWithPath: path)), s.st_dev == folder.st_dev, s.st_ino == folder.st_ino { return true }
            if path == "/" || path.isEmpty { return false }
            path = (path as NSString).deletingLastPathComponent
        }
    }

    static func uniqueURL(_ url: URL) -> URL {
        let dir = url.deletingLastPathComponent(), ext = url.pathExtension
        let base = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        var n = 2
        while true {
            let candidate = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            if info(candidate) == nil { return candidate }
            n += 1
        }
    }

    /// The total size of the files (without following links).
    static func byteCount(_ url: URL, isCancelled: () -> Bool = { false }) -> Int64 {
        guard let s = info(url) else { return 0 }
        guard isFolder(s) else { return Int64(s.st_size) }
        var sum: Int64 = 0
        let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        while let file = walker?.nextObject() as? URL {
            if isCancelled() { break }
            sum += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return sum
    }
}
