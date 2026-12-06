import CoreServices
import Foundation

/// 常用目录的本地热索引：主搜索不输入 file 前缀也能直接命中文件。
/// 只扫固定根和 UserDefaults 里的额外根，容量有限；全量冷搜索仍走 Spotlight（FileSearch）。
final class FileIndex {
    static let shared = FileIndex()

    /// 条目上限，超出保留最近修改的，控制 search 每次按键要过的候选量
    private static let capacity = 80_000
    /// FSEvents 变化后合并一段时间再扫，连续保存多个文件只触发一次重扫
    private static let debounceInterval: TimeInterval = 0.5
    /// 设置里追加的根目录；桌面、文稿、下载和 iCloud 云盘不在这里
    static let extraRootsKey = "fileIndexExtraRoots"

    /// 正文搜索的范围，和热索引同一批目录
    static func searchRoots() -> [String] { roots() }
    /// 这些目录名（及其内容）不收录；只按名字匹配，不因为路径里有 "/." 就丢掉隐藏文件
    private static let skipDirectoryNames: Set<String> = [
        "node_modules", ".git", "Library", "DerivedData", ".build", "Pods", "vendor", ".target", "dist", ".Trash",
    ]

    /// 参与打分只需要文件名和修改时间，路径留给打开动作
    private struct Entry {
        let path: String
        let name: String
        let nameLower: String
        /// 文件名拼音（带空格），纯 ASCII 时为 nil；空格是音节边界，模糊匹配得分更准
        let pinyin: String?
        /// 去掉空格的小写拼音，给前缀/包含匹配用
        let pinyinCompact: String?
        let modified: Date

        init(url: URL, modified: Date) {
            path = url.path
            name = url.lastPathComponent
            nameLower = name.lowercased()
            pinyin = SearchText.pinyin(of: name)
            pinyinCompact = pinyin?.replacingOccurrences(of: " ", with: "").lowercased()
            self.modified = modified
        }
    }

    private let lock = NSLock()
    /// 按根存放，变化时只替换对应的根，不用全量重扫
    private var entriesByRoot: [String: [Entry]] = [:]
    /// search 只读这份合并好的快照，CoW 拷贝，持锁时间可忽略
    private var snapshot: [Entry] = []
    private var started = false
    private var stream: FSEventStreamRef?
    /// 只在 scanQueue 上访问，无需加锁
    private var pendingPaths: Set<String> = []
    private var debounce: DispatchWorkItem?
    private let scanQueue = DispatchQueue(label: "Spotcat.FileIndex", qos: .utility)

    private init() {}

    /// 可重复调用；索引后台扫好之前 search 返回空
    func start() {
        let needsStart: Bool = lock.withLock {
            guard !started else { return false }
            started = true
            return true
        }
        guard needsStart else { return }

        let roots = Self.roots()
        scanQueue.async { [weak self] in
            self?.rescanRoots(Set(roots))
            self?.startWatching(paths: roots)
        }
    }

    /// 同步搜索，主线程每次按键都会调：只拷快照时持锁，打分在锁外做。
    /// 只留下前 limit 条，避免宽泛的词把整份索引排进主线程。
    /// 字面命中已经够 limit 条时不再跑模糊 DP。
    func search(query: String, limit: Int) -> [FileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if Glob.hasWildcard(trimmed) {
            return searchFiles(query: trimmed, limit: limit)
        }
        let compact = trimmed.filter { !$0.isWhitespace }
        guard !compact.isEmpty, limit > 0 else { return [] }
        let chars = Array(compact)
        let needles = trimmed == compact ? [compact] : [trimmed, compact]
        let snapshot = lock.withLock { self.snapshot }

        var top: [(path: String, rank: Int, modified: Date)] = []
        var literalHits = 0
        for entry in snapshot {
            guard let rank = Self.literalRank(of: entry, needles: needles) else { continue }
            literalHits += 1
            Self.offer(entry.path, rank, entry.modified, limit: limit, into: &top)
        }
        if literalHits < limit {
            for entry in snapshot {
                guard Self.literalRank(of: entry, needles: needles) == nil,
                      Self.fuzzyHit(entry, chars: chars) else { continue }
                Self.offer(entry.path, 3, entry.modified, limit: limit, into: &top)
            }
        }
        top.sort { $0.rank != $1.rank ? $0.rank < $1.rank : $0.modified > $1.modified }
        return top.map { FileItem(url: URL(fileURLWithPath: $0.path)) }
    }

    /// 给 `file xxx` / `file *.png` 用的本地热索引匹配：支持 * ? 通配符和多词过滤，按修改时间倒序
    func searchFiles(query: String, limit: Int) -> [FileItem] {
        let rawWords = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map { $0.replacingOccurrences(of: "\\", with: "") }
            .filter { !$0.isEmpty }
        guard !rawWords.isEmpty, limit > 0 else { return [] }
        let snapshot = lock.withLock { self.snapshot }
        let words = rawWords.filter { $0 != "*" }
        if words.isEmpty {
            return snapshot
                .sorted { $0.modified > $1.modified }
                .prefix(limit)
                .map { FileItem(url: URL(fileURLWithPath: $0.path)) }
        }

        var matched: [(path: String, modified: Date)] = []
        for entry in snapshot {
            let ok = words.allSatisfy { word in
                if Glob.hasWildcard(word) {
                    return Glob.matches(entry.name, pattern: word)
                }
                let lower = word.lowercased()
                if entry.nameLower.contains(lower) { return true }
                let ext = (lower as NSString).pathExtension
                let stem = (lower as NSString).deletingPathExtension
                if !stem.isEmpty, FileQuery.isKnownExtension(ext) {
                    return entry.nameLower.contains(stem) && entry.nameLower.hasSuffix("." + ext)
                }
                return false
            }
            if ok {
                matched.append((entry.path, entry.modified))
            }
        }
        matched.sort { $0.modified > $1.modified }
        return matched.prefix(limit).map { FileItem(url: URL(fileURLWithPath: $0.path)) }
    }

    // MARK: - Scoring

    /// 完全相等 > 前缀 > 包含。拼音键与文件名同等参与。
    private static func literalRank(of entry: Entry, needles: [String]) -> Int? {
        var best: Int?
        for key in [entry.nameLower, entry.pinyinCompact].compactMap({ $0 }) {
            for needle in needles {
                if key == needle { return 0 }
                if key.hasPrefix(needle) { best = min(best ?? Int.max, 1) }
                else if key.contains(needle) { best = min(best ?? Int.max, 2) }
            }
        }
        return best
    }

    /// 字面没中才走模糊；大部分候选连子序列都不是，FuzzyMatcher 内部会先排除
    private static func fuzzyHit(_ entry: Entry, chars: [Character]) -> Bool {
        for target in [entry.name, entry.pinyin].compactMap({ $0 }) {
            if FuzzyMatcher.score(query: chars, in: target) != nil { return true }
        }
        return false
    }

    private static func offer(_ path: String, _ rank: Int, _ modified: Date, limit: Int,
                              into top: inout [(path: String, rank: Int, modified: Date)]) {
        let candidate = (path, rank, modified)
        if top.count < limit {
            top.append(candidate)
            return
        }
        var worst = 0
        for index in 1..<top.count where Self.isWorse(top[index], than: top[worst]) {
            worst = index
        }
        if Self.isWorse(top[worst], than: candidate) {
            top[worst] = candidate
        }
    }

    /// 排名更差，或同名次更旧
    private static func isWorse(_ lhs: (path: String, rank: Int, modified: Date),
                                than rhs: (path: String, rank: Int, modified: Date)) -> Bool {
        lhs.rank != rhs.rank ? lhs.rank > rhs.rank : lhs.modified < rhs.modified
    }

    // MARK: - Scanning

    private static func roots() -> [String] {
        var roots = [
            NSHomeDirectory() + "/Desktop",
            NSHomeDirectory() + "/Documents",
            NSHomeDirectory() + "/Downloads",
        ]
        let cloudDocs = NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs"
        if FileManager.default.fileExists(atPath: cloudDocs) { roots.append(cloudDocs) }
        roots += (UserDefaults.standard.stringArray(forKey: extraRootsKey) ?? [])
            .filter { !$0.isEmpty && FileManager.default.fileExists(atPath: $0) }
        var seen = Set<String>()
        return roots.filter { seen.insert($0).inserted }
    }

    /// 设置改了额外目录。还没 start 时不用管，下次 start 会读到新值
    func rootsDidChange() {
        scanQueue.async { [weak self] in
            guard let self, self.lock.withLock({ self.started }) else { return }
            self.applyRoots(Self.roots())
        }
    }

    private func applyRoots(_ roots: [String]) {
        let next = Set(roots)
        let current = lock.withLock { Set(entriesByRoot.keys) }
        let removed = current.subtracting(next)
        let added = next.subtracting(current)
        guard !removed.isEmpty || !added.isEmpty else { return }
        if !removed.isEmpty {
            lock.withLock {
                for root in removed { entriesByRoot[root] = nil }
            }
            refreshSnapshot()
        }
        if !added.isEmpty { rescanRoots(added) }
        stopWatching()
        startWatching(paths: roots)
    }

    private func stopWatching() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func rescanRoots(_ roots: Set<String>) {
        let group = DispatchGroup()
        for root in roots {
            group.enter()
            scanQueue.async { [weak self] in
                guard let self else { return group.leave() }
                let entries = self.scanRoot(root)
                self.lock.withLock { self.entriesByRoot[root] = entries }
                group.leave()
            }
        }
        group.notify(queue: scanQueue) { [weak self] in self?.refreshSnapshot() }
    }

    private func scanRoot(_ root: String) -> [Entry] {
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root),
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .contentModificationDateKey]
        ) else { return [] }

        var entries: [Entry] = []
        while let url = enumerator.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .contentModificationDateKey]) else { continue }
            // 只记录软链接本身，不进入：枚举默认不跟随目录软链接，显式跳过防行为变化时跳出根目录
            if values.isSymbolicLink == true { enumerator.skipDescendants() }
            if values.isDirectory == true {
                if Self.skipDirectoryNames.contains(url.lastPathComponent) {
                    enumerator.skipDescendants()
                    continue
                }
                // 包（.app 等）收录包本身，不进内部
                if values.isPackage == true { enumerator.skipDescendants() }
            }
            entries.append(Entry(url: url, modified: values.contentModificationDate ?? .distantPast))
        }
        return entries
    }

    private func refreshSnapshot() {
        lock.withLock {
            let combined = entriesByRoot.values.flatMap { $0 }
            snapshot = combined.count > Self.capacity
                ? Array(combined.sorted { $0.modified > $1.modified }.prefix(Self.capacity))
                : combined
        }
    }

    // MARK: - FSEvents

    private func startWatching(paths: [String]) {
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info,
                  let changed = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] else { return }
            Unmanaged<FileIndex>.fromOpaque(info).takeUnretainedValue()
                .scheduleRescan(paths: Array(changed.prefix(count)))
        }
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, flags
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, scanQueue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func scheduleRescan(paths: [String]) {
        pendingPaths.formUnion(paths)
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rescanPending() }
        debounce = work
        scanQueue.asyncAfter(deadline: .now() + Self.debounceInterval, execute: work)
    }

    private func rescanPending() {
        let paths = pendingPaths
        pendingPaths = []
        let watchedRoots = lock.withLock { Set(entriesByRoot.keys) }
        // 变化路径归到所属根，只重扫那个根；根之外的变化忽略
        let affected = Set(paths.compactMap { path in
            watchedRoots.filter { path == $0 || path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
        })
        guard !affected.isEmpty else { return }
        rescanRoots(affected)
    }
}
