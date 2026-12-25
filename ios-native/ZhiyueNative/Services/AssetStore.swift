import Foundation
import UIKit

/// 本机资源文件存取：Documents/tiku/assets/<category>/<assetId>.<ext>。
enum AssetStore {

    static let categories = ["questions", "answers", "attachments", "thumbnails"]

    static func ext(forMime mime: String) -> String {
        switch mime.lowercased() {
        case "image/png": return "png"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/svg+xml": return "svg"
        case "image/heic": return "heic"
        case "image/jpeg", "image/jpg": return "jpg"
        case "application/pdf": return "pdf"
        case "text/plain": return "txt"
        default: return "bin"
        }
    }

    static func isValidRelativePath(_ path: String) -> Bool {
        guard path.hasPrefix("assets/"), !path.contains(".."), !path.contains("\\"), !path.contains("//") else { return false }
        let parts = path.split(separator: "/")
        return parts.count >= 3 && categories.contains(String(parts[1]))
    }

    static func url(forRelative path: String) -> URL? {
        guard isValidRelativePath(path) else { return nil }
        return DataFile.directory.appendingPathComponent(path)
    }

    @discardableResult
    static func write(data: Data, relativePath path: String) -> Bool {
        guard let u = url(forRelative: path) else { return false }
        do {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: u, options: .atomic)
            return true
        } catch { return false }
    }

    static func read(relativePath path: String) -> Data? {
        guard let u = url(forRelative: path) else { return nil }
        return try? Data(contentsOf: u)
    }

    static func exists(relativePath path: String) -> Bool {
        guard let u = url(forRelative: path) else { return false }
        return FileManager.default.fileExists(atPath: u.path)
    }

    static func delete(relativePath path: String) {
        guard let u = url(forRelative: path) else { return }
        try? FileManager.default.removeItem(at: u)
    }

    // MARK: 图片缓存（MarkupImages 渲染 asset:// 用）

    private static var indexCache: [String: AssetMeta] = [:]
    private static let imageCache = NSCache<NSString, UIImage>()

    static func setIndex(_ items: [AssetMeta]) {
        var map: [String: AssetMeta] = [:]
        for m in items where !m.assetId.isEmpty { map[m.assetId] = m }
        indexCache = map
        // 索引更新后使图片缓存失效：资源替换 / 删除后不再显示旧图（A37）。
        imageCache.removeAllObjects()
    }

    static func meta(_ assetId: String) -> AssetMeta? { indexCache[assetId] }

    static func image(assetId: String) -> UIImage? {
        let key = assetId as NSString
        if let hit = imageCache.object(forKey: key) { return hit }
        guard let meta = indexCache[assetId], let data = read(relativePath: meta.path),
              let img = UIImage(data: data) else { return nil }
        imageCache.setObject(img, forKey: key)
        return img
    }

    static func invalidateCache(assetId: String? = nil) {
        if let id = assetId { imageCache.removeObject(forKey: id as NSString) }
        else { imageCache.removeAllObjects() }
    }
}
