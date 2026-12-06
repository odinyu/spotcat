import AppKit
import Carbon.HIToolbox
import Quartz

/// 文件快速预览（⌘Y）：在启动器面板上方呼出系统 Quick Look，支持预览窗口内上下方向键切换条目
final class QuickLookPreviewer: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookPreviewer()

    private var currentURL: URL?
    var onMoveSelection: ((Int) -> Void)?
    var onClose: (() -> Void)?

    var isVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }

    func toggle(url: URL, above window: NSWindow) {
        if isVisible, currentURL == url {
            close()
            return
        }
        currentURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.currentPreviewItemIndex = 0
        panel.level = NSWindow.Level(rawValue: max(window.level.rawValue + 1, NSWindow.Level.floating.rawValue + 1))
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func update(url: URL?) {
        guard isVisible else { return }
        guard let url else {
            close()
            return
        }
        currentURL = url
        QLPreviewPanel.shared().reloadData()
    }

    func close() {
        guard isVisible else { return }
        QLPreviewPanel.shared().orderOut(nil)
        onClose?()
    }

    func beginControl(_ panel: QLPreviewPanel) {
        panel.dataSource = self
        panel.delegate = self
    }

    func endControl(_ panel: QLPreviewPanel) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        currentURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        currentURL as NSURL?
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == UInt16(kVK_Escape) || event.keyCode == UInt16(kVK_Space) {
            close()
            return true
        }
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "y" {
            close()
            return true
        }
        if mods.isEmpty, event.keyCode == UInt16(kVK_DownArrow) {
            onMoveSelection?(1)
            return true
        }
        if mods.isEmpty, event.keyCode == UInt16(kVK_UpArrow) {
            onMoveSelection?(-1)
            return true
        }
        return false
    }
}
