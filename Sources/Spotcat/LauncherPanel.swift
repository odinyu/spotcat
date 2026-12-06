import AppKit
import Quartz

/// 不激活 App 的浮动面板：弹出时前台应用保持激活，但面板能接收键盘输入。
final class LauncherPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        isMovable = true
        // 拖动输入框周围的空白区域（放大镜、边距）即可移动面板，点输入框内部仍是编辑文字
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// 在事件分发给第一响应者（包括 WKWebView）之前拦截按键，返回 true 表示已处理
    var keyDownInterceptor: ((NSEvent) -> Bool)?
    /// 修饰键变化（用于判断二级快捷键时主快捷键的修饰键是否已松开）
    var onFlagsChanged: ((NSEvent) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { onFlagsChanged?(event) }
        if event.type == .keyDown, keyDownInterceptor?(event) == true { return }
        super.sendEvent(event)
    }

    /// App 没有 Edit 菜单，⌘A/⌘C/⌘V/⌘X/⌘Z 默认不会被派发，这里手动转给第一响应者
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // 带 ⌘ 的按键先走这里，二级快捷键（如 ⌘A）要在 ⌘A 全选之前拦下
        if keyDownInterceptor?(event) == true { return true }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let action: Selector?
        switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "a"): action = #selector(NSText.selectAll(_:))
        case (.command, "c"): action = #selector(NSText.copy(_:))
        case (.command, "v"): action = #selector(NSText.paste(_:))
        case (.command, "x"): action = #selector(NSText.cut(_:))
        case (.command, "z"): action = Selector(("undo:"))
        case ([.command, .shift], "z"): action = Selector(("redo:"))
        case (.command, ","): action = #selector(AppDelegate.openSettings(_:))
        default: action = nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        QuickLookPreviewer.shared.beginControl(panel)
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        QuickLookPreviewer.shared.endControl(panel)
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
}

extension NSImage {
    /// 可拉伸的圆角蒙版，给 NSVisualEffectView.maskImage 用，窗口阴影也会跟着圆角走
    static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

extension NSImage {
    /// 圆形头像：有图片用图片，否则昵称首字 + 强调色底，都没有时用默认人像图标。
    /// 绘制延迟到使用时，深浅色切换后颜色自动更新
    static func avatar(_ image: NSImage?, name: String, size: CGFloat) -> NSImage {
        let initial = name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() }
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            if let image {
                NSGraphicsContext.saveGraphicsState()
                circle.addClip()
                image.draw(in: rect)
                NSGraphicsContext.restoreGraphicsState()
            } else if let initial {
                Theme.accentNSColor.setFill()
                circle.fill()
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: size * 0.45, weight: .semibold),
                    .foregroundColor: NSColor.white,
                ]
                let text = NSAttributedString(string: initial, attributes: attributes)
                let textSize = text.size()
                text.draw(at: NSPoint(x: (size - textSize.width) / 2, y: (size - textSize.height) / 2))
            } else if let symbol = NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: size, weight: .regular).applying(.init(paletteColors: [.white, .tertiaryLabelColor]))) {
                symbol.draw(in: rect)
            }
            NSColor.labelColor.withAlphaComponent(0.1).setStroke()
            circle.lineWidth = 1
            circle.stroke()
            return true
        }
    }
}

/// 圆角色块标签，文字在色块内水平、垂直居中
/// （直接给 NSTextField 设背景时文字贴在顶部，不会垂直居中）
final class BadgeView: NSView {
    private let label: NSTextField

    init(text: String, color: NSColor) {
        label = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
        layer?.cornerRadius = 5
        label.font = .systemFont(ofSize: 11, weight: .bold)
        label.textColor = .black
        label.alignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(x: 0, y: ((bounds.height - height) / 2).rounded(), width: bounds.width, height: height)
    }
}

/// 浮动面板外圈 1pt 玻璃高光描边（不拦截鼠标事件，盖在最顶层统一框住搜索和扩展视图）
final class PanelRimView: NSView {
    private let cornerRadius: CGFloat

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let stroke = isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.10)
        stroke.setStroke()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: cornerRadius - 0.5, yRadius: cornerRadius - 0.5)
        path.lineWidth = 1
        path.stroke()
    }
}

/// 1pt 半透明分割线
final class HairlineView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color = isDark ? NSColor.white.withAlphaComponent(0.09) : NSColor.labelColor.withAlphaComponent(0.08)
        color.setFill()
        dirtyRect.fill()
    }
}

struct FooterAction {
    let label: String
    let keys: [String]
    let primary: Bool
    var onClick: (() -> Void)? = nil
}

/// 实体按键胶囊（Raycast 风格底栏键帽）
private final class KeycapView: NSView {
    private let label = NSTextField(labelWithString: "")

    init(key: String) {
        super.init(frame: .zero)
        label.stringValue = key
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let width = max(20, ceil(label.intrinsicContentSize.width) + 10)
        return NSSize(width: width, height: 20)
    }

    override func layout() {
        super.layout()
        let h = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 0, y: ((bounds.height - h) / 2).rounded(), width: bounds.width, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fill = isDark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.06)
        let stroke = isDark ? NSColor.white.withAlphaComponent(0.15) : NSColor.black.withAlphaComponent(0.12)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 4.5, yRadius: 4.5)
        fill.setFill()
        path.fill()
        stroke.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}

private final class FooterActionItemView: NSView {
    private let onClick: (() -> Void)?
    private var hovering = false { didSet { needsDisplay = true } }

    override var mouseDownCanMoveWindow: Bool { onClick == nil }

    init(action: FooterAction) {
        self.onClick = action.onClick
        super.init(frame: .zero)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        let text = NSTextField(labelWithString: action.label)
        text.font = .systemFont(ofSize: 11.5, weight: action.primary ? .medium : .regular)
        text.textColor = action.primary ? .labelColor : .secondaryLabelColor
        stack.addArrangedSubview(text)

        let keysStack = NSStackView()
        keysStack.orientation = .horizontal
        keysStack.alignment = .centerY
        keysStack.spacing = 3
        for key in action.keys {
            keysStack.addArrangedSubview(KeycapView(key: key))
        }
        stack.addArrangedSubview(keysStack)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: onClick == nil ? 0 : 6),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: onClick == nil ? 0 : -6),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard onClick != nil else { return }
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        if onClick != nil { hovering = true }
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovering, onClick != nil else { return }
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
    }

    override func mouseDown(with event: NSEvent) {
        if let onClick {
            onClick()
        } else {
            super.mouseDown(with: event)
        }
    }
}

/// 底部栏左/右提示容器：左侧淡 DEV 标签 + 引导文案，右侧结构化键帽动作或临时反馈胶囊
final class LauncherFooterBar: NSView {
    private let leftStack = NSStackView()
    private let devPill = DevFooterPill()
    private let leftLabel = NSTextField(labelWithString: "")
    private let rightStack = NSStackView()
    private let flashPill = FooterFlashPill()

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)

        leftStack.orientation = .horizontal
        leftStack.alignment = .centerY
        leftStack.spacing = 8
        leftStack.translatesAutoresizingMaskIntoConstraints = false

        devPill.isHidden = !AppEnvironment.isDevelopment
        leftLabel.font = .systemFont(ofSize: 11)
        leftLabel.textColor = .tertiaryLabelColor
        leftLabel.lineBreakMode = .byTruncatingTail
        leftLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        if AppEnvironment.isDevelopment {
            leftStack.addArrangedSubview(devPill)
        }
        leftStack.addArrangedSubview(leftLabel)

        rightStack.orientation = .horizontal
        rightStack.alignment = .centerY
        rightStack.spacing = 10
        rightStack.translatesAutoresizingMaskIntoConstraints = false

        flashPill.isHidden = true
        flashPill.translatesAutoresizingMaskIntoConstraints = false

        addSubview(leftStack)
        addSubview(rightStack)
        addSubview(flashPill)

        NSLayoutConstraint.activate([
            leftStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            leftStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            leftStack.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -12),

            rightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            rightStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            flashPill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            flashPill.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSColor.labelColor.withAlphaComponent(isDark ? 0.035 : 0.025).setFill()
        dirtyRect.fill()
    }

    func update(leftText: String, actions: [FooterAction]) {
        flashPill.isHidden = true
        rightStack.isHidden = false
        leftLabel.stringValue = leftText
        rebuildActions(actions)
    }

    func flash(_ message: String) {
        flashPill.text = message
        flashPill.isHidden = false
        rightStack.isHidden = true
    }

    private func rebuildActions(_ actions: [FooterAction]) {
        rightStack.arrangedSubviews.forEach {
            rightStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for (idx, action) in actions.enumerated() {
            if idx > 0 {
                let sep = FooterSeparatorView()
                sep.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    sep.widthAnchor.constraint(equalToConstant: 1),
                    sep.heightAnchor.constraint(equalToConstant: 12),
                ])
                rightStack.addArrangedSubview(sep)
            }
            rightStack.addArrangedSubview(FooterActionItemView(action: action))
        }
    }
}

private final class FooterSeparatorView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.12).setFill()
        dirtyRect.fill()
    }
}

private final class DevFooterPill: NSView {
    private let label = NSTextField(labelWithString: "DEV")

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 10, weight: .semibold)
        label.textColor = .tertiaryLabelColor
        label.alignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let size = label.intrinsicContentSize
        return NSSize(width: ceil(size.width) + 10, height: ceil(size.height) + 4)
    }

    override func layout() {
        super.layout()
        let h = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 0, y: ((bounds.height - h) / 2).rounded(), width: bounds.width, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
    }
}

private final class FooterFlashPill: NSView {
    private let label = NSTextField(labelWithString: "")

    var text: String = "" {
        didSet {
            label.stringValue = text
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = Theme.accentNSColor
        label.alignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let size = label.intrinsicContentSize
        return NSSize(width: ceil(size.width) + 14, height: 22)
    }

    override func layout() {
        super.layout()
        let h = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 0, y: ((bounds.height - h) / 2).rounded(), width: bounds.width, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.accentNSColor.withAlphaComponent(0.14).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
}
