import Foundation
import SwiftUI
import UIKit
import WebKit

/// 题库规范允许题干 / 选项 / 解析里写 HTML 片段（<br>、<sub>、<sup>、<img src>）。
/// 网页版由浏览器直接渲染；SwiftUI 的 Text 不认标签，会把 "<br>" 当字面量显示出来，
/// 所以原生侧统一先洗成纯文本再渲染：换行保留、上下标换成 Unicode 字符、实体解码。
/// 需要真正显示图片的地方另用 MarkupImages 按 <img src> 拉取。
enum Markup {
    // MARK: - 缓存

    /// 题干 / 解析的转换结果缓存：滚动列表、切题、状态刷新时同一段 HTML 会被反复渲染，
    /// 每次跑八九条正则很贵。容量与总字节都设上限，避免大题库把内存撑爆。
    private static let plainCache: NSCache<NSString, NSString> = {
        let c = NSCache<NSString, NSString>()
        c.countLimit = 600
        c.totalCostLimit = 4 * 1024 * 1024
        return c
    }()

    private static let imageURLCache: NSCache<NSString, NSArray> = {
        let c = NSCache<NSString, NSArray>()
        c.countLimit = 200
        c.totalCostLimit = 1024 * 1024
        return c
    }()

    // MARK: - 对外

    static func plain(_ raw: String, imageHint: Bool = true) -> String {
        guard !raw.isEmpty else { return "" }
        // 键要区分 imageHint：带图占位与不带占位是两份结果。
        let key: NSString = ((imageHint ? "1\u{0}" : "0\u{0}") + raw) as NSString
        if let hit = plainCache.object(forKey: key) { return hit as String }
        let out = computePlain(raw, imageHint: imageHint)
        plainCache.setObject(out as NSString, forKey: key, cost: out.utf16.count * 2)
        return out
    }

    private static func computePlain(_ raw: String, imageHint: Bool) -> String {
        // 先把换行统一成 \n：题库里有 Windows 换行的原文，后面按行处理才不会漏。
        var s = raw
        s = s.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "\r", with: "\n")

        // 纯文本（既没有标签也没有实体）直接收尾：那几条正则一个也匹配不上，不必白跑。
        guard s.contains("<") || s.contains("&") else { return tidy(s) }

        // 图片：正文里留 "[图片]" 占位，列表和 AI 提示词才看得出这里有图；
        // 页面自己会渲染图片时（imageHint = false）直接删掉，免得留一个没用的占位。
        s = substituting(imgTagRE, in: s, with: imageHint ? "[图片]" : "")

        // MathML 结构尽量保留为可读文本（A68）：根号 / 分式 / 上下标在纯文本里也能看懂。
        s = mathMLToText(s)

        // 上下标：把标签里的字符逐个换成 Unicode 上下标，Text 才排得出 H₂O / x²。
        s = remapping(subTagRE, in: s, using: subMap)
        s = remapping(supTagRE, in: s, using: supMap)

        // 块级标签收尾换行；单元格收成制表符，表格退化成纯文本后仍能看出列。
        s = substituting(lineBreakRE, in: s, with: "\n")
        s = substituting(blockEndRE, in: s, with: "\n")
        s = substituting(cellStartRE, in: s, with: "\t")

        // 其余只清「已知标签」（题库里的 <b>、<span style> 之类）。
        // 不能用贪婪的 "<[^>]+>"：那样 "a<b 且 b>c" 这类数学式会被整段吃掉。
        s = substituting(knownTagRE, in: s, with: "")

        s = decodeEntities(s)
        return tidy(s)
    }

    /// 多行且多数行带 "|" 的文本按表格处理：渲染时换等宽字体，列才能对齐。
    static func isTable(_ s: String) -> Bool {
        let lines = s.split(separator: "\n", omittingEmptySubsequences: true)
        guard lines.count >= 2 else { return false }
        // 单行带 "|" 多半是数学式里的或运算，所以要求至少两行、且占比过半。
        let piped = lines.filter { $0.contains("|") }.count
        return piped >= 2 && Double(piped) >= Double(lines.count) * 0.6
    }

    /// 题干里的 <img src="…"> 地址，按出场顺序去重（大小写标签、带引号 / 不带引号都识别，A66 / A67）。
    static func imageURLs(_ raw: String) -> [String] {
        // 多数题干是纯文本，先用小写 contains 挡掉，省一次全文正则扫描。
        guard raw.lowercased().contains("<img") else { return [] }
        let key = raw as NSString
        if let hit = imageURLCache.object(forKey: key) { return hit as? [String] ?? [] }
        guard let re = imgSrcRE else { return [] }
        let ns = raw as NSString
        var found: [String] = []
        for m in re.matches(in: raw, options: [], range: NSRange(location: 0, length: ns.length)) {
            var u = ""
            for g in 1..<m.numberOfRanges {
                let r = m.range(at: g)
                if r.location != NSNotFound, r.length > 0 { u = ns.substring(with: r); break }
            }
            u = u.trimmingCharacters(in: .whitespacesAndNewlines)
            // 同一张图常被重复引用，按出场顺序去重即可。
            if !u.isEmpty && !found.contains(u) { found.append(u) }
        }
        imageURLCache.setObject(found as NSArray, forKey: key, cost: raw.utf16.count * 2)
        return found
    }

    /// MathML → 纯文本：处理常见 mfrac / msqrt / msup / msub 结构，避免公式结构被整体剥掉（A68）。
    private static func mathMLToText(_ raw: String) -> String {
        guard raw.lowercased().contains("<math") || raw.contains("<mfrac") || raw.contains("<msup") else { return raw }
        var s = raw
        let patterns: [(String, String)] = [
            ("<mfrac[^>]*>\\s*(?:<mrow[^>]*>)?([\\s\\S]*?)(?:</mrow>)?\\s*(?:<mrow[^>]*>)?([\\s\\S]*?)(?:</mrow>)?\\s*</mfrac>", "($1)/($2)"),
            ("<msqrt[^>]*>([\\s\\S]*?)</msqrt>", "√($1)"),
            ("<msup[^>]*>\\s*(?:<mrow[^>]*>)?([\\s\\S]*?)(?:</mrow>)?\\s*(?:<mrow[^>]*>)?([\\s\\S]*?)(?:</mrow>)?\\s*</msup>", "$1^($2)"),
            ("<msub[^>]*>\\s*(?:<mrow[^>]*>)?([\\s\\S]*?)(?:</mrow>)?\\s*(?:<mrow[^>]*>)?([\\s\\S]*?)(?:</mrow>)?\\s*</msub>", "$1_($2)"),
            ("<(?:math|mrow|mi|mn|mo|mtext|annotation|semantics)[^>]*>", ""),
            ("</(?:math|mrow|mi|mn|mo|mtext|annotation|semantics)>", "")
        ]
        for (p, t) in patterns {
            if let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) {
                let ns = s as NSString
                s = re.stringByReplacingMatches(in: s, options: [],
                                                range: NSRange(location: 0, length: ns.length),
                                                withTemplate: t)
            }
        }
        // 去掉仍残留的 MathML 闭合标签
        s = s.replacingOccurrences(of: "</?(?:math|mrow|mi|mn|mo|msup|msub|mfrac|msqrt|mtext|annotation|semantics)[^>]*>", with: "", options: [.regularExpression, .caseInsensitive])
        return s
    }

    // MARK: - 正则

    /// 全部模式集中放在一处：顺序和写法都有讲究，散开容易改错。
    private enum Pattern {
        static let imgTag = #"<img\b[^>]*>"#
        static let subTag = #"<sub\b[^>]*>([\s\S]*?)</sub\s*>"#
        static let supTag = #"<sup\b[^>]*>([\s\S]*?)</sup\s*>"#
        static let lineBreak = #"<br\s*/?\s*>"#
        static let blockEnd = #"</(p|div|li|tr|h[1-6]|blockquote|section)\s*>"#
        static let cellStart = #"<(td|th)\b[^>]*>"#
        static let knownTag = #"</?(?:a|b|strong|i|em|u|s|del|small|span|p|div|li|ul|ol|h[1-6]|blockquote|section|code|pre|hr|table|thead|tbody|tr|td|th|font|center|img|math|mi|mn|mo|msup|msub|mfrac|msqrt|mrow|annotation|semantics|mtext)(?:\s+[a-zA-Z_:][-a-zA-Z0-9_:.]*(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'<>]+))?)*\s*/?>"#
        static let imgSrc = #"<img\b[^>]*?src\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s"'<>]+))"#
        static let decimalEntity = #"&#([0-9]{1,7});"#
        static let hexEntity = #"&#[xX]([0-9A-Fa-f]{1,6});"#
    }

    /// 编译好的正则各建一次。
    /// 每渲染一行题干 / 选项 / 解析都要用八九条，每次现编很贵；列表一多就是卡顿。
    private static let imgTagRE = regex(Pattern.imgTag)
    private static let subTagRE = regex(Pattern.subTag)
    private static let supTagRE = regex(Pattern.supTag)
    private static let lineBreakRE = regex(Pattern.lineBreak)
    private static let blockEndRE = regex(Pattern.blockEnd)
    private static let cellStartRE = regex(Pattern.cellStart)
    private static let knownTagRE = regex(Pattern.knownTag)
    private static let imgSrcRE = regex(Pattern.imgSrc)
    private static let decimalEntityRE = regex(Pattern.decimalEntity, options: [])
    private static let hexEntityRE = regex(Pattern.hexEntity, options: [])

    /// 模式编译失败时返回 nil：调用处一律「原样返回」，宁可留着标签也不要吞掉正文。
    private static func regex(_ pattern: String,
                              options: NSRegularExpression.Options = [.caseInsensitive]) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: options)
    }

    /// 整段替换（模板里没有 $ 引用，直接当字面量用）。
    private static func substituting(_ re: NSRegularExpression?, in s: String, with template: String) -> String {
        guard let re else { return s }
        return re.stringByReplacingMatches(in: s, options: [],
                                           range: NSRange(location: 0, length: (s as NSString).length),
                                           withTemplate: template)
    }

    /// 只改第 1 个捕获组：组内字符逐个查表替换，组外的原文原样保留。
    private static func remapping(_ re: NSRegularExpression?, in s: String, using map: [Character: Character]) -> String {
        guard let re else { return s }
        let ns = s as NSString
        var out = ""
        var cursor = 0
        re.enumerateMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            guard let match = match else { return }
            out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let inner = ns.substring(with: match.range(at: 1))
            out += String(inner.map { map[$0] ?? $0 })
            cursor = match.range.location + match.range.length
        }
        if cursor == 0 { return s }
        out += ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
        return out
    }

    /// 数字实体（十进制 / 十六进制）解码。
    private static func decodingNumericEntities(_ s: String, re: NSRegularExpression?, radix: Int) -> String {
        guard let re else { return s }
        let ns = s as NSString
        var out = ""
        var cursor = 0
        re.enumerateMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            guard let match = match else { return }
            let digits = ns.substring(with: match.range(at: 1))
            // 解不出来的（非法码点 / 超出 Unicode 范围）整段跳过：既不替换也不推进游标，
            // 原文会留在下一次补齐的区间里，等于原样保留。
            guard let code = UInt32(digits, radix: radix), let scalar = Unicode.Scalar(code) else { return }
            out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            out.append(Character(scalar))
            cursor = match.range.location + match.range.length
        }
        if cursor == 0 { return s }
        out += ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
        return out
    }

    // MARK: - 实体与收尾

    private static func decodeEntities(_ s: String) -> String {
        var t = s
        // 顺序不能动：&amp; 放最后，"&amp;lt;" 之类才不会在一次替换里被二次解码。
        for (entity, plainText) in namedEntities {
            t = t.replacingOccurrences(of: entity, with: plainText)
        }
        t = decodingNumericEntities(t, re: decimalEntityRE, radix: 10)
        t = decodingNumericEntities(t, re: hexEntityRE, radix: 16)
        return t
    }

    private static let namedEntities: [(String, String)] = [
        ("&nbsp;", " "), ("&#160;", " "), ("&quot;", "\""), ("&#34;", "\""),
        ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"),
        ("&middot;", "·"), ("&hellip;", "…"), ("&mdash;", "—"), ("&ndash;", "–"),
        ("&times;", "×"), ("&divide;", "÷"), ("&deg;", "°"), ("&plusmn;", "±"),
        ("&amp;", "&")
    ]

    /// 收尾：逐行去掉行尾空格 / 制表符（<br> 前后常带缩进），连续空行压成一行，再整体去首尾空白。
    private static func tidy(_ s: String) -> String {
        let lines = s.components(separatedBy: "\n").map { line -> String in
            var t = line
            while t.hasSuffix(" ") || t.hasSuffix("\t") { t.removeLast() }
            return t
        }
        var out = lines.joined(separator: "\n")
        while out.contains("\n\n\n") { out = out.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 上下标字符表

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
/// size 为空表示继承外部字号；weight 为空表示继承外部字重；imageHint = false 表示图片另行渲染。
struct MarkupText: View {
    let raw: String
    var size: CGFloat? = nil
    var weight: Font.Weight? = nil
    var imageHint: Bool = true

    var body: some View {
        let text = Markup.plain(raw, imageHint: imageHint)
        // 表格走等宽字体，否则按空格 / 制表符对齐的列会歪掉。
        let tabular = Markup.isTable(text)
        Group {
            if tabular, let sz = size {
                Text(text).font(.system(size: sz, weight: weight ?? .regular, design: .monospaced))
            } else if tabular {
                Text(text).font(.system(.body, design: .monospaced))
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
                    if u.hasPrefix("asset://") {
                        let aid = String(u.dropFirst("asset://".count))
                        if let meta = AssetStore.meta(aid), meta.mimeType.contains("svg") {
                            SVGAssetView(assetId: aid)
                                .frame(minHeight: 140, maxHeight: 240)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else if let img = AssetStore.image(assetId: aid) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 240)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            Text("[图片资源缺失]")
                                .font(.caption)
                                .foregroundColor(.orange)
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                    } else {
                        AsyncImage(url: URL(string: u)) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFit()
                            case .failure:
                                // 拉不到就占一块地：版面不塌，用户也看得出这里原本有图。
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
}


/// SVG 资源渲染（A38）：UIImage(data:) 不能直接画 SVG，这里用只读 WKWebView 以 data URL 方式显示。
private struct SVGAssetView: UIViewRepresentable {
    let assetId: String

    func makeUIView(context: Context) -> WKWebView {
        let w = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        w.isOpaque = false
        w.backgroundColor = .clear
        w.isUserInteractionEnabled = false
        w.scrollView.isScrollEnabled = false
        return w
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard let meta = AssetStore.meta(assetId), let data = AssetStore.read(relativePath: meta.path) else {
            webView.loadHTMLString("<html><body style='color:#999;font-size:13px;text-align:center'>[SVG 资源缺失]</body></html>", baseURL: nil)
            return
        }
        let b64 = data.base64EncodedString()
        let html = "<html><head><meta name='viewport' content='width=device-width,initial-scale=1'></head>"
            + "<body style='margin:0;display:flex;align-items:center;justify-content:center;background:transparent'>"
            + "<img src='data:image/svg+xml;base64," + b64 + "' style='max-width:100%;max-height:100%;object-fit:contain'/></body></html>"
        webView.loadHTMLString(html, baseURL: nil)
    }
}
