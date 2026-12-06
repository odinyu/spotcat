import AppKit

/// 原生系统快捷指令：锁屏、熄屏、深浅色切换、显示隐藏文件、静音、清空剪贴板、复制本机 IP、清空废纸篓、休眠
enum SystemCommand: String, CaseIterable {
    case lockScreen
    case sleepDisplay
    case toggleDarkMode
    case toggleHiddenFiles
    case toggleMute
    case clearClipboard
    case copyLocalIP
    case emptyTrash
    case sleep

    var id: String { "sys:\(rawValue)" }

    var title: String {
        let zh = L10n.language == "zh-Hans"
        switch self {
        case .lockScreen: return zh ? "锁定屏幕" : "Lock Screen"
        case .sleepDisplay: return zh ? "关闭显示器" : "Sleep Display"
        case .toggleDarkMode: return zh ? "切换深浅色模式" : "Toggle Dark Mode"
        case .toggleHiddenFiles: return zh ? "显示/隐藏隐藏文件" : "Toggle Hidden Files"
        case .toggleMute: return zh ? "静音 / 取消静音" : "Toggle Mute"
        case .clearClipboard: return zh ? "清空当前剪贴板" : "Clear Clipboard"
        case .copyLocalIP: return zh ? "复制本机 IP" : "Copy Local IP"
        case .emptyTrash: return zh ? "清空废纸篓" : "Empty Trash"
        case .sleep: return zh ? "系统休眠" : "Sleep Mac"
        }
    }

    var subtitle: String? {
        guard requiresConfirm else { return nil }
        return L10n.language == "zh-Hans" ? "需要二次确认" : "Requires confirmation"
    }

    var requiresConfirm: Bool {
        switch self {
        case .emptyTrash, .sleep: return true
        default: return false
        }
    }

    var keepsLauncherOpen: Bool {
        switch self {
        case .clearClipboard, .copyLocalIP: return true
        default: return false
        }
    }

    var icon: (symbol: String, color: NSColor) {
        switch self {
        case .lockScreen: return ("lock.fill", .systemBlue)
        case .sleepDisplay: return ("moon.zzz.fill", .systemIndigo)
        case .toggleDarkMode: return ("circle.lefthalf.filled", .systemPurple)
        case .toggleHiddenFiles: return ("eye.slash.fill", .systemTeal)
        case .toggleMute: return ("speaker.slash.fill", .systemOrange)
        case .clearClipboard: return ("trash.slash.fill", .systemGray)
        case .copyLocalIP: return ("network", .systemGreen)
        case .emptyTrash: return ("trash.fill", .systemRed)
        case .sleep: return ("power", .systemRed)
        }
    }

    var searchKeys: [String] {
        let phrases: [String]
        switch self {
        case .lockScreen:
            phrases = ["锁定屏幕", "锁屏", "Lock Screen", "lock"]
        case .sleepDisplay:
            phrases = ["关闭显示器", "息屏", "熄屏", "Sleep Display", "display sleep"]
        case .toggleDarkMode:
            phrases = ["切换深浅色模式", "深色模式", "暗黑模式", "浅色模式", "Toggle Dark Mode", "dark mode", "appearance"]
        case .toggleHiddenFiles:
            phrases = ["显示/隐藏隐藏文件", "隐藏文件", "显示隐藏文件", "Toggle Hidden Files", "hidden files", "dotfiles"]
        case .toggleMute:
            phrases = ["静音 / 取消静音", "静音", "取消静音", "Toggle Mute", "mute", "volume"]
        case .clearClipboard:
            phrases = ["清空当前剪贴板", "清空剪贴板", "Clear Clipboard"]
        case .copyLocalIP:
            phrases = ["复制本机 IP", "本机IP", "局域网IP", "Copy Local IP", "ip address"]
        case .emptyTrash:
            phrases = ["清空废纸篓", "清废纸篓", "废纸篓", "Empty Trash", "trash"]
        case .sleep:
            phrases = ["系统休眠", "休眠", "睡眠", "Sleep Mac", "sleep"]
        }
        return phrases.flatMap(SearchText.keys(for:))
    }

    func execute(completion: @escaping (String?) -> Void) {
        let zh = L10n.language == "zh-Hans"
        switch self {
        case .lockScreen:
            Self.lockScreenNow()
            completion(nil)
        case .sleepDisplay:
            Self.runAsync("/usr/bin/pmset", ["displaysleepnow"])
            completion(nil)
        case .toggleDarkMode:
            Self.runAsync("/usr/bin/osascript", [
                "-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode",
            ])
            completion(nil)
        case .toggleHiddenFiles:
            DispatchQueue.global(qos: .userInitiated).async {
                let show = Self.readFinderShowAllFiles()
                Self.runSync("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", show ? "FALSE" : "TRUE"])
                Self.runSync("/usr/bin/killall", ["Finder"])
                DispatchQueue.main.async { completion(nil) }
            }
        case .toggleMute:
            Self.runAsync("/usr/bin/osascript", [
                "-e", "set volume output muted (not (output muted of (get volume settings)))",
            ])
            completion(nil)
        case .clearClipboard:
            NSPasteboard.general.clearContents()
            completion(zh ? "✓ 已清空当前剪贴板" : "✓ Clipboard cleared")
        case .copyLocalIP:
            if let ip = Self.localIPv4() {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(ip, forType: .string)
                completion(zh ? "✓ 已复制本机 IP：\(ip)" : "✓ Copied IP: \(ip)")
            } else {
                NSSound.beep()
                completion(zh ? "未获取到局域网 IP" : "No local IP found")
            }
        case .emptyTrash:
            confirm(
                message: zh ? "确定要清空废纸篓吗？" : "Empty the Trash?",
                info: zh ? "此操作不可撤销，废纸篓中的所有文件将被永久移除。" : "This action cannot be undone.",
                actionTitle: zh ? "清空废纸篓" : "Empty Trash"
            ) {
                Self.runAsync("/usr/bin/osascript", ["-e", "tell application \"Finder\" to empty trash"])
            }
            completion(nil)
        case .sleep:
            confirm(
                message: zh ? "确定要让 Mac 进入休眠吗？" : "Put Mac to sleep?",
                info: zh ? "当前网络连接和部分后台任务可能会暂停。" : "Active connections may pause while sleeping.",
                actionTitle: zh ? "立即休眠" : "Sleep"
            ) {
                Self.runAsync("/usr/bin/pmset", ["sleepnow"])
            }
            completion(nil)
        }
    }

    private func confirm(message: String, info: String, actionTitle: String, onConfirm: @escaping () -> Void) {
        let zh = L10n.language == "zh-Hans"
        DispatchQueue.main.async {
            if #available(macOS 14.0, *) {
                NSApp.activate()
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = message
            alert.informativeText = info
            alert.addButton(withTitle: actionTitle)
            alert.addButton(withTitle: zh ? "取消" : "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                onConfirm()
            }
        }
    }

    private static func lockScreenNow() {
        let path = "/System/Library/PrivateFrameworks/login.framework/Versions/A/login"
        if let handle = dlopen(path, RTLD_LAZY),
           let sym = dlsym(handle, "SACLockScreenImmediate") {
            let fn = unsafeBitCast(sym, to: (@convention(c) () -> Void).self)
            fn()
            return
        }
        runAsync("/usr/bin/pmset", ["displaysleepnow"])
    }

    private static func readFinderShowAllFiles() -> Bool {
        if let val = UserDefaults(suiteName: "com.apple.finder")?.object(forKey: "AppleShowAllFiles") {
            if let boolVal = val as? Bool { return boolVal }
            if let str = val as? String { return ["1", "true", "yes"].contains(str.lowercased()) }
        }
        return false
    }

    private static func localIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 else {
                continue
            }
            let ip = String(cString: hostname)
            let name = String(cString: current.pointee.ifa_name)
            if name == "en0" || name == "en1" { return ip }
            if fallback == nil { fallback = ip }
        }
        return fallback
    }

    private static func runAsync(_ launchPath: String, _ arguments: [String]) {
        DispatchQueue.global(qos: .userInitiated).async {
            runSync(launchPath, arguments)
        }
    }

    private static func runSync(_ launchPath: String, _ arguments: [String]) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: launchPath)
        task.arguments = arguments
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
    }
}

final class SystemCommandsExtension: BuiltinExtension {
    let id = "builtin.system"
    var name: String { L10n.language == "zh-Hans" ? "系统指令" : "System Commands" }
    var description: String { L10n.language == "zh-Hans" ? "锁屏、休眠、切换深浅色、隐藏文件、静音与系统工具" : "Lock screen, sleep, dark mode, hidden files, mute and system tools" }
    let icon: (symbol: String, color: NSColor) = ("switch.2", .systemGray)

    func items(query: String) -> [LauncherItem] {
        SystemCommand.allCases.map { .systemCommand($0) }
    }

    func item(forID id: String) -> LauncherItem? {
        guard id.hasPrefix("sys:") else { return nil }
        let raw = String(id.dropFirst(4))
        return SystemCommand(rawValue: raw).map { .systemCommand($0) }
    }

    var shortcutTargets: [(id: String, title: String)] {
        SystemCommand.allCases.map { ($0.id, $0.title) }
    }
}
