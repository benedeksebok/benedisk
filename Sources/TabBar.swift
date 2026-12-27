import AppKit

/// The panel's tab bar.
final class TabBar: ColorView {
    var onSelect: (Int) -> Void = { _ in }
    var onClose: (Int) -> Void = { _ in }
    var onNew: () -> Void = {}
    /// The maximum number of tabs in one panel.
    static let limit = 6
    private let stack = NSStackView()
    private let add = NSButton()
    private var shown: [URL] = []
    private var shownIndex = -1

    init() {
        super.init(Theme.barSurface)
        stack.distribution = .fillEqually
        stack.spacing = 1
        Self.style(add, "plus", "New Tab (⌘T)", self, #selector(newTab))
        for v in [stack, add] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.trailingAnchor.constraint(equalTo: add.leadingAnchor),
            add.trailingAnchor.constraint(equalTo: trailingAnchor),
            add.centerYAnchor.constraint(equalTo: centerYAnchor),
            add.widthAnchor.constraint(equalToConstant: 28),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ directories: [URL], selected: Int) {
        guard directories != shown || selected != shownIndex else { return }
        shown = directories
        shownIndex = selected
        add.isEnabled = directories.count < Self.limit
        add.toolTip = add.isEnabled ? "New Tab (⌘T)" : "At most \(Self.limit) tabs can be open"
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, url) in directories.enumerated() {
            let title = url.path == "/" ? "/" : FileManager.default.displayName(atPath: url.path)
            let tab = TabView(title: title, isSelected: i == selected, isClosable: directories.count > 1)
            tab.toolTip = url.path
            tab.onSelect = { [weak self] in self?.onSelect(i) }
            tab.onClose = { [weak self] in self?.onClose(i) }
            stack.addArrangedSubview(tab)
            tab.heightAnchor.constraint(equalTo: stack.heightAnchor).isActive = true
        }
    }

    @objc private func newTab() { onNew() }

    static func style(_ b: NSButton, _ symbol: String, _ tip: String, _ target: AnyObject, _ action: Selector) {
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        b.imagePosition = .imageOnly
        b.setButtonType(.momentaryPushIn)
        b.target = target
        b.action = action
        b.isBordered = false
        b.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        b.contentTintColor = Theme.secondary
        b.toolTip = tip
        b.refusesFirstResponder = true
    }
}

/// One tab. It lays out its contents by hand, without constraints, so it can never widen the panel or the window.
private final class TabView: ColorView {
    var onSelect: () -> Void = {}
    var onClose: () -> Void = {}
    private let label: NSTextField
    private let close: NSButton
    private let isSelected: Bool
    private let isClosable: Bool

    init(title: String, isSelected: Bool, isClosable: Bool) {
        self.isSelected = isSelected
        self.isClosable = isClosable
        label = makeLabel(title, weight: isSelected ? .semibold : .regular, color: isSelected ? Theme.selectedTabText : Theme.secondary)
        close = NSButton()
        super.init(isSelected ? Theme.selectedTabSurface : Theme.tabSurface)
        layer?.masksToBounds = true
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        TabBar.style(close, "xmark", "Close Tab (⌘W)", self, #selector(closeTab))
        if isSelected { close.contentTintColor = Theme.selectedTabIcon }
        addSubview(label)
        addSubview(close)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let width = bounds.width, height = bounds.height
        // On a narrow tab the name matters more, so only the active tab has a close button there.
        close.isHidden = !isClosable || (width < 70 && !isSelected)
        close.frame = NSRect(x: 4, y: (height - 18) / 2, width: 18, height: 18)
        let left: CGFloat = close.isHidden ? 4 : 24
        let right: CGFloat = width >= 110 && !close.isHidden ? 24 : 4
        let textHeight = label.intrinsicContentSize.height
        label.frame = NSRect(x: left, y: (height - textHeight) / 2, width: max(0, width - left - right), height: textHeight)
    }

    override func mouseDown(with event: NSEvent) { onSelect() }
    override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2 { onClose() } }
    override func accessibilityPerformPress() -> Bool { onSelect(); return true }
    @objc private func closeTab() { onClose() }
}
