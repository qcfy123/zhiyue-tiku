import Foundation
import SwiftUI

/// 题库规范允许题干 / 选项 / 解析里出现 HTML 片段（<br>、<sub>、<sup>、<img src>）。
/// 网页版由浏览器渲染；SwiftUI 的 Text 不认标签，会把 "<br>" 当字面显示，
/// 所以原生侧统一先转成纯文本（换行、Unicode 上下标、实体解码）再渲染，
/// 需要显示图片的地方另用 MarkupImages 拉取 <img src>。
enum Markup {
    static func plain(_ raw: String, imageHint: Bool = true) -> String {
        guard !raw.isEmpty else { return "" }
        var s = raw
        s = s.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "\r", with: "\n")

        // 图片：文本里留占位（列表、AI 提示词用得上），要显示图片时由 imageHint 去掉
        s = replace(s, #"<img\b[^>]*>"#, with: imageHint ? "[图片]" : "")

        // 上下标：把 <sub>x</sub> 里的字符映射成 Unicode 下标
        s = translate(s, #"<sub\b[^>]*>([\s\S]*?)</sub\s*>"#, map: subMap)
        s = translate(s, #"<sup\b[^>]*>([\s\S]*?)</sup\s*>"#, map: supMap)

        // 块级标签 → 换行；单元格 → 制表符，保留表格列感
        s = replace(s, #"<br\s*/?\s*>"#, with: "\n")
        s = replace(s, #"</(p|div|li|tr|h[1-6]|blockquote|section)\s*>"#, with: "\n")
        s = replace(s, #"<(td|th)\b[^>]*>"#, with: "\t")

        // 其余只清掉已知 HTML 标签（题库里的 <b>、<span style> 之类）。
        // 不能用贪婪的 "<[^>]+>"：那样 "a<b 且 b>c" 这类数学式会被整段吃掉。
        s = replace(s, #"</?(?:a|b|strong|i|em|u|s|del|small|span|p|div|li|ul|ol|h[1-6]|blockquote|section|code|pre|hr|table|thead|tbody|tr|td|th|font|center|img|math|mi|mn|mo|msup|msub|mfrac|msqrt|mrow|annotation|semantics|mtext)(?:\s+[a-zA-Z_:][-a-zA-Z0-9_:.]*(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'<>]+))?)*\s*/?>"#, with: "")
        s = decodeEntities(s)

        // 收尾：去行尾空白、3 个以上空行压成 1 行空行
        let lines = s.components(separatedBy: "\n").map { line -> String in
            var t = line
            while t.hasSuffix(" ") || t.hasSuffix("\t") { t.removeLast() }
            return t
        }
        s = lines.joined(separator: "\n")
        while s.contains("\n\n\n") { s = s.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 多行且多数行带 "|" 的文本按表格处理：等宽字体，列才能对齐。
    static func isTable(_ s: String) -> Bool {
        let lines = s.split(separator: "\n", omittingEmptySubsequences: true)
        guard lines.count >= 2 else { return false }
        let piped = lines.filter { $0.contains("|") }.count
        return piped >= 2 && Double(piped) >= Double(lines.count) * 0.6
    }

    /// 题干里的 <img src="…"> 地址，按出场顺序去重。
    static func imageURLs(_ raw: String) -> [String] {
        guard raw.contains("<img") else { return [] }
        guard let re = try? NSRegularExpression(pattern: #"<img\b[^>]*?src\s*=\s*["']([^"']+)["']"#,
                                               options: [.caseInsensitive]) else { return [] }
        let ns = raw as NSString
        var out: [String] = []
        for m in re.matches(in: raw, options: [], range: NSRange(location: 0, length: ns.length)) {
            guard m.numberOfRanges > 1 else { continue }
            let u = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !u.isEmpty && !out.contains(u) { out.append(u) }
        }
        return out
    }

    // MARK: - 细节

    private static func replace(_ s: String, _ pattern: String, with template: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return s }
        return re.stringByReplacingMatches(in: s, options: [],
                                           range: NSRange(location: 0, length: (s as NSString).length),
                                           withTemplate: template)
    }

    private static func translate(_ s: String, _ pattern: String, map: [Character: Character]) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        re.enumerateMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            guard let match = match else { return }
            out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let inner = ns.substring(with: match.range(at: 1))
            out += String(inner.map { map[$0] ?? $0 })
            last = match.range.location + match.range.length
        }
        if last == 0 { return s }
        out += ns.substring(with: NSRange(location: last, length: ns.length - last))
        return out
    }

    private static func decodeEntities(_ s: String) -> String {
        var t = s
        let named: [(String, String)] = [
            ("&nbsp;", " "), ("&#160;", " "), ("&quot;", "\""), ("&#34;", "\""),
            ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"),
            ("&middot;", "·"), ("&hellip;", "…"), ("&mdash;", "—"), ("&ndash;", "–"),
            ("&times;", "×"), ("&divide;", "÷"), ("&deg;", "°"), ("&plusmn;", "±"),
            ("&amp;", "&")
        ]
        for (k, v) in named { t = t.replacingOccurrences(of: k, with: v) }

        t = numericEntities(t, pattern: #"&#([0-9]{1,7});"#, radix: 10)
        t = numericEntities(t, pattern: #"&#[xX]([0-9A-Fa-f]{1,6});"#, radix: 16)
        return t
    }

    private static func numericEntities(_ s: String, pattern: String, radix: Int) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        re.enumerateMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            guard let match = match else { return }
            let digits = ns.substring(with: match.range(at: 1))
            guard let code = UInt32(digits, radix: radix), let scalar = Unicode.Scalar(code) else { return }
            out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            out.append(Character(scalar))
            last = match.range.location + match.range.length
        }
        if last == 0 { return s }
        out += ns.substring(with: NSRange(location: last, length: ns.length - last))
        return out
    }

    private static let subMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "o": "ₒ", "x": "ₓ", "n": "ₙ"
    ]

    private static let supMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
        "n": "ⁿ", "i": "ⁱ"
    ]
}

/// 统一入口：题干 / 选项 / 解析 / 参考答案都用它渲染。
/// size 为空表示继承外部字号；weight 为空表示继承外部字重；imageHint=false 表示图片另行渲染。
struct MarkupText: View {
    let raw: String
    var size: CGFloat? = nil
    var weight: Font.Weight? = nil
    var imageHint: Bool = true

    var body: some View {
        let text = Markup.plain(raw, imageHint: imageHint)
        Group {
            if Markup.isTable(text) {
                if let sz = size {
                    Text(text).font(.system(size: sz, weight: weight ?? .regular, design: .monospaced))
                } else {
                    Text(text).font(.system(.body, design: .monospaced))
                }
            } else if let sz = size {
                Text(text).font(.system(size: sz, weight: weight ?? .regular))
            } else {
                Text(text)
            }
        }
    }
}

/// 题干里的 <img src> 图片（网页版直接显示，原生用 AsyncImage 拉取）。
struct MarkupImages: View {
    let raw: String

    var body: some View {
        let urls = Markup.imageURLs(raw)
        if !urls.isEmpty {
            VStack(spacing: 8) {
                ForEach(urls, id: \.self) { u in
                    AsyncImage(url: URL(string: u)) { phase in
                        switch phase {
                        case .success(let img):
                            img.resizable().scaledToFit()
                        case .failure:
                            Text("[图片加载失败]")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 60)
                        case .empty:
                            ProgressView().frame(maxWidth: .infinity, minHeight: 60)
                        @unknown default:
                            EmptyView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }
}
