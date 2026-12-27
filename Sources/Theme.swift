import AppKit

/// The app's colors. Each one can be changed in the “View › Colors” window.
///
/// The static colors are dynamic: they read the current setting when drawn,
/// so after a change it is enough to redraw the windows (see `refresh`).
enum Theme {
    enum Slot: String, CaseIterable {
        case background, bar, header, tab, button, separator
        case text, secondary, warning
        case accent, selectedText, inactiveSelection

        var title: String {
            switch self {
            case .background: return "File list background"
            case .bar: return "Bars and sidebar background"
            case .header: return "Title bar"
            case .tab: return "Inactive tab"
            case .button: return "Bottom buttons (F3–F8)"
            case .separator: return "Divider lines"
            case .text: return "Text"
            case .secondary: return "Secondary text"
            case .warning: return "Errors and delete button"
            case .accent: return "Selection and accent"
            case .selectedText: return "Selected text"
            case .inactiveSelection: return "Selection in inactive panel"
            }
        }

        /// The default color of the selected theme.
        var standard: NSColor { Theme.color(Theme.preset.colors[self]!) }

        /// In Liquid Glass these surfaces are made of a system material, so they have no color to choose.
        var isMaterial: Bool { Theme.isGlass && [.bar, .header, .tab, .button].contains(self) }

        /// Only these may be translucent; there would be nothing to show behind a translucent background.
        var allowsAlpha: Bool { self == .separator || self == .inactiveSelection }
    }

    /// Available themes. Colors in RRGGBBAA form.
    enum Preset: String, CaseIterable {
        case dark, light, norton, glassLight, glassDark

        var isGlass: Bool { self == .glassLight || self == .glassDark }

        /// The active tab is filled with the accent color, like the highlight bar of the classic commanders.
        var hasAccentTab: Bool { self == .norton }

        /// Liquid Glass needs macOS 26; earlier systems do not offer it.
        static let available: [Preset] = {
            if #available(macOS 26.0, *) { return allCases }
            return allCases.filter { !$0.isGlass }
        }()

        var title: String {
            switch self {
            case .dark: return "Dark"
            case .light: return "Light"
            case .norton: return "Norton Commander"
            case .glassLight: return "Liquid Glass Light"
            case .glassDark: return "Liquid Glass Dark"
            }
        }

        var colors: [Slot: UInt32] {
            switch self {
            case .dark: return [
                .background: 0x191B1FFF, .bar: 0x222429FF, .header: 0x292927FF, .tab: 0x2A2D33FF, .button: 0x33353AFF, .separator: 0xFFFFFF17,
                .text: 0x9E9E9EFF, .secondary: 0x9E9E9EFF, .warning: 0xFF453BFF,
                .accent: 0x2563D1FF, .selectedText: 0xFFFFFFFF, .inactiveSelection: 0xFFFFFF1A,
            ]
            case .light: return [
                .background: 0xFFFFFFFF, .bar: 0xF2F3F5FF, .header: 0xE6E8EBFF, .tab: 0xDFE2E6FF, .button: 0xFFFFFFFF, .separator: 0x00000024,
                .text: 0x1C1C1EFF, .secondary: 0x5F6368FF, .warning: 0xC62828FF,
                .accent: 0x2563D1FF, .selectedText: 0xFFFFFFFF, .inactiveSelection: 0x0000001A,
            ]
            case .norton: return [  // blue panels in a dark window frame
                .background: 0x000080FF, .bar: 0x00105FFF, .header: 0x292927FF, .tab: 0x13226CFF, .button: 0x13226CFF, .separator: 0x00FFFF33,
                .text: 0x00FFFFFF, .secondary: 0x6CCBDBFF, .warning: 0xFF7A70FF,
                .accent: 0x008299FF, .selectedText: 0x00FFFFFF, .inactiveSelection: 0x00FFFF29,
            ]
            // In Liquid Glass the solid bar, tab and button colors are for the windows other than the main one.
            case .glassDark: return [
                .background: 0x1B1C1FFF, .bar: 0x26272BFF, .header: 0x26272BFF, .tab: 0x303136FF, .button: 0x3A3B40FF, .separator: 0xFFFFFF1F,
                .text: 0xE6E6E8FF, .secondary: 0xB4B6BCFF, .warning: 0xFF6961FF,
                .accent: 0x2563D1FF, .selectedText: 0xFFFFFFFF, .inactiveSelection: 0xFFFFFF1F,
            ]
            case .glassLight: return [
                .background: 0xFFFFFFFF, .bar: 0xF2F3F5FF, .header: 0xF2F3F5FF, .tab: 0xDFE2E6FF, .button: 0xFFFFFFFF, .separator: 0x00000024,
                .text: 0x1C1C1EFF, .secondary: 0x4A4D52FF, .warning: 0xC62828FF,
                .accent: 0x2563D1FF, .selectedText: 0xFFFFFFFF, .inactiveSelection: 0x0000001A,
            ]
            }
        }

        /// Where changes to the theme are stored; Dark uses the key from before themes existed.
        fileprivate var storageKey: String { self == .dark ? "colors" : "colors.\(rawValue)" }
    }

    static let background = dynamic(.background), bar = dynamic(.bar), header = dynamic(.header), tab = dynamic(.tab)
    static let button = dynamic(.button), separator = dynamic(.separator)
    static let text = dynamic(.text), secondary = dynamic(.secondary), warning = dynamic(.warning)
    static let accent = dynamic(.accent), selectedText = dynamic(.selectedText), inactiveSelection = dynamic(.inactiveSelection)

    private static func dynamic(_ slot: Slot) -> NSColor { NSColor(name: nil) { _ in current(slot) } }

    // Surfaces of the main window. In Liquid Glass the window's blurred backdrop shows through them.
    static let panelSurface = surface(.background, light: 0, dark: 0), barSurface = surface(.bar, light: 0, dark: 0)
    static let tabSurface = surface(.tab, light: 0x0000000F, dark: 0xFFFFFF0D)
    static let selectedTabSurface = NSColor(name: nil) { _ in preset.hasAccentTab ? current(.accent) : plainSelectedTab }
    static let selectedTabText = NSColor(name: nil) { _ in preset.hasAccentTab ? .white : current(.text) }
    /// The close button of the active tab.
    static let selectedTabIcon = NSColor(name: nil) { _ in preset.hasAccentTab ? .white : current(.secondary) }
    private static let plainSelectedTab = surface(.background, light: 0xFFFFFFB3, dark: 0xFFFFFF2E)

    private static func surface(_ slot: Slot, light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { _ in isGlass ? color(preset == .glassDark ? dark : light) : current(slot) }
    }

    /// Secondary text of the preview sidebar. The default would be too faint on its very see-through glass.
    static let sidebarSecondary = NSColor(name: nil) { _ in current(isGlass && !isCustom(.secondary) ? .text : .secondary) }

    static var isGlass: Bool { preset.isGlass }

    /// Sent after every change of theme or color.
    static let changed = Notification.Name("ThemeChanged")

    // MARK: - Custom colors

    private(set) static var preset = loadPreset()

    private static func loadPreset() -> Preset {
        let d = UserDefaults.standard
        // The first version of Liquid Glass was a single theme that followed the system appearance.
        if d.string(forKey: "theme") == "glass" {
            d.set((d.string(forKey: "AppleInterfaceStyle") == "Dark" ? Preset.glassDark : .glassLight).rawValue, forKey: "theme")
        }
        guard let saved = d.string(forKey: "theme").flatMap(Preset.init), Preset.available.contains(saved) else { return .dark }
        return saved
    }

    private static var custom: [Slot: NSColor] = load()

    private static func load() -> [Slot: NSColor] {
        var result: [Slot: NSColor] = [:]
        for (name, hex) in UserDefaults.standard.dictionary(forKey: preset.storageKey) as? [String: String] ?? [:] {
            if let slot = Slot(rawValue: name), hex.count == 8, let value = UInt32(hex, radix: 16) { result[slot] = color(value) }
        }
        return result
    }

    /// Switches theme. Each theme keeps its own changes.
    static func select(_ new: Preset) {
        preset = new
        UserDefaults.standard.set(new.rawValue, forKey: "theme")
        custom = load()
        refresh()
    }

    static func current(_ slot: Slot) -> NSColor { custom[slot] ?? slot.standard }
    static func isCustom(_ slot: Slot) -> Bool { custom[slot] != nil }
    static var hasCustom: Bool { !custom.isEmpty }

    /// `nil`: reset to the default color.
    static func set(_ slot: Slot, _ color: NSColor?) {
        let rgb = color?.usingColorSpace(.sRGB)
        custom[slot] = slot.allowsAlpha ? rgb : rgb?.withAlphaComponent(1)
        save()
    }

    static func resetAll() {
        custom = [:]
        save()
    }

    private static func save() {
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: custom.map { ($0.key.rawValue, hex($0.value)) }), forKey: preset.storageKey)
        refresh()
    }

    /// RRGGBBAA form; the color must be in sRGB.
    static func hex(_ c: NSColor) -> String {
        [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
            .map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }

    /// RGB, RRGGBB or RRGGBBAA form; the `#` is optional. `nil` for an invalid code.
    static func color(hex text: String) -> NSColor? {
        var digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        if digits.count == 6 { digits += "FF" }
        return digits.count == 8 ? UInt32(digits, radix: 16).map(color) : nil
    }

    fileprivate static func color(_ rgba: UInt32) -> NSColor {
        func part(_ shift: UInt32) -> CGFloat { CGFloat((rgba >> shift) & 0xFF) / 255 }
        return NSColor(srgbRed: part(24), green: part(16), blue: part(8), alpha: part(0))
    }

    /// Parts drawn by the system (column headers, menus, path) use the light style on a light background and the dark style on a dark one.
    /// In Liquid Glass the theme decides, because the system material and the text on it must match.
    static func applyAppearance() {
        let c = current(.background)
        let luminance = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
        let name: NSAppearance.Name = (isGlass ? preset == .glassLight : luminance > 0.5) ? .aqua : .darkAqua
        if NSApp.appearance?.name != name { NSApp.appearance = NSAppearance(named: name) }
    }

    private static func refresh() {
        applyAppearance()
        func redraw(_ view: NSView) {
            view.needsDisplay = true
            view.subviews.forEach(redraw)
        }
        for window in NSApp.windows {
            let color = window.backgroundColor
            window.backgroundColor = color
            if let root = window.contentView?.superview ?? window.contentView { redraw(root) }
        }
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

/// Solid background that follows changes to the color settings.
class ColorView: NSView {
    var color: NSColor { didSet { needsDisplay = true } }

    init(_ color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = color.cgColor }
}

func makeLabel(_ text: String = "", size: CGFloat = 12, weight: NSFont.Weight = .regular,
               color: NSColor = Theme.secondary) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = .systemFont(ofSize: size, weight: weight)
    l.textColor = color
    l.lineBreakMode = .byTruncatingMiddle
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return l
}

func makeSeparator() -> NSView {
    let v = ColorView(Theme.separator)
    v.heightAnchor.constraint(equalToConstant: 1).isActive = true
    return v
}

extension NSView {
    func fill(_ child: NSView, insets: NSEdgeInsets = NSEdgeInsetsZero) {
        child.translatesAutoresizingMaskIntoConstraints = false
        addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            child.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
        ])
    }
}
