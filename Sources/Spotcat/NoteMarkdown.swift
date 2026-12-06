import AppKit

/// 临时笔记显式 sRGB 调色板：配合 `usesAdaptiveColorMappingForDarkAppearance = false` 避免系统暗色重映射反色。
struct NotePalette {
    let paper: NSColor
    let barBg: NSColor
    let ink: NSColor
    let secondaryInk: NSColor
    let muted: NSColor
    let quoteInk: NSColor
    let accent: NSColor
    let codeInk: NSColor
    let codeBlockInk: NSColor
    let codeBg: NSColor
    let codeBlockBg: NSColor
    let checkedInk: NSColor
    let hairline: NSColor
    let pillBg: NSColor
    let pillHoverBg: NSColor
    let pillActiveBg: NSColor
    let pillBorder: NSColor
    let pillActiveBorder: NSColor
    let selectionBg: NSColor
    let cardBg: NSColor
    let cardBorder: NSColor
    let rowHoverBg: NSColor
    let rowSelectedBg: NSColor
    let toolHoverBg: NSColor

    static let dark = NotePalette(
        paper: NSColor(srgbRed: 0.13, green: 0.135, blue: 0.148, alpha: 1),
        barBg: NSColor(srgbRed: 0.115, green: 0.118, blue: 0.13, alpha: 1),
        ink: NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1),
        secondaryInk: NSColor(srgbRed: 0.68, green: 0.70, blue: 0.75, alpha: 1),
        muted: NSColor(srgbRed: 0.45, green: 0.47, blue: 0.52, alpha: 1),
        quoteInk: NSColor(srgbRed: 0.73, green: 0.76, blue: 0.81, alpha: 1),
        accent: NSColor(srgbRed: 1.0, green: 0.435, blue: 0.478, alpha: 1),
        codeInk: NSColor(srgbRed: 0.98, green: 0.75, blue: 0.50, alpha: 1),
        codeBlockInk: NSColor(srgbRed: 0.88, green: 0.91, blue: 0.97, alpha: 1),
        codeBg: NSColor(srgbRed: 0.22, green: 0.225, blue: 0.25, alpha: 1),
        codeBlockBg: NSColor(srgbRed: 0.10, green: 0.105, blue: 0.12, alpha: 1),
        checkedInk: NSColor(srgbRed: 0.50, green: 0.52, blue: 0.56, alpha: 1),
        hairline: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.085),
        pillBg: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.065),
        pillHoverBg: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.12),
        pillActiveBg: NSColor(srgbRed: 1.0, green: 0.435, blue: 0.478, alpha: 0.18),
        pillBorder: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.10),
        pillActiveBorder: NSColor(srgbRed: 1.0, green: 0.435, blue: 0.478, alpha: 0.36),
        selectionBg: NSColor(srgbRed: 1.0, green: 0.435, blue: 0.478, alpha: 0.28),
        cardBg: NSColor(srgbRed: 0.155, green: 0.16, blue: 0.178, alpha: 1),
        cardBorder: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.11),
        rowHoverBg: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.065),
        rowSelectedBg: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.12),
        toolHoverBg: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.09)
    )

    static let light = NotePalette(
        paper: NSColor(srgbRed: 0.975, green: 0.976, blue: 0.985, alpha: 1),
        barBg: NSColor(srgbRed: 0.955, green: 0.957, blue: 0.968, alpha: 1),
        ink: NSColor(srgbRed: 0.12, green: 0.13, blue: 0.16, alpha: 1),
        secondaryInk: NSColor(srgbRed: 0.36, green: 0.38, blue: 0.44, alpha: 1),
        muted: NSColor(srgbRed: 0.54, green: 0.56, blue: 0.62, alpha: 1),
        quoteInk: NSColor(srgbRed: 0.34, green: 0.37, blue: 0.43, alpha: 1),
        accent: NSColor(srgbRed: 0.965, green: 0.369, blue: 0.416, alpha: 1),
        codeInk: NSColor(srgbRed: 0.74, green: 0.31, blue: 0.15, alpha: 1),
        codeBlockInk: NSColor(srgbRed: 0.18, green: 0.20, blue: 0.26, alpha: 1),
        codeBg: NSColor(srgbRed: 0.905, green: 0.912, blue: 0.935, alpha: 1),
        codeBlockBg: NSColor(srgbRed: 0.925, green: 0.93, blue: 0.948, alpha: 1),
        checkedInk: NSColor(srgbRed: 0.56, green: 0.58, blue: 0.63, alpha: 1),
        hairline: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.08),
        pillBg: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.045),
        pillHoverBg: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.085),
        pillActiveBg: NSColor(srgbRed: 0.965, green: 0.369, blue: 0.416, alpha: 0.13),
        pillBorder: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.09),
        pillActiveBorder: NSColor(srgbRed: 0.965, green: 0.369, blue: 0.416, alpha: 0.34),
        selectionBg: NSColor(srgbRed: 0.965, green: 0.369, blue: 0.416, alpha: 0.22),
        cardBg: NSColor(srgbRed: 0.99, green: 0.99, blue: 0.995, alpha: 1),
        cardBorder: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.10),
        rowHoverBg: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.05),
        rowSelectedBg: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.09),
        toolHoverBg: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.07)
    )

    static func current(for appearance: NSAppearance? = nil) -> NotePalette {
        let effective = appearance ?? NSApp.effectiveAppearance
        return effective.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }
}

/// 临时笔记的轻量原生 Markdown 渲染器：
/// - `applyLive(to:palette:)`: 编辑态实时就地着色（不改字符内容，保留光标、撤销栈和输入法组字）
/// - `renderPreview(_:palette:)`: 预览态生成隐藏语法符号的纯净富文本（支持点击链接）
enum NoteMarkdown {
    static let baseParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4.5
        return style
    }()

    private static let quoteParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4.5
        style.firstLineHeadIndent = 12
        style.headIndent = 12
        return style
    }()

    private static let listParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4.5
        style.headIndent = 18
        return style
    }()

    private static let codeParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.firstLineHeadIndent = 10
        style.headIndent = 10
        return style
    }()

    private static func headingParagraphStyle(level: Int) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.paragraphSpacingBefore = level == 1 ? 8 : 6
        style.paragraphSpacing = 4
        return style
    }

    private static func headingFont(level: Int) -> NSFont {
        switch level {
        case 1: return .systemFont(ofSize: 21, weight: .bold)
        case 2: return .systemFont(ofSize: 18, weight: .semibold)
        case 3: return .systemFont(ofSize: 16.5, weight: .semibold)
        default: return .systemFont(ofSize: 15.5, weight: .semibold)
        }
    }

    private static func monoFont(size: CGFloat) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    // MARK: - 预编译正则

    private static let headingRegex = try! NSRegularExpression(pattern: "^(#{1,6})\\s+(.*)$")
    private static let hrRegex = try! NSRegularExpression(pattern: "^\\s*(?:[-*_]\\s*){3,}$")
    private static let quoteRegex = try! NSRegularExpression(pattern: "^(\\s*>\\s?)(.*)$")
    private static let taskRegex = try! NSRegularExpression(pattern: "^(\\s*[-*+]\\s+\\[([ xX])\\]\\s+)(.*)$")
    private static let ulRegex = try! NSRegularExpression(pattern: "^(\\s*[-*+]\\s+)(.*)$")
    private static let olRegex = try! NSRegularExpression(pattern: "^(\\s*\\d+\\.\\s+)(.*)$")
    private static let fenceRegex = try! NSRegularExpression(pattern: "^\\s*```")

    private static let inlineCodeRegex = try! NSRegularExpression(pattern: "`([^`\\n]+)`")
    private static let linkRegex = try! NSRegularExpression(pattern: "\\[([^\\]\\n]+)\\]\\(([^)\\s\\n]+)\\)")
    private static let boldAsteriskRegex = try! NSRegularExpression(pattern: "\\*\\*([^*\\n]+)\\*\\*")
    private static let boldUnderscoreRegex = try! NSRegularExpression(pattern: "__([^_\\n]+)__")
    private static let italicRegex = try! NSRegularExpression(pattern: "(?<!\\*)\\*([^*\\n]+)\\*(?!\\*)")
    private static let strikeRegex = try! NSRegularExpression(pattern: "~~([^~\\n]+)~~")
    private static let underlineRegex = try! NSRegularExpression(pattern: "<u>([^<\\n]+)</u>")

    // MARK: - 编辑态实时渲染

    static func applyLive(to storage: NSTextStorage, palette: NotePalette = .current()) {
        let total = storage.length
        guard total > 0 else { return }
        let fullRange = NSRange(location: 0, length: total)
        let nsText = storage.string as NSString

        storage.beginEditing()
        defer { storage.endEditing() }

        storage.removeAttribute(.backgroundColor, range: fullRange)
        storage.removeAttribute(.strikethroughStyle, range: fullRange)
        storage.removeAttribute(.underlineStyle, range: fullRange)
        storage.removeAttribute(.link, range: fullRange)
        storage.addAttributes([
            .font: NoteTextView.font,
            .foregroundColor: palette.ink,
            .paragraphStyle: baseParagraphStyle,
        ], range: fullRange)

        var inCodeBlock = false
        var pos = 0
        while pos < total {
            var lineEnd = 0
            var contentsEnd = 0
            nsText.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: pos, length: 0))
            let lineRange = NSRange(location: pos, length: max(0, contentsEnd - pos))
            pos = max(lineEnd, pos + 1)
            guard lineRange.length > 0 else { continue }

            if fenceRegex.firstMatch(in: nsText as String, range: lineRange) != nil {
                inCodeBlock.toggle()
                storage.addAttributes([
                    .font: monoFont(size: 13),
                    .foregroundColor: palette.muted,
                    .backgroundColor: palette.codeBlockBg,
                    .paragraphStyle: codeParagraphStyle,
                ], range: lineRange)
                continue
            }

            if inCodeBlock {
                storage.addAttributes([
                    .font: monoFont(size: 13),
                    .foregroundColor: palette.codeBlockInk,
                    .backgroundColor: palette.codeBlockBg,
                    .paragraphStyle: codeParagraphStyle,
                ], range: lineRange)
                continue
            }

            if hrRegex.firstMatch(in: nsText as String, range: lineRange) != nil {
                storage.addAttribute(.foregroundColor, value: palette.muted, range: lineRange)
                continue
            }

            var contentRange = lineRange
            var baseFont = NoteTextView.font
            var strikeAll = false

            if let m = headingRegex.firstMatch(in: nsText as String, range: lineRange) {
                let hashesRange = m.range(at: 1)
                let level = min(6, max(1, hashesRange.length))
                let font = headingFont(level: level)
                baseFont = font
                storage.addAttributes([
                    .font: font,
                    .paragraphStyle: headingParagraphStyle(level: level),
                ], range: lineRange)
                storage.addAttribute(.foregroundColor, value: palette.muted, range: hashesRange)
                contentRange = m.range(at: 2)
            } else if let m = quoteRegex.firstMatch(in: nsText as String, range: lineRange) {
                storage.addAttributes([
                    .foregroundColor: palette.quoteInk,
                    .paragraphStyle: quoteParagraphStyle,
                ], range: lineRange)
                storage.addAttribute(.foregroundColor, value: palette.accent, range: m.range(at: 1))
                contentRange = m.range(at: 2)
            } else if let m = taskRegex.firstMatch(in: nsText as String, range: lineRange) {
                let checked = nsText.substring(with: m.range(at: 2)).lowercased() == "x"
                storage.addAttribute(.paragraphStyle, value: listParagraphStyle, range: lineRange)
                storage.addAttribute(.foregroundColor, value: palette.accent, range: m.range(at: 1))
                contentRange = m.range(at: 3)
                if checked && contentRange.length > 0 {
                    strikeAll = true
                    storage.addAttributes([
                        .foregroundColor: palette.checkedInk,
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    ], range: contentRange)
                }
            } else if let m = ulRegex.firstMatch(in: nsText as String, range: lineRange) {
                storage.addAttribute(.paragraphStyle, value: listParagraphStyle, range: lineRange)
                storage.addAttribute(.foregroundColor, value: palette.accent, range: m.range(at: 1))
                contentRange = m.range(at: 2)
            } else if let m = olRegex.firstMatch(in: nsText as String, range: lineRange) {
                storage.addAttribute(.paragraphStyle, value: listParagraphStyle, range: lineRange)
                storage.addAttribute(.foregroundColor, value: palette.accent, range: m.range(at: 1))
                contentRange = m.range(at: 2)
            }

            if contentRange.length > 0 {
                applyLiveInline(to: storage, text: nsText as String, range: contentRange, baseFont: baseFont, strikeAll: strikeAll, palette: palette)
            }
        }
    }

    private static func applyLiveInline(
        to storage: NSTextStorage,
        text: String,
        range: NSRange,
        baseFont: NSFont,
        strikeAll: Bool,
        palette: NotePalette
    ) {
        var codeRanges: [NSRange] = []

        for m in inlineCodeRegex.matches(in: text, range: range) {
            let full = m.range
            let inner = m.range(at: 1)
            codeRanges.append(full)
            storage.addAttributes([
                .font: monoFont(size: max(12, baseFont.pointSize - 2)),
                .foregroundColor: palette.muted,
                .backgroundColor: palette.codeBg,
            ], range: full)
            if !strikeAll {
                storage.addAttribute(.foregroundColor, value: palette.codeInk, range: inner)
            }
        }

        func overlapsCode(_ candidate: NSRange) -> Bool {
            codeRanges.contains { NSIntersectionRange($0, candidate).length > 0 }
        }

        for m in linkRegex.matches(in: text, range: range) where !overlapsCode(m.range) {
            let full = m.range
            let label = m.range(at: 1)
            storage.addAttribute(.foregroundColor, value: palette.muted, range: full)
            storage.addAttributes([
                .foregroundColor: palette.accent,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ], range: label)
        }

        for regex in [boldAsteriskRegex, boldUnderscoreRegex] {
            for m in regex.matches(in: text, range: range) where !overlapsCode(m.range) {
                let inner = m.range(at: 1)
                let full = m.range
                let prefixLen = inner.location - full.location
                let suffixLoc = inner.location + inner.length
                let suffixLen = (full.location + full.length) - suffixLoc
                if prefixLen > 0 { storage.addAttribute(.foregroundColor, value: palette.muted, range: NSRange(location: full.location, length: prefixLen)) }
                if suffixLen > 0 { storage.addAttribute(.foregroundColor, value: palette.muted, range: NSRange(location: suffixLoc, length: suffixLen)) }
                addFontTrait(.boldFontMask, to: storage, range: inner)
            }
        }

        for m in italicRegex.matches(in: text, range: range) where !overlapsCode(m.range) {
            let inner = m.range(at: 1)
            let full = m.range
            let prefixLen = inner.location - full.location
            let suffixLoc = inner.location + inner.length
            let suffixLen = (full.location + full.length) - suffixLoc
            if prefixLen > 0 { storage.addAttribute(.foregroundColor, value: palette.muted, range: NSRange(location: full.location, length: prefixLen)) }
            if suffixLen > 0 { storage.addAttribute(.foregroundColor, value: palette.muted, range: NSRange(location: suffixLoc, length: suffixLen)) }
            addFontTrait(.italicFontMask, to: storage, range: inner)
        }

        for m in strikeRegex.matches(in: text, range: range) where !overlapsCode(m.range) {
            let inner = m.range(at: 1)
            let full = m.range
            let prefixLen = inner.location - full.location
            let suffixLoc = inner.location + inner.length
            let suffixLen = (full.location + full.length) - suffixLoc
            if prefixLen > 0 { storage.addAttribute(.foregroundColor, value: palette.muted, range: NSRange(location: full.location, length: prefixLen)) }
            if suffixLen > 0 { storage.addAttribute(.foregroundColor, value: palette.muted, range: NSRange(location: suffixLoc, length: suffixLen)) }
            storage.addAttributes([
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                .foregroundColor: palette.checkedInk,
            ], range: inner)
        }

        for m in underlineRegex.matches(in: text, range: range) where !overlapsCode(m.range) {
            let inner = m.range(at: 1)
            let full = m.range
            let prefixLen = inner.location - full.location
            let suffixLoc = inner.location + inner.length
            let suffixLen = (full.location + full.length) - suffixLoc
            if prefixLen > 0 { storage.addAttribute(.foregroundColor, value: palette.muted, range: NSRange(location: full.location, length: prefixLen)) }
            if suffixLen > 0 { storage.addAttribute(.foregroundColor, value: palette.muted, range: NSRange(location: suffixLoc, length: suffixLen)) }
            storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: inner)
        }
    }

    private static func addFontTrait(_ trait: NSFontTraitMask, to storage: NSMutableAttributedString, range: NSRange) {
        storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let current = (value as? NSFont) ?? NoteTextView.font
            let converted = NSFontManager.shared.convert(current, toHaveTrait: trait)
            storage.addAttribute(.font, value: converted, range: subrange)
        }
    }

    // MARK: - 纯净预览态渲染（隐藏语法符号）

    static func renderPreview(_ markdown: String, palette: NotePalette = .current()) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let lines = markdown.components(separatedBy: "\n")
        var inCodeBlock = false

        for (index, line) in lines.enumerated() {
            let nsLine = line as NSString
            let full = NSRange(location: 0, length: nsLine.length)

            if fenceRegex.firstMatch(in: line, range: full) != nil {
                inCodeBlock.toggle()
                continue
            }

            if result.length > 0 {
                result.append(NSAttributedString(string: "\n"))
            }

            if inCodeBlock {
                result.append(NSAttributedString(string: line.isEmpty ? " " : line, attributes: [
                    .font: monoFont(size: 13),
                    .foregroundColor: palette.codeBlockInk,
                    .backgroundColor: palette.codeBlockBg,
                    .paragraphStyle: codeParagraphStyle,
                ]))
                continue
            }

            if hrRegex.firstMatch(in: line, range: full) != nil {
                result.append(NSAttributedString(string: "────────────────────", attributes: [
                    .font: NoteTextView.font,
                    .foregroundColor: palette.muted,
                    .paragraphStyle: baseParagraphStyle,
                ]))
                continue
            }

            if let m = headingRegex.firstMatch(in: line, range: full) {
                let level = min(6, max(1, m.range(at: 1).length))
                let body = nsLine.substring(with: m.range(at: 2))
                result.append(renderPreviewInline(
                    body,
                    baseFont: headingFont(level: level),
                    baseColor: palette.ink,
                    paragraphStyle: headingParagraphStyle(level: level),
                    strikeAll: false,
                    palette: palette
                ))
                continue
            }

            if let m = quoteRegex.firstMatch(in: line, range: full) {
                let body = nsLine.substring(with: m.range(at: 2))
                result.append(NSAttributedString(string: "│ ", attributes: [
                    .font: NoteTextView.font,
                    .foregroundColor: palette.accent,
                    .paragraphStyle: quoteParagraphStyle,
                ]))
                result.append(renderPreviewInline(
                    body,
                    baseFont: NoteTextView.font,
                    baseColor: palette.quoteInk,
                    paragraphStyle: quoteParagraphStyle,
                    strikeAll: false,
                    palette: palette
                ))
                continue
            }

            if let m = taskRegex.firstMatch(in: line, range: full) {
                let checked = nsLine.substring(with: m.range(at: 2)).lowercased() == "x"
                let body = nsLine.substring(with: m.range(at: 3))
                result.append(NSAttributedString(string: checked ? "☑ " : "☐ ", attributes: [
                    .font: NoteTextView.font,
                    .foregroundColor: palette.accent,
                    .paragraphStyle: listParagraphStyle,
                ]))
                result.append(renderPreviewInline(
                    body,
                    baseFont: NoteTextView.font,
                    baseColor: checked ? palette.checkedInk : palette.ink,
                    paragraphStyle: listParagraphStyle,
                    strikeAll: checked,
                    palette: palette
                ))
                continue
            }

            if let m = ulRegex.firstMatch(in: line, range: full) {
                let body = nsLine.substring(with: m.range(at: 2))
                result.append(NSAttributedString(string: "• ", attributes: [
                    .font: NoteTextView.font,
                    .foregroundColor: palette.accent,
                    .paragraphStyle: listParagraphStyle,
                ]))
                result.append(renderPreviewInline(
                    body,
                    baseFont: NoteTextView.font,
                    baseColor: palette.ink,
                    paragraphStyle: listParagraphStyle,
                    strikeAll: false,
                    palette: palette
                ))
                continue
            }

            if let m = olRegex.firstMatch(in: line, range: full) {
                let prefix = nsLine.substring(with: m.range(at: 1))
                let body = nsLine.substring(with: m.range(at: 2))
                result.append(NSAttributedString(string: prefix, attributes: [
                    .font: NoteTextView.font,
                    .foregroundColor: palette.accent,
                    .paragraphStyle: listParagraphStyle,
                ]))
                result.append(renderPreviewInline(
                    body,
                    baseFont: NoteTextView.font,
                    baseColor: palette.ink,
                    paragraphStyle: listParagraphStyle,
                    strikeAll: false,
                    palette: palette
                ))
                continue
            }

            if line.isEmpty && index == lines.count - 1 {
                continue
            }
            result.append(renderPreviewInline(
                line,
                baseFont: NoteTextView.font,
                baseColor: palette.ink,
                paragraphStyle: baseParagraphStyle,
                strikeAll: false,
                palette: palette
            ))
        }

        return result
    }

    private static let previewTokenRegex = try! NSRegularExpression(
        pattern: "`([^`\\n]+)`|\\[([^\\]\\n]+)\\]\\(([^)\\s\\n]+)\\)|\\*\\*([^*\\n]+)\\*\\*|__([^_\\n]+)__|(?<!\\*)\\*([^*\\n]+)\\*(?!\\*)|~~([^~\\n]+)~~|<u>([^<\\n]+)</u>"
    )

    private static func renderPreviewInline(
        _ text: String,
        baseFont: NSFont,
        baseColor: NSColor,
        paragraphStyle: NSParagraphStyle,
        strikeAll: Bool,
        palette: NotePalette
    ) -> NSAttributedString {
        let output = NSMutableAttributedString()
        var baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: baseColor,
            .paragraphStyle: paragraphStyle,
        ]
        if strikeAll {
            baseAttrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }

        let nsText = text as NSString
        var cursor = 0
        for m in previewTokenRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            if m.range.location > cursor {
                let plain = nsText.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                output.append(NSAttributedString(string: plain, attributes: baseAttrs))
            }

            if m.range(at: 1).location != NSNotFound {
                let code = nsText.substring(with: m.range(at: 1))
                var attrs = baseAttrs
                attrs[.font] = monoFont(size: max(12, baseFont.pointSize - 2))
                attrs[.foregroundColor] = strikeAll ? palette.checkedInk : palette.codeInk
                attrs[.backgroundColor] = palette.codeBg
                output.append(NSAttributedString(string: code, attributes: attrs))
            } else if m.range(at: 2).location != NSNotFound, m.range(at: 3).location != NSNotFound {
                let label = nsText.substring(with: m.range(at: 2))
                let urlText = nsText.substring(with: m.range(at: 3))
                var attrs = baseAttrs
                attrs[.foregroundColor] = palette.accent
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                if let url = URL(string: urlText) {
                    attrs[.link] = url
                }
                output.append(NSAttributedString(string: label, attributes: attrs))
            } else if m.range(at: 4).location != NSNotFound || m.range(at: 5).location != NSNotFound {
                let r = m.range(at: 4).location != NSNotFound ? m.range(at: 4) : m.range(at: 5)
                let inner = renderPreviewInline(
                    nsText.substring(with: r),
                    baseFont: NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask),
                    baseColor: baseColor,
                    paragraphStyle: paragraphStyle,
                    strikeAll: strikeAll,
                    palette: palette
                )
                output.append(inner)
            } else if m.range(at: 6).location != NSNotFound {
                let inner = renderPreviewInline(
                    nsText.substring(with: m.range(at: 6)),
                    baseFont: NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask),
                    baseColor: baseColor,
                    paragraphStyle: paragraphStyle,
                    strikeAll: strikeAll,
                    palette: palette
                )
                output.append(inner)
            } else if m.range(at: 7).location != NSNotFound {
                let inner = NSMutableAttributedString(attributedString: renderPreviewInline(
                    nsText.substring(with: m.range(at: 7)),
                    baseFont: baseFont,
                    baseColor: palette.checkedInk,
                    paragraphStyle: paragraphStyle,
                    strikeAll: true,
                    palette: palette
                ))
                output.append(inner)
            } else if m.range(at: 8).location != NSNotFound {
                let inner = NSMutableAttributedString(attributedString: renderPreviewInline(
                    nsText.substring(with: m.range(at: 8)),
                    baseFont: baseFont,
                    baseColor: baseColor,
                    paragraphStyle: paragraphStyle,
                    strikeAll: strikeAll,
                    palette: palette
                ))
                inner.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: inner.length))
                output.append(inner)
            }

            cursor = m.range.location + m.range.length
        }

        if cursor < nsText.length {
            let tail = nsText.substring(from: cursor)
            output.append(NSAttributedString(string: tail, attributes: baseAttrs))
        }
        return output
    }
}
