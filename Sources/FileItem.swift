import AppKit
import UniformTypeIdentifiers

/// One row in a panel.
struct FileItem {
    /// The containing folder; for the “..” row, the parent folder itself. Items of one list share the same instance.
    private let folder: URL
    let name: String
    var isParent = false
    var isDirectory = false   // can be entered (a folder or a link to one, but not a package)
    private var isFolderOnDisk = false   // packages are too
    var isSymlink = false
    var isHidden = false
    var size: Int64?
    var modified: Date?

    /// A folder that looks like a file (e.g. .app). The system does not report a size for it.
    var isPackage: Bool { isFolderOnDisk && !isDirectory }

    /// Built only on demand: a stored URL with its cache takes more than 1 kB.
    var url: URL { isParent ? folder : folder.appendingPathComponent(name, isDirectory: isFolderOnDisk) }

    static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey,
    ]

    init(parentOf directory: URL) {
        folder = directory.deletingLastPathComponent()
        name = ".."
        isParent = true
        isDirectory = true
    }

    init(url: URL) { self.init(url.lastPathComponent, in: url.deletingLastPathComponent()) }

    init(_ raw: String, in folder: URL) {
        self.folder = folder
        // The name from the system would keep an NSString alive, so a private copy is made.
        name = String(decoding: Array(raw.utf8), as: UTF8.self)
        let url = folder.appendingPathComponent(name)
        let v = try? url.resourceValues(forKeys: Self.keys)
        isFolderOnDisk = v?.isDirectory ?? false
        isSymlink = v?.isSymbolicLink ?? false
        isHidden = (v?.isHidden ?? false) || name.hasPrefix(".")
        modified = v?.contentModificationDate
        if isSymlink {
            var dir: ObjCBool = false
            isDirectory = FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
        } else {
            isDirectory = (v?.isDirectory ?? false) && !(v?.isPackage ?? false)
        }
        if v?.isDirectory != true { size = v?.fileSize.map(Int64.init) }
    }

    /// Reads a folder. Call on a background thread: it can take long on a network drive or during a permission prompt.
    static func list(_ directory: URL) throws -> [FileItem] {
        try autoreleasepool {
            try FileManager.default.contentsOfDirectory(atPath: directory.path)
                .map { name in autoreleasepool { FileItem(name, in: directory) } }
        }
    }
}

enum SortKey: String { case name, size, modified }

extension Array where Element == FileItem {
    /// Folders always come first, as in Total Commander.
    func sorted(by key: SortKey, ascending: Bool) -> [FileItem] {
        sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            var order = ComparisonResult.orderedSame
            switch key {
            case .name: break
            case .size:
                let x = a.size ?? -1, y = b.size ?? -1
                order = x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
            case .modified:
                order = (a.modified ?? .distantPast).compare(b.modified ?? .distantPast)
            }
            if order == .orderedSame { order = a.name.localizedStandardCompare(b.name) }
            return order == (ascending ? .orderedAscending : .orderedDescending)
        }
    }
}

enum Format {
    private static let en = Locale(identifier: "en_US")

    private static let number: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = en
        f.numberStyle = .decimal
        return f
    }()
    private static let short: DateFormatter = {
        let f = DateFormatter()
        f.locale = en
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()
    private static let long: DateFormatter = {
        let f = DateFormatter()
        f.locale = en
        f.dateFormat = "EEEE, MMM d, yyyy HH:mm"
        return f
    }()

    static func size(_ bytes: Int64) -> String {
        var value = Double(bytes), unit = 0
        let units = ["bytes", "KB", "MB", "GB", "TB"]
        while value >= 1000, unit < units.count - 1 { value /= 1000; unit += 1 }
        number.maximumFractionDigits = unit == 0 ? 0 : (unit >= 3 ? 2 : 1)
        return "\(number.string(from: NSNumber(value: value)) ?? "0") \(units[unit])"
    }
    /// “1 file”, “2 files”.
    static func count(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(n) \(n == 1 ? singular : plural ?? singular + "s")"
    }
    static func listDate(_ d: Date) -> String { short.string(from: d) }
    static func longDate(_ d: Date) -> String { long.string(from: d) }
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}
