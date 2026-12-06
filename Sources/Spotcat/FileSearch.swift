import AppKit
import MetadataQueryBox

struct FileItem {
    let url: URL
    /// 正文命中时的一行摘要；按文件名命中时为空
    var snippet: String?

    var name: String { FileManager.default.displayName(atPath: url.path) }
    var id: String { Self.idPrefix + url.path }

    static let idPrefix = "file:"

    /// 「最近使用」里的文件：已被删除或移动时返回 nil
    init?(id: String) {
        guard id.hasPrefix(Self.idPrefix) else { return nil }
        let path = String(id.dropFirst(Self.idPrefix.count))
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        url = URL(fileURLWithPath: path)
        snippet = nil
    }

    init(url: URL, snippet: String? = nil) {
        self.url = url
        self.snippet = snippet
    }
}

/// 基于 Spotlight 索引（NSMetadataQuery）搜索用户目录下的文件和文件夹。
/// 结果异步返回；连续输入时只保留最后一次查询。
final class FileSearch {
    static let minimumQueryLength = 1
    /// 收集到这么多结果就停止，避免宽泛的词（如 "package"）遍历整个索引；
    /// 本地排序覆盖收集到的全部结果，不在窗口内截断（窗口外的正确文件会丢失）
    private static let gatherLimit = 1000
    private static let libraryPrefix = NSHomeDirectory() + "/Library/"

    /// 总是异步回调（在主线程）
    var onResults: ((_ query: String, _ files: [FileItem]) -> Void)?

    private let limit: Int
    private var query: NSMetadataQuery?
    private var queryText = ""
    private var observers: [NSObjectProtocol] = []
    private var debounce: DispatchWorkItem?
    /// 当前查询中带通配符的词，结果需在本地按完整模式再过滤
    private var globs: [String] = []
    /// 这次是否还要按正文搜。通配符和路径只比文件名
    private var searchContent = false

    init(limit: Int = 18) {
        self.limit = limit
    }

    func search(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        debounce?.cancel()
        // 太短时只停止查询，不回调：调用方只显示 query 与当前输入一致的结果，旧结果自然不会显示。
        // （在这里同步回调会与调用方的刷新形成递归）
        guard text.count >= Self.minimumQueryLength else {
            stop()
            queryText = text
            return
        }
        guard text != queryText || query == nil else { return }

        // 输入过程中稍等一下再发起查询，避免每个字符都启动一次 Spotlight 查询
        let work = DispatchWorkItem { [weak self] in self?.start(text) }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func stop() {
        query?.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        query = nil
    }

    private func start(_ text: String) {
        stop()
        queryText = text

        // 每个词都要匹配文件名：普通词为「包含」，带 * ? 的词按整个文件名做通配符匹配
        let words = text.split(whereSeparator: \.isWhitespace)
            .map { $0.replacingOccurrences(of: "\\", with: "") }
            .filter { !$0.isEmpty && $0 != "*" }
        guard !words.isEmpty else {
            if text.contains("*") {
                onResults?(text, FileIndex.shared.searchFiles(query: "*", limit: limit))
            } else {
                onResults?(text, [])
            }
            return
        }

        // Spotlight 的 * 只在模式开头/结尾有效（"douchat*.dmg" 查不到），
        // 所以把通配符词拆成若干前缀/后缀/包含条件交给 Spotlight，再在本地按完整模式精确过滤
        let predicates = words.flatMap { word in
            Glob.spotlightPatterns(for: word).map { NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, $0) }
        }
        globs = words.filter(Glob.hasWildcard)
        // 通配符是文件名语法；普通词同时比文件名和 Spotlight 正文
        searchContent = globs.isEmpty
        let excludeApps = NSPredicate(format: "NOT (%K == %@)", NSMetadataItemContentTypeKey, "com.apple.application-bundle")
        let nameMatch = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        let combined: NSPredicate
        if searchContent {
            let content = words.map {
                NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemTextContentKey, $0)
            }
            let contentMatch = NSCompoundPredicate(andPredicateWithSubpredicates: content)
            combined = NSCompoundPredicate(orPredicateWithSubpredicates: [nameMatch, contentMatch])
        } else {
            combined = nameMatch
        }

        // 不让 Spotlight 排序（排序需要先收集全部结果），边收集边在本地排序显示
        let query = NSMetadataQuery()
        query.notificationBatchingInterval = 0.05

        let deliver: (Notification) -> Void = { [weak self, weak query] _ in
            guard let self, let query, query === self.query else { return }
            self.deliverResults(of: query, for: text)
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .NSMetadataQueryGatheringProgress, object: query, queue: .main, using: deliver),
            center.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main, using: deliver),
            center.addObserver(forName: .NSMetadataQueryDidUpdate, object: query, queue: .main, using: deliver),
        ]
        self.query = query
        // 先用本地热索引给出即时结果（通配符、常用目录不受 Spotlight 延迟影响）
        let hotFiles = FileIndex.shared.searchFiles(query: text, limit: limit)
        if !hotFiles.isEmpty {
            onResults?(text, hotFiles)
        }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [combined, excludeApps])
        if !SpotcatStartMetadataQuery(query, predicate, [NSMetadataQueryUserHomeScope]) {
            // 若带正文条件被 NSMetadataQuery 抛异常拒绝，回退为纯文件名查询
            let fallback = NSCompoundPredicate(andPredicateWithSubpredicates: [nameMatch, excludeApps])
            searchContent = false
            guard SpotcatStartMetadataQuery(query, fallback, [NSMetadataQueryUserHomeScope]) else {
                stop()
                onResults?(text, hotFiles)
                return
            }
        }
    }

    private func deliverResults(of query: NSMetadataQuery, for text: String) {
        query.disableUpdates()
        defer { query.enableUpdates() }
        if query.resultCount >= Self.gatherLimit { query.stop() }

        // 排序：文件名完全一致 → 以输入开头 → 名字/通配符命中 → 只有正文命中；同级按最近使用时间
        let needle = text.lowercased()
        let words = needle.split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.isEmpty && $0 != "*" }
        var ranked: [(file: FileItem, rank: Int, lastUsed: Date)] = []
        var seenPaths = Set<String>()
        for index in 0..<min(query.resultCount, Self.gatherLimit) {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            // 跳过 ~/Library（缓存、日志等）和 node_modules，用户很少需要从启动器打开它们；
            // 隐藏文件不一刀切丢弃，很多工具的配置就放在点开头的目录里
            if path.contains("/node_modules/") || path.hasPrefix(Self.libraryPrefix) { continue }

            let originalName = item.value(forAttribute: NSMetadataItemFSNameKey) as? String ?? ""
            if !globs.allSatisfy({ Glob.matches(originalName, pattern: $0) }) { continue }
            let name = originalName.lowercased()
            let stem = (name as NSString).deletingPathExtension
            let allWordsMatchName = words.allSatisfy { word in
                if Glob.hasWildcard(word) { return true }
                if name.contains(word) { return true }
                let ext = (word as NSString).pathExtension
                let wordStem = (word as NSString).deletingPathExtension
                return !wordStem.isEmpty && FileQuery.isKnownExtension(ext)
                    && name.contains(wordStem) && name.hasSuffix("." + ext)
            }
            let nameRank: Int?
            if name == needle || stem == needle {
                nameRank = 0
            } else if name.hasPrefix(needle) {
                nameRank = 1
            } else if name.contains(needle) || allWordsMatchName {
                nameRank = 2
            } else {
                nameRank = nil
            }
            let snippet: String?
            let rank: Int
            if let nameRank {
                rank = nameRank
                snippet = nil
            } else if searchContent, let line = FileContent.snippet(path: path, words: words) {
                rank = 3
                snippet = line
            } else if searchContent {
                // Spotlight 说正文命中了，但文件读不出来（比如 PDF）。仍然算命中
                rank = 3
                snippet = nil
            } else {
                continue
            }
            seenPaths.insert(path)
            let lastUsed = item.value(forAttribute: "kMDItemLastUsedDate") as? Date ?? .distantPast
            ranked.append((FileItem(url: URL(fileURLWithPath: path), snippet: snippet), rank, lastUsed))
        }
        // 补入本地热索引命中但 Spotlight 尚未返回的文件
        for hot in FileIndex.shared.searchFiles(query: text, limit: limit) where !seenPaths.contains(hot.url.path) {
            seenPaths.insert(hot.url.path)
            let modified = (try? hot.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            ranked.append((hot, 2, modified))
        }
        ranked.sort { $0.rank != $1.rank ? $0.rank < $1.rank : $0.lastUsed > $1.lastUsed }
        let files = ranked.prefix(limit).map(\.file)
        onResults?(text, files)
    }
}

/// 从文件里找第一行包含全部词的文本，用作搜索结果的摘要。
/// 只读前面一小段；整篇大文件不在按键时读完。
enum FileContent {
    private static let readLimit = 256 * 1024
    private static let snippetLimit = 90

    static func snippet(path: String, words: [String]) -> String? {
        guard !words.isEmpty, let raw = readHead(path) else { return nil }
        let text = String(decoding: raw, as: UTF8.self)
        guard !text.contains("\u{FFFD}") || text.utf8.count == raw.count else { return nil }
        let needles = words.map { $0.lowercased() }
        for line in text.split(whereSeparator: \.isNewline) {
            let folded = line.lowercased()
            guard needles.allSatisfy({ folded.contains($0) }) else { continue }
            let cleaned = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !cleaned.isEmpty else { continue }
            return cleaned.count <= snippetLimit ? cleaned : String(cleaned.prefix(snippetLimit)) + "…"
        }
        return nil
    }

    private static func readHead(_ path: String) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: readLimit)
    }
}

/// 主搜索用的正文查询。只查热索引那几个目录。
/// 用 mdfind，不用 NSMetadataQuery：后者设正文条件时会抛异常，进程直接退出。
final class FileContentQuery {
    var onResults: ((_ query: String, _ files: [FileItem]) -> Void)?

    private static let snippetCandidates = 24
    private static let libraryPrefix = NSHomeDirectory() + "/Library/"

    private var queryText = ""
    private var debounce: DispatchWorkItem?
    private var generation = 0
    private var process: Process?

    func search(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        debounce?.cancel()
        guard text.count >= 2 else {
            stop()
            queryText = text
            return
        }
        guard text != queryText else { return }
        let work = DispatchWorkItem { [weak self] in self?.start(text) }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func stop() {
        generation += 1
        process?.terminate()
        process = nil
    }

    private func start(_ text: String) {
        stop()
        queryText = text
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.isEmpty }
        let roots = FileIndex.searchRoots()
        guard !words.isEmpty, !roots.isEmpty else {
            onResults?(text, [])
            return
        }
        let token = generation
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        // 只在热索引的目录里搜，不扫整台机器
        process.arguments = ["-onlyin", roots[0]] + roots.dropFirst().flatMap { ["-onlyin", $0] } + [Self.clause(words)]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        self.process = process
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.take(data, text: text, words: words, token: token)
            handle.readabilityHandler = nil
            self?.process?.terminate()
        }
        process.terminationHandler = { [weak self] finished in
            guard let self, token == self.generation else { return }
            DispatchQueue.main.async {
                if self.process === finished { self.process = nil }
            }
        }
        do {
            try process.run()
        } catch {
            onResults?(text, [])
        }
    }

    private func take(_ data: Data, text: String, words: [String], token: Int) {
        let paths = String(data: data, encoding: .utf8)?
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { !$0.contains("/node_modules/") && !$0.hasPrefix(Self.libraryPrefix) }
            .prefix(Self.snippetCandidates) ?? []
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self, token == self.generation else { return }
            var readable: [FileItem] = []
            var unread: [FileItem] = []
            for path in paths {
                guard token == self.generation else { return }
                let item = FileItem(url: URL(fileURLWithPath: path), snippet: FileContent.snippet(path: path, words: words))
                if item.snippet == nil { unread.append(item) } else { readable.append(item) }
            }
            let files = Array((readable + unread).prefix(5))
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.generation else { return }
                self.onResults?(text, files)
            }
        }
    }

    /// mdfind 的查询串。词里的引号和反斜杠要转义，否则查询语法会坏掉。
    private static func clause(_ words: [String]) -> String {
        words.map { word in
            let escaped = word.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "kMDItemTextContent == \"\(escaped)*\"cdw"
        }.joined(separator: " && ")
    }
}

/// 文件名通配符：* 任意多个字符，? 单个字符，与 shell 一致按整个文件名匹配
enum Glob {
    static func hasWildcard(_ text: String) -> Bool {
        text.contains("*") || text.contains("?")
    }

    /// 交给 Spotlight 的 LIKE 模式（可能多个，需同时满足）。普通词为「包含」；
    /// 通配符词按 * 和 ? 拆段：首段为前缀、末段为后缀、中间段为包含——Spotlight 只支持两端的 *
    static func spotlightPatterns(for word: String) -> [String] {
        guard hasWildcard(word) else {
            // "douchat.dmg"：通常想找「名字含 douchat 的 dmg」（如 Douchat-0.1.6-mac-arm64.dmg），
            // 拆成「包含主干」+「以扩展名结尾」；完全同名的文件在排序时仍排最前
            let ext = (word as NSString).pathExtension
            let stem = (word as NSString).deletingPathExtension
            if !stem.isEmpty, FileQuery.isKnownExtension(ext) {
                return ["*\(stem)*", "*.\(ext)"]
            }
            return ["*\(word)*"]
        }
        let segments = word.replacingOccurrences(of: "?", with: "*")
            .split(separator: "*", omittingEmptySubsequences: false)
            .map(String.init)
        var patterns: [String] = []
        for (index, segment) in segments.enumerated() where !segment.isEmpty {
            let isFirst = index == 0
            let isLast = index == segments.count - 1
            switch (isFirst, isLast) {
            case (true, true): patterns.append(segment)
            case (true, false): patterns.append("\(segment)*")
            case (false, true): patterns.append("*\(segment)")
            case (false, false): patterns.append("*\(segment)*")
            }
        }
        return patterns
    }

    static func matches(_ name: String, pattern: String) -> Bool {
        NSPredicate(format: "SELF LIKE[cd] %@", pattern).evaluate(with: name)
    }
}

