import Foundation

/// 本机 API Key 文件存储（完全停用 macOS 系统钥匙串）。
///
/// - API Key 保存在应用数据目录的 `native-api-keys.json`，文件权限固定为 `0600`（仅当前用户可读）。
/// - 不调用任何系统钥匙串 API，因此不会触发「灯下 想要使用钥匙串」的系统授权弹窗。
/// - 该文件只属于本机数据目录，不参与备份包导出；删除提供商时会同步删除对应条目。
/// - 旧版本保存在系统钥匙串里的条目不会被读取；需要用户在「模型与 API」里重新填写一次 Key。
enum NativeSecretStore {
    static let fileName = "native-api-keys.json"

    /// 最近一次读写失败的用户可读说明（仅主线程写入与读取）。
    static var lastErrorMessage: String?

    private static let lock = NSRecursiveLock()

    static func fileURL(in dataDirectory: URL) -> URL {
        dataDirectory.appendingPathComponent(fileName)
    }

    // MARK: - 文件读写

    private static func readAllUnlocked(in dataDirectory: URL) -> [String: String] {
        let url = fileURL(in: dataDirectory)
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in obj {
            if let s = v as? String, !s.isEmpty { out[k] = s }
        }
        return out
    }

    static func readAll(in dataDirectory: URL) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return readAllUnlocked(in: dataDirectory)
    }

    @discardableResult
    private static func writeAllUnlocked(_ dict: [String: String], in dataDirectory: URL) -> Bool {
        let url = fileURL(in: dataDirectory)
        if dict.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return true
        }
        do {
            try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            lastErrorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Store 使用的读写接口

    static func read(dataDirectory: URL, account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let value = readAllUnlocked(in: dataDirectory)[account] ?? ""
        return value.isEmpty ? nil : value
    }

    static func hasSecret(dataDirectory: URL, account: String) -> Bool {
        read(dataDirectory: dataDirectory, account: account) != nil
    }

    @discardableResult
    static func save(dataDirectory: URL, account: String, secret: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var all = readAllUnlocked(in: dataDirectory)
        all[account] = secret
        if writeAllUnlocked(all, in: dataDirectory) {
            lastErrorMessage = nil
            return true
        }
        return false
    }

    @discardableResult
    static func delete(dataDirectory: URL, account: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var all = readAllUnlocked(in: dataDirectory)
        all.removeValue(forKey: account)
        if writeAllUnlocked(all, in: dataDirectory) {
            lastErrorMessage = nil
            return true
        }
        return false
    }
}
