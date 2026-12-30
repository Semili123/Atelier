import Foundation


/// 近似 BPE Token 计数（纯 Swift、零依赖）：
/// - CJK / 假名 / 韩文按 1 字 ≈ 1 token；
/// - ASCII 按词/子词块估算（常见词 1 token、长词按 6 字符切分、连续空白合并、标点与数字单独计费），贴近 cl100k/o200k 等 BPE 词表分布；
/// - 支持按模型族做校准系数（OpenAI / DeepSeek / Gemini ≈1.0，Claude ≈1.08，Llama/Qwen 本地 ≈1.12）。
/// 对短文本保持与旧版一致的输出（"你好世界"=4，"hello world"=3），保证预算与既有自检兼容。
enum TokenEstimator {
    struct Profile: Equatable {
        let family: String
        let factor: Double
        let cjkFactor: Double
    }

    static func profile(for model: String?) -> Profile {
        let m = (model ?? "").lowercased()
        if m.contains("claude") || m.contains("anthropic") { return Profile(family: "claude", factor: 1.08, cjkFactor: 1.05) }
        if m.contains("llama") || m.contains("qwen") || m.contains("mistral") || m.contains("local") { return Profile(family: "local", factor: 1.12, cjkFactor: 1.12) }
        if m.contains("gemini") || m.contains("google") { return Profile(family: "gemini", factor: 0.98, cjkFactor: 0.95) }
        if m.contains("deepseek") { return Profile(family: "deepseek", factor: 1.0, cjkFactor: 1.0) }
        if m.contains("gpt") || m.contains("o1") || m.contains("o3") || m.contains("o4") || m.contains("openai") { return Profile(family: "openai", factor: 1.0, cjkFactor: 1.0) }
        return Profile(family: "generic", factor: 1.0, cjkFactor: 1.0)
    }

    /// 文本基础 token 数（不套模型系数）。
    static func baseCount(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var cjk = 0
        var other = 0
        var words: [String] = []
        var punct = 0
        var digits = 0
        var whitespaceRuns = 0
        var currentWord = ""
        var inWhitespace = false
        func flushWord() {
            if !currentWord.isEmpty {
                let len = currentWord.count
                words.append(currentWord)
                _ = len
                currentWord = ""
            }
        }
        for scalar in text.unicodeScalars {
            let v = scalar.value
            let isCJK = (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3040 && v <= 0x30FF) || (v >= 0xAC00 && v <= 0xD7AF) || (v >= 0x3400 && v <= 0x4DBF)
            if isCJK {
                flushWord(); inWhitespace = false; cjk += 1
            } else if scalar.isASCII {
                let ch = Character(scalar)
                if ch.isLetter {
                    inWhitespace = false
                    currentWord.append(ch)
                } else if ch.isNumber {
                    flushWord(); inWhitespace = false; digits += 1
                } else if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
                    flushWord()
                    if !inWhitespace { whitespaceRuns += 1; inWhitespace = true }
                } else {
                    flushWord(); inWhitespace = false; punct += 1
                }
            } else {
                flushWord(); inWhitespace = false; other += 1
            }
        }
        flushWord()
        var count = cjk + other / 2
        for w in words {
            // 常见短词 1 token；较长词按 6 字符一个子词切分（模拟 BPE 词根/子词合并）
            count += max(1, (w.count + 5) / 6)
        }
        count += (digits + 1) / 2
        count += punct
        count += max(0, (whitespaceRuns + 1) / 2)
        return max(1, count)
    }

    /// 近似 Token 估算（兼容旧签名）。
    static func estimate(_ text: String) -> Int {
        baseCount(text)
    }

    /// 带模型校准的精确估算（B1）：返回面向具体模型族的 token 预算值。
    static func estimate(_ text: String, model: String?) -> Int {
        guard !text.isEmpty else { return 0 }
        guard let model, !model.isEmpty else { return baseCount(text) }
        let p = profile(for: model)
        let calibration = calibrationFactor(for: model)
        if p.factor == 1.0 && p.cjkFactor == 1.0 {
            return max(1, Int((Double(baseCount(text)) * calibration).rounded()))
        }
        // 仅对 CJK 部分用 cjkFactor，其余用 factor，四舍五入至少 1
        var cjk = 0
        var rest = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3040 && v <= 0x30FF) || (v >= 0xAC00 && v <= 0xD7AF) || (v >= 0x3400 && v <= 0x4DBF) { cjk += 1 } else { rest += 1 }
        }
        let base = Double(baseCount(text))
        if base <= 0 { return 1 }
        let cjkShare = min(1.0, Double(cjk) / max(1.0, Double(cjk + rest)))
        let adjusted = base * ((1.0 - cjkShare) * p.factor + cjkShare * p.cjkFactor * p.factor) * calibration
        return max(1, Int(adjusted.rounded()))
    }

    // MARK: - P2-01 真实用量校准

    private static let calibrationLock = NSLock()
    private static var calibrationCache: [String: Double] = [:]

    private static func calibrationDefaultsKey(_ model: String) -> String {
        "atelier.tokenCalibration.v1." + model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 从历史真实 usage 学到的乘数（默认 1.0，限制在 0.5...2.0，避免单次异常响应带偏预算）。
    static func calibrationFactor(for model: String) -> Double {
        let key = calibrationDefaultsKey(model)
        calibrationLock.lock(); defer { calibrationLock.unlock() }
        if let cached = calibrationCache[key] { return cached }
        let stored = UserDefaults.standard.object(forKey: key) as? Double ?? 1.0
        let value = min(2.0, max(0.5, stored))
        calibrationCache[key] = value
        return value
    }

    /// 用一次真实请求的 prompt_tokens 与发送前估算值更新该模型的校准乘数（指数滑动平均）。
    static func recordActualUsage(estimatedPromptTokens: Int, actualPromptTokens: Int, model: String?) {
        guard let model, !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              estimatedPromptTokens >= 64, actualPromptTokens >= 32 else { return }
        let ratio = Double(actualPromptTokens) / Double(estimatedPromptTokens)
        let clamped = min(2.0, max(0.5, ratio))
        let key = calibrationDefaultsKey(model)
        calibrationLock.lock(); defer { calibrationLock.unlock() }
        let current = calibrationCache[key] ?? (UserDefaults.standard.object(forKey: key) as? Double ?? 1.0)
        let blended = min(2.0, max(0.5, current * 0.7 + clamped * 0.3))
        calibrationCache[key] = blended
        UserDefaults.standard.set(blended, forKey: key)
    }

    /// 当前已学习的模型校准乘数（供诊断显示；未校准时为 1.0）。
    static func calibrationSummary(for model: String?) -> String {
        guard let model, !model.isEmpty else { return "未校准" }
        let f = calibrationFactor(for: model)
        return f == 1.0 ? "未校准" : String(format: "×%.2f（按真实 usage 校准）", f)
    }

    static func estimate(_ messages: [ChatTurnMessage]) -> Int {
        messages.reduce(0) { $0 + 4 + estimate($1.content) }
    }

    static func estimate(_ messages: [ChatTurnMessage], model: String?) -> Int {
        messages.reduce(0) { $0 + 4 + estimate($1.content, model: model) }
    }

    /// 预算诊断：同时给基础值、模型校准值与模型族，便于在提示词诊断中展示。
    static func breakdown(_ text: String, model: String?) -> (base: Int, calibrated: Int, family: String) {
        let p = profile(for: model)
        return (baseCount(text), estimate(text, model: model), p.family)
    }
}
