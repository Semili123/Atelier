import Foundation

// P1-15 / P2-13：插件与扩展 ZIP 解压的统一安全入口：
// 解压前检查文件数/声明的解压后总大小/压缩比，解压进程有超时与输出丢弃，解压后再复核落盘配额。
enum SafeArchive {
    static let maxFiles = 2000
    static let maxTotalBytes: Int64 = 256 * 1024 * 1024
    static let maxSingleBytes: Int64 = 64 * 1024 * 1024
    static let timeout: TimeInterval = 20

    struct ArchiveError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func run(_ executable: String, _ args: [String], timeout: TimeInterval) throws -> (status: Int32, stdout: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try p.run()
        // 后台读取 stdout，避免管道写满阻塞子进程。
        var data = Data()
        let readQueue = DispatchQueue(label: "atelier.archive.read")
        let done = DispatchSemaphore(value: 0)
        readQueue.async {
            data = out.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline {
            usleep(20_000)
        }
        if p.isRunning {
            p.terminate()
            usleep(100_000)
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            _ = done.wait(timeout: .now() + 1)
            throw ArchiveError(message: "解压超时（超过 \(Int(timeout)) 秒），已终止")
        }
        p.waitUntilExit()
        _ = done.wait(timeout: .now() + 1)
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    /// P1-15：带超时与文件数上限的压缩包条目列表（替代无超时的同步 Process 读取）。
    static func listEntries(zip: URL) throws -> [String] {
        let r = try run("/usr/bin/unzip", ["-Z1", zip.path], timeout: timeout)
        guard r.status == 0 else { throw ArchiveError(message: "无法读取压缩包目录") }
        let entries = r.stdout.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).map(String.init).filter { !$0.isEmpty }
        if entries.count > maxFiles { throw ArchiveError(message: "压缩包文件数超过 \(maxFiles) 个上限，已拒绝解压") }
        return entries
    }

    static func unzip(zip: URL, to destination: URL) throws {
        let fm = FileManager.default
        // 1) 预检配额：解压后总大小、单文件大小、文件数、压缩比。
        let listing = try run("/usr/bin/unzip", ["-l", zip.path], timeout: timeout)
        guard listing.status == 0 else { throw ArchiveError(message: "无法读取压缩包目录") }
        var total: Int64 = 0
        var count = 0
        for line in listing.stdout.split(whereSeparator: \.isNewline).dropFirst(3) {
            let cols = line.split(separator: " ", omittingEmptySubsequences: true)
            guard cols.count >= 4, let size = Int64(cols[0]) else { continue }
            count += 1
            if size > maxSingleBytes { throw ArchiveError(message: "压缩包内单个文件超过 \(maxSingleBytes / 1024 / 1024)MB 上限，已拒绝解压") }
            total += size
            if count > maxFiles { throw ArchiveError(message: "压缩包文件数超过 \(maxFiles) 个上限，已拒绝解压") }
            if total > maxTotalBytes { throw ArchiveError(message: "压缩包解压后体积超过 \(maxTotalBytes / 1024 / 1024)MB 上限，已拒绝解压") }
        }
        let zipSize = max(Int64(1), (try? fm.attributesOfItem(atPath: zip.path)[.size] as? Int64) ?? 1)
        if total > zipSize * 200 && total > 8 * 1024 * 1024 {
            throw ArchiveError(message: "压缩包压缩比异常（疑似 zip 炸弹），已拒绝解压")
        }
        try? fm.removeItem(at: destination)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        // 2) 带超时解压，stderr 丢弃（不再同步 readDataToEndOfFile）。
        let r = try run("/usr/bin/unzip", ["-q", "-o", zip.path, "-d", destination.path], timeout: timeout)
        guard r.status == 0 else {
            try? fm.removeItem(at: destination)
            throw ArchiveError(message: "解压失败：压缩包可能已损坏")
        }
        // 3) 落盘后复核（防止伪造头部声明）。
        var actualBytes: Int64 = 0
        var actualCount = 0
        if let e = fm.enumerator(at: destination, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: []) {
            for case let url as URL in e {
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                if values?.isRegularFile == true {
                    actualCount += 1
                    actualBytes += Int64(values?.fileSize ?? 0)
                    if actualCount > maxFiles || actualBytes > maxTotalBytes {
                        try? fm.removeItem(at: destination)
                        throw ArchiveError(message: "解压结果超出配额上限，已清理")
                    }
                }
            }
        }
    }
}
