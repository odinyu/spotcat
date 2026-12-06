import AppKit

/// Spotcat 自身的指令，和应用、扩展一起出现在搜索结果里
enum BuiltinCommand: String, CaseIterable {
    case settings
    case extensions
    case searchFiles

    var id: String { "builtin:\(rawValue)" }

    var title: String {
        switch self {
        case .settings: return L10n.t("command.settings")
        case .extensions: return L10n.t("command.extensions")
        case .searchFiles: return L10n.t("command.searchFiles")
        }
    }

    /// 中英文关键词都能搜到
    var searchKeys: [String] {
        switch self {
        case .settings:
            return ["Spotcat 设置", "Spotcat Settings", "设置", "偏好设置", "settings", "preferences", "config"]
                .flatMap(SearchText.keys(for:))
        case .extensions:
            return ["扩展", "Extensions", "extension", "插件", "plugins", "扩展市场", "store"]
                .flatMap(SearchText.keys(for:))
        case .searchFiles:
            return ["搜索文件", "Search Files", "文件", "file", "files", "find", "finder"]
                .flatMap(SearchText.keys(for:))
        }
    }

    var icon: (symbol: String, color: NSColor) {
        switch self {
        case .settings: return ("gearshape.fill", .systemGray)
        case .extensions: return ("puzzlepiece.extension.fill", .systemIndigo)
        case .searchFiles: return ("folder.fill", .systemBlue)
        }
    }
}

/// 搜索结果里的一个格子：本地应用、某个扩展的某个功能、内置的 AI 对话或内置指令
enum LauncherItem {
    case app(AppItem)
    case feature(ExtensionFeatureRef, trigger: EnterTrigger)
    case chat(trigger: EnterTrigger)
    case command(BuiltinCommand)
    case file(FileItem)
    /// 输入本身就是网址
    case url(URL)
    /// 快捷链接；query 为关键词后面的内容
    case quicklink(Quicklink, query: String?)
    /// 用默认搜索引擎搜索整段输入（出现在匹配推荐里）
    case webSearch(Quicklink, query: String)
    /// 输入像文件名/路径时的「搜索文件：xxx」，进入 file 模式。
    /// compact 时（出现在匹配推荐里）只显示「搜索文件」，格子里放得下
    case searchFiles(String, compact: Bool = false)
    /// 内置扩展随输入给出的即时结果（如计算结果），显示为整行卡片
    case answer(BuiltinAnswer)
    /// 网页扩展通过 spotcat.search.setItems 提供的内容（如一条笔记）
    case indexed(ExtensionSearchIndex.Ref)
    /// 窗口排布。id 为 window:*、win:pid:index，或 window:*@win:pid:index
    case windowAction(id: String, title: String, keys: [String])
    /// 临时笔记。id 为 note:new 或 note:<uuid>
    case tempNote(id: String, title: String, keys: [String])
    /// 唤起 AI 提问。prompt 非空时直接带着问题发送；否则从搜索框里提取
    case ask(prompt: String? = nil, keys: [String])
    /// 原生系统快捷指令
    case systemCommand(SystemCommand)
    /// 从搜索框直达内置翻译（tr/翻译 xxx）
    case translate(text: String)

    static let chatID = "builtin:chat"
    /// 中英文关键词都能搜到 AI 对话
    static let chatKeywords = ["AI 对话", "Ask AI", "ai", "chat", "ask", "对话", "提问"].flatMap(SearchText.keys(for:))

    /// 悬停提示：文件显示完整路径
    var toolTip: String? {
        switch self {
        case .file(let file):
            let path = (file.url.path as NSString).abbreviatingWithTildeInPath
            return file.snippet.map { path + "\n" + $0 } ?? path
        case .app(let app): return (app.url.path as NSString).abbreviatingWithTildeInPath
        case .url(let url): return url.absoluteString
        case .quicklink(let link, let query): return link.resolvedURL(query: query)?.absoluteString
        case .webSearch(let link, let query): return link.resolvedURL(query: query)?.absoluteString
        case .searchFiles(let term, compact: true): return L10n.t("files.searchFor", term)
        case .translate(let text): return text
        default: return nil
        }
    }

    /// 可在访达中显示的位置
    var fileURL: URL? {
        switch self {
        case .file(let file): return file.url
        case .app(let app): return app.url
        default: return nil
        }
    }

    /// 搜索框未选中文本时，⌘C 可直接复制的内容
    var copyableText: String? {
        switch self {
        case .answer(let answer): return answer.copyText
        case .file(let file): return file.url.path
        case .app(let app): return app.url.path
        case .url(let url): return url.absoluteString
        case .quicklink(let link, let query): return link.resolvedURL(query: query)?.absoluteString
        case .webSearch(let link, let query): return link.resolvedURL(query: query)?.absoluteString
        default: return nil
        }
    }

    /// 列表行里的次要说明文字
    var subtitle: String? {
        switch self {
        case .file(let file):
            return file.snippet ?? (file.url.path as NSString).abbreviatingWithTildeInPath
        case .indexed(let ref):
            return ref.item.subtitle
        case .url(let url):
            return url.absoluteString
        case .quicklink(let link, let query):
            return link.resolvedURL(query: query)?.absoluteString
        case .webSearch(_, let query):
            return query
        case .searchFiles(let term, _):
            return term.isEmpty ? nil : term
        case .ask(let prompt, _):
            return prompt
        case .systemCommand(let cmd):
            return cmd.subtitle
        case .translate:
            return L10n.language == "zh-Hans" ? "Google / AI 翻译" : "Google / AI Translate"
        default:
            return nil
        }
    }

    /// 列表行右侧的轻量类型标签
    var kindLabel: String {
        let zh = L10n.language == "zh-Hans"
        switch self {
        case .app: return zh ? "应用" : "Application"
        case .feature, .indexed: return zh ? "扩展" : "Extension"
        case .chat: return "AI"
        case .command: return zh ? "命令" : "Command"
        case .file: return zh ? "文件" : "File"
        case .url: return zh ? "网址" : "URL"
        case .quicklink: return zh ? "快捷链接" : "Quicklink"
        case .webSearch: return zh ? "网页搜索" : "Web Search"
        case .searchFiles: return zh ? "文件搜索" : "File Search"
        case .answer: return zh ? "结果" : "Result"
        case .windowAction(let id, _, _):
            return id.hasPrefix("win:") ? (zh ? "切换窗口" : "Window") : (zh ? "窗口排布" : "Window")
        case .tempNote: return zh ? "临时笔记" : "Note"
        case .ask: return zh ? "AI 提问" : "Ask AI"
        case .systemCommand: return zh ? "系统指令" : "System"
        case .translate: return zh ? "翻译" : "Translate"
        }
    }

    /// 在「匹配推荐」里的排序和开关用的 key（SettingsStore.suggestionOrder）
    var suggestionKey: String? {
        switch self {
        case .chat: return SuggestionKey.chat
        case .webSearch: return SuggestionKey.webSearch
        case .searchFiles: return SuggestionKey.searchFiles
        case .feature(let ref, _): return ref.id
        default: return nil
        }
    }

    static func chatKeyword(_ query: String) -> Bool {
        !query.isEmpty && chatKeywords.contains { $0.lowercased().filter { !$0.isWhitespace }.hasPrefix(query) }
    }

    var id: String {
        switch self {
        case .app(let app): return app.url.path
        case .feature(let ref, _): return ref.id
        case .chat: return Self.chatID
        case .command(let command): return command.id
        case .file(let file): return file.id
        case .url(let url): return "url:" + url.absoluteString
        case .quicklink(let link, _): return "quicklink:" + link.id
        case .webSearch(let link, _): return "websearch:" + link.id
        case .searchFiles: return "builtin:searchFilesFor"
        case .answer(let answer): return answer.id
        case .indexed(let ref): return ref.id
        case .windowAction(let id, _, _): return id
        case .tempNote(let id, _, _): return id
        case .ask: return AIAsk.targetID
        case .systemCommand(let cmd): return cmd.id
        case .translate: return "builtin:translateQuick"
        }
    }

    var name: String {
        switch self {
        case .app(let app): return app.name
        case .feature(let ref, _): return ref.feature.title
        case .chat: return L10n.t("chat.itemTitle")
        case .command(let command): return command.title
        case .file(let file): return file.name
        case .url(let url): return L10n.t("web.open", WebAddress.display(url))
        case .quicklink(let link, let query):
            guard let query, !query.isEmpty, link.acceptsQuery else { return link.name }
            return L10n.t("web.search", link.name, query)
        case .webSearch(let link, _): return L10n.t("web.searchWith", link.name)
        case .searchFiles(_, compact: true): return L10n.t("command.searchFiles")
        case .searchFiles(let term, _):
            return L10n.t(PathQuery.isPath(term) ? "files.browse" : "files.searchFor", term)
        case .answer(let answer): return answer.title
        case .indexed(let ref): return ref.item.title
        case .windowAction(_, let title, _): return title
        case .tempNote(_, let title, _): return title
        case .ask(let prompt, _):
            if let prompt, !prompt.isEmpty {
                return L10n.language == "zh-Hans" ? "向 AI 提问" : "Ask AI"
            }
            return L10n.language == "zh-Hans" ? "提问" : "Ask AI"
        case .systemCommand(let cmd):
            return cmd.title
        case .translate(let text):
            return L10n.language == "zh-Hans" ? "翻译「\(text)」" : "Translate \"\(text)\""
        }
    }

    var searchKeys: [String] {
        switch self {
        case .app(let app): return app.searchKeys
        case .feature(let ref, _): return ref.searchKeys
        case .chat: return Self.chatKeywords
        case .command(let command): return command.searchKeys
        // 文件由 Spotlight 匹配，网址和带查询词的快捷链接由输入直接生成，不参与本地模糊搜索
        case .file, .url, .webSearch, .searchFiles, .answer, .indexed, .translate: return []
        case .quicklink(let link, _): return SearchText.keys(for: link.name) + [link.keyword]
        case .windowAction(_, _, let keys): return keys
        case .tempNote(_, _, let keys): return keys
        case .ask(_, let keys): return keys
        case .systemCommand(let cmd): return cmd.searchKeys
        }
    }
}

/// 「匹配推荐」里内置条目的 key；网页扩展的功能用功能 id（"ext:<扩展>/<功能>"）
enum SuggestionKey {
    static let chat = "chat"
    static let webSearch = "webSearch"
    static let searchFiles = "searchFiles"
    /// 默认顺序，网页扩展的功能排在这些之后
    static let builtinDefaults = [chat, webSearch, searchFiles]
}
