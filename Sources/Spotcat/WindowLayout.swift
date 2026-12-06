import AppKit
import ApplicationServices

/// 窗口排布：把当前前台 App 的焦点窗口摆到屏幕的固定位置。
/// 只由外部快捷键或搜索条目调用，启动时不需要注册任何东西。
enum WindowLayout {
    /// 启动时调用。权限提示放到真正执行动作时，避免一打开 App 就弹辅助功能框
    static func install() {}

    /// 一个正在运行的窗口。id 只在这一次列举里有效，窗口关掉就失效
    struct ListedWindow {
        let id: String
        let appName: String
        let title: String

        var label: String {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed == appName ? appName : "\(appName) — \(trimmed)"
        }

        var appCompact: String { appName.lowercased().filter { !$0.isWhitespace } }
    }

    private static var listedCache: (at: Date, windows: [ListedWindow])?

    /// 搜索时列出别的应用窗口。没有辅助功能权限就返回空，不在输入过程中弹授权框
    static func listedWindows() -> [ListedWindow] {
        if let listedCache, Date().timeIntervalSince(listedCache.at) < 1 { return listedCache.windows }
        let windows = AXIsProcessTrusted() ? collectWindows() : []
        listedCache = (Date(), windows)
        return windows
    }

    /// 认识 window:*、window:*@win:pid:index 和 win:pid:index。
    /// 没有辅助功能权限时仍返回 true：动作已被识别，只是系统会弹出授权提示
    static func handle(targetID: String) -> Bool {
        if targetID.hasPrefix("win:") {
            let run = { raise(targetID) }
            if Thread.isMainThread { run() } else { DispatchQueue.main.async(execute: run) }
            return true
        }

        let actionID: String
        let windowID: String?
        if let at = targetID.firstIndex(of: "@"), targetID.hasPrefix("window:") {
            actionID = String(targetID[..<at])
            windowID = String(targetID[targetID.index(after: at)...])
        } else {
            actionID = targetID
            windowID = nil
        }
        guard let action = Action(rawValue: actionID) else { return false }

        let run = { perform(action, windowID: windowID) }
        if Thread.isMainThread {
            run()
        } else {
            // AX 调用和权限提示都必须在主线程
            DispatchQueue.main.async(execute: run)
        }
        return true
    }

    // MARK: - 动作

    private enum Action: String {
        case leftHalf = "window:leftHalf"
        case rightHalf = "window:rightHalf"
        case topHalf = "window:topHalf"
        case bottomHalf = "window:bottomHalf"
        case topLeft = "window:topLeft"
        case topRight = "window:topRight"
        case bottomLeft = "window:bottomLeft"
        case bottomRight = "window:bottomRight"
        case leftThird = "window:leftThird"
        case centerThird = "window:centerThird"
        case rightThird = "window:rightThird"
        case leftTwoThirds = "window:leftTwoThirds"
        case rightTwoThirds = "window:rightTwoThirds"
        case maximize = "window:maximize"
        case almostMaximize = "window:almostMaximize"
        case center = "window:center"
        case restore = "window:restore"
        case nextDisplay = "window:nextDisplay"
        case previousDisplay = "window:previousDisplay"
    }

    /// 记住每个窗口上次排布前的位置和大小，供「恢复原大小」使用
    private static var previousFrames: [(element: AXUIElement, frame: CGRect)] = []

    /// 获取 win:pid:index 或 window:*@win:pid:index 对应的应用图标
    static func appIcon(forWindowID id: String) -> NSImage? {
        let winPart: String
        if let at = id.firstIndex(of: "@") {
            winPart = String(id[id.index(after: at)...])
        } else {
            winPart = id
        }
        guard let pid = pid(of: winPart),
              let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        return app.icon
    }

    private static func perform(_ action: Action, windowID: String?) {
        guard requestAccessibility() else { return }
        // 指定了窗口却已经关掉时，不要退回去改当前焦点窗口
        let window = windowID == nil ? focusedWindow() : resolve(windowID!)
        guard let window, let current = frame(of: window),
              let screen = screen(containing: current) else { return }

        if action == .restore {
            guard let index = previousFrames.firstIndex(where: { CFEqual($0.element, window) }) else { return }
            let saved = previousFrames.remove(at: index).frame
            setFrame(saved, of: window)
            return
        }

        let frame: CGRect?
        switch action {
        case .nextDisplay:
            frame = adjacentDisplayFrame(current: current, screen: screen, step: 1)
        case .previousDisplay:
            frame = adjacentDisplayFrame(current: current, screen: screen, step: -1)
        default:
            frame = targetFrame(for: action, current: current, visible: axRect(from: screen.visibleFrame))
        }
        guard let frame else { return }
        rememberPreviousFrame(current, for: window)
        setFrame(frame, of: window)
    }

    private static func rememberPreviousFrame(_ frame: CGRect, for window: AXUIElement) {
        previousFrames.removeAll { CFEqual($0.element, window) }
        previousFrames.insert((window, frame), at: 0)
        if previousFrames.count > 32 { previousFrames.removeLast() }
    }

    /// 把窗口拉到前台。搜索里选中某个应用的窗口时用
    private static func raise(_ id: String) {
        guard requestAccessibility(), let window = resolve(id) else { return }
        if let pid = pid(of: id), let app = NSRunningApplication(processIdentifier: pid) {
            app.activate(options: [.activateIgnoringOtherApps])
        }
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }

    private static func pid(of id: String) -> pid_t? {
        let parts = id.split(separator: ":")
        guard parts.count == 3, parts[0] == "win" else { return nil }
        return pid_t(String(parts[1]))
    }

    /// 按列举时的顺序找回窗口。窗口数变了就对不上，宁可什么都不做
    private static func resolve(_ id: String) -> AXUIElement? {
        guard let pid = pid(of: id) else { return nil }
        let index = Int(String(id.split(separator: ":").last ?? ""))
        guard let index else { return nil }
        let element = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], windows.indices.contains(index) else { return nil }
        return windows[index]
    }

    private static func collectWindows() -> [ListedWindow] {
        let own = ProcessInfo.processInfo.processIdentifier
        var listed: [ListedWindow] = []
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != own {
            if listed.count >= 40 { break }
            let element = AXUIElementCreateApplication(app.processIdentifier)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? [AXUIElement] else { continue }
            let appName = app.localizedName ?? ""
            guard !appName.isEmpty else { continue }
            for (index, window) in windows.prefix(6).enumerated() {
                var title = ""
                var titleValue: CFTypeRef?
                if AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleValue) == .success,
                   let text = titleValue as? String {
                    title = text
                }
                if title.isEmpty, windows.count > 1 { continue }
                listed.append(ListedWindow(id: "win:\(app.processIdentifier):\(index)", appName: appName, title: title))
                if listed.count >= 40 { break }
            }
        }
        return listed
    }

    /// 没有权限时带上系统授权提示；有权限时这一步不会弹框
    private static func requestAccessibility() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - 前台窗口

    private static func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }

        let element = AXUIElementCreateApplication(app.processIdentifier)
        if let window = windowAttribute(element, kAXFocusedWindowAttribute) {
            return window
        }
        // 有些 App 的焦点不在窗口上（如刚启动），退回到第一个窗口
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        return windows.first
    }

    private static func windowAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let positionValue = attributeValue(window, kAXPositionAttribute),
              let sizeValue = attributeValue(window, kAXSizeAttribute),
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func attributeValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func setFrame(_ frame: CGRect, of window: AXUIElement) {
        // 先定位再定大小，若跨屏或应用受原屏约束导致未对齐，补设一次位置和尺寸
        applyPosition(frame.origin, to: window)
        applySize(frame.size, to: window)
        if let actual = Self.frame(of: window),
           abs(actual.origin.x - frame.origin.x) > 4 || abs(actual.origin.y - frame.origin.y) > 4
           || abs(actual.size.width - frame.size.width) > 4 || abs(actual.size.height - frame.size.height) > 4 {
            applyPosition(frame.origin, to: window)
            applySize(frame.size, to: window)
        }
    }

    private static func applyPosition(_ origin: CGPoint, to window: AXUIElement) {
        var point = origin
        if let value = AXValueCreate(.cgPoint, &point) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
    }

    private static func applySize(_ size: CGSize, to window: AXUIElement) {
        var s = size
        if let value = AXValueCreate(.cgSize, &s) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
    }

    // MARK: - 屏幕

    /// AX 的全局坐标原点在左上角、y 向下；NSScreen 在左下角、y 向上
    private static var mainScreenTop: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    private static func axRect(from rect: NSRect) -> CGRect {
        CGRect(x: rect.minX, y: mainScreenTop - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func cocoaRect(from rect: CGRect) -> NSRect {
        NSRect(x: rect.minX, y: mainScreenTop - rect.maxY, width: rect.width, height: rect.height)
    }

    /// 取和窗口重叠面积最大的屏幕，窗口跨屏时按主要所在的那台算
    private static func screen(containing frame: CGRect) -> NSScreen? {
        let rect = cocoaRect(from: frame)
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }

        let best = screens.max { overlap($0.frame, rect) < overlap($1.frame, rect) }
        if let best, overlap(best.frame, rect) > 0 { return best }
        return screens.first { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) }
            ?? NSScreen.main ?? screens.first
    }

    private static func overlap(_ a: NSRect, _ b: NSRect) -> CGFloat {
        let intersection = a.intersection(b)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }

    // MARK: - 目标位置

    private static func targetFrame(for action: Action, current: CGRect, visible: CGRect) -> CGRect? {
        let midX = visible.minX + (visible.width / 2).rounded()
        let midY = visible.minY + (visible.height / 2).rounded()
        let leftThirdX = visible.minX + (visible.width / 3).rounded()
        let rightThirdX = visible.minX + ((visible.width * 2) / 3).rounded()

        switch action {
        case .leftHalf:
            return CGRect(x: visible.minX, y: visible.minY, width: midX - visible.minX, height: visible.height)
        case .rightHalf:
            return CGRect(x: midX, y: visible.minY, width: visible.maxX - midX, height: visible.height)
        case .topHalf:
            return CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: midY - visible.minY)
        case .bottomHalf:
            return CGRect(x: visible.minX, y: midY, width: visible.width, height: visible.maxY - midY)
        case .topLeft:
            return CGRect(x: visible.minX, y: visible.minY, width: midX - visible.minX, height: midY - visible.minY)
        case .topRight:
            return CGRect(x: midX, y: visible.minY, width: visible.maxX - midX, height: midY - visible.minY)
        case .bottomLeft:
            return CGRect(x: visible.minX, y: midY, width: midX - visible.minX, height: visible.maxY - midY)
        case .bottomRight:
            return CGRect(x: midX, y: midY, width: visible.maxX - midX, height: visible.maxY - midY)
        case .leftThird:
            return CGRect(x: visible.minX, y: visible.minY, width: leftThirdX - visible.minX, height: visible.height)
        case .centerThird:
            return CGRect(x: leftThirdX, y: visible.minY, width: rightThirdX - leftThirdX, height: visible.height)
        case .rightThird:
            return CGRect(x: rightThirdX, y: visible.minY, width: visible.maxX - rightThirdX, height: visible.height)
        case .leftTwoThirds:
            return CGRect(x: visible.minX, y: visible.minY, width: rightThirdX - visible.minX, height: visible.height)
        case .rightTwoThirds:
            return CGRect(x: leftThirdX, y: visible.minY, width: visible.maxX - leftThirdX, height: visible.height)
        case .maximize:
            return visible
        case .almostMaximize:
            let insetX = (visible.width * 0.05).rounded()
            let insetY = (visible.height * 0.05).rounded()
            return visible.insetBy(dx: insetX, dy: insetY)
        case .center:
            let size = CGSize(width: min(current.width, visible.width), height: min(current.height, visible.height))
            return CGRect(x: visible.minX + ((visible.width - size.width) / 2).rounded(),
                          y: visible.minY + ((visible.height - size.height) / 2).rounded(),
                          width: size.width, height: size.height)
        case .restore, .nextDisplay, .previousDisplay:
            return nil
        }
    }

    /// 按 minX 排序找相邻屏幕，保持窗口在原来可见区域里的相对位置和大小，再夹进目标屏幕
    private static func adjacentDisplayFrame(current: CGRect, screen: NSScreen, step: Int) -> CGRect? {
        let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
        guard screens.count > 1, let index = screens.firstIndex(where: { $0 === screen }) else { return nil }

        let target = screens[(index + step + screens.count) % screens.count]
        let source = axRect(from: screen.visibleFrame)
        let destination = axRect(from: target.visibleFrame)

        let relativeX = source.width > 0 ? (current.minX - source.minX) / source.width : 0
        let relativeY = source.height > 0 ? (current.minY - source.minY) / source.height : 0
        let width = min(current.width, destination.width)
        let height = min(current.height, destination.height)
        let x = min(max(destination.minX + relativeX * destination.width, destination.minX), destination.maxX - width)
        let y = min(max(destination.minY + relativeY * destination.height, destination.minY), destination.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
