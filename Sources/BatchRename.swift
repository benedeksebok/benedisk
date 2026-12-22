import Foundation

/// Batch rename: find and replace, then a name pattern. The extension is always kept.
/// In the pattern [N] is the original name (after replacing) and [C] is the counter, as in Total Commander.
struct BatchRename {
    struct Source { let name: String; let isDirectory: Bool }

    var find = ""
    var replacement = ""
    var matchCase = false
    var template = "[N]"
    var start = 1
    var step = 1
    var digits = 2

    func newNames(for sources: [Source]) -> [String] {
        sources.enumerated().map { index, source in
            let ext = source.isDirectory ? "" : (source.name as NSString).pathExtension
            var stem = ext.isEmpty ? source.name : (source.name as NSString).deletingPathExtension
            if !find.isEmpty {
                stem = stem.precomposedStringWithCanonicalMapping.replacingOccurrences(
                    of: find.precomposedStringWithCanonicalMapping, with: replacement, options: matchCase ? [] : .caseInsensitive)
            }
            let counter = String(format: "%0*ld", digits, start + index * step)
            // Split on [N] first, so a “[C]” inside the file name does not count as a marker.
            let name = template.replacingOccurrences(of: "[n]", with: "[N]")
                .components(separatedBy: "[N]")
                .map { $0.replacingOccurrences(of: "[C]", with: counter, options: .caseInsensitive) }
                .joined(separator: stem)
            return ext.isEmpty ? name : "\(name).\(ext)"
        }
    }

    /// Index of each invalid row and the reason. `existing`: all current file names in the folder.
    static func problems(old: [Source], new: [String], existing: [String]) -> [Int: String] {
        func key(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }
        let others = Set(existing.map(key)).subtracting(old.map { key($0.name) })
        var counts: [String: Int] = [:]
        new.forEach { counts[key($0), default: 0] += 1 }
        var result: [Int: String] = [:]
        for (i, name) in new.enumerated() {
            let ext = old[i].isDirectory ? "" : (old[i].name as NSString).pathExtension
            let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
            if stem.trimmingCharacters(in: .whitespaces).isEmpty || name == "." || name == ".." { result[i] = "Empty or invalid name" }
            else if name.contains("/") { result[i] = "The name cannot contain “/”" }
            else if name.utf8.count > 255 { result[i] = "Name too long" }
            else if counts[key(name)]! > 1 { result[i] = "More than one item would get this name" }
            else if others.contains(key(name)) { result[i] = "An item with this name already exists in the folder" }
        }
        return result
    }

    /// Renames in two steps (temporary, then final name), so names can even be swapped.
    /// On error every file gets its original name back.
    static func apply(in directory: URL, old: [String], new: [String]) throws {
        let pairs = zip(old, new).filter { $0 != $1 || !$0.utf8.elementsEqual($1.utf8) }
        let id = UUID().uuidString
        var undo: [(from: URL, to: URL)] = []
        func move(_ a: URL, _ b: URL) throws {
            try FileOperation.rename(a, to: b)
            undo.append((b, a))
        }
        func temp(_ i: Int) -> URL { directory.appendingPathComponent(".benedisk-\(id)-\(i)") }
        do {
            for (i, p) in pairs.enumerated() { try move(directory.appendingPathComponent(p.0), temp(i)) }
            for (i, p) in pairs.enumerated() { try move(temp(i), directory.appendingPathComponent(p.1)) }
        } catch {
            for step in undo.reversed() { try? FileOperation.rename(step.from, to: step.to) }
            throw error
        }
    }
}
