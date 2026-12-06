import AppKit

/// 搜索「提问」或「ai 后面的话」直接唤起对话。真正发给哪个模型由 AIAsk.handler 决定。
final class AIAskExtension: BuiltinExtension {
    let id = "builtin.ask"
    var name: String { "提问" }
    var description: String { "直接向 AI 提问。模型在设置里配置" }
    let icon: (symbol: String, color: NSColor) = ("bubble.left.and.bubble.right.fill", .systemTeal)

    var shortcutTargets: [(id: String, title: String)] {
        [(AIAsk.targetID, "提问")]
    }

    func items(query: String) -> [LauncherItem] {
        [Self.item]
    }

    /// 输入「ai xxx」「提问 xxx」「ask xxx」时置顶直达，避免因查询比关键词长而被模糊匹配过滤掉
    func pinnedItems(for text: String) -> [LauncherItem] {
        let prompt = AIAsk.prompt(from: text)
        guard !prompt.isEmpty else { return [] }
        return [.ask(prompt: prompt, keys: [])]
    }

    /// 任意非网址输入在「匹配推荐」里都可以直接发给 AI 提问
    func suggestions(for text: String) -> [LauncherItem] {
        guard text.count >= 2, WebAddress.url(from: text) == nil else { return [] }
        return [.ask(prompt: text, keys: [])]
    }

    func item(forID id: String) -> LauncherItem? {
        id == AIAsk.targetID ? Self.item : nil
    }

    private static let item = LauncherItem.ask(
        prompt: nil,
        keys: ["提问", "问 AI", "Ask AI", "ask", "ai", "chat"].flatMap(SearchText.keys(for:))
    )
}
