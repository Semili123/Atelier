import Foundation
import Security

/// API Key 系统钥匙串存储。
///
/// - 正式 App：写入 macOS 登录钥匙串（Generic Password，service = `com.atelier.native.apikeys`），
///   明文不再落盘。
/// - 旧版 `native-api-keys.json`（0600）在启动时自动迁移进钥匙串，全部成功后删除旧文件。
/// - 隔离数据目录（`ATELIER_DATA_DIR`，用于自检/调试）使用独立的 `.isolated` 命名空间，
///   不会读写用户的正式密钥；也可用 `ATELIER_KEYCHAIN_SERVICE` 显式指定命名空间。
enum NativeSecretStore {
    static let defaultService = "com.atelier.native.apikeys"
    static let legacyFileName = "native-api-keys.json"

    /// 最近一次钥匙串失败的用户可读说明（仅主线程写入与读取）。
    static var lastErrorMessage: String?

    static var activeService: String {
        let env = ProcessInfo.processInfo.environment
        if let custom = env["ATELIER_KEYCHAIN_SERVICE"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        if env["ATELIER_DATA_DIR"]?.isEmpty == false {
            return defaultService + ".isolated"
        }
        return defaultService
    }

    static func legacyURL(in dataDirectory: URL) -> URL {
        dataDirectory.appendingPathComponent(legacyFileName)
    }

    // MARK: - 钥匙串原语

    static func describe(_ status: OSStatus) -> String {
        if let msg = SecCopyErrorMessageString(status, nil) as String? { return msg }
        return "OSStatus \(status)"
    }

    static func keychainRead(service: String, account: String) -> (secret: String?, status: OSStatus) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            return (String(data: data, encoding: .utf8), errSecSuccess)
        }
        return (nil, status)
    }

    @discardableResult
    static func keychainSave(service: String, account: String, secret: String) -> OSStatus {
        let data = Data(secret.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let update: [String: Any] = [kSecValueData as String: data]
        let updated = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if updated == errSecSuccess { return errSecSuccess }
        if updated == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = "灯下 API Key"
            return SecItemAdd(add as CFDictionary, nil)
        }
        return updated
    }

    @discardableResult
    static func keychainDelete(service: String, account: String) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecItemNotFound ? errSecSuccess : status
    }

    /// 清理某个命名空间下的全部条目（仅用于自检隔离命名空间）。
    @discardableResult
    static func deleteAll(service: String) -> Int {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        var count = 0
        while true {
            var item: CFTypeRef?
            var search = query
            search[kSecReturnAttributes as String] = true
            search[kSecMatchLimit as String] = kSecMatchLimitOne
            guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess,
                  let attrs = item as? [String: Any],
                  let account = attrs[kSecAttrAccount as String] as? String else { break }
            if keychainDelete(service: service, account: account) == errSecSuccess { count += 1 } else { break }
        }
        return count
    }

    // MARK: - 旧明文密钥文件

    static func readLegacyFile(in dataDirectory: URL) -> [String: String] {
        let url = legacyURL(in: dataDirectory)
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in obj { if let s = v as? String, !s.isEmpty { out[k] = s } }
        return out
    }

    @discardableResult
    private static func writeLegacyFile(_ dict: [String: String], to url: URL) -> Bool {
        if dict.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return true
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    /// 启动迁移：把旧 `native-api-keys.json` 中的密钥逐个写入系统钥匙串；
    /// 全部成功后删除旧文件，部分失败时仅保留未迁移条目。
    static func migrateLegacyFileIfNeeded(dataDirectory: URL) -> (migrated: Int, failed: Int, removedLegacy: Bool) {
        let url = legacyURL(in: dataDirectory)
        guard FileManager.default.fileExists(atPath: url.path) else { return (0, 0, false) }
        let legacy = readLegacyFile(in: dataDirectory)
        if legacy.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return (0, 0, true)
        }
        let service = activeService
        var migrated = 0
        var failed: [String: String] = [:]
        for (account, secret) in legacy {
            let existing = keychainRead(service: service, account: account)
            if existing.status == errSecSuccess, let value = existing.secret, !value.isEmpty {
                // 钥匙串里已有同账户密钥：以钥匙串为准，旧文件条目可安全移除。
                migrated += 1
                continue
            }
            let status = keychainSave(service: service, account: account, secret: secret)
            if status == errSecSuccess {
                migrated += 1
            } else {
                failed[account] = secret
                lastErrorMessage = describe(status)
            }
        }
        if failed.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return (migrated, 0, true)
        }
        _ = writeLegacyFile(failed, to: url)
        return (migrated, failed.count, false)
    }

    // MARK: - Store 使用的读写接口

    static func read(dataDirectory: URL, account: String) -> String? {
        let result = keychainRead(service: activeService, account: account)
        if result.status == errSecSuccess, let secret = result.secret, !secret.isEmpty {
            return secret
        }
        // 钥匙串读取失败（例如用户拒绝访问）或尚未迁移时，回退读取尚未清理的旧文件。
        let legacy = readLegacyFile(in: dataDirectory)[account] ?? ""
        return legacy.isEmpty ? nil : legacy
    }

    @discardableResult
    static func save(dataDirectory: URL, account: String, secret: String) -> Bool {
        let status = keychainSave(service: activeService, account: account, secret: secret)
        if status == errSecSuccess {
            lastErrorMessage = nil
            removeLegacyEntry(account: account, dataDirectory: dataDirectory)
            return true
        }
        lastErrorMessage = describe(status)
        return false
    }

    @discardableResult
    static func delete(dataDirectory: URL, account: String) -> Bool {
        let status = keychainDelete(service: activeService, account: account)
        removeLegacyEntry(account: account, dataDirectory: dataDirectory)
        if status != errSecSuccess {
            lastErrorMessage = describe(status)
            return false
        }
        lastErrorMessage = nil
        return true
    }

    private static func removeLegacyEntry(account: String, dataDirectory: URL) {
        let url = legacyURL(in: dataDirectory)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        var legacy = readLegacyFile(in: dataDirectory)
        guard legacy.removeValue(forKey: account) != nil else { return }
        _ = writeLegacyFile(legacy, to: url)
    }
}