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

    /// 取值，缺键或类型不符时回落 fallback。
    func lenient<T: Decodable>(_ name: String, _ fallback: T) -> T {
        guard let key = anyKey(name), let value = try? decode(T.self, forKey: key) else { return fallback }
        return value
    }

    /// 数字容错：JSON 数字 / 整数字符串都收。
    func lenientNumber(_ name: String, _ fallback: Double) -> Double {
        guard let key = anyKey(name) else { return fallback }
        if let v = try? decode(Double.self, forKey: key) { return v }
        if let v = try? decode(Int.self, forKey: key) { return Double(v) }
        if let s = try? decode(String.self, forKey: key),
           let n = Double(s.trimmingCharacters(in: .whitespaces)) { return n }
        return fallback
    }

    func lenientInt(_ name: String, _ fallback: Int) -> Int {
        Int(lenientNumber(name, Double(fallback)))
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
