import AppKit

/// 临时笔记：浮在其他窗口上面的便签，关掉以后还在，从搜索框或快捷键再打开。
/// 空内容关掉时删掉，避免留一堆空窗口。
enum TempNotes {
    static let newID = "note:new"

    static func recognizes(_ targetID: String) -> Bool {
        targetID == newID || targetID.hasPrefix("note:")
    }

    /// 认识 note:* 就打开并返回 true。已经打开的那一条直接拉到前面。
    /// 搜索里选「新建」仍然总是新建。快捷键没有草稿时打开最近一条，不再叠一个空窗口。
    static func handle(targetID: String, draft: String = "", fromShortcut: Bool = false) -> Bool {
        guard recognizes(targetID) else { return false }
        let open: () -> Void = {
            if targetID == newID {
                if fromShortcut, draft.isEmpty {
                    showLatest()
                } else {
                    openNew(draft: draft)
                }
            } else {
                showExisting(id: String(targetID.dropFirst("note:".count)))
            }
        }
        if Thread.isMainThread {
            open()
        } else {
            DispatchQueue.main.async(execute: open)
        }
        return true
    }

    static func openNew(draft: String) {
        let note = TempNoteStore.shared.create(text: draft)
        show(note)
    }

    static func showExisting(id: String) {
        guard let note = TempNoteStore.shared.note(id: id) else { return NSSound.beep() }
        show(note)
    }

    /// 快捷键直接打开笔记，不先弹出列表。
    /// 一天内改过、而且有内容的，打开最近那条。更早的忽略。都没有就开一条空的。
    private static func showLatest() {
        let notes = TempNoteStore.shared.notes
        let cutoff = Date().addingTimeInterval(-86_400)
        let recent = notes.first { note in
            note.updated >= cutoff && !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if let recent {
            show(recent)
        } else if let blank = notes.first(where: { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            show(blank)
        } else {
            openNew(draft: "")
        }
    }

    /// browse 为 true 时直接打开笔记列表，不用再靠搜索词去翻旧笔记
    private static func show(_ note: TempNote, browse: Bool = false) {
        let window = TempNoteWindow.opened[note.id] ?? TempNoteWindow.opened.values.first
        if let window {
            window.bringToFront()
            if window.noteID != note.id {
                window.showNote(note, keepBrowser: browse)
            } else if !browse {
                window.hideBrowser()
            }
            if browse { window.presentBrowser() }
            return
        }
        let created = TempNoteWindow(note: note)
        created.bringToFront()
        if browse { created.presentBrowser() }
    }
}

struct TempNote: Codable, Equatable, Identifiable {
    var id: String
    var text: String
    var updated: Date
    var originX: Double?
    var originY: Double?
    var width: Double?
    var height: Double?
    /// 旧文件里没有这个字段，读出来按未置顶
    var pinned: Bool = false

    var title: String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[#>*`\\-\\s]+", with: "", options: .regularExpression)
        if trimmed.isEmpty { return "Untitled" }
        return String(trimmed.prefix(80))
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, updated, originX, originY, width, height, pinned
    }

    init(id: String, text: String, updated: Date, originX: Double? = nil, originY: Double? = nil, width: Double? = nil, height: Double? = nil, pinned: Bool = false) {
        self.id = id
        self.text = text
        self.updated = updated
        self.originX = originX
        self.originY = originY
        self.width = width
        self.height = height
        self.pinned = pinned
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        updated = try container.decode(Date.self, forKey: .updated)
        originX = try container.decodeIfPresent(Double.self, forKey: .originX)
        originY = try container.decodeIfPresent(Double.self, forKey: .originY)
        width = try container.decodeIfPresent(Double.self, forKey: .width)
        height = try container.decodeIfPresent(Double.self, forKey: .height)
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
    }
}

/// 只在主线程读写。文件在 Application Support 里，开发版和正式版各存各的。
final class TempNoteStore {
    static let shared = TempNoteStore()
    private(set) var notes: [TempNote] = []
    private static let maxNotes = 100

    private var fileURL: URL {
        AppEnvironment.dataDirectory.appendingPathComponent("temp-notes.json")
    }

    private init() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([TempNote].self, from: data) else { return }
        notes = decoded
    }

    func note(id: String) -> TempNote? {
        notes.first { $0.id == id }
    }

    func create(text: String) -> TempNote {
        let note = TempNote(id: UUID().uuidString, text: text, updated: Date())
        notes.insert(note, at: 0)
        trim()
        save()
        return note
    }

    func update(_ note: TempNote) {
        guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return }
        notes.remove(at: index)
        var note = note
        note.updated = Date()
        notes.insert(note, at: 0)
        save()
    }

    func delete(id: String) {
        notes.removeAll { $0.id == id }
        save()
    }

    func setPinned(_ pinned: Bool, id: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].pinned = pinned
        save()
    }

    /// 置顶在前，其余按最近改过排序。query 比标题和正文。
    func browseNotes(matching query: String) -> [TempNote] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return notes.filter { note in
            needle.isEmpty || note.title.lowercased().contains(needle) || note.text.lowercased().contains(needle)
        }.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned && !rhs.pinned }
            return lhs.updated > rhs.updated
        }
    }

    private func trim() {
        if notes.count > Self.maxNotes { notes.removeLast(notes.count - Self.maxNotes) }
    }

    private func save() {
        let url = fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(notes) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

final class TempNoteWindow: NSWindow, NSWindowDelegate, NSTextViewDelegate {
    static var opened: [String: TempNoteWindow] = [:]

    private(set) var noteID: String
    private let textView: NoteTextView
    private let editorScroll = NoteScrollView()
    private let previewView: NotePreviewTextView
    private let previewScroll = NoteScrollView()
    private let bottomRule = NSView()
    private let headerRule = NSView()
    private var toolbarBar: NSStackView!
    private let headerBar = NSView()
    private let headerTitleLabel = NSTextField(labelWithString: "")
    private var notesButton: NotePillButton!
    private var previewButton: NotePillButton!
    private var newButton: NotePillButton!
    private var isPreviewMode = false
    private var note: TempNote
    private var saveWork: DispatchWorkItem?
    private var browser: NoteBrowserView?
    private var browserBackdrop: NSView?
    private var editor: NSView?
    private var resignClose: DispatchWorkItem?

    init(note: TempNote) {
        self.note = note
        noteID = note.id
        textView = NoteTextView.make()
        previewView = NotePreviewTextView.make()
        super.init(
            contentRect: Self.initialFrame(for: note),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        backgroundColor = NotePalette.current().paper
        level = .floating
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        minSize = NSSize(width: 360, height: 280)
        delegate = self

        let background = NotePaperView()
        contentView = background

        // 顶部栏：左侧显眼的「笔记 · N」列表入口，中间标题，右侧「预览/编辑」与「新建」按钮
        headerBar.wantsLayer = true
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(headerBar)

        notesButton = NotePillButton(
            symbol: "list.bullet",
            title: "笔记",
            tip: "浏览全部笔记 (⌘P)",
            target: self,
            action: #selector(toggleBrowser)
        )
        previewButton = NotePillButton(
            symbol: "eye",
            title: "预览",
            tip: "切换 Markdown 预览/编辑 (⌘E)",
            target: self,
            action: #selector(togglePreviewAction)
        )
        let newButton = NotePillButton(
            symbol: "square.and.pencil",
            title: "新建",
            tip: "新建临时笔记 (⌘N)",
            target: self,
            action: #selector(newNoteAction)
        )
        self.newButton = newButton
        headerTitleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        headerTitleLabel.alignment = .center
        headerTitleLabel.lineBreakMode = .byTruncatingTail
        headerTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        headerTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        headerRule.wantsLayer = true
        headerRule.translatesAutoresizingMaskIntoConstraints = false

        headerBar.addSubview(notesButton)
        headerBar.addSubview(headerTitleLabel)
        headerBar.addSubview(previewButton)
        headerBar.addSubview(newButton)
        headerBar.addSubview(headerRule)

        // 先写入带颜色的正文，再挂 delegate，避免打开窗口时多存一次
        textView.show(note.text)

        editorScroll.borderType = .noBorder
        editorScroll.drawsBackground = true
        editorScroll.hasVerticalScroller = true
        editorScroll.scrollerStyle = .overlay
        editorScroll.autohidesScrollers = true
        editorScroll.documentView = textView
        editorScroll.contentView.drawsBackground = true
        textView.delegate = self

        previewScroll.borderType = .noBorder
        previewScroll.drawsBackground = true
        previewScroll.hasVerticalScroller = true
        previewScroll.scrollerStyle = .overlay
        previewScroll.autohidesScrollers = true
        previewScroll.documentView = previewView
        previewScroll.contentView.drawsBackground = true
        previewScroll.isHidden = true

        bottomRule.wantsLayer = true
        bottomRule.translatesAutoresizingMaskIntoConstraints = false

        let bar = Self.toolbar(target: self)
        bar.wantsLayer = true
        toolbarBar = bar

        let stack = NSStackView(views: [editorScroll, previewScroll, bottomRule, bar])
        editor = stack
        stack.orientation = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            headerBar.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            headerBar.topAnchor.constraint(equalTo: background.topAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 38),

            notesButton.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 74),
            notesButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            notesButton.heightAnchor.constraint(equalToConstant: 24),

            newButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -12),
            newButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            newButton.heightAnchor.constraint(equalToConstant: 24),

            previewButton.trailingAnchor.constraint(equalTo: newButton.leadingAnchor, constant: -6),
            previewButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            previewButton.heightAnchor.constraint(equalToConstant: 24),

            headerTitleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: notesButton.trailingAnchor, constant: 8),
            headerTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: previewButton.leadingAnchor, constant: -8),
            headerTitleLabel.centerXAnchor.constraint(equalTo: headerBar.centerXAnchor),
            headerTitleLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            headerRule.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor),
            headerRule.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor),
            headerRule.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerRule.heightAnchor.constraint(equalToConstant: 1),

            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            bottomRule.heightAnchor.constraint(equalToConstant: 1),
            bar.heightAnchor.constraint(equalToConstant: 36),
        ])

        updateHeader()
        applyTheme()
        background.onAppearanceChange = { [weak self] in self?.applyTheme() }
        Self.opened[noteID] = self
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidResignKey(_:)), name: NSWindow.didResignKeyNotification, object: self)
    }

    private func applyTheme() {
        let palette = NotePalette.current(for: effectiveAppearance)
        backgroundColor = palette.paper
        headerBar.layer?.backgroundColor = palette.barBg.cgColor
        headerRule.layer?.backgroundColor = palette.hairline.cgColor
        headerTitleLabel.textColor = palette.secondaryInk
        bottomRule.layer?.backgroundColor = palette.hairline.cgColor
        toolbarBar?.layer?.backgroundColor = palette.barBg.cgColor
        editorScroll.backgroundColor = palette.paper
        editorScroll.contentView.backgroundColor = palette.paper
        previewScroll.backgroundColor = palette.paper
        previewScroll.contentView.backgroundColor = palette.paper
        for view in toolbarBar?.arrangedSubviews ?? [] {
            (view as? NoteToolbarButton)?.applyTheme(palette)
        }
        notesButton?.applyTheme(palette)
        previewButton?.applyTheme(palette)
        newButton?.applyTheme(palette)
        browser?.applyTheme(palette)
    }

    /// Esc 关掉便签。列表开着时先收起列表。空内容会在关闭时删掉。
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            if browser != nil {
                hideBrowser()
            } else {
                close()
            }
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if browser != nil {
            hideBrowser()
        } else {
            close()
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        switch key {
        case "n":
            createNewNote()
            return true
        case "e":
            togglePreviewAction()
            return true
        case "p", "o":
            toggleBrowser()
            return true
        case "w":
            close()
            return true
        case "b" where browser == nil && !isPreviewMode:
            apply("b")
            return true
        case "i" where browser == nil && !isPreviewMode:
            apply("i")
            return true
        case "k" where browser == nil && !isPreviewMode:
            apply("link")
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }

    /// 在当前窗口新建一条空笔记（已有空笔记则复用），收起列表浮层并聚焦正文
    func createNewNote() {
        writeBack()
        setPreviewMode(false)
        let next = TempNoteStore.shared.notes.first(where: {
            $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) ?? TempNoteStore.shared.create(text: "")
        showNote(next, keepBrowser: false)
    }

    @objc private func newNoteAction() {
        createNewNote()
    }

    @objc private func togglePreviewAction() {
        if browser != nil { hideBrowser() }
        setPreviewMode(!isPreviewMode)
    }

    private func setPreviewMode(_ preview: Bool) {
        isPreviewMode = preview
        editorScroll.isHidden = preview
        previewScroll.isHidden = !preview
        bottomRule.isHidden = preview
        toolbarBar.isHidden = preview
        if preview {
            previewView.show(markdown: textView.string)
            if browser == nil { makeFirstResponder(previewView) }
        } else if browser == nil {
            makeFirstResponder(textView)
        }
        updateHeader()
    }

    private func updateHeader() {
        let displayTitle = note.title == "临时笔记" ? "Untitled" : note.title
        title = displayTitle
        headerTitleLabel.stringValue = displayTitle
        let count = TempNoteStore.shared.notes.count
        notesButton.update(title: "笔记 · \(count)", active: browser != nil)
        previewButton.update(
            symbol: isPreviewMode ? "pencil" : "eye",
            title: isPreviewMode ? "编辑" : "预览",
            active: isPreviewMode
        )
    }

    @objc private func format(_ sender: NSButton) {
        guard let kind = sender.identifier?.rawValue else { return }
        if isPreviewMode { setPreviewMode(false) }
        apply(kind)
    }

    /// 有选区就包住选区；没有就在光标处插入一对标记，并把光标放进去
    private func apply(_ kind: String) {
        let selected = textView.selectedRange()
        let text = textView.string as NSString
        let original = selected.length > 0 ? text.substring(with: selected) : ""
        let (wrapped, cursor) = Self.wrap(original, kind: kind)
        textView.insertText(wrapped, replacementRange: selected)
        if original.isEmpty {
            let start = textView.selectedRange().location - wrapped.count + cursor
            textView.setSelectedRange(NSRange(location: start, length: 0))
        }
        textView.applyMarkdownIfReady()
    }

    private static func wrap(_ text: String, kind: String) -> (String, Int) {
        switch kind {
        case "h":
            let body = text.isEmpty ? "" : text
            return ("## " + body, 3)
        case "b": return ("**\(text)**", 2)
        case "i": return ("*\(text)*", 1)
        case "s": return ("~~\(text)~~", 2)
        case "u": return ("<u>\(text)</u>", 3)
        case "code": return ("`\(text)`", 1)
        case "link": return ("[\(text.isEmpty ? "text" : text)](url)", text.isEmpty ? 1 : text.count + 3)
        case "ul": return prefix(text, "- ")
        case "ol": return prefix(text, "1. ")
        case "task": return prefix(text, "- [ ] ")
        case "quote": return prefix(text, "> ")
        default: return (text, 0)
        }
    }

    private static func prefix(_ text: String, _ mark: String) -> (String, Int) {
        if text.isEmpty { return (mark, mark.count) }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { mark + $0 }
        return (lines.joined(separator: "\n"), mark.count)
    }

    private static func toolbar(target: TempNoteWindow) -> NSStackView {
        let specs: [(String, String, String)] = [
            ("h", "H", "标题"),
            ("b", "B", "粗体"),
            ("i", "I", "斜体"),
            ("s", "S", "删除线"),
            ("u", "U", "下划线"),
            ("code", "</>", "代码"),
            ("link", "链接", "链接"),
            ("ul", "•", "无序列表"),
            ("ol", "1.", "有序列表"),
            ("task", "☑", "待办"),
            ("quote", "”", "引用"),
        ]
        let buttons = specs.map { id, title, tip -> NoteToolbarButton in
            NoteToolbarButton(id: id, title: title, tip: tip, target: target, action: #selector(format(_:)))
        }
        let stack = NSStackView(views: buttons)
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.distribution = NSStackView.Distribution.fillEqually
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        return stack
    }

    func bringToFront() {
        if isMiniaturized { deminiaturize(nil) }
        if #available(macOS 14.0, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
        makeKeyAndOrderFront(nil)
        makeFirstResponder(isPreviewMode ? previewView : textView)
    }

    func textDidChange(_ notification: Notification) {
        note.text = textView.string
        textView.applyMarkdownIfReady()
        updateHeader()
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.persist() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        browser?.reload()
    }

    func windowDidMove(_ notification: Notification) { rememberFrame() }
    func windowDidEndLiveResize(_ notification: Notification) { rememberFrame() }

    /// 点到别的窗口就收起。先把正文写回去，空笔记不留。
    /// 焦点还在自己的搜索框或列表里时不算离开。
    @objc func windowDidResignKey(_ notification: Notification) {
        resignClose?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isKeyWindow else { return }
            self.close()
        }
        resignClose = work
        DispatchQueue.main.async(execute: work)
    }

    func windowWillClose(_ notification: Notification) {
        saveWork?.cancel()
        resignClose?.cancel()
        writeBack()
        Self.opened[noteID] = nil
    }

    /// 在同一个窗口里换一条笔记，窗口位置不变
    func showNote(_ next: TempNote, keepBrowser: Bool) {
        writeBack()
        if noteID != next.id { Self.opened[noteID] = nil }
        note = next
        noteID = next.id
        Self.opened[noteID] = self
        textView.show(next.text)
        if isPreviewMode {
            previewView.show(markdown: next.text)
        }
        updateHeader()
        if keepBrowser {
            browser?.reload()
        } else {
            hideBrowser()
        }
    }

    func presentBrowser() {
        showBrowser()
    }

    @objc private func toggleBrowser() {
        if browser != nil {
            hideBrowser()
        } else {
            showBrowser()
        }
    }

    /// 列表是浮在笔记上的卡片。点一条就收起，只留下那条笔记。
    private func showBrowser() {
        guard browser == nil, let parent = contentView else { return }
        let backdrop = NoteDismissView()
        backdrop.onClick = { [weak self] in self?.hideBrowser() }
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(backdrop)
        let panel = NoteBrowserView(window: self)
        panel.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(panel)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            backdrop.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
            panel.centerXAnchor.constraint(equalTo: parent.centerXAnchor),
            panel.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 8),
            panel.widthAnchor.constraint(equalTo: parent.widthAnchor, constant: -28),
            panel.heightAnchor.constraint(lessThanOrEqualTo: parent.heightAnchor, constant: -60),
        ])
        browserBackdrop = backdrop
        browser = panel
        textView.isCursorBlocked = true
        textView.isEditable = false
        textView.isSelectable = false
        previewView.isCursorBlocked = true
        previewView.isSelectable = false
        editorScroll.documentCursor = .arrow
        previewScroll.documentCursor = .arrow
        invalidateCursorRects(for: editorScroll)
        invalidateCursorRects(for: previewScroll)
        invalidateCursorRects(for: textView)
        invalidateCursorRects(for: previewView)
        NSCursor.arrow.set()
        updateHeader()
        panel.reload()
        makeFirstResponder(panel.searchField)
    }

    func hideBrowser() {
        browser?.removeFromSuperview()
        browserBackdrop?.removeFromSuperview()
        browser = nil
        browserBackdrop = nil
        textView.isCursorBlocked = false
        textView.isEditable = true
        textView.isSelectable = true
        previewView.isCursorBlocked = false
        previewView.isSelectable = true
        editorScroll.documentCursor = .iBeam
        previewScroll.documentCursor = .arrow
        invalidateCursorRects(for: editorScroll)
        invalidateCursorRects(for: previewScroll)
        invalidateCursorRects(for: textView)
        invalidateCursorRects(for: previewView)
        editor?.isHidden = false
        updateHeader()
        makeFirstResponder(isPreviewMode ? previewView : textView)
    }

    func pinCurrent(_ pinned: Bool) {
        note.pinned = pinned
        TempNoteStore.shared.setPinned(pinned, id: noteID)
        browser?.reload()
    }

    func deleteCurrent() {
        let removing = noteID
        TempNoteStore.shared.delete(id: removing)
        Self.opened[removing] = nil
        let remaining = TempNoteStore.shared.browseNotes(matching: "")
        if let next = remaining.first {
            note = next
            noteID = next.id
            Self.opened[noteID] = self
            textView.show(next.text)
            if isPreviewMode {
                previewView.show(markdown: next.text)
            }
            updateHeader()
            browser?.reload()
        } else {
            close()
        }
    }

    private func persist() {
        note.text = textView.string
        rememberFrame()
        TempNoteStore.shared.update(note)
    }

    /// 离开窗口前立刻落盘。空白的删掉，有字的留下。
    private func writeBack() {
        note.text = textView.string
        rememberFrame()
        let text = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            TempNoteStore.shared.delete(id: noteID)
        } else {
            TempNoteStore.shared.update(note)
        }
    }

    private func rememberFrame() {
        note.originX = frame.origin.x
        note.originY = frame.origin.y
        note.width = frame.width
        note.height = frame.height
    }

    private static func initialFrame(for note: TempNote) -> NSRect {
        if let x = note.originX, let y = note.originY, let width = note.width, let height = note.height {
            return NSRect(x: x, y: y, width: width, height: height)
        }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let size = NSSize(width: 480, height: 380)
        let origin = NSPoint(
            x: visible.midX - size.width / 2 + CGFloat(Self.opened.count) * 24,
            y: visible.maxY - size.height - 80 - CGFloat(Self.opened.count) * 24
        )
        return NSRect(origin: origin, size: size)
    }
}

/// 浮在笔记上的卡片。点外面或选中一条就收起。
final class NoteBrowserView: NSView, NSTextFieldDelegate {
    let searchField = NSTextField()
    private weak var owner: TempNoteWindow?
    private let list = NoteListView()
    private let scroll = NSScrollView()
    private let rule = NSView()
    private let heading = NSTextField(labelWithString: "笔记")
    private let newButton: NSButton
    private var heightConstraint: NSLayoutConstraint?
    private let when = RelativeDateTimeFormatter()
    private var displayedNotes: [TempNote] = []
    private var rowViews: [NoteBrowserRow] = []
    private var selectedIndex: Int = 0

    init(window owner: TempNoteWindow) {
        self.owner = owner
        self.newButton = NSButton(title: "+ 新建", target: nil, action: nil)
        super.init(frame: .zero)
        let palette = NotePalette.current(for: owner.effectiveAppearance)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.masksToBounds = false
        let cardShadow = NSShadow()
        cardShadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
        cardShadow.shadowOffset = NSSize(width: 0, height: -8)
        cardShadow.shadowBlurRadius = 24
        shadow = cardShadow

        searchField.placeholderString = "搜索笔记… (↑↓ 选择 · ↩ 打开 · ⌘N 新建)"
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 13.5)
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        rule.wantsLayer = true
        rule.translatesAutoresizingMaskIntoConstraints = false

        heading.font = .systemFont(ofSize: 11.5, weight: .semibold)
        heading.translatesAutoresizingMaskIntoConstraints = false

        newButton.target = self
        newButton.action = #selector(newNote)
        newButton.isBordered = false
        newButton.font = .systemFont(ofSize: 12, weight: .medium)
        newButton.toolTip = "新建临时笔记 (⌘N)"
        newButton.translatesAutoresizingMaskIntoConstraints = false

        scroll.drawsBackground = true
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentCursor = .arrow
        scroll.documentView = list
        scroll.translatesAutoresizingMaskIntoConstraints = false

        addSubview(searchField)
        addSubview(rule)
        addSubview(heading)
        addSubview(newButton)
        addSubview(scroll)
        let height = heightAnchor.constraint(equalToConstant: 220)
        height.priority = NSLayoutConstraint.Priority(999)
        heightConstraint = height
        NSLayoutConstraint.activate([
            height,
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            searchField.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            searchField.heightAnchor.constraint(equalToConstant: 24),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            rule.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            rule.heightAnchor.constraint(equalToConstant: 1),
            heading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            heading.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: 10),
            newButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            newButton.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 4),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        applyTheme(palette)
    }

    func applyTheme(_ palette: NotePalette) {
        layer?.backgroundColor = palette.cardBg.cgColor
        layer?.borderColor = palette.cardBorder.cgColor
        searchField.textColor = palette.ink
        rule.layer?.backgroundColor = palette.hairline.cgColor
        heading.textColor = palette.muted
        newButton.contentTintColor = palette.accent
        scroll.backgroundColor = palette.cardBg
        scroll.contentView.backgroundColor = palette.cardBg
        for row in rowViews {
            row.applyTheme(palette)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func layout() {
        super.layout()
        let width = scroll.contentView.bounds.width
        guard width > 1 else { return }
        var y: CGFloat = 0
        for row in list.subviews {
            row.frame = NSRect(x: 0, y: y, width: width, height: 50)
            window?.invalidateCursorRects(for: row)
            y += 52
        }
        list.frame = NSRect(x: 0, y: 0, width: width, height: max(y, 1))
        window?.invalidateCursorRects(for: self)
    }

    required init?(coder: NSCoder) { fatalError("NoteBrowserView is created in code") }

    func reload() {
        let notes = TempNoteStore.shared.browseNotes(matching: searchField.stringValue)
        displayedNotes = notes
        rowViews = []
        list.subviews.forEach { $0.removeFromSuperview() }
        if !notes.indices.contains(selectedIndex) {
            selectedIndex = notes.firstIndex(where: { $0.id == owner?.noteID }) ?? 0
        }
        for (idx, note) in notes.enumerated() {
            let row = NoteBrowserRow()
            let current = owner?.noteID == note.id
            row.configure(note, current: current, selected: idx == selectedIndex, when: when)
            row.onOpen = { [weak self] in
                self?.owner?.showNote(note, keepBrowser: false)
            }
            row.onPin = { [weak self] in
                TempNoteStore.shared.setPinned(!note.pinned, id: note.id)
                if self?.owner?.noteID == note.id { self?.owner?.pinCurrent(!note.pinned) }
                else { self?.reload() }
            }
            row.onDelete = { [weak self] in
                if self?.owner?.noteID == note.id {
                    self?.owner?.deleteCurrent()
                } else {
                    TempNoteStore.shared.delete(id: note.id)
                    self?.reload()
                }
            }
            list.addSubview(row)
            rowViews.append(row)
        }
        let rows = CGFloat(max(notes.count, 1)) * 52
        heightConstraint?.constant = min(96 + rows, 420)
        needsLayout = true
    }

    private func moveSelection(by delta: Int) {
        guard !displayedNotes.isEmpty else { return }
        let next = max(0, min(displayedNotes.count - 1, selectedIndex + delta))
        guard next != selectedIndex else { return }
        if rowViews.indices.contains(selectedIndex) { rowViews[selectedIndex].setKeyboardSelected(false) }
        selectedIndex = next
        if rowViews.indices.contains(selectedIndex) {
            rowViews[selectedIndex].setKeyboardSelected(true)
            rowViews[selectedIndex].scrollToVisible(rowViews[selectedIndex].bounds)
        }
    }

    @objc private func newNote() {
        owner?.createNewNote()
    }

    func controlTextDidChange(_ notification: Notification) {
        selectedIndex = 0
        reload()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if displayedNotes.indices.contains(selectedIndex) {
                owner?.showNote(displayedNotes[selectedIndex], keepBrowser: false)
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            owner?.hideBrowser()
            return true
        default:
            return false
        }
    }
}

private final class NoteBrowserRow: NSView {
    var onOpen: (() -> Void)?
    var onPin: (() -> Void)?
    var onDelete: (() -> Void)?
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let pinButton = NSButton()
    private let deleteButton = NSButton()
        var currentNote: TempNote?
        var current = false
        var keyboardSelected = false
        var hovering = false
        var palette = NotePalette.current()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.cornerRadius = 8
            titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
            titleLabel.lineBreakMode = .byTruncatingTail
            detailLabel.font = .systemFont(ofSize: 11)
            detailLabel.lineBreakMode = .byTruncatingTail
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3
            pinButton.isBordered = false
            pinButton.target = self
            pinButton.action = #selector(pin)
            deleteButton.isBordered = false
            deleteButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "删除")
            deleteButton.toolTip = "删除"
            deleteButton.target = self
            deleteButton.action = #selector(remove)
            for view in [titleLabel, detailLabel, dot, pinButton, deleteButton] {
                view.translatesAutoresizingMaskIntoConstraints = false
                addSubview(view)
            }
            NSLayoutConstraint.activate([
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: pinButton.leadingAnchor, constant: -8),
                titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 7),
                dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                dot.centerYAnchor.constraint(equalTo: detailLabel.centerYAnchor),
                dot.widthAnchor.constraint(equalToConstant: 6),
                dot.heightAnchor.constraint(equalToConstant: 6),
                detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
                detailLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
                detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
                deleteButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                deleteButton.centerYAnchor.constraint(equalTo: centerYAnchor),
                deleteButton.widthAnchor.constraint(equalToConstant: 22),
                pinButton.trailingAnchor.constraint(equalTo: deleteButton.leadingAnchor, constant: -2),
                pinButton.centerYAnchor.constraint(equalTo: centerYAnchor),
                pinButton.widthAnchor.constraint(equalToConstant: 22),
            ])
        }

        required init?(coder: NSCoder) { fatalError("NoteBrowserRow is created in code") }

        func configure(_ note: TempNote, current: Bool, selected: Bool = false, when formatter: RelativeDateTimeFormatter) {
            self.currentNote = note
            self.current = current
            self.keyboardSelected = selected
            palette = NotePalette.current(for: window?.effectiveAppearance)
            titleLabel.stringValue = note.title
            let count = "\(note.text.count) 字"
            let detail = NSMutableAttributedString()
            if current {
                detail.append(NSAttributedString(string: "● ", attributes: [
                    .foregroundColor: palette.accent,
                    .font: NSFont.systemFont(ofSize: 8),
                ]))
                detail.append(NSAttributedString(string: "当前 · \(count)", attributes: [
                    .foregroundColor: palette.secondaryInk,
                    .font: NSFont.systemFont(ofSize: 11),
                ]))
                dot.isHidden = true
            } else {
                let opened = formatter.localizedString(for: note.updated, relativeTo: Date())
                detail.append(NSAttributedString(string: "\(opened) · \(count)", attributes: [
                    .foregroundColor: palette.secondaryInk,
                    .font: NSFont.systemFont(ofSize: 11),
                ]))
                dot.isHidden = true
            }
            detailLabel.attributedStringValue = detail
            let symbol = note.pinned ? "pin.fill" : "pin"
            pinButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: note.pinned ? "取消置顶" : "置顶")
            pinButton.toolTip = note.pinned ? "取消置顶" : "置顶"
            applyTheme(palette)
        }

        func applyTheme(_ palette: NotePalette) {
            self.palette = palette
            titleLabel.textColor = palette.ink
            dot.layer?.backgroundColor = palette.accent.cgColor
            deleteButton.contentTintColor = palette.secondaryInk
            pinButton.contentTintColor = (currentNote?.pinned == true) ? palette.accent : palette.secondaryInk
            applyChrome()
        }

    override var mouseDownCanMoveWindow: Bool { false }

    /// 标题是文字控件，默认会把点击吃掉。整行除了置顶和删除，都算打开这条笔记。
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if !pinButton.isHidden, pinButton.frame.contains(local) { return pinButton }
        if !deleteButton.isHidden, deleteButton.frame.contains(local) { return deleteButton }
        return self
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        applyChrome()
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        applyChrome()
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else { return }
        onOpen?()
    }

    func setKeyboardSelected(_ selected: Bool) {
        keyboardSelected = selected
        applyChrome()
    }

    private func applyChrome() {
        let shown = hovering || current || keyboardSelected
        if keyboardSelected {
            layer?.backgroundColor = palette.rowSelectedBg.cgColor
        } else if hovering {
            layer?.backgroundColor = palette.rowHoverBg.cgColor
        } else if current {
            layer?.backgroundColor = palette.pillBg.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
        pinButton.isHidden = !shown
        deleteButton.isHidden = !shown
    }

    @objc private func pin() { onPin?() }
    @objc private func remove() { onDelete?() }
}

/// 列表按坐标排。放进 NSScrollView 再用自动布局，行高会变成 0，笔记就看不见。
private final class NoteListView: NSView {
    override var isFlipped: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}

private final class NoteDismissView: NSView {
    var onClick: (() -> Void)?

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

/// 顶部栏胶囊按钮（如「笔记 · 5」「新建」），悬停有明显底色和手形光标
private final class NotePillButton: NSButton {
    private var isHovered = false
    private var isActive = false
    private var palette = NotePalette.current()

    init(symbol: String, title: String, tip: String, target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        toolTip = tip
        isBordered = false
        imagePosition = .imageLeading
        font = .systemFont(ofSize: 12, weight: .medium)
        if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)) {
            image = icon
        }
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(greaterThanOrEqualToConstant: 62).isActive = true
        applyStyle()
    }

    required init?(coder: NSCoder) { fatalError("NotePillButton is created in code") }

    override var mouseDownCanMoveWindow: Bool { false }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 16, height: 24)
    }

    func update(symbol: String? = nil, title: String, active: Bool) {
        if let symbol, let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)) {
            image = icon
        }
        self.title = title
        isActive = active
        applyStyle()
        invalidateIntrinsicContentSize()
    }

    func applyTheme(_ palette: NotePalette) {
        self.palette = palette
        applyStyle()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyStyle()
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyStyle()
        NSCursor.arrow.set()
    }

    private func applyStyle() {
        contentTintColor = isActive ? palette.accent : palette.ink
        if isActive {
            layer?.backgroundColor = palette.pillActiveBg.cgColor
            layer?.borderColor = palette.pillActiveBorder.cgColor
        } else {
            layer?.backgroundColor = (isHovered ? palette.pillHoverBg : palette.pillBg).cgColor
            layer?.borderColor = palette.pillBorder.cgColor
        }
    }
}

/// 底部格式按钮：悬停圆角底色 + 手形光标
private final class NoteToolbarButton: NSButton {
    private var isHovered = false
    private var palette = NotePalette.current()

    init(id: String, title: String, tip: String, target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(id)
        self.title = title
        self.target = target
        self.action = action
        toolTip = tip
        isBordered = false
        font = .systemFont(ofSize: 12.5, weight: id == "b" ? .bold : .medium)
        wantsLayer = true
        layer?.cornerRadius = 5
        applyTheme(palette)
    }

    required init?(coder: NSCoder) { fatalError("NoteToolbarButton is created in code") }

    override var mouseDownCanMoveWindow: Bool { false }

    func applyTheme(_ palette: NotePalette) {
        self.palette = palette
        contentTintColor = isHovered ? palette.ink : palette.secondaryInk
        layer?.backgroundColor = isHovered ? palette.toolHoverBg.cgColor : NSColor.clear.cgColor
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyTheme(palette)
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyTheme(palette)
        NSCursor.arrow.set()
    }
}

/// 让 NSTextView 宽度和 textContainer 始终跟随可见区域宽度，防止初始宽度叠加导致长行被右边界裁切
private final class NoteScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let tv = documentView as? NSTextView else { return }
        let width = contentSize.width
        guard width > 1 else { return }
        if abs(tv.frame.width - width) > 0.5 {
            tv.setFrameSize(NSSize(width: width, height: max(tv.frame.height, contentSize.height)))
        }
        let containerWidth = max(1, width - tv.textContainerInset.width * 2)
        if let container = tv.textContainer, abs(container.containerSize.width - containerWidth) > 0.5 {
            container.containerSize = NSSize(width: containerWidth, height: .greatestFiniteMagnitude)
            tv.layoutManager?.ensureLayout(for: container)
        }
    }
}

/// 窗口底。不用 layer：透明的层背景会让 NSTextView 只画光标、不画字。
final class NotePaperView: NSView {
    var onAppearanceChange: (() -> Void)?

    override var isOpaque: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        onAppearanceChange?()
    }

    override func draw(_ dirtyRect: NSRect) {
        NotePalette.current(for: effectiveAppearance).paper.setFill()
        dirtyRect.fill()
    }
}

/// 笔记正文。深色外观会把写死的白色再映射成黑色，黑字落在深色底上就像没打字。
/// 用 TextKit 1，并关掉这层映射，颜色直接写进文本。
final class NoteTextView: NSTextView {
    static let font = NSFont.systemFont(ofSize: 15)

    private var asserting = false
    /// 列表浮层打开时屏蔽底层编辑器的 I-beam 光标区域
    var isCursorBlocked = false

    static func make() -> NoteTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        return NoteTextView(frame: .zero, textContainer: container)
    }

    override init(frame: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        isRichText = true
        importsGraphics = false
        allowsUndo = true
        isEditable = true
        isSelectable = true
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        minSize = NSSize(width: 0, height: 0)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainerInset = NSSize(width: 18, height: 14)
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        drawsBackground = true
        wantsLayer = false
        keepInk()
    }

    required init?(coder: NSCoder) {
        fatalError("NoteTextView is created in code")
    }

    func show(_ text: String) {
        keepInk()
        textStorage?.setAttributedString(NSAttributedString(string: text, attributes: typingAttributes))
        applyMarkdownIfReady()
    }

    /// 粘贴统一走纯文本，避免网页/IDE 的富文本把黑字或怪字体带进来
    override func paste(_ sender: Any?) {
        pasteAsPlainText(sender)
        keepInk()
        applyMarkdownIfReady()
    }

    /// 输入法未在组字时就地应用 Markdown 语法高亮
    func applyMarkdownIfReady() {
        guard !asserting, !hasMarkedText(), let storage = textStorage else { return }
        asserting = true
        defer { asserting = false }
        let palette = NotePalette.current(for: effectiveAppearance)
        if storage.length > 0 {
            NoteMarkdown.applyLive(to: storage, palette: palette)
        }
        typingAttributes = [
            .font: Self.font,
            .foregroundColor: palette.ink,
            .paragraphStyle: NoteMarkdown.baseParagraphStyle,
        ]
    }

    override func resetCursorRects() {
        guard !isCursorBlocked else { return }
        super.resetCursorRects()
    }

    override func cursorUpdate(with event: NSEvent) {
        guard !isCursorBlocked else { return }
        super.cursorUpdate(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        keepInk()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        keepInk()
    }

    /// 把整篇和接下来要打的字都按当前外观的显式 sRGB 色值订好。系统改外观时也要再订一次。
    func keepInk() {
        guard !asserting else { return }
        asserting = true
        defer { asserting = false }
        let palette = NotePalette.current(for: effectiveAppearance)
        usesAdaptiveColorMappingForDarkAppearance = false
        drawsBackground = true
        backgroundColor = palette.paper
        insertionPointColor = palette.accent
        typingAttributes = [
            .font: Self.font,
            .foregroundColor: palette.ink,
            .paragraphStyle: NoteMarkdown.baseParagraphStyle,
        ]
        selectedTextAttributes = [
            .backgroundColor: palette.selectionBg,
            .foregroundColor: palette.ink,
        ]
        guard let storage = textStorage else { return }
        if storage.length == 0 {
            textColor = palette.ink
            font = Self.font
            return
        }
        if !hasMarkedText() {
            NoteMarkdown.applyLive(to: storage, palette: palette)
        }
    }
}

/// 预览态只读视图：隐藏 Markdown 语法符号，支持选中复制和点击链接
final class NotePreviewTextView: NSTextView {
    var isCursorBlocked = false
    private var rawMarkdown = ""

    static func make() -> NotePreviewTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        return NotePreviewTextView(frame: .zero, textContainer: container)
    }

    override init(frame: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        isEditable = false
        isSelectable = true
        isRichText = true
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        minSize = NSSize(width: 0, height: 0)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainerInset = NSSize(width: 18, height: 14)
        usesAdaptiveColorMappingForDarkAppearance = false
        drawsBackground = true
        wantsLayer = false
        applyTheme()
    }

    required init?(coder: NSCoder) {
        fatalError("NotePreviewTextView is created in code")
    }

    func show(markdown: String) {
        rawMarkdown = markdown
        render()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        render()
    }

    private func applyTheme() {
        let palette = NotePalette.current(for: effectiveAppearance)
        usesAdaptiveColorMappingForDarkAppearance = false
        backgroundColor = palette.paper
        linkTextAttributes = [
            .foregroundColor: palette.accent,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
        selectedTextAttributes = [
            .backgroundColor: palette.selectionBg,
            .foregroundColor: palette.ink,
        ]
    }

    private func render() {
        let palette = NotePalette.current(for: effectiveAppearance)
        applyTheme()
        textStorage?.setAttributedString(NoteMarkdown.renderPreview(rawMarkdown, palette: palette))
    }

    override func clicked(onLink link: Any, at charIndex: Int) {
        if let url = link as? URL {
            NSWorkspace.shared.open(url)
        } else if let str = link as? String, let url = URL(string: str) {
            NSWorkspace.shared.open(url)
        }
    }

    override func resetCursorRects() {
        guard !isCursorBlocked else {
            addCursorRect(bounds, cursor: .arrow)
            return
        }
        super.resetCursorRects()
    }

    override func cursorUpdate(with event: NSEvent) {
        guard !isCursorBlocked else {
            NSCursor.arrow.set()
            return
        }
        super.cursorUpdate(with: event)
    }
}
