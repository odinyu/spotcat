import AppKit
import Carbon.HIToolbox
import Combine

final class LauncherController: NSObject {
    private enum Layout {
        static let width: CGFloat = 740
        static let searchHeight: CGFloat = 56
        static let footerHeight: CGFloat = 38
        static let maxGridHeight: CGFloat = 420
        /// 文件搜索的列表可以更高（和扩展面板一样的总高度）
        static let maxFileListHeight: CGFloat = 560 - 56 - 1 - 38
        static let filesPerGroup = 5
        static let extensionHeight: CGFloat = 560
        /// 隐藏超过这个时间再呼出，就退出扩展回到搜索
        static let extensionKeepAlive: TimeInterval = 90
        static let cornerRadius: CGFloat = 14
        static let horizontalPadding: CGFloat = 18
        static let maxResults = 30
        static let maxRecents = 12
    }

    private static let savedPositionKey = "panelTopLeft"

    private let panel = LauncherPanel()
    private let container = FlippedView()
    private let searchIconView = NSImageView()
    /// 常驻：失去焦点时不隐藏。跟随设置里的开关，扩展和聊天顶栏的图钉也改这个设置
    private var isPinned = false
    private var cancellables = Set<AnyCancellable>()
    private let searchField = NSTextField()
    private let divider = HairlineView()
    private let scrollView = NSScrollView()
    private let grid = ResultsGridView()
    private var gridHeight: CGFloat = 0
    private let footerDivider = HairlineView()
    private let footerBar = LauncherFooterBar()
    private var footerFlashWork: DispatchWorkItem?
    /// 通过全局快捷键直接进入的扩展，按 Esc 直接关闭窗口而不是退回空搜索框
    private var extensionOpenedDirectly = false

    private let index = AppIndex()
    private let extensions = ExtensionManager.shared
    private let fileSearch = FileSearch(limit: 100)
    private let contentSearch = FileContentQuery()
    /// 文件搜索当前只看哪个顶层目录（nil 为全部）；换了搜索词就重置
    private var fileFilter: String?
    private var fileFilterTerm = ""
    /// 最近一次文件搜索的结果，只在与当前 "file: xxx" 的 xxx 一致时显示
    private var fileResults: (query: String, files: [FileItem]) = ("", [])
    private var contentResults: (query: String, files: [FileItem]) = ("", [])
    private let fileTree = FileTreeView()
    /// 输入以 "file:" 开头时，结果区显示文件树而不是网格
    private var isFileMode = false
    private var activeHost: ExtensionHostView?
    /// Remember the ordinary launcher geometry while the clipboard occupies a bottom shelf.
    private var frameBeforeClipboardShelf: NSRect?
    private var isClipboardShelf: Bool { chatView == nil && activeHost?.prefersClipboardShelf == true }
    /// 聊天面板盖在扩展（或搜索）之上，返回时回到原处
    private var chatView: ChatView?
    /// 右下角 Raycast 风格动作面板浮层（⌘K）
    private var actionPanel: ActionPanelOverlay?
    /// 缓存内置剪贴板宿主，避免每次呼出重建 WKWebView 与 WebContent 进程
    private var cachedClipboardHost: ExtensionHostView?
    private var lastHiddenAt: Date?
    private let iconCache = NSCache<NSString, NSImage>()
    /// 区分代码设置 frame 和用户拖动，只保存后者
    private var isSettingFrame = false
    /// 由主快捷键呼出时仍按着的修饰键（如 ⌘）。松开之前再按某个键，直接进入设了这个二级键的功能
    private var chordModifiers: NSEvent.ModifierFlags?

    override init() {
        super.init()
        buildUI()
        index.onUpdate = { [weak self] in self?.search() }
        FaviconCache.shared.onUpdate = { [weak self] in
            self?.iconCache.removeAllObjects()
            self?.search(keepSelection: true)
        }
        fileSearch.onResults = { [weak self] query, files in
            guard let self else { return }
            self.fileResults = (query, files)
            self.search(keepSelection: true)
        }
        contentSearch.onResults = { [weak self] query, files in
            guard let self else { return }
            self.contentResults = (query, files)
            self.search(keepSelection: true)
        }
        extensions.reloadIfNeeded(maxAge: 0)
        search()
        index.refreshIfNeeded()
        FileIndex.shared.start()
        installAIAskHandler()
        QuickLookPreviewer.shared.onMoveSelection = { [weak self] delta in
            guard let self else { return }
            if self.isFileMode {
                self.fileTree.moveSelection(by: delta)
            } else {
                self.grid.moveSelection(delta > 0 ? .down : .up)
            }
        }
        QuickLookPreviewer.shared.onClose = { [weak self] in
            self?.panel.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.prewarmClipboardIfNeeded()
        }
    }

    // MARK: - Show / hide

    func toggle() {
        panel.isVisible && panel.isKeyWindow ? hide() : show()
    }

    /// 主快捷键：切换显示；呼出时记下仍按着的修饰键，开始等待二级键
    func hotKeyPressed() {
        guard !(panel.isVisible && panel.isKeyWindow) else { return hide() }
        show()
        let required = SettingsStore.shared.shortcut.flags.intersection(Self.chordModifierMask)
        chordModifiers = !required.isEmpty && NSEvent.modifierFlags.isSuperset(of: required) ? required : nil
    }

    private static let chordModifierMask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// 支持在独立窗口打开的快捷键目标
    static func supportsDetached(_ targetID: String) -> Bool {
        targetID.hasPrefix("ext:") || targetID == LauncherItem.chatID
    }

    /// 在独立窗口打开；已经有这个功能的独立窗口时切过去。不支持时返回 false
    private func openDetached(_ targetID: String) -> Bool {
        switch item(forID: targetID) {
        case .feature(let feature, _)?:
            if let window = DetachedExtensionWindow.window(forFeature: feature.id) {
                hide()
                window.bringToFront()
                return true
            }
            guard let ext = extensions.owner(of: feature) else { return false }
            UsageStore.recordLaunch(id: feature.id)
            let host = ExtensionHostView(ext: ext, feature: feature, trigger: .keyword, payload: "")
            hide()
            DetachedExtensionWindow.present(
                host,
                at: detachedFrame(),
                onOpenChat: { [weak self] request in
                    self?.show()
                    self?.openChat(request)
                },
                onOpenTranslate: { [weak self] text in
                    self?.show()
                    self?.openTranslate(text: text)
                }
            )
            return true
        case .chat?:
            UsageStore.recordLaunch(id: LauncherItem.chatID)
            hide()
            if let window = DetachedChatWindow.all.last {
                window.bringToFront()
            } else if let chat = ChatView(request: ChatRequest()) {
                DetachedChatWindow.present(chat, at: detachedFrame())
            }
            return true
        default:
            return false
        }
    }

    /// 直接打开的独立窗口放在启动器展开成扩展时的位置
    private func detachedFrame() -> NSRect {
        let height = Layout.extensionHeight
        if let saved = savedTopLeft() {
            return NSRect(x: saved.x, y: saved.y - height, width: Layout.width, height: height)
        }
        let visible = (screenWithMouse() ?? NSScreen.main!).visibleFrame
        let top = visible.minY + visible.height * 0.75
        return NSRect(x: visible.midX - Layout.width / 2, y: top - height, width: Layout.width, height: height)
    }

    /// 用功能快捷键直接进入：AI 对话、扩展功能等（id 同「最近使用」的条目 id）。
    /// 已经停在这个功能里时再按一次就隐藏，和主快捷键一样是开关。
    /// detached 为 true 时在独立窗口打开（只有扩展功能和 AI 对话支持，其余照常在面板里打开）
    func open(targetID: String, detached: Bool = false) {
        chordModifiers = nil
        if detached, openDetached(targetID) { return }
        let isShowingTarget = (targetID == LauncherItem.chatID && chatView != nil)
            || (chatView == nil && activeHost?.featureID == targetID)
        if panel.isVisible, panel.isKeyWindow, isShowingTarget { return hide() }
        guard let item = item(forID: targetID) else { return NSSound.beep() }

        if chatView != nil { closeChat() }
        if activeHost != nil { exitExtension() }
        searchField.stringValue = ""
        if case .feature(let feature, let trigger) = item {
            extensionOpenedDirectly = true
            UsageStore.recordLaunch(id: item.id)
            enterExtension(feature, trigger: trigger)
            if !(panel.isVisible && panel.isKeyWindow) { show(preserveActiveExtension: true) }
            return
        }
        search()
        if !(panel.isVisible && panel.isKeyWindow) { show() }
        activate(item)
    }

    func show(preserveActiveExtension: Bool = false) {
        index.refreshIfNeeded()
        extensions.reloadIfNeeded()
        // 停留在扩展里太久再呼出就回到搜索；聊天不自动关闭，避免丢失对话
        if !preserveActiveExtension, chatView == nil, activeHost != nil, let hiddenAt = lastHiddenAt,
           Date().timeIntervalSince(hiddenAt) > Layout.extensionKeepAlive {
            exitExtension()
        }
        grid.showShortcutHints = false
        updateFrame(anchorToScreen: true)
        let wasHidden = !panel.isVisible
        if wasHidden {
            panel.alphaValue = 0
        }
        panel.makeKeyAndOrderFront(nil)
        if wasHidden {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.11
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
        }
        if let chat = chatView {
            panel.makeFirstResponder(chat.webView)
        } else if let host = activeHost {
            panel.makeFirstResponder(host.webView)
        } else {
            panel.makeFirstResponder(searchField)
            // 保留上次的查询并全选，和 Spotlight 一致
            searchField.currentEditor()?.selectAll(nil)
        }
    }

    func hide() {
        chordModifiers = nil
        dismissActionPanel()
        QuickLookPreviewer.shared.close()
        grid.showShortcutHints = false
        panel.orderOut(nil)
        panel.alphaValue = 1
        lastHiddenAt = Date()
    }

    /// 语言切换：重新加载扩展（名称、关键词随语言变化）并刷新界面文案
    func localeDidChange() {
        if let cached = cachedClipboardHost {
            if activeHost === cached { exitExtension() }
            cached.teardown()
            cachedClipboardHost = nil
        }
        extensions.reload()
        index.invalidate()
        iconCache.removeAllObjects()
        searchField.placeholderString = L10n.t("search.placeholder")
        search()
    }

    /// 扩展启用状态变化后刷新搜索结果
    func refreshResults() {
        if !extensions.enabledFeatures.contains(where: { $0.extensionID == ClipboardHistory.extensionID }),
           let cached = cachedClipboardHost {
            if activeHost === cached { exitExtension() }
            cached.teardown()
            cachedClipboardHost = nil
        }
        search()
    }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: Self.savedPositionKey)
    }

    // MARK: - UI

    private func buildUI() {
        panel.delegate = self
        // 先给面板正确的宽度，子视图按 800 宽布局；否则从 0 宽拉伸时 autoresizing 会把它们推偏
        panel.setFrame(NSRect(x: 0, y: 0, width: Layout.width, height: Layout.searchHeight), display: false)

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        // 用 maskImage 做圆角：layer.cornerRadius + masksToBounds 会让毛玻璃每帧离屏渲染
        effect.maskImage = .roundedMask(radius: Layout.cornerRadius)
        effect.autoresizingMask = [.width, .height]
        panel.contentView = effect

        container.frame = effect.bounds
        container.autoresizingMask = [.width, .height]
        effect.addSubview(container)

        let rim = PanelRimView(cornerRadius: Layout.cornerRadius)
        rim.frame = effect.bounds
        rim.autoresizingMask = [.width, .height]
        effect.addSubview(rim)

        let settings = SettingsStore.shared
        settings.$keepOpen
            .sink { [weak self] pinned in
                self?.isPinned = pinned
                self?.activeHost?.isPinned = pinned
            }
            .store(in: &cancellables)

        let iconSize: CGFloat = 17
        searchIconView.frame = NSRect(x: Layout.horizontalPadding, y: (Layout.searchHeight - iconSize) / 2,
                                      width: iconSize, height: iconSize)
        searchIconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
        searchIconView.contentTintColor = .tertiaryLabelColor
        searchIconView.imageScaling = .scaleProportionallyDown
        container.addSubview(searchIconView)

        let searchX = searchIconView.frame.maxX + 12
        searchField.frame = NSRect(x: searchX, y: (Layout.searchHeight - 28) / 2,
                                   width: Layout.width - Layout.horizontalPadding - searchX, height: 28)
        searchField.autoresizingMask = [.width]
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 19, weight: .regular)
        searchField.placeholderString = L10n.t("search.placeholder")
        searchField.cell?.usesSingleLineMode = true
        searchField.cell?.isScrollable = true
        searchField.delegate = self
        container.addSubview(searchField)

        divider.frame = NSRect(x: 0, y: Layout.searchHeight, width: Layout.width, height: 1)
        divider.autoresizingMask = [.width]
        container.addSubview(divider)

        footerDivider.autoresizingMask = [.width]
        container.addSubview(footerDivider)

        footerBar.autoresizingMask = [.width]
        container.addSubview(footerBar)

        grid.iconProvider = { [weak self] item in self?.icon(for: item) ?? NSImage() }
        grid.onActivate = { [weak self] item in self?.activate(item) }
        grid.onSelectionChange = { [weak self] item in
            guard let self else { return }
            if QuickLookPreviewer.shared.isVisible {
                if case .file(let file)? = item {
                    QuickLookPreviewer.shared.update(url: file.url)
                } else {
                    QuickLookPreviewer.shared.close()
                }
            }
            self.updateFooter(for: item)
        }
        fileTree.onActivate = { [weak self] url in self?.activate(.file(FileItem(url: url))) }
        fileTree.onFilterChange = { [weak self] key in
            self?.fileFilter = key
            self?.search()
        }
        fileTree.onSelectionChange = { [weak self] url in
            guard let self else { return }
            QuickLookPreviewer.shared.update(url: url)
            if self.isFileMode { self.updateFooter(for: nil) }
        }

        // 搜索里 ⌘1–⌘9 直达、⌘C 复制、⌘↩ 访达、⌘K 动作面板、⌘Y 快速预览、⌃N/⌃P 上下；按住 ⌘ 展示序号胶囊；扩展/聊天里按 Esc 返回或关闭
        panel.onFlagsChanged = { [weak self] event in
            guard let self else { return }
            if let chord = self.chordModifiers, !event.modifierFlags.isSuperset(of: chord) {
                self.chordModifiers = nil
            }
            if self.activeHost == nil, self.chatView == nil, self.actionPanel == nil, !self.isFileMode {
                let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
                self.grid.showShortcutHints = mods == .command
            } else {
                self.grid.showShortcutHints = false
            }
        }
        panel.keyDownInterceptor = { [weak self] event in
            guard let self else { return false }
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            // 动作面板打开时优先接管 Esc / ⌃N / ⌃P / ⌘K，其余字符交由动作搜索框处理
            if let actionPanel = self.actionPanel {
                if event.keyCode == UInt16(kVK_Escape), modifiers.isEmpty {
                    self.dismissActionPanel()
                    return true
                }
                if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "k" {
                    self.dismissActionPanel()
                    return true
                }
                if modifiers == .control, let ch = event.charactersIgnoringModifiers?.lowercased() {
                    if ch == "n" { actionPanel.moveSelection(by: 1); return true }
                    if ch == "p" { actionPanel.moveSelection(by: -1); return true }
                }
                return false
            }
            // 二级快捷键：主快捷键的修饰键一直按着，再按设好的键。没设的键照常处理（如 ⌘V 粘贴）
            if let chord = self.chordModifiers, modifiers == chord,
               let key = event.characters(byApplyingModifiers: [])?.lowercased(), !key.isEmpty,
               let target = FeatureShortcuts.shared.target(forChordKey: key) {
                self.open(targetID: target)
                return true
            }
            if self.activeHost == nil, self.chatView == nil {
                // ⌃N / ⌃P：像 Raycast / Emacs 一样上下切换结果，手不离开主键区
                if modifiers == .control, let ch = event.charactersIgnoringModifiers?.lowercased() {
                    if ch == "n" {
                        if self.isFileMode { self.fileTree.moveSelection(by: 1) } else { self.grid.moveSelection(.down) }
                        return true
                    }
                    if ch == "p" {
                        if self.isFileMode { self.fileTree.moveSelection(by: -1) } else { self.grid.moveSelection(.up) }
                        return true
                    }
                }
                // ⌘K：弹出上下文动作菜单
                if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "k" {
                    self.toggleActionPanel()
                    return true
                }
                // ⌘Y：文件搜索或主搜索文件条目呼出 Quick Look 预览
                if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "y",
                   let previewURL = self.isFileMode ? self.fileTree.selectedURL : self.selectedFilePreviewURL {
                    QuickLookPreviewer.shared.toggle(url: previewURL, above: self.panel)
                    return true
                }
                // Quick Look 浮在面板上方时，Esc 先关掉预览
                if event.keyCode == UInt16(kVK_Escape), modifiers.isEmpty, QuickLookPreviewer.shared.isVisible {
                    QuickLookPreviewer.shared.close()
                    return true
                }
                // ⌘1–⌘9：直接触发前 9 个结果
                if modifiers == .command, !self.isFileMode,
                   let ch = event.charactersIgnoringModifiers, ch.count == 1,
                   let num = Int(ch), (1...9).contains(num) {
                    return self.grid.activateItem(at: num - 1)
                }
                // ⌘C：搜索框没有选中文字时，复制当前结果（计算结果/文件路径/网址）
                if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c",
                   (self.searchField.currentEditor()?.selectedRange.length ?? 0) == 0 {
                    let copyText = self.isFileMode ? self.fileTree.selectedURL?.path : self.grid.selectedItem?.copyableText
                    if let copyText, !copyText.isEmpty {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(copyText, forType: .string)
                        self.flashFooter(L10n.language == "zh-Hans" ? "✓ 已复制到剪贴板" : "✓ Copied")
                        return true
                    }
                }
                // 计算结果：⌘↩ 复制并打开系统计算器
                if event.keyCode == UInt16(kVK_Return), modifiers == .command, !self.isFileMode,
                   case .answer(let answer)? = self.grid.selectedItem, let app = answer.companionApp {
                    self.activate(.answer(answer))
                    NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
                    return true
                }
                guard event.keyCode == UInt16(kVK_Return), modifiers == .command,
                      let url = self.isFileMode ? self.fileTree.selectedURL : self.grid.selectedItem?.fileURL else { return false }
                self.hide()
                NSWorkspace.shared.activateFileViewerSelecting([url])
                return true
            }
            guard event.keyCode == UInt16(kVK_Escape), modifiers.isEmpty else { return false }
            if let chat = self.chatView {
                chat.handleEscape { [weak self] in self?.closeChat() }
            } else {
                let closeAfterExit = self.extensionOpenedDirectly
                self.exitExtension()
                if closeAfterExit { self.hide() }
            }
            return true
        }

        scrollView.documentView = grid
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.autoresizingMask = [.width]
        container.addSubview(scrollView)
    }

    /// 根据结果数调整高度，顶边保持不动
    private func updateFrame(anchorToScreen: Bool = false) {
        if isClipboardShelf {
            if frameBeforeClipboardShelf == nil { frameBeforeClipboardShelf = panel.frame }
            let screen = (anchorToScreen ? screenWithMouse() : panel.screen) ?? NSScreen.main
            guard let visible = screen?.visibleFrame else { return }
            setPanelFrame(ClipboardShelfLayout.frame(in: visible))
            return
        }
        let restoredFrame = frameBeforeClipboardShelf
        frameBeforeClipboardShelf = nil
        let height: CGFloat
        if activeHost != nil || chatView != nil {
            height = Layout.extensionHeight
        } else {
            let listHeight = min(gridHeight, isFileMode ? Layout.maxFileListHeight : Layout.maxGridHeight)
            let isEmpty = listHeight == 0
            height = Layout.searchHeight + (isEmpty ? 0 : 1 + listHeight + 1 + Layout.footerHeight)

            divider.isHidden = isEmpty
            scrollView.isHidden = isEmpty
            footerDivider.isHidden = isEmpty
            footerBar.isHidden = isEmpty
            scrollView.frame = NSRect(x: 0, y: Layout.searchHeight + 1, width: Layout.width, height: listHeight)
            if !isEmpty {
                let footerY = Layout.searchHeight + 1 + listHeight
                footerDivider.frame = NSRect(x: 0, y: footerY, width: Layout.width, height: 1)
                footerBar.frame = NSRect(x: 0, y: footerY + 1, width: Layout.width, height: Layout.footerHeight)
            }
        }

        let top: CGFloat
        let x: CGFloat
        if let restoredFrame {
            top = restoredFrame.maxY
            x = restoredFrame.minX
        } else if anchorToScreen || !panel.isVisible, let saved = savedTopLeft() {
            top = saved.y
            x = saved.x
        } else if anchorToScreen || !panel.isVisible {
            let screen = screenWithMouse() ?? NSScreen.main!
            let visible = screen.visibleFrame
            top = visible.minY + visible.height * 0.75
            x = visible.midX - Layout.width / 2
        } else {
            top = panel.frame.maxY
            x = panel.frame.minX
        }
        // 尺寸不变时不动窗口，避免每次按键都重算毛玻璃和阴影
        let frame = NSRect(x: x, y: top - height, width: Layout.width, height: height)
        setPanelFrame(frame)
    }

    private func setPanelFrame(_ frame: NSRect) {
        guard frame != panel.frame else { return }
        let sizeChanged = frame.size != panel.frame.size
        isSettingFrame = true
        panel.setFrame(frame, display: panel.isVisible)
        isSettingFrame = false
        if sizeChanged { panel.invalidateShadow() }
    }

    /// 用户拖过的位置；所在屏幕已断开时忽略
    private func savedTopLeft() -> NSPoint? {
        guard let value = UserDefaults.standard.string(forKey: Self.savedPositionKey) else { return nil }
        let point = NSPointFromString(value)
        let probe = NSPoint(x: point.x + Layout.width / 2, y: point.y - Layout.searchHeight / 2)
        return NSScreen.screens.contains { NSMouseInRect(probe, $0.visibleFrame, false) } ? point : nil
    }

    private func screenWithMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
    }

    // MARK: - Search

    /// keepSelection：同一查询的补充结果（如文件搜索返回）刷新时，保持当前选中项
    private func search(keepSelection: Bool = false) {
        // 在扩展/聊天里时，索引刷新等回调不应改动面板
        guard activeHost == nil, chatView == nil else { return }

        let raw = searchField.stringValue
        if let term = FileQuery.term(in: raw) {
            contentSearch.stop()
            return searchFiles(term, keepSelection: keepSelection)
        }
        setFileMode(false)
        fileSearch.stop()

        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = Array(raw.lowercased().filter { !$0.isWhitespace })
        let sections: [ResultSection]

        let options = SettingsStore.shared
        if query.isEmpty {
            let recents = options.showRecents ? UsageStore.recentIDs(limit: Layout.maxRecents).compactMap(item(forID:)) : []
            sections = [ResultSection(title: L10n.t("section.recent"), detail: nil, items: recents)]
        } else {
            // 输入是关键词（前缀）时按关键词进入；否则若内容规则也命中，按「匹配」进入并带上内容
            let queryString = String(query)
            let builtins = BuiltinExtensions.enabled
            let candidates: [LauncherItem] = index.items.map { .app($0) }
                + extensions.enabledFeatures.map { feature in
                    let trigger: EnterTrigger = !feature.isKeyword(queryString) && feature.matches(text) ? .match : .keyword
                    return .feature(feature, trigger: trigger)
                }
                + builtins.flatMap { $0.items(query: queryString) }
            // 内置扩展的即时结果（如计算器）放在最前，↩ 直接复制
            let answers = builtins.flatMap { ext in
                ext.answers(for: text).map { answer in
                    let appHint = answer.companionApp.map { " · " + $0.hint } ?? ""
                    return ResultSection(title: ext.name, detail: L10n.t("answer.copyHint") + appHint, items: [.answer(answer)], layout: .wide)
                }
            }
            // 网址、像文件名的输入、「关键词 内容」的快捷链接、tr/翻译前缀放在最前，↩ 直接打开。
            // 算式里的 "." 会被当成文件名，有计算结果时不再提示搜索文件
            var pinned = builtins.flatMap { $0.pinnedItems(for: text) }.filter { item in
                if case .searchFiles = item { return answers.isEmpty }
                return true
            }
            if let translateText = Self.translatePrefixText(in: text), translateFeature() != nil {
                pinned.insert(.translate(text: translateText), at: 0)
            }
            let pinnedIDs = Set(pinned.map(\.id))
            let ranked = candidates
                .compactMap { item -> (LauncherItem, Int)? in
                    let score = item.searchKeys.compactMap { FuzzyMatcher.score(query: query, in: $0) }.max()
                    guard let score else { return nil }
                    return (item, score + min(UsageStore.count(for: item.id), 20) * 2)
                }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name.localizedStandardCompare($1.0.name) == .orderedAscending }
                .map(\.0)
                .filter { !pinnedIDs.contains($0.id) }
            let best = Array((pinned + ranked).prefix(Layout.maxResults))

            // 扩展通过 spotcat.search.setItems 提供的内容（如笔记），每个扩展一个分区
            let indexed = ExtensionSearchIndex.shared.search(text, in: extensions.enabledFeatures).map { group in
                ResultSection(title: group.extensionName, detail: nil, items: group.items.map { .indexed($0) }, layout: .list)
            }

            let bestIDs = Set(best.map(\.id))
            // 内置扩展的推荐（问 AI、网页搜索、搜索文件）和网页扩展的内容匹配，按设置里的顺序排列。
            // 输入本身是网址、文件名或快捷链接时不再推荐网页搜索；算式不推荐搜索文件
            let builtinSuggestions = builtins.flatMap { $0.suggestions(for: text) }.filter { item in
                switch item {
                case .webSearch: return pinned.isEmpty
                case .searchFiles: return answers.isEmpty && !bestIDs.contains(item.id)
                default: return !bestIDs.contains(item.id)
                }
            }
            let matched: [LauncherItem] = options.showSuggestions
                ? options.arrangeSuggestions(builtinSuggestions + extensions.enabledFeatures
                    .filter { !bestIDs.contains($0.id) && $0.matches(text) }
                    .map { .feature($0, trigger: .match) })
                : []

            // 常用目录热索引：不输入 file 前缀也能直接看到文件，放在扩展索引之后、匹配推荐之前。
            // 名字没命中时，用同一批目录的正文搜索补上，命中行作为摘要。
            // 算式不搜文件：1+1 这种输入会让正文索引把界面卡住。
            let skipFiles = !answers.isEmpty || Self.looksLikeMath(text)
            let hotFiles = skipFiles ? [] : FileIndex.shared.search(query: text, limit: 5)
            if skipFiles || hotFiles.count >= 5 {
                contentSearch.stop()
            } else {
                contentSearch.search(text)
            }
            let named = Set(hotFiles.map { $0.url.path })
            let contentFiles = contentResults.query == text
                ? contentResults.files.filter { !named.contains($0.url.path) }
                : []
            let files = Array((hotFiles + contentFiles).prefix(5))
            let fileSection = files.isEmpty
                ? nil
                : ResultSection(title: L10n.t("section.files"), detail: nil, items: files.map { .file($0) }, layout: .list)

            sections = answers + [ResultSection(title: L10n.t("section.best"), detail: nil, items: best)] + indexed
                + (fileSection.map { [$0] } ?? [])
                + [ResultSection(title: L10n.t("section.matches"), detail: nil, items: matched)]
        }

        gridHeight = grid.update(sections: sections, width: Layout.width, keepSelection: keepSelection, highlightQuery: query)
        updateFrame()
    }

    /// 1+1、10*3 这类算式。中间态（1+）也算，避免每敲一个符号就去扫文件。
    private static func looksLikeMath(_ text: String) -> Bool {
        let operators = "+-*/×÷^=%"
        guard text.contains(where: \.isNumber), text.contains(where: { operators.contains($0) }) else { return false }
        let allowed = CharacterSet(charactersIn: operators + "().,").union(.decimalDigits).union(.whitespaces)
        return text.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// "file: xxx"：用 Spotlight 搜文件，以目录树列出
    private func searchFiles(_ term: String, keepSelection: Bool) {
        setFileMode(true)
        if PathQuery.isPath(term) {
            return browsePath(term, keepSelection: keepSelection)
        }
        fileSearch.search(term)

        let ready = fileResults.query == term
        let files = ready ? fileResults.files : []
        let message: String?
        if term.isEmpty {
            message = L10n.t("files.hint")
        } else if !ready {
            message = L10n.t("files.searching")
        } else if files.isEmpty {
            message = L10n.t("files.empty")
        } else {
            message = nil
        }

        if term != fileFilterTerm {
            fileFilterTerm = term
            fileFilter = nil
        }
        let groups = FileTree.groups(for: files)
        let snippets = Dictionary(uniqueKeysWithValues: files.compactMap { file in
            file.snippet.map { (file.url.path, $0) }
        })
        if let filter = fileFilter, !groups.contains(where: { $0.key == filter }) { fileFilter = nil }
        let filters = [FileTreeView.Filter(key: nil, label: L10n.t("files.all", files.count))]
            + groups.map { FileTreeView.Filter(key: $0.key, label: "\($0.key) \($0.files.count)") }

        gridHeight = fileTree.update(
            rows: FileTree.rows(for: groups, filter: fileFilter, perGroupLimit: Layout.filesPerGroup, snippets: snippets),
            title: L10n.t("section.files"),
            detail: files.isEmpty ? L10n.t("files.shortcuts") : L10n.t("files.detail", files.count),
            message: message,
            filters: filters,
            selectedFilter: fileFilter,
            width: Layout.width,
            keepSelection: keepSelection
        )
        updateFrame()
    }

    /// "file: ~/Down"：直接列目录，Tab 补全
    private func browsePath(_ term: String, keepSelection: Bool) {
        fileSearch.stop()
        let listing = PathQuery.list(term)
        let message: String? = listing.isMissing ? L10n.t("files.missingDirectory")
            : listing.entries.isEmpty ? L10n.t("files.noEntries") : nil
        gridHeight = fileTree.update(
            rows: FileTree.rows(directory: listing.directory, entries: listing.entries),
            title: L10n.t("section.files"),
            detail: L10n.t("files.pathDetail", listing.entries.count),
            message: message,
            width: Layout.width,
            keepSelection: keepSelection
        )
        updateFrame()
    }

    /// 路径模式下 Tab：把选中条目补全到输入框，文件夹末尾加 / 以便继续浏览
    private func completePath() -> Bool {
        guard let prefix = FileQuery.prefixPart(of: searchField.stringValue),
              let term = FileQuery.term(in: searchField.stringValue), PathQuery.isPath(term),
              let url = fileTree.selectedURL else { return false }
        searchField.stringValue = prefix + PathQuery.display(url)
        search()
        searchField.currentEditor()?.moveToEndOfDocument(nil)
        return true
    }

    private func setFileMode(_ enabled: Bool) {
        guard enabled != isFileMode else { return }
        isFileMode = enabled
        scrollView.documentView = enabled ? fileTree : grid
        updateFooter(for: enabled ? nil : grid.selectedItem)
    }

    private func item(forID id: String) -> LauncherItem? {
        if let item = BuiltinExtensions.enabled.lazy.compactMap({ $0.item(forID: id) }).first { return item }
        if let file = FileItem(id: id) { return .file(file) }
        if id.hasPrefix("ext:") {
            return extensions.feature(id: id).map { .feature($0, trigger: .keyword) }
        }
        return index.items.first { $0.url.path == id }.map { .app($0) }
    }

    // MARK: - Actions

    private func activate(_ item: LauncherItem) {
        // 「搜索文件：xxx」只是切换到文件搜索，即时结果随输入而变，都不计入最近使用
        switch item {
        case .searchFiles, .answer, .indexed: break
        case .windowAction(let id, _, _) where id.hasPrefix("win:") || id.contains("@"): break
        case .tempNote(let id, _, _) where id != TempNotes.newID: break
        default: UsageStore.recordLaunch(id: item.id)
        }
        switch item {
        case .app(let app):
            launch(app)
        case .feature(let feature, let trigger):
            enterExtension(feature, trigger: trigger)
        case .indexed(let ref):
            enterExtension(ref.feature, trigger: .item, payload: ref.item.id)
        case .command(let command):
            run(command)
        case .file(let file):
            hide()
            NSWorkspace.shared.open(file.url)
        case .url(let url):
            hide()
            NSWorkspace.shared.open(url)
        case .quicklink(let link, let query):
            openQuicklink(link, query: query)
        case .webSearch(let link, let query):
            openQuicklink(link, query: query)
        case .searchFiles(let term, _):
            // 补上 file: 前缀，切到文件搜索（面板保持打开）
            searchField.stringValue = FileQuery.defaultPrefix + term
            search()
            searchField.currentEditor()?.moveToEndOfDocument(nil)
        case .answer(let answer):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(answer.copyText, forType: .string)
            hide()
        case .chat(let trigger):
            // 从搜索框带着文字进入时直接提问
            let text = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            openChat(ChatRequest(prompt: trigger == .match ? text : nil, send: trigger == .match && !text.isEmpty))
        case .windowAction(let id, _, _):
            hide()
            _ = WindowLayout.handle(targetID: id)
        case .tempNote(let id, _, _):
            let draft = id == TempNotes.newID ? TempNotesExtension.draft(from: searchField.stringValue) : ""
            hide()
            _ = TempNotes.handle(targetID: id, draft: draft)
        case .ask(let prompt, _):
            let text = (prompt?.isEmpty == false ? prompt! : AIAsk.prompt(from: searchField.stringValue))
            hide()
            AIAsk.ask(AIAsk.Request(prompt: text, send: !text.isEmpty))
        case .systemCommand(let cmd):
            if cmd.keepsLauncherOpen {
                cmd.execute { [weak self] feedback in
                    if let feedback { self?.flashFooter(feedback) }
                }
            } else {
                hide()
                cmd.execute { _ in }
            }
        case .translate(let text):
            openTranslate(text: text)
        }
    }

    private func launch(_ item: AppItem) {
        hide()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: item.url, configuration: config) { _, error in
            if let error { NSLog("%@", "Spotcat: 启动 \(item.name) 失败：\(error)") }
        }
    }

    private func prewarmClipboardIfNeeded() {
        guard cachedClipboardHost == nil,
              let feature = extensions.enabledFeatures.first(where: { $0.extensionID == ClipboardHistory.extensionID }),
              DetachedExtensionWindow.window(forFeature: feature.id) == nil,
              let ext = extensions.owner(of: feature),
              ext.source == .builtin else { return }
        let host = ExtensionHostView(ext: ext, feature: feature, trigger: .keyword, payload: "")
        cachedClipboardHost = host
    }

    /// payload 默认取搜索框内容（匹配进入时去掉首尾空白）
    private func enterExtension(_ feature: ExtensionFeatureRef, trigger: EnterTrigger, payload: String? = nil) {
        guard activeHost == nil, let ext = extensions.owner(of: feature) else { return }
        // 这个功能已经分离成独立窗口：切过去，不在启动器里再开一份
        if let window = DetachedExtensionWindow.window(forFeature: feature.id) {
            hide()
            window.bringToFront()
            return
        }
        dismissActionPanel()
        QuickLookPreviewer.shared.close()
        lastHiddenAt = nil
        let raw = searchField.stringValue
        let payload = payload ?? (trigger == .match ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : raw)

        let isClipboard = ext.source == .builtin && ext.id == ClipboardHistory.extensionID
        let host: ExtensionHostView
        if isClipboard, let cached = cachedClipboardHost {
            host = cached
            host.notifyReenter()
        } else {
            host = ExtensionHostView(ext: ext, feature: feature, trigger: trigger, payload: payload)
            if isClipboard { cachedClipboardHost = host }
        }
        host.onExit = { [weak self] in self?.exitExtension() }
        host.onHide = { [weak self] in self?.hide() }
        host.onOpenChat = { [weak self] request in self?.openChat(request) }
        host.onOpenTranslate = { [weak self] text in self?.openTranslate(text: text) }
        host.onDetach = { [weak self] in self?.detachExtension() }
        host.onPresentationChange = { [weak self, weak host] in
            guard let self, self.activeHost === host else { return }
            self.updateFrame()
        }
        host.isPinned = isPinned
        host.onPin = { SettingsStore.shared.keepOpen = $0 }
        activeHost = host
        setSearchChromeHidden(true)

        updateFrame()
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.makeFirstResponder(host.webView)
    }

    private func exitExtension() {
        guard let host = activeHost else { return }
        extensionOpenedDirectly = false
        if !(host.isReusableClipboard && host === cachedClipboardHost) {
            host.teardown()
        }
        host.removeFromSuperview()
        activeHost = nil
        setSearchChromeHidden(false)

        search()
        panel.makeFirstResponder(searchField)
        searchField.currentEditor()?.selectAll(nil)
    }

    /// 把当前扩展搬到独立窗口，启动器回到搜索并隐藏
    private func detachExtension() {
        guard let host = activeHost, chatView == nil else { return }
        extensionOpenedDirectly = false
        if host === cachedClipboardHost { cachedClipboardHost = nil }
        let frame = panel.frame
        host.removeFromSuperview()
        activeHost = nil
        setSearchChromeHidden(false)
        search()
        hide()
        // 独立窗口里打开聊天：呼出启动器显示聊天
        DetachedExtensionWindow.present(
            host,
            at: frame,
            onOpenChat: { [weak self] request in
                self?.show()
                self?.openChat(request)
            },
            onOpenTranslate: { [weak self] text in
                self?.show()
                self?.openTranslate(text: text)
            }
        )
    }

    private func openQuicklink(_ link: Quicklink, query: String?) {
        guard let url = link.resolvedURL(query: query) else { return NSSound.beep() }
        hide()
        NSWorkspace.shared.open(url)
    }

    private func run(_ command: BuiltinCommand) {
        switch command {
        case .settings:
            (NSApp.delegate as? AppDelegate)?.showSettings()
        case .extensions:
            (NSApp.delegate as? AppDelegate)?.showSettings(tab: .extensions)
        case .searchFiles:
            // 切到文件搜索，等待输入文件名
            searchField.stringValue = FileQuery.defaultPrefix
            search()
            searchField.currentEditor()?.moveToEndOfDocument(nil)
        }
    }

    private func openChat(_ request: ChatRequest) {
        // 直接提问始终单独开窗口，不嵌进搜索面板
        if request.source == "ask" {
            hide()
            return presentDetachedChat(request)
        }
        if request.prompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false,
           request.context.isEmpty, request.title == nil, request.source == nil,
           let window = DetachedChatWindow.all.last {
            hide()
            window.bringToFront()
            return
        }
        guard chatView == nil, let chat = ChatView(request: request) else { return }
        dismissActionPanel()
        QuickLookPreviewer.shared.close()
        chat.onBack = { [weak self] in self?.closeChat() }
        chat.onHide = { [weak self] in self?.hide() }
        chat.onDetach = { [weak self] in self?.detachChat() }
        chatView = chat

        if let host = activeHost {
            host.isHidden = true
        } else {
            setSearchChromeHidden(true)
        }
        updateFrame()
        chat.frame = container.bounds
        chat.autoresizingMask = [.width, .height]
        container.addSubview(chat)
        panel.makeFirstResponder(chat.webView)
    }

    private func detachChat() {
        guard let chat = chatView else { return }
        let frame = panel.frame
        chat.removeFromSuperview()
        chatView = nil
        restoreAfterChat()
        hide()
        DetachedChatWindow.present(chat, at: frame)
    }

    /// 提问入口的实现。换模型或换对话服务时替换 AIAsk.handler，不要改这里的调用方。
    private func installAIAskHandler() {
        AIAsk.handler = { [weak self] request in
            let prompt = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            self?.presentDetachedChat(ChatRequest(
                title: prompt.isEmpty ? nil : String(prompt.prefix(40)),
                source: "ask",
                prompt: prompt.isEmpty ? nil : prompt,
                send: request.send && !prompt.isEmpty
            ))
        }
    }

    private func presentDetachedChat(_ request: ChatRequest) {
        if request.prompt == nil, request.context.isEmpty, request.title == nil,
           let window = DetachedChatWindow.all.last {
            window.bringToFront()
            return
        }
        guard let chat = ChatView(request: request) else { return }
        DetachedChatWindow.present(chat, at: detachedFrame())
    }

    private func closeChat() {
        guard let chat = chatView else { return }
        chat.teardown()
        chat.removeFromSuperview()
        chatView = nil
        restoreAfterChat()
    }

    private func restoreAfterChat() {
        updateFrame()
        if let host = activeHost {
            host.isHidden = false
            panel.makeFirstResponder(host.webView)
        } else {
            setSearchChromeHidden(false)
            search()
            panel.makeFirstResponder(searchField)
            searchField.currentEditor()?.selectAll(nil)
        }
    }

    private func setSearchChromeHidden(_ hidden: Bool) {
        searchIconView.isHidden = hidden
        searchField.isHidden = hidden
        if hidden {
            divider.isHidden = true
            scrollView.isHidden = true
            footerDivider.isHidden = true
            footerBar.isHidden = true
        }
    }

    private func updateFooter(for item: LauncherItem?) {
        footerFlashWork?.cancel()
        let zh = L10n.language == "zh-Hans"
        let actionHint = FooterAction(label: zh ? "动作" : "Actions", keys: ["⌘", "K"], primary: false) { [weak self] in
            self?.toggleActionPanel()
        }
        if isFileMode {
            let left = zh ? "Tab 切换目录/补全 · ⌃N/P 上下" : "Tab Filter/Complete · ⌃N/P Move"
            var actions: [FooterAction] = []
            if fileTree.selectedURL != nil {
                actions.append(FooterAction(label: zh ? "预览" : "Quick Look", keys: ["⌘", "Y"], primary: false))
                actions.append(actionHint)
                actions.append(FooterAction(label: zh ? "打开" : "Open", keys: ["↩"], primary: true))
            }
            footerBar.update(leftText: left, actions: actions)
            return
        }
        let left = zh ? "空格 搜文件 · tr 翻译 · ai 提问 · note 笔记" : "Space Files · tr Translate · ai Ask · note Note"
        guard let item else {
            footerBar.update(leftText: left, actions: [])
            return
        }
        var actions: [FooterAction]
        switch item {
        case .answer(let answer):
            var list = [FooterAction(label: zh ? "复制结果" : "Copy Result", keys: ["↩"], primary: true)]
            if answer.companionApp != nil {
                list.insert(FooterAction(label: zh ? "系统计算器" : "Calculator", keys: ["⌘", "↩"], primary: false), at: 0)
            }
            actions = list
        case .file:
            actions = [
                FooterAction(label: zh ? "预览" : "Quick Look", keys: ["⌘", "Y"], primary: false),
                actionHint,
                FooterAction(label: zh ? "打开" : "Open", keys: ["↩"], primary: true),
            ]
        case .app:
            actions = [
                actionHint,
                FooterAction(label: zh ? "打开" : "Open", keys: ["↩"], primary: true),
            ]
        case .url, .quicklink, .webSearch:
            actions = [
                actionHint,
                FooterAction(label: zh ? "打开链接" : "Open URL", keys: ["↩"], primary: true),
            ]
        case .windowAction(let id, _, _):
            actions = [
                actionHint,
                FooterAction(
                    label: id.hasPrefix("win:") ? (zh ? "切换窗口" : "Switch Window") : (zh ? "调整窗口" : "Resize Window"),
                    keys: ["↩"],
                    primary: true
                ),
            ]
        case .tempNote:
            actions = [
                actionHint,
                FooterAction(label: zh ? "打开笔记" : "Open Note", keys: ["↩"], primary: true),
            ]
        case .ask, .chat:
            actions = [FooterAction(label: zh ? "提问" : "Ask AI", keys: ["↩"], primary: true)]
        case .translate:
            actions = [FooterAction(label: zh ? "前往翻译" : "Translate", keys: ["↩"], primary: true)]
        case .systemCommand(let cmd):
            actions = [FooterAction(label: cmd.requiresConfirm ? (zh ? "执行（需确认）" : "Run (Confirm)") : (zh ? "执行" : "Run"), keys: ["↩"], primary: true)]
        default:
            actions = [actionHint, FooterAction(label: zh ? "打开" : "Open", keys: ["↩"], primary: true)]
        }
        if case .answer = item {
            actions.insert(actionHint, at: max(0, actions.count - 1))
        }
        footerBar.update(leftText: left, actions: actions)
    }

    private func flashFooter(_ message: String) {
        footerFlashWork?.cancel()
        footerBar.flash(message)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.updateFooter(for: self.isFileMode ? nil : self.grid.selectedItem)
        }
        footerFlashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    // MARK: - ⌘K 动作面板、跨功能直达与 Quick Look

    private var selectedFilePreviewURL: URL? {
        guard case .file(let file)? = grid.selectedItem else { return nil }
        return file.url
    }

    private func translateFeature() -> ExtensionFeatureRef? {
        extensions.feature(id: "ext:translate/translate")
            ?? extensions.enabledFeatures.first { $0.extensionID == "translate" }
    }

    private static func translatePrefixText(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        for prefix in ["translate", "翻译", "tr", "fy"] {
            guard lower.hasPrefix(prefix), let next = trimmed.dropFirst(prefix.count).first, next.isWhitespace else { continue }
            let rest = trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            return rest.isEmpty ? nil : rest
        }
        return nil
    }

    private func openTranslate(text: String) {
        guard let feature = translateFeature() else { return NSSound.beep() }
        if let host = activeHost {
            extensionOpenedDirectly = false
            if !(host.isReusableClipboard && host === cachedClipboardHost) {
                host.teardown()
            }
            host.removeFromSuperview()
            activeHost = nil
        }
        setSearchChromeHidden(false)
        enterExtension(feature, trigger: .match, payload: text)
    }

    private func toggleActionPanel() {
        if actionPanel != nil {
            dismissActionPanel()
            return
        }
        let actions = actionsForCurrentSelection()
        guard !actions.isEmpty else { return }
        QuickLookPreviewer.shared.close()
        let overlay = ActionPanelOverlay(actions: actions, footerHeight: Layout.footerHeight)
        overlay.frame = container.bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.onDismiss = { [weak self] in self?.dismissActionPanel() }
        container.addSubview(overlay)
        actionPanel = overlay
        overlay.focusSearch()
    }

    private func dismissActionPanel() {
        guard let overlay = actionPanel else { return }
        overlay.removeFromSuperview()
        actionPanel = nil
        if activeHost == nil && chatView == nil {
            panel.makeFirstResponder(searchField)
        }
    }

    private func actionsForCurrentSelection() -> [LauncherAction] {
        let zh = L10n.language == "zh-Hans"
        if isFileMode {
            guard let url = fileTree.selectedURL else { return [] }
            return fileActions(for: url)
        }
        guard let item = grid.selectedItem else { return [] }
        switch item {
        case .file(let file):
            return fileActions(for: file.url)
        case .app(let app):
            var actions = [
                LauncherAction(id: "open", title: zh ? "打开应用" : "Open Application", symbol: "arrow.up.forward.app", shortcutKeys: ["↩"], destructive: false) { [weak self] in
                    self?.activate(.app(app))
                },
                LauncherAction(id: "finder", title: zh ? "在访达中显示" : "Show in Finder", symbol: "folder", shortcutKeys: ["⌘", "↩"], destructive: false) { [weak self] in
                    self?.hide()
                    NSWorkspace.shared.activateFileViewerSelecting([app.url])
                },
                LauncherAction(id: "copyPath", title: zh ? "复制路径" : "Copy Path", symbol: "doc.on.doc", shortcutKeys: ["⌘", "C"], destructive: false) { [weak self] in
                    self?.copyToPasteboard(app.url.path)
                },
                LauncherAction(id: "copyName", title: zh ? "复制名称" : "Copy Name", symbol: "textformat", shortcutKeys: [], destructive: false) { [weak self] in
                    self?.copyToPasteboard(app.name)
                },
            ]
            let running = NSWorkspace.shared.runningApplications.filter { $0.bundleURL == app.url }
            if let proc = running.first {
                actions.append(LauncherAction(id: "quit", title: zh ? "退出应用" : "Quit Application", symbol: "xmark.circle", shortcutKeys: [], destructive: true) { [weak self] in
                    self?.hide()
                    proc.terminate()
                })
            }
            return actions
        case .url, .quicklink, .webSearch:
            let urlText = item.copyableText ?? ""
            var actions = [
                LauncherAction(id: "open", title: zh ? "在浏览器打开" : "Open URL", symbol: "safari", shortcutKeys: ["↩"], destructive: false) { [weak self] in
                    self?.activate(item)
                },
            ]
            if !urlText.isEmpty {
                actions.append(LauncherAction(id: "copyURL", title: zh ? "复制链接" : "Copy URL", symbol: "link", shortcutKeys: ["⌘", "C"], destructive: false) { [weak self] in
                    self?.copyToPasteboard(urlText)
                })
            }
            return actions
        case .answer(let answer):
            var actions = [
                LauncherAction(id: "copy", title: zh ? "复制结果" : "Copy Result", symbol: "doc.on.doc", shortcutKeys: ["↩"], destructive: false) { [weak self] in
                    self?.activate(.answer(answer))
                },
            ]
            if let companion = answer.companionApp {
                actions.append(LauncherAction(id: "companion", title: companion.hint, symbol: "arrow.up.forward.app", shortcutKeys: ["⌘", "↩"], destructive: false) { [weak self] in
                    self?.activate(.answer(answer))
                    NSWorkspace.shared.openApplication(at: companion.url, configuration: NSWorkspace.OpenConfiguration())
                })
            }
            return actions
        case .tempNote(let id, _, _):
            var actions = [
                LauncherAction(id: "open", title: zh ? "打开笔记" : "Open Note", symbol: "note.text", shortcutKeys: ["↩"], destructive: false) { [weak self] in
                    self?.activate(item)
                },
            ]
            if id.hasPrefix("note:"), id != TempNotes.newID {
                let rawID = String(id.dropFirst("note:".count))
                if let note = TempNoteStore.shared.note(id: rawID), !note.text.isEmpty {
                    actions.append(LauncherAction(id: "copyNote", title: zh ? "复制笔记内容" : "Copy Note Text", symbol: "doc.on.doc", shortcutKeys: [], destructive: false) { [weak self] in
                        self?.copyToPasteboard(note.text)
                    })
                }
            }
            return actions
        default:
            return [
                LauncherAction(id: "open", title: zh ? "打开 / 执行" : "Open / Run", symbol: "return", shortcutKeys: ["↩"], destructive: false) { [weak self] in
                    self?.activate(item)
                },
            ]
        }
    }

    private func fileActions(for url: URL) -> [LauncherAction] {
        let zh = L10n.language == "zh-Hans"
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        let folderURL = isDir.boolValue ? url : url.deletingLastPathComponent()
        return [
            LauncherAction(id: "open", title: zh ? "打开" : "Open", symbol: "arrow.up.forward", shortcutKeys: ["↩"], destructive: false) { [weak self] in
                self?.hide()
                NSWorkspace.shared.open(url)
            },
            LauncherAction(id: "quicklook", title: zh ? "快速预览" : "Quick Look", symbol: "eye", shortcutKeys: ["⌘", "Y"], destructive: false) { [weak self] in
                guard let self else { return }
                QuickLookPreviewer.shared.toggle(url: url, above: self.panel)
            },
            LauncherAction(id: "finder", title: zh ? "在访达中显示" : "Show in Finder", symbol: "folder", shortcutKeys: ["⌘", "↩"], destructive: false) { [weak self] in
                self?.hide()
                NSWorkspace.shared.activateFileViewerSelecting([url])
            },
            LauncherAction(id: "copyPath", title: zh ? "复制完整路径" : "Copy Path", symbol: "doc.on.doc", shortcutKeys: ["⌘", "C"], destructive: false) { [weak self] in
                self?.copyToPasteboard(url.path)
            },
            LauncherAction(id: "copyName", title: zh ? "复制文件名" : "Copy Name", symbol: "textformat", shortcutKeys: [], destructive: false) { [weak self] in
                self?.copyToPasteboard(url.lastPathComponent)
            },
            LauncherAction(id: "terminal", title: zh ? "在终端中打开所在目录" : "Open Folder in Terminal", symbol: "terminal", shortcutKeys: [], destructive: false) { [weak self] in
                self?.hide()
                if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                    NSWorkspace.shared.open([folderURL], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
                }
            },
        ]
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        flashFooter(L10n.language == "zh-Hans" ? "✓ 已复制到剪贴板" : "✓ Copied")
    }

    private func icon(for item: LauncherItem) -> NSImage {
        let key = item.id as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        let image: NSImage
        switch item {
        case .app(let app):
            image = NSWorkspace.shared.icon(forFile: app.url.path)
        case .feature(let feature, _):
            image = extensions.owner(of: feature).map { ExtensionIcon.image(for: $0, feature: feature.feature) } ?? NSImage()
        case .indexed(let ref):
            image = extensions.owner(of: ref.feature).map { ExtensionIcon.image(for: $0, feature: ref.feature.feature) } ?? NSImage()
        case .chat:
            image = ExtensionIcon.symbolTile("bubble.left.and.bubble.right.fill", color: Theme.accentNSColor)
        case .command(let command):
            image = ExtensionIcon.symbolTile(command.icon.symbol, color: command.icon.color)
        case .file(let file):
            image = NSWorkspace.shared.icon(forFile: file.url.path)
        case .url(let url):
            return webIcon(host: url.host)
        case .quicklink(let link, _), .webSearch(let link, _):
            return webIcon(host: link.host)
        case .searchFiles:
            let icon = BuiltinCommand.searchFiles.icon
            image = ExtensionIcon.symbolTile(icon.symbol, color: icon.color)
        case .answer(let answer):
            // 自带图标随结果变化（同一个 id），不缓存
            if let custom = answer.icon { return custom }
            guard let icon = BuiltinExtensions.get(answer.extensionID)?.icon else { return NSImage() }
            image = ExtensionIcon.symbolTile(icon.symbol, color: icon.color)
        case .windowAction(let id, _, _):
            if let appIcon = WindowLayout.appIcon(forWindowID: id) {
                return appIcon
            }
            image = ExtensionIcon.symbolTile(WindowLayoutsExtension.symbolName(for: id), color: .systemBlue)
        case .tempNote:
            let icon = TempNotesExtension().icon
            image = ExtensionIcon.symbolTile(icon.symbol, color: icon.color)
        case .ask:
            let icon = AIAskExtension().icon
            image = ExtensionIcon.symbolTile(icon.symbol, color: icon.color)
        case .systemCommand(let cmd):
            image = ExtensionIcon.symbolTile(cmd.icon.symbol, color: cmd.icon.color)
        case .translate:
            if let feature = translateFeature(), let ext = extensions.owner(of: feature) {
                image = ExtensionIcon.image(for: ext, feature: feature.feature)
            } else {
                image = ExtensionIcon.symbolTile("character.book.closed.fill", color: Theme.accentNSColor)
            }
        }
        iconCache.setObject(image, forKey: key)
        return image
    }

    /// 网站 favicon；还没下载到时先用地球图标（不缓存，下载完成后会刷新）
    private func webIcon(host: String?) -> NSImage {
        if let host, let favicon = FaviconCache.shared.icon(for: host) { return ExtensionIcon.faviconTile(favicon) }
        return ExtensionIcon.symbolTile("globe", color: .systemTeal)
    }
}

// MARK: - NSTextFieldDelegate

extension LauncherController: NSTextFieldDelegate {
    private static let textEditingSelectors: Set<Selector> = [
        #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)),
        #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)),
    ]

    func controlTextDidChange(_ obj: Notification) {
        dismissActionPanel()
        search()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // 输入法组字中的按键（回车上屏、方向键选词等）交给输入法，不触发打开/移动选中
        guard !textView.hasMarkedText() else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)) where isFileMode:
            fileTree.moveSelection(by: 1)
        case #selector(NSResponder.moveUp(_:)) where isFileMode:
            fileTree.moveSelection(by: -1)
        case #selector(NSResponder.insertNewline(_:)) where isFileMode:
            fileTree.activateSelection()
        case #selector(NSResponder.insertTab(_:)) where isFileMode:
            // 路径模式补全；文件搜索时切换目录过滤
            if !completePath() { fileTree.cycleFilter(by: 1) }
        case #selector(NSResponder.insertBacktab(_:)) where isFileMode:
            fileTree.cycleFilter(by: -1)
        // 文件模式下左右键和 Tab 保持编辑输入框（注意 where 只作用于单个 case 模式，所以显式判断）
        case _ where isFileMode && Self.textEditingSelectors.contains(selector):
            return false
        case #selector(NSResponder.moveDown(_:)):
            grid.moveSelection(.down)
        case #selector(NSResponder.moveUp(_:)):
            grid.moveSelection(.up)
        // 左右方向键始终留给搜索框编辑文字；Tab / ⇧Tab 在结果列表里上下移动
        case #selector(NSResponder.insertTab(_:)) where !grid.items.isEmpty:
            grid.moveSelection(.down)
        case #selector(NSResponder.insertBacktab(_:)) where !grid.items.isEmpty:
            grid.moveSelection(.up)
        case #selector(NSResponder.insertNewline(_:)):
            grid.activateSelection()
        case #selector(NSResponder.cancelOperation(_:)):
            if searchField.stringValue.isEmpty {
                hide()
            } else {
                searchField.stringValue = ""
                search()
            }
        default:
            return false
        }
        return true
    }
}

// MARK: - NSWindowDelegate

extension LauncherController: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) {
        guard !isPinned, panel.attachedSheet == nil, !QuickLookPreviewer.shared.isVisible else { return }
        hide()
    }

    func windowDidMove(_ notification: Notification) {
        guard !isSettingFrame, panel.isVisible, !isClipboardShelf else { return }
        let topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        UserDefaults.standard.set(NSStringFromPoint(topLeft), forKey: Self.savedPositionKey)
    }
}
