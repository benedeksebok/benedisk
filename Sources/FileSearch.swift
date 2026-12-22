import Foundation

/// Search query. Case and accents are ignored; with several words, each must appear in the name.
/// If it contains * or ?, it is a pattern matched against the whole name, e.g. *.png.
struct SearchQuery {
    private let text: String
    private let words: [String]
    private let pattern: String?
    var isEmpty: Bool { text.isEmpty }

    init(_ raw: String) {
        text = Self.fold(raw.trimmingCharacters(in: .whitespaces))
        let wild = text.contains("*") || text.contains("?")
        pattern = wild ? text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "[", with: "\\[") : nil
        words = text.split(separator: " ").map(String.init)
    }

    func matches(_ name: String) -> Bool {
        let name = Self.fold(name)
        if let pattern { return fnmatch(pattern, name, 0) == 0 }
        return words.allSatisfy(name.contains)
    }

    /// True if its results are guaranteed to be a subset of the previous query's results.
    func narrows(_ old: SearchQuery) -> Bool {
        pattern == nil && old.pattern == nil && !old.isEmpty && text.hasPrefix(old.text)
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// Walks a whole folder on a background thread. The query can be narrowed while it runs.
final class FileSearch {
    static let limit = 20_000
    struct Summary { var skipped = 0; var limited = false }

    private let root: URL
    private let includeHidden: Bool
    private let lock = NSLock()
    private var _query: SearchQuery
    private var cancelled = false
    var query: SearchQuery {
        get { lock.lock(); defer { lock.unlock() }; return _query }
        set { lock.lock(); _query = newValue; lock.unlock() }
    }

    init(root: URL, query: SearchQuery, includeHidden: Bool) {
        self.root = root
        _query = query
        self.includeHidden = includeHidden
    }

    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    /// `found` receives the results in batches, on the same thread.
    func run(found: ([FileItem]) -> Void) -> Summary {
        var summary = Summary()
        // The listings of cloud-only folders are not downloaded, unless the user is searching right there.
        let inCloud = root.path.contains("/Library/CloudStorage/") || root.path.contains("/Library/Mobile Documents/")
        let oldPolicy = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        if !inCloud {
            setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        }
        defer { setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, max(0, oldPolicy)) }

        let start = strdup(root.path)
        defer { free(start) }
        var paths: [UnsafeMutablePointer<CChar>?] = [start, nil]
        guard let tree = fts_open(&paths, FTS_PHYSICAL | FTS_COMFOLLOW | FTS_NOCHDIR, nil) else { return summary }
        defer { fts_close(tree) }

        var batch: [FileItem] = [], total = 0, lastFlush = Date()
        func flush() {
            if !batch.isEmpty { found(batch); batch = [] }
            lastFlush = Date()
        }
        enum Step { case next, finish, cancel }
        func visit(_ entry: UnsafeMutablePointer<FTSENT>) -> Step {
            if isCancelled { return .cancel }
            let e = entry.pointee, kind = Int32(e.fts_info)
            if kind == FTS_DNR { summary.skipped += 1; return .next }
            if kind == FTS_DP || e.fts_level == 0 { return .next }
            let path = String(cString: e.fts_path)
            let name = (path as NSString).lastPathComponent

            let flags = kind == FTS_NS ? 0 : e.fts_statp.pointee.st_flags
            if !includeHidden, name.hasPrefix(".") || flags & UInt32(UF_HIDDEN) != 0 {
                fts_set(tree, entry, FTS_SKIP)
                return .next
            }
            if kind == FTS_D {
                // When searching the entire drive, these would contain the same files again, or other volumes.
                if root.path == "/", ["/System/Volumes", "/Volumes", "/dev"].contains(path) {
                    fts_set(tree, entry, FTS_SKIP)
                    return .next
                }
                // The insides of apps and other packages matter only together with hidden files.
                if !includeHidden, name.contains("."),
                   (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isPackageKey]))?.isPackage == true {
                    fts_set(tree, entry, FTS_SKIP)
                }
            }
            if query.matches(name) {
                batch.append(FileItem(url: URL(fileURLWithPath: path)))
                total += 1
                if total >= Self.limit { summary.limited = true; return .finish }
            }
            if Date().timeIntervalSince(lastFlush) > 0.15 { flush() }
            return .next
        }
        // Drained per item, otherwise temporary objects would pile up in memory until the search ends.
        scan: while let entry = fts_read(tree) {
            switch autoreleasepool(invoking: { visit(entry) }) {
            case .next: continue
            case .finish: break scan
            case .cancel: return summary
            }
        }
        flush()
        return summary
    }
}
