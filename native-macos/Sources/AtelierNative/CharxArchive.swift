import Foundation
import zlib

/// .charx 角色卡包（ZIP + card.json + assets/）解包器。
/// 零第三方依赖：直接读取 ZIP 中央目录，使用系统 zlib 解压 deflate 条目并校验 CRC32。
enum CharxError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let s): return s
        }
    }
}

struct CharxAsset {
    let path: String
    let name: String
    let data: Data

    var mime: String? {
        switch path.lowercased().split(separator: ".").last.map(String.init) ?? "" {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "avif": return "image/avif"
        default: return nil
        }
    }
}

struct CharxPackage {
    let cardJson: [String: Any]
    let assets: [CharxAsset]
}

enum CharxArchive {
    private struct Entry {
        let name: String
        let data: Data
    }

    private static let crcTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            table[i] = c
        }
        return table
    }()

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in data {
            c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8)
        }
        return c ^ 0xFFFFFFFF
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> Int {
        Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func inflateRaw(_ compressed: Data, expectedSize: Int) throws -> Data {
        if expectedSize == 0 { return Data() }
        var stream = z_stream()
        let initResult = inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initResult == Z_OK else { throw CharxError.message("ZIP deflate 初始化失败（\(initResult)）") }
        defer { inflateEnd(&stream) }
        var output = Data(count: expectedSize)
        var input = [UInt8](compressed)
        let status: Int32 = input.withUnsafeMutableBytes { inBuf in
            output.withUnsafeMutableBytes { outBuf in
                stream.next_in = inBuf.bindMemory(to: Bytef.self).baseAddress
                stream.avail_in = uInt(compressed.count)
                stream.next_out = outBuf.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(expectedSize)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, Int(stream.total_out) == expectedSize else {
            throw CharxError.message("ZIP 条目 deflate 解压失败")
        }
        return output
    }

    static func readEntries(_ data: Data) throws -> [(name: String, data: Data)] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw CharxError.message("ZIP 文件太小，不是有效的压缩包") }
        let minPos = max(0, bytes.count - 65557)
        var eocd = -1
        var i = bytes.count - 22
        while i >= minPos {
            if u32(bytes, i) == 0x06054B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw CharxError.message("找不到 ZIP 目录结尾，文件可能已损坏") }
        guard eocd + 22 <= bytes.count else { throw CharxError.message("ZIP 目录结尾越界") }
        let count = u16(bytes, eocd + 10)
        let cdSize = Int(u32(bytes, eocd + 12))
        var ptr = Int(u32(bytes, eocd + 16))
        guard count <= 300 else { throw CharxError.message("ZIP 内文件条目过多（>300）") }
        guard ptr >= 0, ptr + cdSize <= bytes.count else { throw CharxError.message("ZIP 中央目录越界") }

        var out: [(name: String, data: Data)] = []
        var totalUncompressed = 0
        for _ in 0..<count {
            guard ptr + 46 <= bytes.count, u32(bytes, ptr) == 0x02014B50 else {
                throw CharxError.message("ZIP 中央目录条目损坏")
            }
            let method = u16(bytes, ptr + 10)
            let crc = u32(bytes, ptr + 16)
            let compSize = Int(u32(bytes, ptr + 20))
            let uncompSize = Int(u32(bytes, ptr + 24))
            let nameLen = u16(bytes, ptr + 28)
            let extraLen = u16(bytes, ptr + 30)
            let commentLen = u16(bytes, ptr + 32)
            let localOffset = Int(u32(bytes, ptr + 42))
            guard ptr + 46 + nameLen <= bytes.count else { throw CharxError.message("ZIP 文件名越界") }
            let nameData = Data(bytes[(ptr + 46)..<(ptr + 46 + nameLen)])
            let rawName = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            ptr += 46 + nameLen + extraLen + commentLen

            let cleanName = rawName.replacingOccurrences(of: "\\", with: "/")
            if cleanName.hasSuffix("/") || cleanName.hasPrefix("__MACOSX/") { continue }
            if cleanName.hasPrefix("/") || cleanName.split(separator: "/").contains("..") {
                throw CharxError.message("ZIP 含非法路径：\(cleanName)")
            }
            guard uncompSize <= 24 * 1024 * 1024 else { throw CharxError.message("ZIP 单文件过大：\(cleanName)") }
            totalUncompressed += uncompSize
            guard totalUncompressed <= 64 * 1024 * 1024 else { throw CharxError.message("ZIP 解压后总体积超过 64 MB 安全上限") }

            guard localOffset >= 0, localOffset + 30 <= bytes.count, u32(bytes, localOffset) == 0x04034B50 else {
                throw CharxError.message("ZIP 本地文件头损坏")
            }
            let localNameLen = u16(bytes, localOffset + 26)
            let localExtraLen = u16(bytes, localOffset + 28)
            let dataStart = localOffset + 30 + localNameLen + localExtraLen
            guard dataStart >= 0, compSize >= 0, dataStart + compSize <= bytes.count else {
                throw CharxError.message("ZIP 条目数据越界")
            }
            let compressed = Data(bytes[dataStart..<(dataStart + compSize)])
            let entryData: Data
            if method == 0 {
                entryData = compressed
            } else if method == 8 {
                entryData = try inflateRaw(compressed, expectedSize: uncompSize)
            } else {
                throw CharxError.message("ZIP 不支持的压缩方式 \(method)")
            }
            guard entryData.count == uncompSize else { throw CharxError.message("ZIP 文件大小校验失败：\(cleanName)") }
            guard crc32(entryData) == crc else { throw CharxError.message("ZIP CRC32 校验失败：\(cleanName)") }
            out.append((cleanName, entryData))
        }
        return out
    }

    /// 解析 .charx 二进制内容：定位 card.json 并收集内嵌图片资产。
    static func extract(_ data: Data) throws -> CharxPackage {
        let entries = try readEntries(data)
        let cardEntry = entries.first(where: { $0.name == "card.json" })
            ?? entries.filter { $0.name.hasSuffix("/card.json") }.sorted { $0.name.count < $1.name.count }.first
        guard let cardEntry else { throw CharxError.message("这不是有效的 .charx 卡包（压缩包内缺少 card.json）") }
        guard let parsed = try? JSONSerialization.jsonObject(with: cardEntry.data) as? [String: Any] else {
            throw CharxError.message(".charx 内 card.json 不是合法 JSON 对象")
        }
        let inner = (parsed["data"] as? [String: Any]) ?? parsed
        guard let name = inner["name"] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CharxError.message("card.json 缺少角色名称 name")
        }
        let prefixDir = cardEntry.name == "card.json" ? "" : String(cardEntry.name.dropLast("card.json".count))
        var assets: [CharxAsset] = []
        for entry in entries where entry.name != cardEntry.name {
            let lower = entry.name.lowercased()
            guard ["png", "jpg", "jpeg", "webp", "gif", "avif"].contains(lower.split(separator: ".").last.map(String.init) ?? "") else { continue }
            var rel = entry.name
            if !prefixDir.isEmpty, rel.hasPrefix(prefixDir) { rel = String(rel.dropFirst(prefixDir.count)) }
            let short = rel.split(separator: "/").last.map(String.init) ?? rel
            assets.append(CharxAsset(path: rel, name: short, data: entry.data))
        }
        return CharxPackage(cardJson: parsed, assets: assets)
    }

    /// 按标准 URI（embeded://）或文件名匹配内嵌资产。
    static func resolveAsset(uriOrPath: String, in assets: [CharxAsset]) -> CharxAsset? {
        var key = uriOrPath
        if key.hasPrefix("embeded://") { key = String(key.dropFirst("embeded://".count)) }
        let lower = key.lowercased()
        return assets.first { a in
            let p = a.path.lowercased()
            return p == lower || p.hasSuffix("/" + lower) || a.name.lowercased() == lower
        } ?? assets.first { $0.name.lowercased() == (lower as NSString).lastPathComponent }
    }

    /// 为导入的 charx 选择头像/背景图：优先 card.json 的 assets 声明，其次按名称启发式匹配。
    static func pickAvatarAndPortrait(package: CharxPackage) -> (avatar: CharxAsset?, portrait: CharxAsset?) {
        let data = (package.cardJson["data"] as? [String: Any]) ?? package.cardJson
        var avatar: CharxAsset?
        var portrait: CharxAsset?
        if let assetDecls = data["assets"] as? [Any] {
            for raw in assetDecls {
                guard let d = raw as? [String: Any] else { continue }
                let type = (d["type"] as? String)?.lowercased() ?? ""
                let uri = (d["uri"] as? String) ?? ""
                let name = (d["name"] as? String)?.lowercased() ?? ""
                let hit = resolveAsset(uriOrPath: uri, in: package.assets)
                    ?? (name.isEmpty ? nil : package.assets.first(where: { $0.name.lowercased().contains(name) }))
                guard let hit, hit.data.count <= 8 * 1024 * 1024 else { continue }
                if avatar == nil && (type == "icon" || type == "avatar" || name.contains("icon") || name.contains("avatar")) {
                    avatar = hit
                } else if portrait == nil && (type == "portrait" || type == "background" || type == "bg" || name.contains("portrait") || name.contains("bg") || name.contains("background") || name.contains("scene")) {
                    portrait = hit
                }
            }
        }
        if avatar == nil {
            avatar = package.assets.first(where: { a in
                let n = a.name.lowercased()
                return n.contains("icon") || n.contains("avatar") || n.contains("portrait")
            }) ?? package.assets.first
        }
        if portrait == nil {
            portrait = package.assets.first(where: { a in
                let n = a.name.lowercased()
                return (n.contains("bg") || n.contains("background") || n.contains("scene")) && a.path != avatar?.path
            })
        }
        return (avatar, portrait)
    }
}