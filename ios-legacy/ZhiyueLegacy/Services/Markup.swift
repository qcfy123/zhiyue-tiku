//
//  Markup.swift
//  智阅题库 · 题干里的 HTML 片段清洗（纯文本 + UIKit 渲染）
//
//  题库规范允许题干 / 选项 / 解析里写 HTML 片段（<br>、<sub>、<sup>、<img src>）。
//  网页版由浏览器直接渲染；UILabel / UITextView 不认标签，会把 "<br>" 当字面量显示出来，
//  所以原生侧统一先洗成纯文本再渲染：换行保留、上下标换成 Unicode 字符、实体解码。
//  需要真正显示图片的地方另用 MarkupImageView 按 <img src> 拉取。
//

import Foundation
import UIKit

enum Markup {
    // MARK: - 对外

    static func plain(_ raw: String, imageHint: Bool = true) -> String {
        guard !raw.isEmpty else { return "" }

        // 先把换行统一成 \n：题库里有 Windows 换行的原文，后面按行处理才不会漏。
        var s = raw
        s = s.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "\r", with: "\n")

        // 图片：正文里留 "[图片]" 占位，列表和 AI 提示词才看得出这里有图；
        // 页面自己会渲染图片时（imageHint = false）直接删掉，免得留一个没用的占位。
        s = substituting(Pattern.imgTag, in: s, with: imageHint ? "[图片]" : "")

        // 上下标：把标签里的字符逐个换成 Unicode 上下标，Text 才排得出 H₂O / x²。
        s = remapping(Pattern.subTag, in: s, using: subMap)
        s = remapping(Pattern.supTag, in: s, using: supMap)

        // 块级标签收尾换行；单元格收成制表符，表格退化成纯文本后仍能看出列。
        s = substituting(Pattern.lineBreak, in: s, with: "\n")
        s = substituting(Pattern.blockEnd, in: s, with: "\n")
        s = substituting(Pattern.cellStart, in: s, with: "\t")

        // 其余只清「已知标签」（题库里的 <b>、<span style> 之类）。
        // 不能用贪婪的 "<[^>]+>"：那样 "a<b 且 b>c" 这类数学式会被整段吃掉。
        s = substituting(Pattern.knownTag, in: s, with: "")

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

    /// 题干里的 <img src="…"> 地址，按出场顺序去重。
    static func imageURLs(_ raw: String) -> [String] {
        // 多数题干是纯文本，先用 contains 挡掉，省一次全文正则扫描。
        guard raw.contains("<img") else { return [] }
        guard let re = regex(Pattern.imgSrc) else { return [] }
        let ns = raw as NSString
        var found: [String] = []
        for m in re.matches(in: raw, options: [], range: NSRange(location: 0, length: ns.length)) {
            guard m.numberOfRanges > 1 else { continue }
            let u = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            // 同一张图常被重复引用，按出场顺序去重即可。
            if !u.isEmpty && !found.contains(u) { found.append(u) }
        }
        return found
    }

    /// 统一入口：题干 / 选项 / 解析 / 参考答案都用它渲染。
    /// imageHint = false 表示图片由 MarkupImageView 另行渲染，正文不留占位。
    /// 表格文本换等宽字体（Menlo），否则按空格 / 制表符对齐的列会歪掉。
    static func attributed(_ raw: String, font: UIFont, color: UIColor,
                           imageHint: Bool = true) -> NSAttributedString {
        let text = plain(raw, imageHint: imageHint)
        let useFont = isTable(text) ? (UIFont(name: "Menlo", size: font.pointSize) ?? font) : font
        let attrs: [NSAttributedString.Key: Any] = [
            .font: useFont,
            .foregroundColor: color
        ]
        return NSAttributedString(string: text, attributes: attrs)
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
        static let imgSrc = #"<img\b[^>]*?src\s*=\s*["']([^"']+)["']"#
        static let decimalEntity = #"&#([0-9]{1,7});"#
        static let hexEntity = #"&#[xX]([0-9A-Fa-f]{1,6});"#
    }

    /// 模式编译失败时返回 nil：调用处一律「原样返回」，宁可留着标签也不要吞掉正文。
    private static func regex(_ pattern: String,
                              options: NSRegularExpression.Options = [.caseInsensitive]) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: options)
    }

    /// 整段替换（模板里没有 $ 引用，直接当字面量用）。
    private static func substituting(_ pattern: String, in s: String, with template: String) -> String {
        guard let re = regex(pattern) else { return s }
        return re.stringByReplacingMatches(in: s, options: [],
                                           range: NSRange(location: 0, length: (s as NSString).length),
                                           withTemplate: template)
    }

    /// 只改第 1 个捕获组：组内字符逐个查表替换，组外的原文原样保留。
    private static func remapping(_ pattern: String, in s: String, using map: [Character: Character]) -> String {
        guard let re = regex(pattern) else { return s }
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
    private static func decodingNumericEntities(_ s: String, pattern: String, radix: Int) -> String {
        guard let re = regex(pattern, options: []) else { return s }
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
        t = decodingNumericEntities(t, pattern: Pattern.decimalEntity, radix: 10)
        t = decodingNumericEntities(t, pattern: Pattern.hexEntity, radix: 16)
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

/// 题干里的 <img src> 图片（网页版直接显示，原生按地址逐张拉取）。
///
/// 图片竖排、间距 8：拉取中转圈，拉不到就占一块地写「[图片加载失败]」——
/// 版面不塌，用户也看得出这里原本有图。raw 为空或没有 <img> 时整体隐藏。
final class MarkupImageView: UIView {
    private let stack = UIStackView()
    private var rawText = ""
    private var tasks: [URLSessionDataTask] = []
    /// 主题：只用来给「图片加载失败」占位文字取色。
    private var pal: Palette?

    /// 题干原文（含 <img src="…">）。赋值后重建图片栈。
    var raw: String {
        get { rawText }
        set {
            guard newValue != rawText else { return }
            rawText = newValue
            rebuild()
        }
    }

    init(raw: String) {
        super.init(frame: .zero)
        commonInit()
        self.rawText = raw
        rebuild()
    }

    /// 页面里的统一写法：`MarkupImageView(raw:pal:)`。
    convenience init(raw: String, pal: Palette) {
        self.init(raw: raw)
        self.pal = pal
    }

    /// 换主题后重画占位文字。
    func restyle(_ pal: Palette) { self.pal = pal }

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    deinit {
        for t in tasks { t.cancel() }
    }

    // MARK: - 布局

    private func commonInit() {
        stack.axis = .vertical
        stack.spacing = 8
        stack.alignment = .fill
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    private func rebuild() {
        for t in tasks { t.cancel() }
        tasks.removeAll()
        for v in stack.arrangedSubviews {
            stack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let urls = Markup.imageURLs(rawText)
        isHidden = urls.isEmpty
        for u in urls { stack.addArrangedSubview(makeItem(u)) }
    }

    // MARK: - 单张图片

    private func makeItem(_ urlString: String) -> UIView {
        let box = UIView()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.clipsToBounds = true
        box.layer.cornerRadius = 8

        let spinner = UIActivityIndicatorView(style: .gray)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(spinner)
        NSLayoutConstraint.activate([
            box.heightAnchor.constraint(greaterThanOrEqualToConstant: 60),
            spinner.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])
        spinner.startAnimating()

        guard let url = URL(string: urlString) else {
            showPlaceholder(in: box, spinner: spinner)
            return box
        }
        let task = URLSession.shared.dataTask(with: url) { [weak self, weak box] data, _, error in
            let image = (error == nil && data != nil) ? UIImage(data: data!) : nil
            DispatchQueue.main.async {
                guard let box = box else { return }
                guard let image = image else {
                    self?.showPlaceholder(in: box, spinner: spinner)
                    return
                }
                self?.show(image, in: box, spinner: spinner)
            }
        }
        tasks.append(task)
        task.resume()
        return box
    }

    private func show(_ image: UIImage, in box: UIView, spinner: UIActivityIndicatorView) {
        spinner.stopAnimating()
        spinner.removeFromSuperview()
        let iv = UIImageView(image: image)
        iv.contentMode = .scaleAspectFit
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.setContentHuggingPriority(.defaultLow, for: .vertical)
        iv.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        box.addSubview(iv)
        NSLayoutConstraint.activate([
            iv.topAnchor.constraint(equalTo: box.topAnchor),
            iv.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            iv.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            iv.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            iv.heightAnchor.constraint(lessThanOrEqualToConstant: 240)
        ])
    }

    private func showPlaceholder(in box: UIView, spinner: UIActivityIndicatorView) {
        spinner.stopAnimating()
        spinner.removeFromSuperview()
        let label = UILabel()
        label.text = "[图片加载失败]"
        label.font = UIFont.systemFont(ofSize: 12)
        label.textColor = pal.map { ZYTheme.subText($0) } ?? UIColor(white: 0.5, alpha: 1)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: box.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor, constant: -8)
        ])
    }
}
