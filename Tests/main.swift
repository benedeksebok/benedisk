// File operation tests in a temporary folder. Run: ./run_tests.sh [folder on another volume]
import Foundation

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("benedisk-test-\(UUID().uuidString)")
try fm.createDirectory(at: root, withIntermediateDirectories: true)
var failed = 0, count = 0

func check(_ ok: Bool, _ what: String) {
    count += 1
    if !ok { failed += 1 }
    print(ok ? "  ✓ \(what)" : "  ✗ FAILED: \(what)")
}
func write(_ text: String, _ url: URL) {
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! text.write(to: url, atomically: false, encoding: .utf8)
}
func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
func leftovers(_ url: URL) -> Bool {
    fm.enumerator(atPath: url.path)!.contains { ($0 as! String).contains(".benedisk-") }
}
func run(_ kind: FileOperation.Kind, _ src: [URL], _ dst: URL, _ choice: ConflictChoice = .skip) -> FileOperation {
    let op = FileOperation(kind)
    op.resolve = { _, _, _ in choice }
    op.run(src, into: dst)
    return op
}

/// The answers of the conflict panel, one by one. `answers` is used in order; `asked` tells how many questions came.
func conflicts(_ a: URL, _ b: URL) {
    func ask(_ kind: FileOperation.Kind, _ src: [URL], _ answers: [ConflictChoice]) -> (op: FileOperation, asked: Int) {
        let op = FileOperation(kind)
        var asked = 0
        op.resolve = { _, _, _ in asked += 1; return asked <= answers.count ? answers[asked - 1] : .cancel }
        op.run(src, into: b)
        return (op, asked)
    }
    func date(_ url: URL, _ seconds: TimeInterval) {
        try! fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + seconds)], ofItemAtPath: url.path)
    }
    let names = ["p1.txt", "p2.txt", "p3.txt", "pm"]
    let src = names.map { a.appendingPathComponent($0) }, dst = names.map { b.appendingPathComponent($0) }
    func reset() {
        for i in 0..<3 { write("új\(i)", src[i]); write("régi\(i)", dst[i]) }
        write("új", src[3].appendingPathComponent("k.txt")); write("régi", dst[3].appendingPathComponent("k.txt"))
        write("csak itt", dst[3].appendingPathComponent("c.txt"))
    }
    func now() -> [String?] { dst[0..<3].map(read) + [read(dst[3].appendingPathComponent("k.txt")), read(dst[3].appendingPathComponent("c.txt"))] }

    reset()
    var r = ask(.copy, src, [.skip, .overwriteAll])
    check(r.asked == 2 && now() == ["régi0", "új1", "új2", "új", "csak itt"], "overwrite all: one answer for files and folders")
    reset()
    r = ask(.copy, src, [.overwrite, .skipAll])
    check(r.asked == 2 && now() == ["új0", "régi1", "régi2", "régi", "csak itt"], "skip all: one answer for files and folders")
    reset()
    let inside = src[3].appendingPathComponent("mely/uj.txt"), deep = dst[3].appendingPathComponent("mely/regi.txt")
    write("új", inside); write("új", src[3].appendingPathComponent("mely/regi.txt")); write("régi", deep)
    r = ask(.copy, [src[3], src[0]], [.skipAll])
    check(r.asked == 1 && now()[3] == "régi" && now()[0] == "régi0" && read(deep) == "régi" && read(dst[3].appendingPathComponent("mely/uj.txt")) == "új", "skip all in folders: existing files are skipped, new ones are added")
    try! fm.removeItem(at: dst[3].appendingPathComponent("mely/uj.txt"))
    r = ask(.move, [src[3]], [.skipAll])
    check(r.op.failures.isEmpty && read(src[3].appendingPathComponent("k.txt")) == "új" && !fm.fileExists(atPath: inside.path) && read(deep) == "régi", "move with skip all: skipped files stay in the source")
    try! fm.removeItem(at: dst[3].appendingPathComponent("mely/uj.txt"))
    write("új", inside)
    r = ask(.copy, [src[3]], [.skip])
    check(r.asked == 1 && !fm.fileExists(atPath: dst[3].appendingPathComponent("mely/uj.txt").path), "skip leaves out the whole folder")
    try! fm.removeItem(at: src[3].appendingPathComponent("mely"))
    reset()
    date(dst[0], 0); date(src[0], 100); date(dst[1], 100); date(src[1], 0); date(dst[2], 0); date(src[2], 0)
    date(dst[3].appendingPathComponent("k.txt"), 0); date(src[3].appendingPathComponent("k.txt"), 100)
    r = ask(.copy, src, [.overwriteAllOlder])
    check(r.asked == 1 && now() == ["új0", "régi1", "régi2", "új", "csak itt"], "overwrite all older: newer and same-age files are kept")
    reset()
    r = ask(.copy, [src[3], src[0]], [.overwrite, .skip])
    check(r.asked == 2 && now()[3] == "új" && now()[0] == "régi0", "overwriting one folder applies only to that folder")
    reset()
    r = ask(.copy, [src[3]], [.append, .skip])
    check(r.asked == 2 && now()[3] == "régi", "append a folder: asks about the files in it")
    reset()
    r = ask(.copy, [src[0]], [.append])
    check(r.op.failures.isEmpty && now()[0] == "régi0új0" && read(src[0]) == "új0", "append a file")
    r = ask(.move, [src[1]], [.append])
    check(r.op.failures.isEmpty && now()[1] == "régi1új1" && !fm.fileExists(atPath: src[1].path), "move with append: source is gone")
    reset()
    r = ask(.copy, [src[3]], [.rename("pm uj")])
    check(read(b.appendingPathComponent("pm uj/k.txt")) == "új" && now()[3] == "régi", "rename a folder")
    r = ask(.copy, [src[0]], [.rename("p2.txt")])
    check(r.op.failures.count == 1 && now()[1] == "régi1", "renaming to a taken name overwrites nothing")

    // A file against a folder: always asked, and "skip all" there does not stop the overwriting of the others.
    let mixed = ["q1", "q2"].map { a.appendingPathComponent($0) }
    for m in mixed { write("fájl", m); write("x", b.appendingPathComponent(m.lastPathComponent + "/x.txt")) }
    reset()
    r = ask(.copy, [src[0], mixed[0], mixed[1], src[1]], [.overwriteAll, .skipAll])
    check(r.asked == 2 && now()[0] == "új0" && now()[1] == "új1" && read(b.appendingPathComponent("q1/x.txt")) == "x", "overwrite all with a file against a folder")

    let long = a.appendingPathComponent("hosszu.bin"), longTarget = b.appendingPathComponent("hosszu.bin")
    fm.createFile(atPath: long.path, contents: Data(count: 30_000_000)); write("eleje", longTarget)
    let op = FileOperation(.move)
    op.resolve = { _, _, _ in .append }
    op.progress = { _, _, _ in op.cancel() }
    op.run([long], into: b)
    check(op.wasCancelled && read(longTarget) == "eleje" && fm.fileExists(atPath: long.path), "cancelled append changes nothing")
}

func suite(_ label: String, _ targetRoot: URL) {
    print(label)
    let a = root.appendingPathComponent("a-\(UUID().uuidString)")
    let b = targetRoot.appendingPathComponent("b-\(UUID().uuidString)")
    try! fm.createDirectory(at: b, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: b) }
    let file = a.appendingPathComponent("árvíztűrő.txt"), dir = a.appendingPathComponent("mappa")
    write("egy", file); write("x", dir.appendingPathComponent("al/x.txt")); write("y", dir.appendingPathComponent("y.txt"))
    symlink("y.txt", dir.appendingPathComponent("link").path)

    var op = run(.copy, [file, dir], b)
    check(op.failures.isEmpty && read(b.appendingPathComponent("árvíztűrő.txt")) == "egy", "copy a file")
    check(read(b.appendingPathComponent("mappa/al/x.txt")) == "x", "copy a folder")
    check((try? fm.destinationOfSymbolicLink(atPath: b.appendingPathComponent("mappa/link").path)) == "y.txt", "a link stays a link")

    let link = dir.appendingPathComponent("link")
    op = run(.copy, [link], b)
    check((try? fm.destinationOfSymbolicLink(atPath: b.appendingPathComponent("link").path)) == "y.txt", "copy a standalone link")

    write("új", file)
    _ = run(.copy, [file], b, .skip)
    check(read(b.appendingPathComponent("árvíztűrő.txt")) == "egy", "skip: destination unchanged")
    _ = run(.copy, [file], b, .rename("árvíztűrő 2.txt"))
    check(read(b.appendingPathComponent("árvíztűrő 2.txt")) == "új", "rename")
    _ = run(.copy, [file], b, .overwrite)
    check(read(b.appendingPathComponent("árvíztűrő.txt")) == "új", "replace")

    write("csak a célban", b.appendingPathComponent("mappa/cel.txt")); write("y2", dir.appendingPathComponent("y.txt"))
    _ = run(.copy, [dir], b, .overwrite)
    check(read(b.appendingPathComponent("mappa/cel.txt")) == "csak a célban" && read(b.appendingPathComponent("mappa/y.txt")) == "y2", "merging folders deletes nothing")

    let old = b.appendingPathComponent("csere"), new = a.appendingPathComponent("csere")
    write("régi", old.appendingPathComponent("regi.txt")); write("közös régi", old.appendingPathComponent("kozos.txt"))
    write("közös új", new.appendingPathComponent("kozos.txt")); write("új", new.appendingPathComponent("al/uj.txt"))
    op = run(.copy, [new], b, .overwrite)
    check(op.failures.isEmpty && read(old.appendingPathComponent("regi.txt")) == "régi"
          && read(old.appendingPathComponent("kozos.txt")) == "közös új" && read(old.appendingPathComponent("al/uj.txt")) == "új", "overwrite a folder: its other files are kept")
    check(read(new.appendingPathComponent("kozos.txt")) == "közös új", "overwriting a folder by copy keeps the source")
    write("megint régi", old.appendingPathComponent("regi.txt"))
    op = run(.move, [new], b, .overwrite)
    check(op.failures.isEmpty && !fm.fileExists(atPath: new.path) && read(old.appendingPathComponent("regi.txt")) == "megint régi"
          && read(old.appendingPathComponent("al/uj.txt")) == "új", "move a folder with overwrite")

    let outer = a.appendingPathComponent("kulso"), inner = outer.appendingPathComponent("kulso")
    write("bent", inner.appendingPathComponent("f.txt"))
    op = run(.move, [inner], a, .overwrite)
    check(op.failures.isEmpty && read(outer.appendingPathComponent("f.txt")) == "bent" && !fm.fileExists(atPath: inner.path), "a folder moved over its own parent is merged into it")
    let app = a.appendingPathComponent("Csomag.app"), innerApp = app.appendingPathComponent("Csomag.app")
    write("bent", innerApp.appendingPathComponent("f.txt"))
    op = run(.move, [innerApp], a, .overwrite)
    check(op.failures.count == 1 && read(innerApp.appendingPathComponent("f.txt")) == "bent", "a package is not replaced by an item inside it")

    let clash = b.appendingPathComponent("vegyes"); try! fm.createDirectory(at: clash, withIntermediateDirectories: true)
    let clashFile = a.appendingPathComponent("vegyes"); write("f", clashFile)
    _ = run(.copy, [clashFile], b, .overwrite)
    var isDir: ObjCBool = false
    check(fm.fileExists(atPath: clash.path, isDirectory: &isDir) && isDir.boolValue, "a file does not replace a folder")

    let locked = a.appendingPathComponent("zárolt.txt"); write("z", locked); chflags(locked.path, UInt32(UF_IMMUTABLE))
    op = run(.copy, [locked], b)
    check(op.failures.isEmpty && read(b.appendingPathComponent("zárolt.txt")) == "z", "copy a locked file")
    chflags(locked.path, 0); chflags(b.appendingPathComponent("zárolt.txt").path, 0)

    op = run(.move, [file], b, .skip)
    check(read(file) == "új", "skipped move: source is kept")
    op = run(.move, [file], b, .overwrite)
    check(read(b.appendingPathComponent("árvíztűrő.txt")) == "új" && !fm.fileExists(atPath: file.path), "move with overwrite")
    op = run(.move, [dir], b, .overwrite)
    check(op.failures.isEmpty && !fm.fileExists(atPath: dir.path), "move a folder with overwrite: source is gone")

    conflicts(a, b)

    let big = a.appendingPathComponent("nagy.bin")
    fm.createFile(atPath: big.path, contents: Data(count: 80_000_000))
    let cancelled = FileOperation(.copy)
    cancelled.progress = { _, _, _ in cancelled.cancel() }
    cancelled.run([big], into: b)
    check(cancelled.wasCancelled && !fm.fileExists(atPath: b.appendingPathComponent("nagy.bin").path), "cancel: no half-written file")

    var last: (Int64, Int64) = (0, 0)
    let full = FileOperation(.copy)
    full.progress = { last = ($1, $2) }
    full.run([big], into: b)
    check(last.0 == 80_000_000 && last.1 == 80_000_000, "progress reaches 100% (\(last))")
    check(!leftovers(b), "no temporary file left behind")
}

suite("Same volume", root)
if CommandLine.arguments.count > 1 { suite("Other volume", URL(fileURLWithPath: CommandLine.arguments[1])) }

print("Special cases")
let s = root.appendingPathComponent("s"); let f = s.appendingPathComponent("f.txt"); write("1", f)
_ = run(.copy, [f], s)
check(read(s.appendingPathComponent("f 2.txt")) == "1", "copy into the same folder: new name")
check(run(.move, [f], s).failures.count == 1 && read(f) == "1", "move to the same place: error, file is kept")
let sub = s.appendingPathComponent("al"); try fm.createDirectory(at: sub, withIntermediateDirectories: true)
check(run(.copy, [s], sub).failures.count == 1, "a folder cannot be copied into itself")
check(run(.move, [s], sub).failures.count == 1 && read(f) == "1", "a folder cannot be moved into itself")
let ro = root.appendingPathComponent("ro"); try fm.createDirectory(at: ro, withIntermediateDirectories: true)
chmod(ro.path, 0o555)
check(run(.move, [f], ro).failures.count == 1 && read(f) == "1", "read-only destination: error, source is kept")
chmod(ro.path, 0o755)

print("Batch rename")
typealias Src = BatchRename.Source
let sources = [Src(name: "IMG_1.JPG", isDirectory: false), Src(name: "img_2.tar.gz", isDirectory: false), Src(name: "img v1.0", isDirectory: true)]
var br = BatchRename()
check(br.newNames(for: sources) == sources.map(\.name), "default settings change nothing")
br.find = "img"; br.replacement = "Kép"; br.template = "[C] - [N]"; br.start = 9; br.digits = 3
check(br.newNames(for: sources) == ["009 - Kép_1.JPG", "010 - Kép_2.tar.gz", "011 - Kép v1.0"], "replace and counter, no extension for folders")
br.matchCase = true; br.template = "[N]"
check(br.newNames(for: sources)[0] == "IMG_1.JPG", "match case")
br = BatchRename(template: "[N][C]")
check(br.newNames(for: [Src(name: "a[C].txt", isDirectory: false)]) == ["a[C]01.txt"], "a [C] inside the name is not a marker")
let two = [Src(name: "a.txt", isDirectory: false), Src(name: "b.txt", isDirectory: false)]
check(BatchRename.problems(old: two, new: ["x.txt", "X.txt"], existing: ["a.txt", "b.txt"]).count == 2, "identical new names")
check(BatchRename.problems(old: two, new: ["c.txt", "a.txt"], existing: ["a.txt", "b.txt", "C.txt"]) .keys.sorted() == [0], "taken name rejected, freed-up name allowed")
check(BatchRename.problems(old: two, new: [".txt", "x/y.txt"], existing: []).count == 2, "empty name and name with “/”")
let rd = root.appendingPathComponent("ren"); for n in ["a", "b", "c"] { write(n, rd.appendingPathComponent(n)) }
try BatchRename.apply(in: rd, old: ["a", "b", "c"], new: ["b", "a", "C"])
check(read(rd.appendingPathComponent("a")) == "b" && read(rd.appendingPathComponent("b")) == "a" && (try! fm.contentsOfDirectory(atPath: rd.path)).contains("C"), "swapping names and changing case")
write("más", rd.appendingPathComponent("foglalt"))
var threw = false
do { try BatchRename.apply(in: rd, old: ["a", "b"], new: ["új", "foglalt"]) } catch { threw = true }
check(threw && read(rd.appendingPathComponent("a")) == "b" && read(rd.appendingPathComponent("b")) == "a" && read(rd.appendingPathComponent("foglalt")) == "más" && !leftovers(rd), "on error every name is restored")

print("ZIP")
let zd = root.appendingPathComponent("zip"), zo = root.appendingPathComponent("ki")
try fm.createDirectory(at: zo, withIntermediateDirectories: true)
for n in ["árvíztűrő.txt", "-rf", "@x", "dir/mély/ű.txt"] { write(n, zd.appendingPathComponent(n)) }
symlink("árvíztűrő.txt", zd.appendingPathComponent("dir/link").path)
let names = ["árvíztűrő.txt", "-rf", "@x", "dir"].map { zd.appendingPathComponent($0) }
let z1 = try ArchiveJob().compress(names, in: zd), z2 = try ArchiveJob().compress([names[3]], in: zd)
check(z1.lastPathComponent == "Archive.zip" && z2.lastPathComponent == "dir.zip", "naming")
check(try ArchiveJob().compress([names[3]], in: zd).lastPathComponent == "dir 2.zip", "does not overwrite an existing ZIP")
let e1 = try ArchiveJob().extract(z1, into: zo)
check(e1.lastPathComponent == "Archive" && ["árvíztűrő.txt", "-rf", "@x", "dir/mély/ű.txt"].allSatisfy { read(e1.appendingPathComponent($0)) == $0 }, "several items extract into a separate folder, with accents")
let e2 = try ArchiveJob().extract(z2, into: zo)
check(e2.lastPathComponent == "dir" && (try? fm.destinationOfSymbolicLink(atPath: e2.appendingPathComponent("link").path)) == "árvíztűrő.txt", "a single folder extracts directly, with link")
check(try ArchiveJob().extract(z2, into: zo).lastPathComponent == "dir 2", "extracting does not overwrite")
write("nem zip", zd.appendingPathComponent("rossz.zip")); threw = false
do { _ = try ArchiveJob().extract(zd.appendingPathComponent("rossz.zip"), into: zo) } catch { threw = true; print("    (\(error.localizedDescription))") }
check(threw && !leftovers(zo) && !leftovers(zd), "invalid ZIP: error message, nothing left behind")
let python = Process(); python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
python.arguments = ["-c", "import sys,zipfile\nz=zipfile.ZipFile(sys.argv[1]); i=z.infolist()[0]; sys.exit(0 if i.flag_bits & 0x800 and z.testzip() is None else 1)", z1.path]
try python.run(); python.waitUntilExit()
check(python.terminationStatus == 0, "the ZIP uses UTF-8 names (readable on Windows too)")
do {
    let code = "z.writestr('../kitores.txt','x'); z.writestr('ok.txt','x')"
    let bad = zd.appendingPathComponent("bad.zip"), p = Process()
    p.executableURL = python.executableURL
    p.arguments = ["-c", "import sys,zipfile\nz=zipfile.ZipFile(sys.argv[1],'w'); \(code); z.close()", bad.path]
    try p.run(); p.waitUntilExit()
    _ = try? ArchiveJob().extract(bad, into: zo)
    check(!fm.fileExists(atPath: zo.appendingPathComponent("kitores.txt").path) && !fm.fileExists(atPath: root.appendingPathComponent("kitores.txt").path), "a malicious ZIP does not write outside the destination")
}

print("Search")
check(SearchQuery("arvizturo").matches("ÁRVÍZTŰRŐ.txt".decomposedStringWithCanonicalMapping), "accents and case are ignored")
check(SearchQuery("kép 2026").matches("2026 nyári képek") && !SearchQuery("kép 2025").matches("2026 képek"), "several words")
check(SearchQuery("*.png").matches("A.PNG") && !SearchQuery("*.png").matches("a.png.txt") && SearchQuery("[a?").matches("[ab"), "wildcards")
check(SearchQuery("abc").narrows(SearchQuery("ab")) && !SearchQuery("ab").narrows(SearchQuery("abc")) && !SearchQuery("*.png").narrows(SearchQuery("*.p")), "detecting narrowing")
let sd = root.appendingPathComponent("ker")
for n in ["egy/kép.png", ".rejtett/kép.png", "App.app/Contents/kép.png", "kép/x.txt"] { write("x", sd.appendingPathComponent(n)) }
func search(_ text: String, hidden: Bool) -> Set<String> {
    var r: [String] = []
    _ = FileSearch(root: sd, query: SearchQuery(text), includeHidden: hidden).run { r += $0.map { String($0.url.path.dropFirst(sd.path.count + 1)) } }
    return Set(r.map(\.precomposedStringWithCanonicalMapping))
}
check(search("kep", hidden: false) == ["egy/kép.png", "kép"], "searches subfolders, skips hidden items and packages")
check(search("kep", hidden: true).count == 4, "including hidden files")

print("Permanent delete")
let pd = root.appendingPathComponent("torles")
for n in ["mappa/al/a.txt", "mappa/b.txt", "egy.txt", "marad/c.txt"] { write("x", pd.appendingPathComponent(n)) }
symlink(pd.appendingPathComponent("marad").path, pd.appendingPathComponent("mappa/link").path)
var pdel = PermanentDelete()
pdel.run([pd.appendingPathComponent("mappa"), pd.appendingPathComponent("egy.txt"), pd.appendingPathComponent("nincs")])
check(try! fm.contentsOfDirectory(atPath: pd.path) == ["marad"] && pdel.failures.count == 1, "deletes folder and file, error for the missing one")
check(read(pd.appendingPathComponent("marad/c.txt")) == "x", "the link target is kept")
for i in 0..<20 { write("x", pd.appendingPathComponent("sok/\(i).txt")) }
pdel = PermanentDelete()
var seen = 0
pdel.progress = { _ in seen += 1; if seen == 5 { pdel.cancel() } }
pdel.run([pd.appendingPathComponent("sok"), pd.appendingPathComponent("marad")])
let left = try! fm.contentsOfDirectory(atPath: pd.appendingPathComponent("sok").path).count
check(left > 0 && left < 20 && pdel.failures.isEmpty && read(pd.appendingPathComponent("marad/c.txt")) == "x", "can be stopped in the middle of a folder")
check(PermanentDelete.isNeeded(after: NSError(domain: NSCocoaErrorDomain, code: 3328)) && !PermanentDelete.isNeeded(after: CocoaError(.fileWriteNoPermission)), "detecting a volume without a Trash")

try? fm.removeItem(at: root)
print(failed == 0 ? "All \(count) tests passed." : "\(failed) of \(count) tests failed.")
exit(failed == 0 ? 0 : 1)
