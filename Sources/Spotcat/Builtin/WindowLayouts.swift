import AppKit

/// 窗口排布：搜索「左半屏」改当前窗口；搜应用名列出它的窗口；两者写在一起（如「safari 左半屏」）则改那个应用的窗口
final class WindowLayoutsExtension: BuiltinExtension {
    let id = "builtin.windows"
    var name: String { "窗口" }
    var description: String { "调整当前窗口的大小和位置" }
    let icon: (symbol: String, color: NSColor) = ("macwindow", .systemBlue)

    /// 中英文都放进搜索键，不跟着界面语言变
    private static let actions: [(id: String, title: String, aliases: [String])] = [
        ("window:leftHalf", "左半屏", ["Left Half"]),
        ("window:rightHalf", "右半屏", ["Right Half"]),
        ("window:topHalf", "上半屏", ["Top Half"]),
        ("window:bottomHalf", "下半屏", ["Bottom Half"]),
        ("window:topLeft", "左上角", ["Top Left"]),
        ("window:topRight", "右上角", ["Top Right"]),
        ("window:bottomLeft", "左下角", ["Bottom Left"]),
        ("window:bottomRight", "右下角", ["Bottom Right"]),
        ("window:leftThird", "左侧三分之一", ["Left Third"]),
        ("window:centerThird", "中间三分之一", ["Center Third"]),
        ("window:rightThird", "右侧三分之一", ["Right Third"]),
        ("window:leftTwoThirds", "左侧三分之二", ["Left Two Thirds", "First Two Thirds"]),
        ("window:rightTwoThirds", "右侧三分之二", ["Right Two Thirds", "Last Two Thirds"]),
        ("window:maximize", "最大化", ["Maximize", "Full Screen"]),
        ("window:almostMaximize", "几乎最大化", ["Almost Maximize", "Reasonable Size"]),
        ("window:center", "居中", ["Center"]),
        ("window:restore", "恢复原大小", ["Restore", "Undo"]),
        ("window:nextDisplay", "下一台显示器", ["Next Display"]),
        ("window:previousDisplay", "上一台显示器", ["Previous Display"]),
    ]

    static func symbolName(for actionID: String) -> String {
        switch actionID {
        case "window:leftHalf", "window:leftThird", "window:leftTwoThirds":
            return "rectangle.lefthalf.filled"
        case "window:rightHalf", "window:rightThird", "window:rightTwoThirds":
            return "rectangle.righthalf.filled"
        case "window:topHalf":
            return "rectangle.tophalf.filled"
        case "window:bottomHalf":
            return "rectangle.bottomhalf.filled"
        case "window:topLeft", "window:topRight", "window:bottomLeft", "window:bottomRight":
            return "rectangle.split.2x2"
        case "window:centerThird":
            return "rectangle.split.3x1"
        case "window:maximize":
            return "arrow.up.left.and.arrow.down.right"
        case "window:almostMaximize":
            return "rectangle.inset.filled"
        case "window:center":
            return "rectangle.center.inset.filled"
        case "window:restore":
            return "arrow.uturn.backward"
        case "window:nextDisplay", "window:previousDisplay":
            return "display.2"
        default:
            return "macwindow"
        }
    }

    var shortcutTargets: [(id: String, title: String)] {
        Self.actions.map { ($0.id, $0.title) }
    }

    func items(query: String) -> [LauncherItem] {
        var items = Self.actions.map { action in
            LauncherItem.windowAction(id: action.id, title: action.title, keys: Self.keys(action.title, action.aliases))
        }
        let windows = WindowLayout.listedWindows()
        items += windows.map { window in
            LauncherItem.windowAction(id: window.id, title: window.label, keys: SearchText.keys(for: window.appName) + SearchText.keys(for: window.title))
        }
        items += Self.combined(query: query, windows: windows)
        return items
    }

    func item(forID id: String) -> LauncherItem? {
        if let action = Self.actions.first(where: { $0.id == id }) {
            return .windowAction(id: id, title: action.title, keys: Self.keys(action.title, action.aliases))
        }
        if id.hasPrefix("win:") {
            guard let window = WindowLayout.listedWindows().first(where: { $0.id == id }) else { return nil }
            return .windowAction(id: id, title: window.label, keys: [])
        }
        guard let at = id.firstIndex(of: "@") else { return nil }
        let actionID = String(id[..<at])
        let windowID = String(id[id.index(after: at)...])
        guard let action = Self.actions.first(where: { $0.id == actionID }),
              let window = WindowLayout.listedWindows().first(where: { $0.id == windowID }) else { return nil }
        return .windowAction(id: id, title: "\(action.title) · \(window.appName)", keys: [])
    }

    /// query 已小写、去空白。动作名和应用名各自都在里面才生成「左半屏 · Safari」
    private static func combined(query: String, windows: [WindowLayout.ListedWindow]) -> [LauncherItem] {
        guard query.count >= 3, !windows.isEmpty else { return [] }
        var items: [LauncherItem] = []
        for action in actions {
            let aliases = ([action.title] + action.aliases).map { $0.lowercased().filter { !$0.isWhitespace } }
            for alias in aliases where alias.count >= 2 && query.contains(alias) {
                let rest = query.replacingOccurrences(of: alias, with: "")
                guard rest.count >= 2 else { continue }
                for window in windows where matches(app: window.appCompact, rest: rest) {
                    items.append(.windowAction(
                        id: "\(action.id)@\(window.id)",
                        title: "\(action.title) · \(window.appName)",
                        keys: [action.title, window.appName, action.title + window.appName]
                    ))
                    if items.count == 4 { return items }
                }
            }
        }
        return items
    }

    private static func matches(app: String, rest: String) -> Bool {
        guard app.count >= 2 else { return false }
        if app.hasPrefix(rest) || rest.hasPrefix(app) { return true }
        return rest.count >= 3 && app.contains(rest)
    }

    private static func keys(_ title: String, _ aliases: [String]) -> [String] {
        ([title, "窗口", "Window"] + aliases).flatMap(SearchText.keys(for:))
    }
}
