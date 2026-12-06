import AppKit

/// 搜索「临时笔记」新建一条；搜笔记里的词则打开那一条。快捷键走 TempNotes.handle。
final class TempNotesExtension: BuiltinExtension {
    let id = "builtin.notes"
    var name: String { "临时笔记" }
    var description: String { "随手记一笔，浮在窗口上面，关掉以后还在" }
    let icon: (symbol: String, color: NSColor) = ("note.text", .systemYellow)

    var shortcutTargets: [(id: String, title: String)] {
        [(TempNotes.newID, "新建临时笔记")]
    }

    func items(query: String) -> [LauncherItem] {
        let notes = TempNoteStore.shared.notes.prefix(8).map { note in
            LauncherItem.tempNote(id: "note:\(note.id)", title: note.title, keys: Self.keys(for: note))
        }
        return [Self.newItem] + notes
    }

    /// 输入「note xxx」「笔记 xxx」「临时笔记 xxx」时直接置顶新建带草稿的笔记
    func pinnedItems(for text: String) -> [LauncherItem] {
        let draft = Self.draft(from: text)
        guard !draft.isEmpty else { return [] }
        return [.tempNote(id: TempNotes.newID, title: "新建临时笔记：\(draft)", keys: [])]
    }

    func item(forID id: String) -> LauncherItem? {
        if id == TempNotes.newID { return Self.newItem }
        guard id.hasPrefix("note:") else { return nil }
        let noteID = String(id.dropFirst("note:".count))
        guard let note = TempNoteStore.shared.note(id: noteID) else { return nil }
        return .tempNote(id: id, title: note.title, keys: Self.keys(for: note))
    }

    private static let newItem = LauncherItem.tempNote(
        id: TempNotes.newID,
        title: "新建临时笔记",
        keys: ["临时笔记", "新建笔记", "笔记", "Temp Note", "temp note", "note", "scratch"].flatMap(SearchText.keys(for:))
    )

    /// 搜「temp 记下这个」时把命令词后面的话带进新笔记；只输入命令本身则建空的
    static func draft(from raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        let prefixes = ["temp note", "临时笔记", "新建笔记", "scratch", "note", "笔记"]
        for prefix in prefixes where lower.hasPrefix(prefix + " ") {
            return text.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private static func keys(for note: TempNote) -> [String] {
        let body = String(note.text.prefix(80))
        return SearchText.keys(for: note.title) + SearchText.keys(for: body) + SearchText.keys(for: "临时笔记")
    }
}
