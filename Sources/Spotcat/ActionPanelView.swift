import AppKit

struct LauncherAction {
    let id: String
    let title: String
    let symbol: String
    let shortcutKeys: [String]
    let destructive: Bool
    let perform: () -> Void
}

/// Raycast 风格右下角动作菜单浮层（⌘K）：支持实时筛选动作、键盘 ↑↓/⌃N⌃P 选择与点击关闭
final class ActionPanelOverlay: NSView, NSTextFieldDelegate {
    private enum Layout {
        static let cardWidth: CGFloat = 272
        static let rowHeight: CGFloat = 34
        static let maxListHeight: CGFloat = 248
        static let searchHeight: CGFloat = 34
        static let inset: CGFloat = 6
    }

    var onDismiss: (() -> Void)?

    private let footerOffset: CGFloat
    private let allActions: [LauncherAction]
    private var filteredActions: [LauncherAction] = []
    private var rowViews: [ActionRowView] = []
    private var selectedIndex = 0

    private let cardView = ActionCardView()
    private let scrollView = NSScrollView()
    private let listContainer = FlippedListView()
    private let hairline = HairlineView()
    let searchField = NSTextField()

    override var isFlipped: Bool { true }

    init(actions: [LauncherAction], footerHeight: CGFloat) {
        self.allActions = actions
        self.footerOffset = footerHeight
        super.init(frame: .zero)

        addSubview(cardView)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = listContainer
        cardView.addSubview(scrollView)

        cardView.addSubview(hairline)

        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 12.5)
        searchField.placeholderString = L10n.language == "zh-Hans" ? "搜索动作…" : "Search actions…"
        searchField.delegate = self
        cardView.addSubview(searchField)

        reload(query: "")
    }

    required init?(coder: NSCoder) { fatalError() }

    func focusSearch() {
        window?.makeFirstResponder(searchField)
    }

    func moveSelection(by delta: Int) {
        guard !filteredActions.isEmpty else { return }
        let next = max(0, min(filteredActions.count - 1, selectedIndex + delta))
        guard next != selectedIndex else { return }
        if rowViews.indices.contains(selectedIndex) { rowViews[selectedIndex].isSelected = false }
        selectedIndex = next
        if rowViews.indices.contains(selectedIndex) {
            rowViews[selectedIndex].isSelected = true
            rowViews[selectedIndex].scrollToVisible(rowViews[selectedIndex].bounds)
        }
    }

    func activateSelected() {
        guard filteredActions.indices.contains(selectedIndex) else { return }
        let action = filteredActions[selectedIndex]
        onDismiss?()
        action.perform()
    }

    override func layout() {
        super.layout()
        let listHeight = min(CGFloat(max(filteredActions.count, 1)) * Layout.rowHeight + Layout.inset * 2, Layout.maxListHeight)
        let cardHeight = listHeight + 1 + Layout.searchHeight
        let cardX = max(10, bounds.width - Layout.cardWidth - 10)
        let cardY = max(10, bounds.height - footerOffset - 1 - cardHeight - 8)
        cardView.frame = NSRect(x: cardX, y: cardY, width: Layout.cardWidth, height: cardHeight)

        scrollView.frame = NSRect(x: 0, y: 0, width: Layout.cardWidth, height: listHeight)
        let innerWidth = Layout.cardWidth
        for (idx, row) in rowViews.enumerated() where !row.isHidden {
            row.frame = NSRect(x: Layout.inset, y: Layout.inset + CGFloat(idx) * Layout.rowHeight,
                             width: innerWidth - Layout.inset * 2, height: Layout.rowHeight)
        }
        let contentHeight = max(listHeight, CGFloat(filteredActions.count) * Layout.rowHeight + Layout.inset * 2)
        listContainer.frame = NSRect(x: 0, y: 0, width: innerWidth, height: contentHeight)

        hairline.frame = NSRect(x: 0, y: listHeight, width: Layout.cardWidth, height: 1)
        searchField.frame = NSRect(x: 12, y: listHeight + 1 + (Layout.searchHeight - 18) / 2,
                                   width: Layout.cardWidth - 24, height: 18)
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if !cardView.frame.contains(local) {
            onDismiss?()
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        reload(query: searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
        case #selector(NSResponder.insertTab(_:)):
            moveSelection(by: 1)
        case #selector(NSResponder.insertBacktab(_:)):
            moveSelection(by: -1)
        case #selector(NSResponder.insertNewline(_:)):
            activateSelected()
        case #selector(NSResponder.cancelOperation(_:)):
            onDismiss?()
        default:
            return false
        }
        return true
    }

    private func reload(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            filteredActions = allActions
        } else {
            let chars = Array(trimmed.lowercased().filter { !$0.isWhitespace })
            filteredActions = allActions.compactMap { action in
                let score = SearchText.keys(for: action.title).compactMap { FuzzyMatcher.score(query: chars, in: $0) }.max()
                return score.map { (action, $0) }
            }.sorted { $0.1 > $1.1 }.map(\.0)
        }
        selectedIndex = 0
        for (idx, action) in filteredActions.enumerated() {
            let view = rowView(at: idx)
            view.configure(action: action, selected: idx == selectedIndex)
            view.isHidden = false
            view.onClick = { [weak self] in
                self?.selectedIndex = idx
                self?.activateSelected()
            }
        }
        for view in rowViews[filteredActions.count...] {
            view.isHidden = true
        }
        needsLayout = true
    }

    private func rowView(at index: Int) -> ActionRowView {
        while rowViews.count <= index {
            let row = ActionRowView()
            listContainer.addSubview(row)
            rowViews.append(row)
        }
        return rowViews[index]
    }
}

private final class FlippedListView: NSView {
    override var isFlipped: Bool { true }
}

private final class ActionCardView: NSView {
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let s = NSShadow()
        s.shadowColor = NSColor.black.withAlphaComponent(0.32)
        s.shadowOffset = NSSize(width: 0, height: -6)
        s.shadowBlurRadius = 22
        shadow = s
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let bg = isDark
            ? NSColor(srgbRed: 0.145, green: 0.148, blue: 0.162, alpha: 0.98)
            : NSColor(srgbRed: 0.985, green: 0.985, blue: 0.992, alpha: 0.98)
        let stroke = isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.10)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 11, yRadius: 11)
        bg.setFill()
        path.fill()
        stroke.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

private final class ActionRowView: NSView {
    var onClick: (() -> Void)?
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let keycapsStack = NSStackView()

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        iconView.imageScaling = .scaleProportionallyDown
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        keycapsStack.orientation = .horizontal
        keycapsStack.alignment = .centerY
        keycapsStack.spacing = 3
        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(keycapsStack)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(action: LauncherAction, selected: Bool) {
        isSelected = selected
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        iconView.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        iconView.contentTintColor = action.destructive ? .systemRed : .secondaryLabelColor
        titleLabel.stringValue = action.title
        titleLabel.textColor = action.destructive ? .systemRed : .labelColor

        keycapsStack.arrangedSubviews.forEach {
            keycapsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for key in action.shortcutKeys {
            keycapsStack.addArrangedSubview(MiniKeycap(key: key))
        }
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func layout() {
        super.layout()
        iconView.frame = NSRect(x: 8, y: (bounds.height - 16) / 2, width: 16, height: 16)
        let keysSize = keycapsStack.fittingSize
        let keysX = bounds.width - 8 - keysSize.width
        keycapsStack.frame = NSRect(x: keysX, y: (bounds.height - 18) / 2, width: keysSize.width, height: 18)
        let titleX = iconView.frame.maxX + 8
        let titleEnd = keycapsStack.arrangedSubviews.isEmpty ? bounds.width - 8 : keysX - 8
        titleLabel.frame = NSRect(x: titleX, y: (bounds.height - 17) / 2, width: max(0, titleEnd - titleX), height: 17)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isSelected || isHovered else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fill = isSelected
            ? NSColor.labelColor.withAlphaComponent(isDark ? 0.14 : 0.09)
            : NSColor.labelColor.withAlphaComponent(0.05)
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let superview else { return nil }
        return NSMouseInRect(superview.convert(point, to: self), bounds, isFlipped) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

private final class MiniKeycap: NSView {
    private let label = NSTextField(labelWithString: "")

    init(key: String) {
        super.init(frame: .zero)
        label.stringValue = key
        label.font = .systemFont(ofSize: 10.5, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: max(18, ceil(label.intrinsicContentSize.width) + 8), height: 18)
    }

    override func layout() {
        super.layout()
        let h = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 0, y: ((bounds.height - h) / 2).rounded(), width: bounds.width, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fill = isDark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.06)
        let stroke = isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.12)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 4, yRadius: 4)
        fill.setFill()
        path.fill()
        stroke.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}
