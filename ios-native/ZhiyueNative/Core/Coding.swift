import Foundation

/// 宽容解码。
///
/// data.json、题库 JSON、导出的备份来自不同版本（原生 1.2.x / 1.3.x、网页版），
/// 缺键、类型不对、键名写法不统一都是常态。这里逐键取值并回落默认值，
/// 绝不让一个坏字段把整份数据解析失败。
extension KeyedDecodingContainer {
    /// 按「键名」在容器里找键，不依赖 CodingKeys 枚举：
    /// 题库 JSON 的键名（科目 / description / analysis …）在枚举里只是别名。
    private func anyKey(_ name: String) -> Key? {
        allKeys.first { $0.stringValue == name }
    }

    /// 是否存在该键（用于区分「缺键用默认」与「显式空数组/空串」）。
    func hasKey(_ name: String) -> Bool { anyKey(name) != nil }

    /// 取值，缺键或类型不符时回落 fallback。
    func lenient<T: Decodable>(_ name: String, _ fallback: T) -> T {
        guard let key = anyKey(name), let value = try? decode(T.self, forKey: key) else { return fallback }
        return value
    }

    /// 核心字段严格解码（F-002）：键不存在（旧版本缺字段）或值为 null 时用 fallback；
    /// 键存在但类型/结构损坏时抛出错误，让整文件走损坏留档而不是用默认值悄悄覆盖。
    func strict<T: Decodable>(_ name: String, _ fallback: T) throws -> T {
        guard let key = anyKey(name) else { return fallback }
        guard let value = try decodeIfPresent(T.self, forKey: key) else { return fallback }
        return value
    }

    /// 数字容错：JSON 数字 / 整数字符串都收；NaN / 无穷 / 溢出值一律回落 fallback，
    /// 避免坏数据被静默转换成看似有效的极端值（或转 Int 时崩溃）。
    func lenientNumber(_ name: String, _ fallback: Double) -> Double {
        guard let key = anyKey(name) else { return fallback }
        let raw: Double?
        if let v = try? decode(Double.self, forKey: key) { raw = v }
        else if let v = try? decode(Int.self, forKey: key) { raw = Double(v) }
        else if let s = try? decode(String.self, forKey: key) { raw = Double(s.trimmingCharacters(in: .whitespaces)) }
        else { raw = nil }
        guard let n = raw, n.isFinite, abs(n) <= 1_000_000_000 else { return fallback }
        return n
    }

    func lenientInt(_ name: String, _ fallback: Int) -> Int {
        let n = lenientNumber(name, Double(fallback))
        guard n.isFinite, n >= Double(Int.min), n <= Double(Int.max) else { return fallback }
        return Int(n.rounded(.towardZero))
    }

    /// 答案字段可能是字符串 / 布尔 / 整数 / 字符串数组：统一成字符串（数组用 | 连接）。
    func lenientAnswer(_ name: String) -> String {
        guard let key = anyKey(name) else { return "" }
        if let s = try? decode(String.self, forKey: key) { return s }
        if let b = try? decode(Bool.self, forKey: key) { return b ? "true" : "false" }
        if let n = try? decode(Int.self, forKey: key) { return String(n) }
        if let arr = try? decode([String].self, forKey: key) { return arr.joined(separator: "|") }
        return ""
    }
}
