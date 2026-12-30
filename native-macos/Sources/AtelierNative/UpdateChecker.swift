import Foundation
import AppKit

/// P2-12：开源发布版本的轻量更新检查（GitHub Releases API；默认指向官方公开仓库，可在设置中改填自己的 fork，不自动安装）。
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    static let repoKey = "atelier.updateRepository"
    /// 未在设置中显式保存仓库时使用的默认公开仓库。
    static let defaultRepository = "Semili123/Atelier"
    @Published var checking = false
    @Published var statusText = ""
    @Published var latestURL: URL?

    var repository: String {
        get {
            // 显式保存空字符串时尊重用户选择（关闭更新检查）；从未设置时回退官方仓库。
            if let saved = UserDefaults.standard.string(forKey: Self.repoKey) { return saved }
            return Self.defaultRepository
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.repoKey) }
    }

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    }

    func check() {
        let slug = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !slug.isEmpty, slug.contains("/"), !slug.contains(" ") else {
            statusText = "请先填写 GitHub 仓库（owner/repo）。"
            latestURL = nil
            return
        }
        guard let url = URL(string: "https://api.github.com/repos/\(slug)/releases/latest") else { return }
        checking = true
        statusText = "正在检查更新…"
        latestURL = nil
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Atelier/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            let finish: @MainActor () -> Void = {
                guard let self else { return }
                self.checking = false
                if let err {
                    self.statusText = "检查失败：\(err.localizedDescription)"
                    return
                }
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200, let data,
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    self.statusText = code == 404 ? "未找到公开 Release（仓库未公开或尚未发布版本）。" : "检查失败（HTTP \(code)）。"
                    return
                }
                let tag = (obj["tag_name"] as? String ?? "").replacingOccurrences(of: "v", with: "")
                let html = (obj["html_url"] as? String).flatMap(URL.init(string:))
                self.latestURL = html
                if tag.isEmpty {
                    self.statusText = "未解析到版本号。"
                } else if Self.compare(tag, self.currentVersion) > 0 {
                    self.statusText = "发现新版本 v\(tag)（当前 v\(self.currentVersion)），可前往 Release 页面手动下载安装。"
                } else {
                    self.statusText = "已是最新版本（当前 v\(self.currentVersion)）。"
                }
            }
            DispatchQueue.main.async { finish() }
        }.resume()
    }

    nonisolated static func compare(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y ? 1 : -1 }
        }
        return 0
    }
}
