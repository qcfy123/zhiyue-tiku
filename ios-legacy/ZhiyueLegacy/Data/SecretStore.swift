import Foundation
import Security

/// 钥匙串存取。
///
/// WebDAV 密码与 AI API Key 只存系统钥匙串：不进 data.json、不进导出备份、不随云同步外传。
/// service / account 沿用旧版的字符串，老用户升级后已保存的密钥继续可用。
enum SecretStore {
    enum Slot {
        case webdavPassword
        case aiKey

        var service: String {
            switch self {
            case .webdavPassword: return "com.zhiyue.tiku.webdav"
            case .aiKey: return "com.zhiyue.tiku.ai"
            }
        }

        var account: String {
            switch self {
            case .webdavPassword: return "password"
            case .aiKey: return "apiKey"
            }
        }
    }

    static func load(_ slot: Slot) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: slot.service,
            kSecAttrAccount as String: slot.account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let s = String(data: data, encoding: .utf8) else { return "" }
        return s
    }

    /// 写入（空串等于删除）。返回是否成功，调用方需要时再提示。
    /// F-032：优先 SecItemUpdate，不存在才 SecItemAdd；更新失败时旧密钥保持不动。
    @discardableResult
    static func save(_ value: String, to slot: Slot) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: slot.service,
            kSecAttrAccount as String: slot.account
        ]
        if value.isEmpty {
            let status = SecItemDelete(base as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let changes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let updateStatus = SecItemUpdate(base as CFDictionary, changes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        if updateStatus == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = Data(value.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        // 其它错误（设备锁定 / 权限 / 钥匙串异常）：旧值保持不变，向上报失败
        return false
    }

    // MARK: - 便捷入口

    static var webdavPassword: String {
        get { load(.webdavPassword) }
        set { save(newValue, to: .webdavPassword) }
    }

    static var aiKey: String {
        get { load(.aiKey) }
        set { save(newValue, to: .aiKey) }
    }
}
