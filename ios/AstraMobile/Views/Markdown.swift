import SwiftUI
import UIKit

/// 文档排版刻度：统一正文/标题/代码的字号与行距，避免行内粗体另起字号导致“不精致”
enum MarkdownType {
    /// 文档阅读字体：衬线（拉丁 New York / 中文宋体）。
    /// 想换回系统无衬线字体，改成 false 即可（无需动其他地方）。
    static let useSerif = true
    private static var design: Font.Design { useSerif ? .serif : .default }

    static let bodySize: CGFloat = 16
    static let body = Font.system(size: bodySize, design: design)
    static let bodySemibold = Font.system(size: bodySize, weight: .semibold, design: design)
    static let bodyItalic = Font.system(size: bodySize, design: design).italic()
    static let inlineCode = Font.system(size: 14, design: .monospaced)
    static let codeBlock = Font.system(size: 13, design: .monospaced)
    static let h1 = Font.system(size: 20, weight: .semibold, design: design)
    static let h2 = Font.system(size: 17.5, weight: .semibold, design: design)
    static let h3 = Font.system(size: 15.5, weight: .semibold, design: design)
    /// 中文长文需要更大的行距（系统默认行高约 1.2）
    static let lineSpacing: CGFloat = 6
    static let blockSpacing: CGFloat = 10
}

// MARK: - 轻量 Markdown 渲染
// 与桌面端手机页 renderAssistantText 同一子集：``` 围栏代码 / # 标题 / - 1. 列表 /
// > 引用 / --- 分隔线；行内：`code`、**粗体**、__粗体__、*斜体*、_斜体_、
// [链接](url)、~~删除线~~。
// 手写解析零依赖，流式期间未闭合语法按普通文本显示，闭合后自动成形。

enum MarkdownBlock {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet([String])
    case ordered([(marker: String, text: String)])
    case quote([String])
    case code(lang: String, body: String)
    case hr
}

extension String {
    var fullRange: NSRange { NSRange(location: 0, length: (self as NSString).length) }
}

extension NSTextCheckingResult {
    /// 捕获组安全取值：越界或未命中返回 nil。
    /// 直接调 range(at:) 越界会抛 NSInvalidArgumentException，Swift 捕获不到 → SIGABRT 闪退。
    func groupRange(_ index: Int) -> NSRange? {
        guard index >= 0, index < numberOfRanges else { return nil }
        let r = range(at: index)
        return r.location == NSNotFound ? nil : r
    }
}

enum MarkdownParser {

    /// 解析全文为块数组。围栏未闭合时余下内容按代码体展示（与手机页一致）
    static func parse(_ raw: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var rest = raw
        while true {
            if let open = rest.range(of: "```") {
                if open.lowerBound > rest.startIndex {
                    parseBlocks(String(rest[..<open.lowerBound]), into: &blocks)
                }
                let after = rest[open.upperBound...]
                guard let nl = after.firstIndex(of: "\n") else {
                    let lang = normalizeLang(String(after))
                    if !lang.isEmpty || !after.isEmpty {
                        blocks.append(.code(lang: lang, body: ""))
                    }
                    rest = ""
                    break
                }
                let lang = normalizeLang(String(after[..<nl]))
                let tail = after[after.index(after: nl)...]
                if let close = tail.range(of: "```") {
                    var body = String(tail[..<close.lowerBound])
                    if body.hasSuffix("\n") { body.removeLast() }
                    blocks.append(.code(lang: lang, body: body))
                    rest = String(tail[close.upperBound...])
                } else {
                    var body = String(tail)
                    if body.hasSuffix("\n") { body.removeLast() }
                    blocks.append(.code(lang: lang, body: body))
                    rest = ""
                    break
                }
            } else {
                parseBlocks(rest, into: &blocks)
                rest = ""
                break
            }
        }
        return blocks
    }

    private static func normalizeLang(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // 与手机页同规则：语言标识限 [\w+#.-]{1,16}，否则视为无语言
        if t.isEmpty || t.count > 16 { return "" }
        for ch in t where !(ch.isLetter || ch.isNumber || ch == "#" || ch == "." || ch == "-" || ch == "_") {
            return ""
        }
        return t
    }

    /// 块级排版：标题 / 列表 / 引用 / 分隔线 / 段落（逻辑对齐 appendMarkdownBlocks）
    private static func parseBlocks(_ text: String, into blocks: inout [MarkdownBlock]) {
        var bullets: [String] = []
        var ordered: [(String, String)] = []
        var quote: [String] = []
        var mode = ""  // "ul" | "ol" | "quote"

        func flush() {
            switch mode {
            case "ul": blocks.append(.bullet(bullets)); bullets = []
            case "ol": blocks.append(.ordered(ordered)); ordered = []
            case "quote": blocks.append(.quote(quote)); quote = []
            default: break
            }
            mode = ""
        }

        func capture(_ i: Int, _ m: NSTextCheckingResult, in s: String) -> String? {
            guard let r = m.groupRange(i), let idx = Range(r, in: s) else { return nil }
            return String(s[idx])
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let l = String(line)

            if let hm = headRE.firstMatch(in: l, range: l.fullRange),
               let hashes = hm.groupRange(1), let textRange = hm.groupRange(2),
               let r1 = Range(hashes, in: l), let r2 = Range(textRange, in: l) {
                flush()
                blocks.append(.heading(level: min(l[r1].count, 3), text: String(l[r2])))
                continue
            }
            if hrRE.firstMatch(in: l, range: l.fullRange) != nil {
                flush(); blocks.append(.hr); continue
            }
            if let m = ulRE.firstMatch(in: l, range: l.fullRange),
               let item = capture(1, m, in: l) {
                if mode != "ul" { flush(); mode = "ul" }
                bullets.append(item)
                continue
            }
            if let m = olRE.firstMatch(in: l, range: l.fullRange),
               let marker = capture(1, m, in: l), let text = capture(2, m, in: l) {
                if mode != "ol" { flush(); mode = "ol" }
                ordered.append((marker, text))
                continue
            }
            if let m = qmRE.firstMatch(in: l, range: l.fullRange),
               let line = capture(1, m, in: l) {
                if mode != "quote" { flush(); mode = "quote" }
                quote.append(line)
                continue
            }
            flush()
            if l.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            blocks.append(.paragraph(l))
        }
        flush()
    }

    // 与手机页同款的行内定界正则：`code` / **b** / __b__ / *i* / _i_ / [text](url) / ~~s~~
    // 组序：1-2 代码、3-4 粗体、5-6 斜体、7-8 链接、9 删除线
    static let inlineRE = try! NSRegularExpression(
        pattern: "(`+)([^`]*?)\\1|\\*\\*([^*]+?)\\*\\*|__([^_]+?)__|\\*([^*\\n]+?)\\*|_([^_\\n]+?)_|\\[([^\\]\\n]+?)\\]\\(([^)\\s]+?)\\)|~~([^~\\n]+?)~~")
    // 组 1 = 井号数量（层级），组 2 = 标题正文；两个分组缺一不可，读取组号越界会抛异常闪退
    private static let headRE = try! NSRegularExpression(pattern: "^(#{1,6})\\s+(.+)$")
    private static let hrRE = try! NSRegularExpression(pattern: "^\\s*(-{3,}|\\*{3,}|_{3,})\\s*$")
    private static let ulRE = try! NSRegularExpression(pattern: "^\\s*[-*+]\\s+(.+)$")
    private static let olRE = try! NSRegularExpression(pattern: "^\\s*(\\d+)[.)]\\s+(.+)$")
    private static let qmRE = try! NSRegularExpression(pattern: "^\\s*>\\s?(.*)$")
}

// MARK: - 行内渲染：把一段文本按定界符切分为 AttributedString

enum MarkdownInline {

    /// 行内格式 → AttributedString。未配对的定界符原样保留
    static func attributed(_ text: String) -> AttributedString {
        var out = AttributedString()
        let ns = text as NSString
        var last = 0
        while last < ns.length {
            let range = NSRange(location: last, length: ns.length - last)
            guard let m = MarkdownParser.inlineRE.firstMatch(in: text, options: [], range: range),
                  m.range.length > 0 else { break }
            if m.range.location > last {
                out.append(plain(ns.substring(with: NSRange(location: last, length: m.range.location - last))))
            }
            let capture: (Int) -> String = { i in
                guard let r = m.groupRange(i), let idx = Range(r, in: text) else { return "" }
                return String(text[idx])
            }
            // 组 2 = 行内代码（可为空）；组 3/4 = 粗体；组 5/6 = 斜体；7/8 = 链接；9 = 删除线
            if m.groupRange(2) != nil {
                var code = AttributedString(capture(2))
                code.font = MarkdownType.inlineCode
                code.backgroundColor = Color.primary.opacity(0.07)
                out.append(code)
            } else if let boldRange = firstNonNotFound(m, groups: 3, 4), let r = Range(boldRange, in: text) {
                var bold = AttributedString(String(text[r]))
                bold.font = MarkdownType.bodySemibold
                out.append(bold)
            } else if let emRange = firstNonNotFound(m, groups: 5, 6), let r = Range(emRange, in: text) {
                var em = AttributedString(String(text[r]))
                em.font = MarkdownType.bodyItalic
                out.append(em)
            } else if m.groupRange(7) != nil, m.groupRange(8) != nil {
                let label = capture(7)
                let urlText = capture(8)
                var link = AttributedString(label)
                if let url = URL(string: urlText) {
                    link.link = url
                    link.foregroundColor = .accentColor
                    link.underlineStyle = .single
                }
                out.append(link)
            } else if let strikeRange = firstNonNotFound(m, groups: 9), let r = Range(strikeRange, in: text) {
                var strike = AttributedString(String(text[r]))
                strike.strikethroughStyle = .single
                out.append(strike)
            } else {
                // 不应发生（正则命中必有一个备选组）；原样输出防丢字
                out.append(plain(ns.substring(with: m.range)))
            }
            last = m.range.location + m.range.length
        }
        if last < ns.length {
            out.append(plain(ns.substring(from: last)))
        }
        return out
    }

    private static func firstNonNotFound(_ m: NSTextCheckingResult, groups: Int...) -> NSRange? {
        for g in groups {
            if let r = m.groupRange(g) { return r }
        }
        return nil
    }

    private static func plain(_ s: String) -> AttributedString {
        AttributedString(s)
    }
}

// MARK: - SwiftUI 渲染

struct MarkdownText: View {
    let text: String
    /// 解析结果缓存（引用型，不参与 SwiftUI 观察）：父视图频繁重建时
    /// （会话切换、流式节流发布等）同一段 Markdown 不重复解析
    @State private var cache = MarkdownParseCache()

    private var blocks: [MarkdownBlock] { cache.blocks(for: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: MarkdownType.blockSpacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Group {
                switch level {
                case 1: inlineText(text).font(MarkdownType.h1)
                case 2: inlineText(text).font(MarkdownType.h2)
                default: inlineText(text).font(MarkdownType.h3)
                }
            }
            .lineSpacing(3)
            .padding(.top, level > 1 ? 2 : 4)
        case .paragraph(let text):
            inlineText(text)
                .font(MarkdownType.body)
                .lineSpacing(MarkdownType.lineSpacing)
        case .bullet(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.accentColor.opacity(0.7))
                        inlineText(item)
                            .font(MarkdownType.body)
                            .lineSpacing(5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .ordered(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.marker + ".")
                            .font(.system(size: 15, design: .rounded).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 16, alignment: .trailing)
                        inlineText(item.text)
                            .font(MarkdownType.body)
                            .lineSpacing(5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .quote(let lines):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    inlineText(line)
                        .font(MarkdownType.body)
                        .lineSpacing(5)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 7)
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .background(alignment: .leading) {
                // 左侧强调条：高度随文字块收缩，不再把整块拉高
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor.opacity(0.35))
                    .frame(width: 3)
                    .padding(.vertical, 8)
                    .padding(.leading, 5)
            }
        case .code(let lang, let body):
            CodeBlockView(lang: lang, code: body)
        case .hr:
            Divider().padding(.vertical, 2)
        }
    }

    private func inlineText(_ s: String) -> some View {
        Text(MarkdownInline.attributed(s))
    }
}

/// 单实例解析缓存：同一文本只解析一次
private final class MarkdownParseCache {
    private var key = "\u{0}"
    private var value: [MarkdownBlock] = []

    func blocks(for text: String) -> [MarkdownBlock] {
        if key == text { return value }
        let parsed = MarkdownParser.parse(text)
        key = text
        value = parsed
        return parsed
    }
}

/// 代码块：语言标签 + 一键复制；等宽字体、横向可滚（长行不折成面条）
private struct CodeBlockView: View {
    let lang: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(lang.isEmpty ? "code" : lang)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        copied = false
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        Text(copied ? "已复制" : "复制")
                    }
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(copied ? Color.green : Color.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(.tertiarySystemBackground))
            Divider().opacity(0.4)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(MarkdownType.codeBlock)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .padding(12)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
    }
}
