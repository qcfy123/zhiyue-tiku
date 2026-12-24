import Foundation

/// 把题目/解析里的 base64 内嵌图片抽取成资源引用（asset://id），与网页版迁移规则一致。
enum AssetExtractor {

    struct Found {
        let range: NSRange
        let mimeType: String
        let data: Data
    }

    static func find(in text: String) -> [Found] {
        guard text.contains("data:image/") else { return [] }
        let pattern = "data:image/([a-zA-Z0-9.+-]+);base64,([A-Za-z0-9+/=\\s]+)"
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
        let ns = text as NSString
        let matches = re.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        var out: [Found] = []
        for m in matches {
            guard m.numberOfRanges >= 3 else { continue }
            let fmt = ns.substring(with: m.range(at: 1)).lowercased()
            let b64 = ns.substring(with: m.range(at: 2)).filter { !$0.isWhitespace }
            guard let data = Data(base64Encoded: b64, options: [.ignoreUnknownCharacters]), !data.isEmpty else { continue }
            let mime: String
            switch fmt {
            case "png": mime = "image/png"
            case "gif": mime = "image/gif"
            case "webp": mime = "image/webp"
            case "jpg", "jpeg": mime = "image/jpeg"
            default: mime = "image/" + fmt
            }
            out.append(Found(range: m.range, mimeType: mime, data: data))
        }
        return out
    }

    /// 返回改写后的文本与按出现顺序的 (mime, data, assetId)；resolver 负责保存资源并返回 id。
    static func migrate(in text: String, resolver: (String, Data) -> String?) -> (text: String, assetIds: [String]) {
        let found = find(in: text)
        guard !found.isEmpty else { return (text, []) }
        var ns = text as NSString
        var ids: [String] = []
        for f in found.reversed() {
            guard let id = resolver(f.mimeType, f.data) else { continue }
            ns = ns.replacingCharacters(in: f.range, with: "asset://" + id) as NSString
            ids.insert(id, at: 0)
        }
        return (ns as String, ids)
    }
}
