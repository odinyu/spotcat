import Foundation

/// 唤起提问的唯一入口。搜索框、快捷键和以后的调用都走这里。
/// 换模型、换对话窗口或接别的服务时，只替换 `handler`，不要改搜索和快捷键。
/// 现在的默认实现在 LauncherController：打开已有的对话窗口，用设置里配好的模型。
enum AIAsk {
    static let targetID = "ai:ask"

    struct Request {
        var prompt: String
        /// 有内容时直接发出去；空内容只打开输入框
        var send: Bool
    }

    static var handler: ((Request) -> Void)?

    static func recognizes(_ targetID: String) -> Bool {
        targetID == Self.targetID || targetID == LauncherItem.chatID
    }

    /// 快捷键：打开空的提问。认识就返回 true，handler 还没接上时也不会落到别的入口。
    static func handle(targetID: String) -> Bool {
        guard recognizes(targetID) else { return false }
        ask(Request(prompt: "", send: false))
        return true
    }

    static func ask(_ request: Request) {
        let run: () -> Void = { _ = handler?(request) }
        if Thread.isMainThread {
            run()
        } else {
            DispatchQueue.main.async(execute: run)
        }
    }

    /// 把「提问 天气」「ask weather」这种搜索词剔掉，剩下的才是要问的话。只输入命令本身时返回空。
    static func prompt(from raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        let prefixes = ["ask ai", "提问", "ask", "ai", "问"]
        for prefix in prefixes where lower == prefix || lower.hasPrefix(prefix + " ") {
            return text.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }
}
