import AppKit
import AVFoundation
import ImageIO
import PDFKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Sidebar with a preview and details of the selected file, modeled on Finder's column view.
final class PreviewSidebar: ColorView {
    /// More see-through than the rest of the window; visible only in the Liquid Glass themes.
    let backdrop = NSVisualEffectView()
    private let imageView = NSImageView()
    private let nameLabel = makeLabel(size: 15, weight: .semibold, color: Theme.text)
    private let kindLabel = makeLabel(size: 12, color: Theme.sidebarSecondary)
    private let infoTitle = makeLabel("Information", size: 13, weight: .semibold, color: Theme.text)
    private let rows = NSStackView()
    private let sizeButton = NSButton(title: "Calculate Size", target: nil, action: nil)
    private var token = UUID()
    private var request: QLThumbnailGenerator.Request?
    private var current: [FileItem] = []

    init() {
        super.init(Theme.barSurface)
        backdrop.material = .popover
        backdrop.blendingMode = .behindWindow
        backdrop.maskImage = Self.roundedLeftCorners(radius: 14)
        fill(backdrop)

        imageView.imageScaling = .scaleProportionallyDown
        imageView.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        imageView.setContentCompressionResistancePriority(.init(1), for: .vertical)
        nameLabel.maximumNumberOfLines = 3
        nameLabel.lineBreakMode = .byCharWrapping
        nameLabel.cell?.truncatesLastVisibleLine = true
        nameLabel.isSelectable = true
        rows.orientation = .vertical
        rows.spacing = 0
        rows.alignment = .leading
        sizeButton.bezelStyle = .rounded
        sizeButton.controlSize = .small
        sizeButton.target = self
        sizeButton.action = #selector(computeSize)

        let stack = NSStackView(views: [imageView, nameLabel, kindLabel, infoTitle, rows, sizeButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.setCustomSpacing(14, after: imageView)
        stack.setCustomSpacing(16, after: kindLabel)
        stack.setCustomSpacing(12, after: rows)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -12),
            imageView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.42),
            nameLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            kindLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            rows.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Stretchable mask: the corners next to the file panels are rounded, the ones at the window's edge stay square.
    private static func roundedLeftCorners(radius r: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: r + 1, height: 2 * r + 1), flipped: false) { rect in
            NSColor.black.setFill()
            // Wider than the image, so the right corners fall outside it.
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: rect.width + 2 * r, height: rect.height), xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: 0)
        image.resizingMode = .stretch
        return image
    }

    func show(_ items: [FileItem]) {
        current = items
        token = UUID()
        if let request { QLThumbnailGenerator.shared.cancel(request) }
        request = nil
        sizeButton.isHidden = !items.contains { $0.size == nil }
        infoTitle.isHidden = items.count != 1

        guard let item = items.first else {
            imageView.image = nil
            nameLabel.stringValue = ""
            kindLabel.stringValue = "No selection"
            return setRows([])
        }
        guard items.count == 1 else {
            imageView.image = NSWorkspace.shared.icon(forFiles: items.map(\.url.path))
            imageView.image?.size = NSSize(width: 128, height: 128)
            nameLabel.stringValue = "\(items.count) items selected"
            let folders = items.filter { $0.size == nil }.count
            kindLabel.stringValue = "Files: \(Format.size(items.compactMap(\.size).reduce(0, +)))"
                + (folders > 0 ? " · \(Format.count(folders, "folder"))" : "")
            return setRows([])
        }

        let icon = NSWorkspace.shared.icon(forFile: item.url.path)
        icon.size = NSSize(width: 128, height: 128)
        imageView.image = icon
        nameLabel.stringValue = item.name
        kindLabel.stringValue = item.size.map(Format.size) ?? "Folder"
        setRows(item.modified.map { [("Modified", Format.longDate($0))] } ?? [])
        loadThumbnail(item)
        loadDetails(item)
    }

    private func loadThumbnail(_ item: FileItem) {
        guard !item.isDirectory else { return }
        let mine = token
        let side = max(400, bounds.width)
        let r = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: side, height: side),
                                             scale: window?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        request = r
        QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { [weak self] thumb, _ in
            guard let image = thumb?.nsImage else { return }
            DispatchQueue.main.async {
                if self?.token == mine { self?.imageView.image = image }
            }
        }
    }

    private func loadDetails(_ item: FileItem) {
        let mine = token
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let d = FileDetails(item)
            DispatchQueue.main.async {
                guard let self, self.token == mine else { return }
                self.kindLabel.stringValue = [d.kind, item.size.map(Format.size)].compactMap { $0 }.joined(separator: " – ")
                self.setRows(d.rows)
            }
        }
    }

    /// Runs only on request: it takes long for large folders and can trigger permission prompts.
    @objc private func computeSize() {
        let mine = token, items = current
        let prefix = kindLabel.stringValue
        sizeButton.isHidden = true
        kindLabel.stringValue = prefix + " – calculating…"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var sum: Int64 = 0
            for i in items {
                sum += FileOperation.byteCount(i.url) { DispatchQueue.main.sync { self?.token != mine } }
            }
            DispatchQueue.main.async {
                if self?.token == mine { self?.kindLabel.stringValue = "\(prefix) – \(Format.size(sum)) in total" }
            }
        }
    }

    private func setRows(_ values: [(String, String)]) {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, (title, value)) in values.enumerated() {
            let left = makeLabel(title, color: Theme.sidebarSecondary), right = makeLabel(value, color: Theme.text)
            left.setContentCompressionResistancePriority(.required, for: .horizontal)
            right.alignment = .right
            right.toolTip = value
            right.setContentHuggingPriority(.init(1), for: .horizontal)
            let line = NSStackView(views: [left, right])
            line.edgeInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
            for v in i == 0 ? [line] : [makeSeparator(), line] {
                rows.addArrangedSubview(v)
                v.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            }
        }
    }
}

/// The file's details. Built on a background thread.
private struct FileDetails {
    var kind: String?
    var rows: [(String, String)] = []

    init(_ item: FileItem) {
        let url = item.url
        let keys: Set<URLResourceKey> = [.localizedTypeDescriptionKey, .creationDateKey, .contentModificationDateKey, .contentTypeKey]
        let v = try? url.resourceValues(forKeys: keys)
        kind = v?.localizedTypeDescription
        let metadata = MDItemCreateWithURL(nil, url as CFURL)
        func attribute<T>(_ name: CFString) -> T? { metadata.flatMap { MDItemCopyAttribute($0, name) as? T } }

        if let d = v?.creationDate { rows.append(("Created", Format.longDate(d))) }
        if let d = v?.contentModificationDate { rows.append(("Modified", Format.longDate(d))) }
        if let d: Date = attribute(kMDItemLastUsedDate) { rows.append(("Last opened", Format.longDate(d))) }
        if item.isSymlink, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            rows.append(("Link target", target))
        }
        if item.isDirectory {
            if let n = try? FileManager.default.contentsOfDirectory(atPath: url.path).filter({ !$0.hasPrefix(".") }).count {
                rows.append(("Contents", Format.count(n, "item")))
            }
            return
        }

        // A cloud-only file is not read, because that would start downloading it.
        let dataless = (FileOperation.info(url, follow: true)?.st_flags ?? 0) & 0x4000_0000 != 0
        if dataless { rows.append(("Status", "Cloud only")) }
        let type = v?.contentType
        var width: Int? = attribute(kMDItemPixelWidth), height: Int? = attribute(kMDItemPixelHeight)
        var dpi: (Double, Double)?
        var seconds: Double? = attribute(kMDItemDurationSeconds)

        if !dataless, type?.conforms(to: .image) == true,
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            width = p[kCGImagePropertyPixelWidth] as? Int ?? width
            height = p[kCGImagePropertyPixelHeight] as? Int ?? height
            if let x = p[kCGImagePropertyDPIWidth] as? Double, let y = p[kCGImagePropertyDPIHeight] as? Double { dpi = (x, y) }
        }
        if !dataless, seconds == nil, type?.conforms(to: .audiovisualContent) == true {
            let d = AVURLAsset(url: url).duration.seconds
            if d.isFinite, d > 0 { seconds = d }
        }
        if let width, let height { rows.append(("Dimensions", "\(width) × \(height)")) }
        if let dpi { rows.append(("Resolution", "\(Int(dpi.0.rounded())) × \(Int(dpi.1.rounded()))")) }
        if let seconds { rows.append(("Duration", Format.duration(seconds))) }
        if type?.conforms(to: .pdf) == true {
            if let n: Int = attribute(kMDItemNumberOfPages) ?? (dataless ? nil : PDFDocument(url: url)?.pageCount) {
                rows.append(("Pages", "\(n)"))
            }
        }
    }
}
