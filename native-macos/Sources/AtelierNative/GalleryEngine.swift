import Foundation

struct GalleryImagePlan: Equatable {
    var prompt: String
    var negative: String?
    var caption: String
}

struct GalleryGeneratedImage {
    let data: Data
    let mimeType: String
}

enum GalleryEngineError: LocalizedError {
    case invalidURL(String)
    case invalidInput(String)
    case http(status: Int, body: String)
    case server(String)
    case noImage
    case invalidBase64
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .invalidURL(let raw): return "生图接口地址无效：\(raw)"
        case .invalidInput(let message): return message
        case .http(let status, let body):
            return "生图接口返回 HTTP \(status)\(body.isEmpty ? "" : "：\(String(body.prefix(220)))")"
        case .server(let message): return message
        case .noImage: return "生图接口没有返回可用图片（b64_json 与 url 均为空）"
        case .invalidBase64: return "生图接口返回的 b64_json 无法解码"
        case .tooLarge: return "生成的图片超过 25 MB 上限"
        }
    }
}

/// API AI 绘画：OpenAI 兼容 `/images/generations`，支持 b64_json 或 url 返回；同时提供画面提示词规划纯函数便于自检。
enum GalleryEngine {
    static let sizes = ["1024x1024", "1024x1792", "1792x1024", "1024x768", "768x1024", "auto"]
    static let qualities = ["默认", "standard", "hd", "low", "medium", "high"]

    struct ParsedImageItem: Equatable {
        let b64Json: String?
        let url: String?
        let revisedPrompt: String?
    }

    static func isImageModel(_ raw: String) -> Bool {
        let name = raw.lowercased()
        let keywords = ["image", "dall-e", "dalle", "gpt-image", "flux", "seedream", "imagen", "cogview", "stable-diffusion", "sdxl", "midjourney", "kolors", "wanx", "wan2"]
        return keywords.contains { name.contains($0) }
    }

    /// 归一化接口地址并指向 `/images/generations`，兼容 Base URL 末尾带 /、带 /chat/completions，或直接填写完整生图地址。
    static func endpointURL(baseURL: String, suffix: String = "/images/generations") throws -> URL {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        for chatSuffix in ["/chat/completions", "/completions"] {
            if trimmed.lowercased().hasSuffix(chatSuffix) {
                trimmed = String(trimmed.dropLast(chatSuffix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            }
        }
        guard var comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = comps.host, !host.isEmpty else {
            throw GalleryEngineError.invalidURL(baseURL)
        }
        let suffixLower = suffix.lowercased()
        if !trimmed.lowercased().hasSuffix(suffixLower) {
            trimmed += suffix.hasPrefix("/") ? suffix : "/" + suffix
            comps = URLComponents(string: trimmed) ?? comps
        }
        guard let url = comps.url else { throw GalleryEngineError.invalidURL(baseURL) }
        return url
    }

    static func buildBody(model: String, prompt: String, size: String, quality: String) -> [String: Any] {
        var body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "prompt": prompt.trimmingCharacters(in: .whitespacesAndNewlines),
            "n": 1
        ]
        let s = size.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty, s.lowercased() != "auto" { body["size"] = s }
        let q = quality.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty, q.lowercased() != "auto", q != "默认" { body["quality"] = q }
        return body
    }

    static func parseImageItems(from data: Data) throws -> [ParsedImageItem] {
        let obj: Any
        do {
            obj = try JSONSerialization.jsonObject(with: data)
        } catch {
            let raw = String(data: data, encoding: .utf8) ?? ""
            throw GalleryEngineError.server("生图响应不是有效 JSON：\(String(raw.prefix(220)))")
        }
        guard let root = obj as? [String: Any] else {
            throw GalleryEngineError.server("生图响应格式不是 JSON 对象")
        }
        if let err = root["error"] {
            if let dict = err as? [String: Any], let msg = dict["message"] as? String {
                throw GalleryEngineError.server("生图接口返回错误：\(msg)")
            }
            if let msg = err as? String {
                throw GalleryEngineError.server("生图接口返回错误：\(msg)")
            }
            throw GalleryEngineError.server("生图接口返回错误：\(err)")
        }
        guard let list = root["data"] as? [Any] else {
            throw GalleryEngineError.server("生图接口响应缺少 data 数组")
        }
        var items: [ParsedImageItem] = []
        for raw in list {
            guard let dict = raw as? [String: Any] else { continue }
            let b64 = (dict["b64_json"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = (dict["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasB64 = !(b64 ?? "").isEmpty
            let hasURL = !(url ?? "").isEmpty
            guard hasB64 || hasURL else { continue }
            items.append(ParsedImageItem(
                b64Json: hasB64 ? b64 : nil,
                url: hasURL ? url : nil,
                revisedPrompt: dict["revised_prompt"] as? String
            ))
        }
        guard !items.isEmpty else { throw GalleryEngineError.noImage }
        return items
    }

    static func generate(
        provider: ProviderConfig,
        model: String,
        apiKey: String,
        prompt: String,
        size: String,
        quality: String
    ) async throws -> GalleryGeneratedImage {
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else { throw GalleryEngineError.invalidInput("请先选择生图模型。") }
        guard !trimmedPrompt.isEmpty else { throw GalleryEngineError.invalidInput("生图提示词为空。") }
        guard trimmedPrompt.count <= 4000 else { throw GalleryEngineError.invalidInput("生图提示词超过 4000 字上限。") }

        let url = try endpointURL(baseURL: provider.baseURL)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            req.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: buildBody(model: trimmedModel, prompt: trimmedPrompt, size: size, quality: quality))

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw GalleryEngineError.server("生图请求失败：\(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else {
            throw GalleryEngineError.server("生图接口没有返回 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw GalleryEngineError.http(status: http.statusCode, body: text.replacingOccurrences(of: "\n", with: " "))
        }
        let items = try parseImageItems(from: data)
        guard let first = items.first else { throw GalleryEngineError.noImage }

        let bytes: Data
        if let b64 = first.b64Json {
            var cleaned = b64.components(separatedBy: .whitespacesAndNewlines).joined()
            if let comma = cleaned.range(of: "base64,") {
                cleaned = String(cleaned[comma.upperBound...])
            }
            guard let decoded = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters), !decoded.isEmpty else {
                throw GalleryEngineError.invalidBase64
            }
            bytes = decoded
        } else if let rawURL = first.url, let imageURL = URL(string: rawURL),
                  let scheme = imageURL.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            bytes = try await downloadImage(from: imageURL)
        } else {
            throw GalleryEngineError.noImage
        }
        guard !bytes.isEmpty else { throw GalleryEngineError.noImage }
        guard bytes.count <= 25 * 1024 * 1024 else { throw GalleryEngineError.tooLarge }
        return GalleryGeneratedImage(data: bytes, mimeType: detectMime(bytes))
    }

    private static func downloadImage(from url: URL) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = 60
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw GalleryEngineError.server("下载生成图片失败：\(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else {
            throw GalleryEngineError.server("下载生成图片时没有 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw GalleryEngineError.server("下载生成图片失败（HTTP \(http.statusCode)）")
        }
        return data
    }

    static func detectMime(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.count >= 8, bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 { return "image/png" }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return "image/jpeg" }
        if bytes.count >= 6, String(bytes: bytes[0..<6], encoding: .ascii)?.hasPrefix("GIF8") == true { return "image/gif" }
        if bytes.count >= 12, String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF", String(bytes: bytes[8..<12], encoding: .ascii) == "WEBP" { return "image/webp" }
        return "image/png"
    }

    static func fileExtension(forMime mime: String) -> String {
        switch mime.lowercased() {
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        default: return "png"
        }
    }

    // MARK: - 画面提示词规划

    static func plannerMessages(
        characterName: String,
        userName: String,
        sceneText: String,
        stylePrompt: String,
        customInstruction: String
    ) -> [ChatTurnMessage] {
        let system = [
            "你是剧情配图的画面导演。把给定的一段小说正文提炼成可直接用于文生图模型的视觉提示词。",
            "要求：聚焦此刻最关键的画面瞬间，写清人物外貌/服装（沿用上下文）、动作、表情、场景环境、光线、镜头构图与画风；剔除抽象心理描写和对话引号；不要在画面里写字幕或水印。",
            "只输出 JSON：{\"prompt\":\"详细英文画面提示词（80-200词）\",\"negative\":\"可选英文反向词，如 low quality, blurry, extra fingers\",\"caption\":\"10字以内中文图注\"}。不要输出解释。"
        ].joined(separator: "\n")
        var parts: [String] = ["角色：\(characterName)，玩家：\(userName)"]
        if !stylePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("画风要求：\(stylePrompt.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        if !customInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("玩家指定画面重点：\(customInstruction.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        parts.append("正文段落：")
        parts.append(String(sceneText.prefix(4000)))
        return [
            ChatTurnMessage(role: "system", content: system),
            ChatTurnMessage(role: "user", content: parts.joined(separator: "\n"))
        ]
    }

    static func stripSceneText(_ raw: String) -> String {
        var s = raw
        s = s.replacingOccurrences(of: "<think>[\\s\\S]*?(</think>|$)", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<UpdateVariable>[\\s\\S]*?(</UpdateVariable>|$)", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<JSONPatch>[\\s\\S]*?(</JSONPatch>|$)", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<initvar>[\\s\\S]*?(</initvar>|$)", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<options>[\\s\\S]*?(</options>|$)", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "```[\\s\\S]*?(```|$)", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\[\\[涂黑:([^\\]]*)\\]\\]", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func fallbackPlan(sceneText: String) -> GalleryImagePlan {
        let cleaned = stripSceneText(sceneText)
        let prompt = cleaned.isEmpty
            ? "atmospheric cinematic scene, dramatic lighting, detailed illustration"
            : String(cleaned.prefix(600))
        return GalleryImagePlan(prompt: prompt, negative: nil, caption: "剧情配图")
    }

    static func parsePlan(_ raw: String, fallbackScene: String) -> GalleryImagePlan {
        let cleaned = raw
            .replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "```(?:json)?", with: "", options: [.regularExpression, .caseInsensitive])
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start < end {
            let jsonText = String(cleaned[start...end])
            if let data = jsonText.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let prompt = (obj["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if prompt.count >= 8 {
                    let negative = (obj["negative"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let caption = (obj["caption"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    return GalleryImagePlan(
                        prompt: String(prompt.prefix(2000)),
                        negative: (negative?.isEmpty ?? true) ? nil : String(negative!.prefix(500)),
                        caption: (caption?.isEmpty ?? true) ? "剧情配图" : String(caption!.prefix(40))
                    )
                }
            }
        }
        return fallbackPlan(sceneText: fallbackScene)
    }

    static func mergePrompt(plan: GalleryImagePlan, stylePrompt: String, negativePrompt: String) -> (prompt: String, negative: String?) {
        let style = stylePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let negativeStyle = negativePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let mergedPrompt = [style, plan.prompt.trimmingCharacters(in: .whitespacesAndNewlines)]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        let mergedNegative = [negativeStyle, (plan.negative ?? "").trimmingCharacters(in: .whitespacesAndNewlines)]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        return (String(mergedPrompt.prefix(3000)), mergedNegative.isEmpty ? nil : String(mergedNegative.prefix(800)))
    }
}