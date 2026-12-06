import AppKit

struct ResultSection {
    enum Layout {
        /// 紧凑竖向列表（Raycast 风格，默认）
        case list
        /// 每项占一整行的卡片（内置扩展的即时结果）
        case wide
        /// 图标格子（保留兼容）
        case tiles
    }

    let title: String
    let detail: String?
    let items: [LauncherItem]
    var layout: Layout = .list
}

enum GridDirection {
    case left, right, up, down
}

/// 分区结果列表：区块标题 + Raycast 风格紧凑竖向列表（即时结果用大卡片）。
/// 视图复用，避免每次按键重建大量视图。
final class ResultsGridView: NSView {
    enum Metrics {
        static let columns = 9
        static let horizontalPadding: CGFloat = 8
        static let tileHeight: CGFloat = 80
        static let wideHeight: CGFloat = 86
        static let listHeight: CGFloat = 42
        static let headerHeight: CGFloat = 26
        static let sectionSpacing: CGFloat = 6
        static let bottomPadding: CGFloat = 8
    }

    var onActivate: ((LauncherItem) -> Void)?
    var onSelectionChange: ((LauncherItem?) -> Void)?
    var iconProvider: ((LauncherItem) -> NSImage)?

    /// 按住 ⌘ 时显示前 9 项的快捷键胶囊
    var showShortcutHints = false {
        didSet {
            guard showShortcutHints != oldValue else { return }
            updateShortcutVisibility()
        }
    }

    private(set) var items: [LauncherItem] = []
    private(set) var selectedIndex = 0
    private var tiles: [ResultTileView] = []
    private var headers: [SectionHeaderView] = []
    /// 悬停由网格统一跟踪：格子各自靠 entered/exited 维护，复用移动时会丢 exited 事件，留下多个残留高亮。
    private var hoverTrackingArea: NSTrackingArea?
    private var hoveredIndex: Int?

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
        syncHover()
    }

    override func mouseEntered(with event: NSEvent) { setHovered(tileIndex(at: convert(event.locationInWindow, from: nil))) }
    override func mouseMoved(with event: NSEvent) { setHovered(tileIndex(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { setHovered(nil) }

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        syncHover()
    }

    /// 重新布局，返回内容总高度
    /// keepSelection：同一次查询的结果补充到达时（如文件搜索），保持用户已选中的条目
    @discardableResult
    func update(sections: [ResultSection], width: CGFloat, keepSelection: Bool = false, highlightQuery: [Character] = []) -> CGFloat {
        let sections = sections.filter { !$0.items.isEmpty }
        let previousID = keepSelection && items.indices.contains(selectedIndex) ? items[selectedIndex].id : nil
        items = sections.flatMap(\.items)
        selectedIndex = previousID.flatMap { id in items.firstIndex { $0.id == id } } ?? 0

        let tileWidth = floor((width - Metrics.horizontalPadding * 2) / CGFloat(Metrics.columns))
        var y: CGFloat = 0
        var tileIndex = 0

        for (sectionIndex, section) in sections.enumerated() {
            let header = header(at: sectionIndex)
            header.configure(title: section.title, detail: section.detail)
            header.frame = NSRect(x: Metrics.horizontalPadding, y: y, width: width - Metrics.horizontalPadding * 2, height: Metrics.headerHeight)
            header.isHidden = false
            y += Metrics.headerHeight

            let rowHeight: CGFloat? = section.layout == .wide ? Metrics.wideHeight : section.layout == .list ? Metrics.listHeight : nil
            for (i, item) in section.items.enumerated() {
                let tile = tile(at: tileIndex)
                if let rowHeight {
                    tile.frame = NSRect(x: Metrics.horizontalPadding, y: y + CGFloat(i) * rowHeight,
                                        width: width - Metrics.horizontalPadding * 2, height: rowHeight)
                } else {
                    let row = i / Metrics.columns
                    let column = i % Metrics.columns
                    tile.frame = NSRect(
                        x: Metrics.horizontalPadding + CGFloat(column) * tileWidth,
                        y: y + CGFloat(row) * Metrics.tileHeight,
                        width: tileWidth,
                        height: Metrics.tileHeight
                    )
                }
                if case .answer(let answer) = item {
                    tile.configure(answer: answer, icon: iconProvider?(item))
                } else if section.layout == .list {
                    let shortcutHint = tileIndex < 9 ? "⌘\(tileIndex + 1)" : nil
                    tile.configure(
                        row: item.name,
                        subtitle: item.subtitle,
                        badge: item.kindLabel,
                        shortcut: shortcutHint,
                        showShortcut: showShortcutHints,
                        highlightQuery: highlightQuery,
                        icon: iconProvider?(item)
                    )
                } else {
                    tile.configure(name: item.name, icon: iconProvider?(item))
                }
                tile.isSelected = tileIndex == selectedIndex
                tile.toolTip = item.toolTip
                tile.isHidden = false
                let index = tileIndex
                tile.onClick = { [weak self] in self?.activate(index: index) }
                tileIndex += 1
            }

            if let rowHeight {
                y += CGFloat(section.items.count) * rowHeight + Metrics.sectionSpacing
            } else {
                let rows = (section.items.count + Metrics.columns - 1) / Metrics.columns
                y += CGFloat(rows) * Metrics.tileHeight + Metrics.sectionSpacing
            }
        }

        for tile in tiles[tileIndex...] {
            tile.isHidden = true
            tile.isHovered = false
        }
        for header in headers[sections.count...] { header.isHidden = true }

        let height = sections.isEmpty ? 0 : y - Metrics.sectionSpacing + Metrics.bottomPadding
        setFrameSize(NSSize(width: width, height: height))
        if selectedIndex == 0 {
            scroll(.zero)
        } else {
            tiles[selectedIndex].scrollToVisible(tiles[selectedIndex].bounds)
        }
        syncHover()
        onSelectionChange?(selectedItem)
        return height
    }

    func moveSelection(_ direction: GridDirection) {
        guard !items.isEmpty else { return }
        let next: Int
        switch direction {
        case .left: next = max(selectedIndex - 1, 0)
        case .right: next = min(selectedIndex + 1, items.count - 1)
        case .up, .down: next = verticalNeighbor(of: selectedIndex, down: direction == .down) ?? selectedIndex
        }
        select(next)
    }

    func activateSelection() {
        activate(index: selectedIndex)
    }

    @discardableResult
    func activateItem(at index: Int) -> Bool {
        guard items.indices.contains(index) else { return false }
        activate(index: index)
        return true
    }

    var selectedItem: LauncherItem? {
        items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    // MARK: - Private

    private func select(_ index: Int) {
        guard items.indices.contains(index) else { return }
        tiles[selectedIndex].isSelected = false
        selectedIndex = index
        tiles[index].isSelected = true
        // 露出一点上下文，滚到区块边缘时标题也能看见
        tiles[index].scrollToVisible(tiles[index].bounds.insetBy(dx: 0, dy: -Metrics.headerHeight))
        syncHover()
        onSelectionChange?(selectedItem)
    }

    /// 内容变化或滚动后鼠标没动，也按当前位置重新算悬停的格子
    private func syncHover() {
        guard let window, window.isVisible else { return setHovered(nil) }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setHovered(visibleRect.contains(point) ? tileIndex(at: point) : nil)
    }

    private func tileIndex(at point: NSPoint) -> Int? {
        (0..<items.count).first { tiles[$0].frame.contains(point) }
    }

    private func setHovered(_ index: Int?) {
        if let hoveredIndex, hoveredIndex != index, tiles.indices.contains(hoveredIndex) {
            tiles[hoveredIndex].isHovered = false
        }
        hoveredIndex = index
        if let index { tiles[index].isHovered = true }
    }

    private func activate(index: Int) {
        guard items.indices.contains(index) else { return }
        onActivate?(items[index])
    }

    /// 按几何位置找上一行/下一行中水平距离最近的格子，跨区块也能自然移动
    private func verticalNeighbor(of index: Int, down: Bool) -> Int? {
        let current = tiles[index].frame
        let candidates = (0..<items.count).filter { i in
            let frame = tiles[i].frame
            return down ? frame.minY >= current.maxY - 1 : frame.maxY <= current.minY + 1
        }
        guard let rowY = down
            ? candidates.map({ tiles[$0].frame.minY }).min()
            : candidates.map({ tiles[$0].frame.minY }).max()
        else { return nil }

        let row = candidates.filter { tiles[$0].frame.minY == rowY }
        // 从整行卡片往下走时落到第一列，而不是正中间的格子
        if current.width > tiles[row[0]].frame.width * 2 { return row.min() }
        return row.min { abs(tiles[$0].frame.midX - current.midX) < abs(tiles[$1].frame.midX - current.midX) }
    }

    private func tile(at index: Int) -> ResultTileView {
        while tiles.count <= index {
            let tile = ResultTileView()
            addSubview(tile)
            tiles.append(tile)
        }
        return tiles[index]
    }

    private func header(at index: Int) -> SectionHeaderView {
        while headers.count <= index {
            let header = SectionHeaderView()
            addSubview(header)
            headers.append(header)
        }
        return headers[index]
    }

    private func updateShortcutVisibility() {
        for index in 0..<min(items.count, 9) {
            tiles[index].setShortcutVisible(showShortcutHints)
        }
    }
}

final class SectionHeaderView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = .tertiaryLabelColor
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .tertiaryLabelColor
        detailLabel.alignment = .right
        addSubview(titleLabel)
        addSubview(detailLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func configure(title: String, detail: String?) {
        titleLabel.stringValue = title
        detailLabel.stringValue = detail ?? ""
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let labelHeight: CGFloat = 15
        let y = bounds.height - labelHeight - 3
        titleLabel.frame = NSRect(x: 10, y: y, width: bounds.width * 0.6, height: labelHeight)
        detailLabel.frame = NSRect(x: bounds.width * 0.6, y: y, width: bounds.width * 0.4 - 10, height: labelHeight)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class RowKeycapBadge: NSView {
    private let label = NSTextField(labelWithString: "")

    var text: String = "" {
        didSet {
            label.stringValue = text
            needsLayout = true
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 10.5, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let h = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 0, y: ((bounds.height - h) / 2).rounded(), width: bounds.width, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fill = isDark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.06)
        let stroke = isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.12)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 4.5, yRadius: 4.5)
        fill.setFill()
        path.fill()
        stroke.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}

final class ResultTileView: NSView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    /// 整行卡片或列表行的副标题（如算式、路径）
    private let subtitleLabel = NSTextField(labelWithString: "")
    /// 列表行右侧的类型标签（如 应用、窗口排布）
    private let badgeLabel = NSTextField(labelWithString: "")
    /// 大卡片中间转换箭头
    private let arrowLabel = NSTextField(labelWithString: "→")
    /// 列表行右侧的快捷键序号胶囊（按住 ⌘ 显现）
    private let shortcutBadge = RowKeycapBadge()
    private var hasShortcut = false
    private enum Style { case tile, answer, row }
    private var style = Style.tile

    /// 由 ResultsGridView 统一设置
    var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }

    var onClick: (() -> Void)?
    var isSelected = false {
        didSet {
            if isSelected != oldValue {
                refreshSelectionColors()
                needsDisplay = true
            }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        iconView.imageScaling = .scaleProportionallyUpOrDown

        nameLabel.font = .systemFont(ofSize: 12)
        nameLabel.textColor = .labelColor
        nameLabel.alignment = .center
        nameLabel.maximumNumberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = .tertiaryLabelColor
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true

        badgeLabel.font = .systemFont(ofSize: 11.5)
        badgeLabel.textColor = .tertiaryLabelColor
        badgeLabel.alignment = .right
        badgeLabel.maximumNumberOfLines = 1
        badgeLabel.isHidden = true

        arrowLabel.font = .systemFont(ofSize: 15, weight: .regular)
        arrowLabel.textColor = .tertiaryLabelColor
        arrowLabel.alignment = .center
        arrowLabel.isHidden = true

        shortcutBadge.isHidden = true

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(subtitleLabel)
        addSubview(badgeLabel)
        addSubview(arrowLabel)
        addSubview(shortcutBadge)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func configure(name: String, icon: NSImage?) {
        style = .tile
        hasShortcut = false
        nameLabel.stringValue = name
        nameLabel.font = .systemFont(ofSize: 12)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true
        badgeLabel.isHidden = true
        arrowLabel.isHidden = true
        shortcutBadge.isHidden = true
        toolTip = name
        iconView.image = icon
        needsLayout = true
    }

    /// 双栏计算/换算大卡片：左侧图标与算式，中间箭头，右侧大号加粗结果
    func configure(answer: BuiltinAnswer, icon: NSImage?) {
        style = .answer
        hasShortcut = false
        nameLabel.stringValue = answer.title
        nameLabel.font = .systemFont(ofSize: 24, weight: .semibold)
        nameLabel.textColor = .labelColor
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.stringValue = answer.subtitle
        subtitleLabel.font = .systemFont(ofSize: 15.5, weight: .medium)
        subtitleLabel.alignment = .center
        subtitleLabel.isHidden = false
        badgeLabel.isHidden = true
        arrowLabel.isHidden = false
        shortcutBadge.isHidden = true
        toolTip = "\(answer.subtitle) = \(answer.title)"
        iconView.image = icon
        refreshSelectionColors()
        needsLayout = true
        needsDisplay = true
    }

    /// Raycast 风格列表行：左侧图标、主标题（含模糊命中高亮）+ 副标题、右侧类型标签与快捷序号胶囊
    func configure(row title: String, subtitle: String?, badge: String? = nil, shortcut: String? = nil, showShortcut: Bool = false, highlightQuery: [Character] = [], icon: NSImage?) {
        style = .row
        if !highlightQuery.isEmpty, let matched = FuzzyMatcher.matchedIndices(query: highlightQuery, in: title) {
            let attr = NSMutableAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
                .foregroundColor: NSColor.labelColor.withAlphaComponent(0.84),
            ])
            let boldFont = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
            var utf16Offset = 0
            for (idx, ch) in title.enumerated() {
                let len = String(ch).utf16.count
                if matched.contains(idx) {
                    attr.addAttributes([
                        .font: boldFont,
                        .foregroundColor: NSColor.labelColor,
                    ], range: NSRange(location: utf16Offset, length: len))
                }
                utf16Offset += len
            }
            nameLabel.attributedStringValue = attr
        } else {
            nameLabel.stringValue = title
            nameLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
            nameLabel.textColor = .labelColor
        }
        nameLabel.alignment = .left
        nameLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.alignment = .left
        subtitleLabel.isHidden = subtitle?.isEmpty ?? true
        badgeLabel.stringValue = badge ?? ""
        badgeLabel.isHidden = badge?.isEmpty ?? true
        arrowLabel.isHidden = true

        hasShortcut = !(shortcut?.isEmpty ?? true)
        shortcutBadge.text = shortcut ?? ""
        shortcutBadge.isHidden = !(hasShortcut && showShortcut)

        toolTip = [title, subtitle].compactMap { $0 }.joined(separator: "\n")
        iconView.image = icon
        refreshSelectionColors()
        needsLayout = true
    }

    func setShortcutVisible(_ visible: Bool) {
        guard style == .row, hasShortcut else { return }
        let shouldHide = !visible
        guard shortcutBadge.isHidden != shouldHide else { return }
        shortcutBadge.isHidden = shouldHide
        needsLayout = true
    }

    private func refreshSelectionColors() {
        switch style {
        case .row:
            subtitleLabel.textColor = isSelected ? .secondaryLabelColor : .tertiaryLabelColor
            badgeLabel.textColor = isSelected ? .secondaryLabelColor : .tertiaryLabelColor
        case .answer:
            subtitleLabel.textColor = .secondaryLabelColor
        case .tile:
            break
        }
    }

    override func layout() {
        super.layout()
        if style == .row {
            let iconSize: CGFloat = 22
            iconView.frame = NSRect(x: 10, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)

            var trailing = bounds.width - 12
            if !shortcutBadge.isHidden {
                let sw: CGFloat = 28
                shortcutBadge.frame = NSRect(x: trailing - sw, y: (bounds.height - 19) / 2, width: sw, height: 19)
                trailing -= sw + 8
            }
            if !badgeLabel.isHidden {
                let bw = min(ceil(badgeLabel.attributedStringValue.size().width) + 4, 88)
                badgeLabel.frame = NSRect(x: trailing - bw, y: (bounds.height - 15) / 2, width: bw, height: 15)
                trailing -= bw + 12
            }

            let textX = iconView.frame.maxX + 12
            let available = max(0, trailing - textX)
            let textWidth = ceil(nameLabel.attributedStringValue.size().width) + 4
            let titleWidth = subtitleLabel.isHidden ? available : min(textWidth, available * 0.65)
            nameLabel.frame = NSRect(x: textX, y: (bounds.height - 18) / 2, width: titleWidth, height: 18)
            if !subtitleLabel.isHidden {
                let subX = textX + titleWidth + 10
                subtitleLabel.frame = NSRect(x: subX, y: (bounds.height - 16) / 2 + 1,
                                             width: max(0, trailing - subX), height: 16)
            }
        } else if style == .answer {
            let half = bounds.width / 2
            let iconSize: CGFloat = 26
            iconView.frame = NSRect(x: 16, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)
            let leftStart = iconView.frame.maxX + 10
            let leftWidth = max(40, half - 18 - leftStart)
            subtitleLabel.frame = NSRect(x: leftStart, y: (bounds.height - 22) / 2, width: leftWidth, height: 22)
            arrowLabel.frame = NSRect(x: half - 14, y: (bounds.height - 20) / 2, width: 28, height: 20)
            let rightStart = half + 18
            nameLabel.frame = NSRect(x: rightStart, y: (bounds.height - 32) / 2, width: max(40, bounds.width - rightStart - 16), height: 32)
        } else {
            let iconSize: CGFloat = 40
            iconView.frame = NSRect(x: (bounds.width - iconSize) / 2, y: 10, width: iconSize, height: iconSize)
            nameLabel.frame = NSRect(x: 4, y: 56, width: bounds.width - 8, height: 16)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if style == .answer {
            let cardRect = bounds.insetBy(dx: 2, dy: 2)
            let path = NSBezierPath(roundedRect: cardRect, xRadius: 10, yRadius: 10)
            NSColor.labelColor.withAlphaComponent(isDark ? 0.07 : 0.045).setFill()
            path.fill()
            let stroke = isSelected
                ? Theme.accentNSColor.withAlphaComponent(0.55)
                : NSColor.labelColor.withAlphaComponent(0.10)
            stroke.setStroke()
            path.lineWidth = 1
            path.stroke()
            let dividerX = floor(bounds.width / 2)
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            NSRect(x: dividerX, y: 14, width: 1, height: bounds.height - 28).fill()
            return
        }
        guard isSelected || isHovered else { return }
        let rect = bounds.insetBy(dx: 2, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        if isSelected {
            NSColor.labelColor.withAlphaComponent(isDark ? 0.13 : 0.085).setFill()
            path.fill()
            let border = isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.06)
            border.setStroke()
            path.lineWidth = 0.5
            path.stroke()
        } else {
            NSColor.labelColor.withAlphaComponent(0.045).setFill()
            path.fill()
        }
    }

    // 点击整块格子都算，子视图不拦截
    override func hitTest(_ point: NSPoint) -> NSView? {
        // 复用时隐藏的旧格子仍保留原位置，不能挡住移到这里的推荐项。
        guard !isHidden, let superview else { return nil }
        return NSMouseInRect(superview.convert(point, to: self), bounds, isFlipped) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}
