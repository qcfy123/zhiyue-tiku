import Foundation

/// iCloud 云盘读写：优先 iCloud 容器下的 Documents（在「文件」App 的 iCloud 云盘里可见），
/// 没有 iCloud 权限时退回应用沙盒 Documents，保证功能不中断。
final class CloudStore {
    static let shared = CloudStore()
    private let fm = FileManager.default
    private var cachedBase: [String: URL] = [:]
    private(set) var usingICloud = false

    var modeText: String { usingICloud ? "iCloud 云盘" : "应用本地（未启用 iCloud）" }

    private func rootContainer() -> URL {
        if let ub = fm.url(forUbiquityContainerIdentifier: nil) {
            usingICloud = true
            return ub.appendingPathComponent("Documents", isDirectory: true)
        }
        usingICloud = false
        return fm.urls(for: .documentDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
    }

    func base(for root: String) -> URL {
        if let u = cachedBase[root] { return u }
        let name = root.isEmpty ? "智阅题库" : root
        let u = rootContainer().appendingPathComponent(name, isDirectory: true)
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        cachedBase[root] = u
        return u
    }

    private func url(_ root: String, _ rel: String) -> URL {
        let base = base(for: root)
        if rel.isEmpty { return base }
        return base.appendingPathComponent(rel)
    }

    func mkdir(root: String, path: String) throws {
        try fm.createDirectory(at: url(root, path), withIntermediateDirectories: true)
    }

    func write(root: String, path: String, text: String) throws {
        let target = url(root, path)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = text.data(using: .utf8) else {
            throw NSError(domain: "zhiyue", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "内容无法编码为 UTF-8"])
        }
        try data.write(to: target, options: .atomic)
    }

    func read(root: String, path: String) -> String? {
        try? String(contentsOf: url(root, path), encoding: .utf8)
    }

    func list(root: String, path: String) -> [[String: String]] {
        let dir = url(root, path)
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return items.map { p -> [String: String] in
            let isDir = (try? p.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return ["name": p.lastPathComponent, "kind": isDir ? "directory" : "file"]
        }
    }
}
