import Foundation
import SwiftUI

// MARK: - 精修 + 带意见重写（A4）：锚点补丁、原文校验、前后对比、可撤销

struct ProsePatch: Equatable {
    let anchor: String
    let replacement: String
    let reason: String
}

struct AppliedProsePatch: Equatable {
    let anchor: String
    let replacement: String
    let reason: String
}

struct SkippedProsePatch: Equatable {
    let anchor: String
    let code: String
    let reason: String
}

struct ProsePatchResult: Equatable {
    let applied: [AppliedProsePatch]
    let skipped: [SkippedProsePatch]
    let output: String
}

struct ProseDiffSegment: Equatable {
    let kind: String // equal / insert / delete
    let text: String
}

struct ProseVerification: Equatable {
    let passed: Bool
    let preservationRatio: Double
    let changeRatio: Double
    let appliedCount: Int
    let skippedCount: Int
    let originalChars: Int
    let refinedChars: Int
    let notes: [String]
}

struct ProseRefinePreviewState: Equatable {
    var messageId: String
    var sessionKey: String
    var mode: String // patch / rewrite
    var opinion: String
    var originalText: String
    var refinedText: String = ""
    var status: String = "idle" // idle / running / preview / applied / failed
    var errorMessage: String = ""
    var segments: [ProseDiffSegment] = []
    var appliedPatches: [AppliedProsePatch] = []
    var skippedPatches: [SkippedProsePatch] = []
    var verification: ProseVerification? = nil
}

struct ProseRefineUndoRecord: Equatable {
    let sessionKey: String
    let messageId: String
    let previousContent: String
    let previousAlternatives: [String]
    let previousAlternativeIndex: Int
}

enum ProseRefineEngine {
    static func parsePatches(raw: String) -> [ProsePatch] {
        var arr: [Any] = []
        if let obj = StructuredJSON.extractObject(raw) {
            let candidate = obj["patches"] ?? obj["edits"] ?? obj["list"]
            if JSONField.list(candidate).isEmpty {
                if obj["anchor"] != nil && obj["replacement"] != nil { arr = [obj] }
            } else {
                arr = JSONField.list(candidate)
            }
        } else if let a = StructuredJSON.extractArray(raw) {
            arr = a
        }
        var out: [ProsePatch] = []
        for item in arr {
            guard let d = item as? [String: Any] else { continue }
            var anchor = JSONField.string(d["anchor"])
            let replacement = JSONField.string(d["replacement"])
            let trimmedAnchor = anchor.trimmingCharacters(in: .whitespacesAndNewlines)
            if anchor != trimmedAnchor && anchor.count > trimmedAnchor.count { anchor = trimmedAnchor }
            let cleanAnchor = unquote(anchor)
            guard cleanAnchor.count >= 2, cleanAnchor != replacement else { continue }
            out.append(ProsePatch(anchor: cleanAnchor, replacement: replacement, reason: JSONField.string(d["reason"])))
            if out.count >= 20 { break }
        }
        return out
    }

    private static func unquote(_ s: String) -> String {
        let pairs: [(Character, Character)] = [("「", "」"), ("“", "”"), ("\"", "\"")]
        for (l, r) in pairs where s.count >= 3 && s.first == l && s.last == r {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    private static func occurrenceCount(of needle: String, in haystack: String) -> (count: Int, firstRange: Range<String.Index>?) {
        guard !needle.isEmpty, let first = haystack.range(of: needle) else { return (0, nil) }
        var count = 1
        var searchStart = first.upperBound
        while searchStart <= haystack.endIndex, let next = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            count += 1
            searchStart = next.upperBound
        }
        return (count, first)
    }

    /// 逐处锚点定位补丁：要求锚点在原文中唯一且精确匹配，绝不模糊替换到错误位置。
    static func applyPatches(to original: String, patches: [ProsePatch]) -> ProsePatchResult {
        var current = original
        var applied: [AppliedProsePatch] = []
        var skipped: [SkippedProsePatch] = []
        for patch in patches {
            let candidates = [patch.anchor, patch.anchor.replacingOccurrences(of: "\r\n", with: "\n")]
            var matchedRange: Range<String.Index>? = nil
            var matchedAnchor = patch.anchor
            for candidate in candidates where !candidate.isEmpty {
                let occ = occurrenceCount(of: candidate, in: current)
                if occ.count == 1 {
                    matchedRange = occ.firstRange
                    matchedAnchor = candidate
                    break
                } else if occ.count > 1 {
                    skipped.append(SkippedProsePatch(anchor: patch.anchor, code: "ambiguous", reason: "锚点在文中出现 \(occ.count) 次，无法唯一定位，已跳过以防误改。"))
                    matchedRange = nil
                    matchedAnchor = ""
                    break
                }
            }
            if matchedAnchor.isEmpty && skipped.last?.anchor == patch.anchor { continue }
            guard let range = matchedRange, current[range].count == matchedAnchor.count else {
                skipped.append(SkippedProsePatch(anchor: patch.anchor, code: "not_found", reason: "锚点未在原文中精确找到（可能已被前面的补丁改动或包含额外空白），已跳过。"))
                continue
            }
            current.replaceSubrange(range, with: patch.replacement)
            applied.append(AppliedProsePatch(anchor: patch.anchor, replacement: patch.replacement, reason: patch.reason))
        }
        return ProsePatchResult(applied: applied, skipped: skipped, output: current)
    }

    /// 句读级分词（标点与换行后切分），让 CJK 文本 diff 既准确又可读。
    static func diffTokens(_ text: String) -> [String] {
        let delimiters = Set("。！？!?；;\n，,、")
        var tokens: [String] = []
        var buf = ""
        for ch in text {
            buf.append(ch)
            if delimiters.contains(ch) {
                tokens.append(buf)
                buf = ""
            }
        }
        if !buf.isEmpty { tokens.append(buf) }
        return tokens
    }

    static func computeDiff(original: String, refined: String) -> [ProseDiffSegment] {
        if original == refined { return original.isEmpty ? [] : [ProseDiffSegment(kind: "equal", text: original)] }
        let a = diffTokens(original)
        let b = diffTokens(refined)
        let n = a.count, m = b.count
        var raw: [ProseDiffSegment] = []

        // 先剥离公共前后缀，降低 LCS 矩阵规模
        var prefixCount = 0
        while prefixCount < n && prefixCount < m && a[prefixCount] == b[prefixCount] { prefixCount += 1 }
        var suffixCount = 0
        while suffixCount < n - prefixCount && suffixCount < m - prefixCount && a[n - 1 - suffixCount] == b[m - 1 - suffixCount] { suffixCount += 1 }

        if prefixCount > 0 {
            raw.append(ProseDiffSegment(kind: "equal", text: a[0..<prefixCount].joined()))
        }

        let midA = Array(a[prefixCount..<(n - suffixCount)])
        let midB = Array(b[prefixCount..<(m - suffixCount)])
        let mn = midA.count, mm = midB.count
        if mn > 0 || mm > 0 {
            if mn * mm <= 2_500_000 {
                // LCS 动态规划 + 回溯方向矩阵
                var dp = Array(repeating: Array(repeating: 0, count: mm + 1), count: mn + 1)
                for i in 1...mn {
                    for j in 1...mm {
                        if midA[i - 1] == midB[j - 1] { dp[i][j] = dp[i - 1][j - 1] + 1 }
                        else { dp[i][j] = max(dp[i - 1][j], dp[i][j - 1]) }
                    }
                }
                var i = mn, j = mm
                var reversed: [ProseDiffSegment] = []
                while i > 0 || j > 0 {
                    if i > 0 && j > 0 && midA[i - 1] == midB[j - 1] {
                        reversed.append(ProseDiffSegment(kind: "equal", text: midA[i - 1])); i -= 1; j -= 1
                    } else if i > 0 && (j == 0 || dp[i - 1][j] >= dp[i][j - 1]) {
                        reversed.append(ProseDiffSegment(kind: "delete", text: midA[i - 1])); i -= 1
                    } else {
                        reversed.append(ProseDiffSegment(kind: "insert", text: midB[j - 1])); j -= 1
                    }
                }
                raw.append(contentsOf: reversed.reversed())
            } else {
                if !midA.isEmpty { raw.append(ProseDiffSegment(kind: "delete", text: midA.joined())) }
                if !midB.isEmpty { raw.append(ProseDiffSegment(kind: "insert", text: midB.joined())) }
            }
        }

        if suffixCount > 0 {
            raw.append(ProseDiffSegment(kind: "equal", text: a[(n - suffixCount)..<n].joined()))
        }

        // 合并相邻同类片段
        var merged: [ProseDiffSegment] = []
        for seg in raw where !seg.text.isEmpty {
            if let last = merged.last, last.kind == seg.kind {
                merged[merged.count - 1] = ProseDiffSegment(kind: last.kind, text: last.text + seg.text)
            } else {
                merged.append(seg)
            }
        }
        return merged
    }

    static func verify(original: String, refined: String, result: ProsePatchResult, segments: [ProseDiffSegment]) -> ProseVerification {
        let origLen = max(1, original.count)
        let equalChars = segments.filter { $0.kind == "equal" }.map { $0.text.count }.reduce(0, +)
        let preservation = min(1.0, Double(equalChars) / Double(origLen))
        let change = 1.0 - preservation
        var notes: [String] = []
        let trimmedRefined = refined.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedRefined.isEmpty { notes.append("精修结果为空，已阻止应用。") }
        if original.count >= 120 && refined.count < original.count / 4 {
            notes.append("文本长度减少超过 75%，请确认没有漏掉段落。")
        }
        if result.skipped.count > result.applied.count && !result.skipped.isEmpty {
            notes.append("未定位补丁多于已应用补丁（\(result.skipped.count) 处跳过）。")
        }
        if result.applied.isEmpty && result.skipped.isEmpty {
            notes.append("模型未返回有效锚点补丁。")
        }
        let passed = !trimmedRefined.isEmpty && !(original.count >= 120 && refined.count < original.count / 4) && (result.applied.count > 0 || result.skipped.isEmpty)
        return ProseVerification(
            passed: passed,
            preservationRatio: preservation,
            changeRatio: change,
            appliedCount: result.applied.count,
            skippedCount: result.skipped.count,
            originalChars: original.count,
            refinedChars: refined.count,
            notes: notes
        )
    }

    static func buildPatchPrompt(original: String, opinion: String) -> [ChatTurnMessage] {
        let sys = """
        你是正文精修编辑器。玩家会对一段角色扮演正文提出修改意见，请只针对与意见相关的位置做「最小必要精修」，不要重写全文。
        输出严格 JSON 对象，不要 markdown 代码块：
        {"patches":[{"anchor":"从原文逐字复制的连续片段（10~40字，必须在该段原文中唯一出现）","replacement":"修改后的文字","reason":"一句话说明为何这样改"}]}
        规则：
        1. anchor 必须与原文逐字一致（包含标点），不得自己改写或省略号；尽量保证唯一，若段落短也可取整句。
        2. 不要修改玩家没有要求改的剧情事实、角色人设、人称与关键对话含义。
        3. 原文中的变量/检定标签（如 <UpdateVariable>、<Check> 等）若意见未明确要求，原样保留。
        4. 如全文无需修改，输出 {"patches":[]}；补丁数量控制在 12 处以内。
        """
        let user = "【修改意见】\n\(opinion)\n\n【原文全文】\n\(String(original.prefix(14000)))"
        return [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
    }

    static func buildRewritePrompt(original: String, opinion: String) -> [ChatTurnMessage] {
        let sys = """
        你是角色扮演正文重写编辑。请严格按照玩家的修改意见重写这段正文。
        要求：保持既定剧情事实、人物关系、事件走向与特殊格式标签（如 <UpdateVariable>、<Check> 等）完整不变；只调整表达方式、氛围细节、节奏、视角与对话张力。直接输出修改后的完整正文，不要输出解释、前后缀说明或代码块。
        """
        let user = "【修改意见】\n\(opinion)\n\n【原文】\n\(String(original.prefix(14000)))"
        return [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
    }

    /// 意见重写模式的增强指令（供直接流式重生成使用）。
    static func rewriteExtraInstruction(opinion: String) -> String {
        """
        【带意见重写要求】玩家对上一版本正文提出如下修改意见，请重新撰写本轮回复：
        \(opinion.trimmingCharacters(in: .whitespacesAndNewlines))

        执行约束：保持世界观、既定剧情事实、人物关系与角色性格一致，不得擅自改变上一版本中玩家已经认可的事件结果；只针对意见调整表达、节奏、氛围与细节；保留必要的 <UpdateVariable> 等格式标签；不要输出“已按意见修改”等元话语，直接给正文。
        """
    }
}

// MARK: - Store：精修 / 意见重写任务、应用与撤销

extension Store {
    /// 前台对话模型配置（非流式，用于精修补丁生成、造卡与 MVU 转换回退）。
    func foregroundChatConfig(maxTokens: Int = 3200, temperature: Double = 0.65) -> ChatStreamConfig? {
        let model = currentModelForSession
        guard !model.isEmpty, let provider = providerForModel(model) else { return nil }
        let key = resolveAPIKey(for: provider)
        if provider.protocolName.lowercased() != "ollama", key.isEmpty, !isLocalBaseURL(provider.baseURL) {
            return nil
        }
        return ChatStreamConfig(
            provider: provider, apiKey: key, model: model,
            temperature: temperature, topP: 0.9, maxTokens: maxTokens,
            stream: false, reasoningMode: nil, reasoningEffort: nil, thinkingBudget: nil
        )
    }

    /// 按消息 id 对指定 assistant 消息重生成（供消息 hover 操作条使用）。
    func regenerateAssistantMessage(id: String, extraInstruction: String = "") {
        guard !isGenerating else { return }
        guard let s = currentSession, let idx = s.messages.firstIndex(where: { $0.id == id }) else {
            statusBanner = "目标消息不存在或不可重写。"
            return
        }
        regenerateAssistantMessage(at: idx, extraInstruction: extraInstruction)
    }

    /// 对指定 assistant 消息按意见走原生流式重生成（写入多版本 alternatives，可左右切换/撤销）。
    func regenerateAssistantMessage(at index: Int, extraInstruction: String) {
        guard !isGenerating else { return }
        guard let session = currentSession, !session.isArchived, !session.characterId.hasPrefix("group:") else {
            statusBanner = "群聊或归档会话暂不支持单条意见重写，请使用主生成链路。"
            return
        }
        guard session.messages.indices.contains(index), session.messages[index].role == "assistant", !session.messages[index].excludeFromContext else {
            statusBanner = "目标消息不存在或不可重写。"
            return
        }
        let extraInstruction = consumePendingSystemInstruction(extraInstruction)
        guard let character = currentCharacter else { statusBanner = "未找到当前角色卡。"; return }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        let lastAssistantIdx = session.messages.lastIndex(where: { $0.role == "assistant" && !$0.excludeFromContext })

        captureAutoCheckpoint("意见重写前")
        autoCheckContinuationDepth = 0
        let targetMessageId = session.messages[index].id
        mutateSession(key: session.key) { s in
            s.autoCheckResults.removeAll { $0.messageId == targetMessageId }
        }
        if lastAssistantIdx == index {
            rebuildMvuState(sessionKey: session.key, excludingMessageId: targetMessageId)
        }
        emitTimelineEvent(.regenerate, sessionKey: session.key)
        guard let refreshed = sessions.first(where: { $0.key == session.key }) else { return }
        let history = refreshed.messages.enumerated().filter { $0.offset != index }.map { $0.element }
        let built = buildPromptForCurrent(character: character, session: refreshed, history: history, extraInstruction: extraInstruction, generationType: "regenerate")
        beginGeneration(
            sessionKey: session.key,
            target: .regenerate(messageIndex: index),
            prompt: built,
            provider: provider,
            model: model,
            apiKey: key,
            scoutContext: ForegroundSkillScoutContext(character: character, history: history, extraInstruction: extraInstruction, generationType: "regenerate")
        )
    }

    func startProseRefine(messageId: String, opinion: String, mode: String) {
        guard let session = currentSession, !session.isArchived,
              let msg = session.messages.first(where: { $0.id == messageId && $0.role == "assistant" }) else {
            statusBanner = "未找到要精修的角色消息。"
            return
        }
        let cleanOpinion = opinion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOpinion.isEmpty else {
            statusBanner = "请先写下修改意见（例如：让氛围更压抑一些，删掉重复的寒暄）。"
            return
        }
        let original = msg.content
        let initial = ProseRefinePreviewState(
            messageId: messageId, sessionKey: session.key, mode: mode,
            opinion: cleanOpinion, originalText: original, status: "running"
        )
        proseRefinePreview = initial
        let token = UUID()
        proseRefineToken = token
        proseRefineTask?.cancel()

        proseRefineTask = Task { [weak self] in
            guard let self else { return }
            // 使用后台模型配置（非流式快速产出），若未配置则回退到当前对话模型
            let cfg = self.backgroundModelConfig(maxTokens: 3200, temperature: 0.65) ?? self.foregroundChatConfig(maxTokens: 3200, temperature: 0.65)
            guard let cfg else {
                await MainActor.run {
                    self.proseRefinePreview?.status = "failed"
                    self.proseRefinePreview?.errorMessage = "没有可用的模型通道，请先在设置中配置模型。"
                }
                return
            }
            let messages = mode == "rewrite"
                ? ProseRefineEngine.buildRewritePrompt(original: original, opinion: cleanOpinion)
                : ProseRefineEngine.buildPatchPrompt(original: original, opinion: cleanOpinion)
            do {
                let raw = try await ChatEngine.complete(config: cfg, messages: messages)
                await MainActor.run {
                    guard self.proseRefineToken == token else { return }
                    self.applyProseRefineResult(raw: raw, initial: initial)
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard self.proseRefineToken == token else { return }
                    self.proseRefinePreview?.status = "failed"
                    self.proseRefinePreview?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func applyProseRefineResult(raw: String, initial: ProseRefinePreviewState) {
        var next = initial
        if initial.mode == "patch" {
            let patches = ProseRefineEngine.parsePatches(raw: raw)
            let result = ProseRefineEngine.applyPatches(to: initial.originalText, patches: patches)
            let segments = ProseRefineEngine.computeDiff(original: initial.originalText, refined: result.output)
            let verification = ProseRefineEngine.verify(original: initial.originalText, refined: result.output, result: result, segments: segments)
            next.refinedText = result.output
            next.appliedPatches = result.applied
            next.skippedPatches = result.skipped
            next.segments = segments
            next.verification = verification
            if verification.passed {
                next.status = "preview"
            } else {
                next.status = "failed"
                next.errorMessage = patches.isEmpty
                    ? "模型未返回有效锚点补丁，原文保持不变。你可以改用「带意见重写」模式重试。"
                    : "补丁未能有效应用到原文（可能锚点未精确匹配）。可重试或使用「带意见重写」模式。"
            }
        } else {
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            // 若模型附带 <UpdateVariable> 等标签，保留原文中的标签行以避免丢 MVU 结算
            let preservedTags = extractTrailingFormatTags(from: initial.originalText)
            let refined = preservedTags.isEmpty || cleaned.contains("<UpdateVariable") ? cleaned : (cleaned + "\n" + preservedTags)
            let segments = ProseRefineEngine.computeDiff(original: initial.originalText, refined: refined)
            let emptyResult = ProsePatchResult(applied: [], skipped: [], output: refined)
            let verification = ProseRefineEngine.verify(original: initial.originalText, refined: refined, result: emptyResult, segments: segments)
            next.refinedText = refined
            next.segments = segments
            next.verification = verification
            if !refined.isEmpty {
                next.status = "preview"
            } else {
                next.status = "failed"
                next.errorMessage = "模型返回为空。"
            }
        }
        proseRefinePreview = next
    }

    private func extractTrailingFormatTags(from text: String) -> String {
        let lines = text.components(separatedBy: .newlines).filter { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("<UpdateVariable") || t.hasPrefix("<Check") || (t.hasPrefix("{") && t.contains("op"))
        }
        return lines.joined(separator: "\n")
    }

    func cancelProseRefine() {
        proseRefineTask?.cancel()
        proseRefineTask = nil
        proseRefineToken = UUID()
        if proseRefinePreview?.status == "running" { proseRefinePreview?.status = "idle" }
    }

    /// 将预览确认后写入目标消息的新版本（保留原版本到 alternatives，并记录精确撤销记录）。
    @discardableResult
    func applyProseRefinePreview() -> Bool {
        guard var preview = proseRefinePreview, preview.status == "preview" || preview.status == "applied" else { return false }
        guard let session = sessions.first(where: { $0.key == preview.sessionKey }), !session.isArchived,
              let idx = session.messages.firstIndex(where: { $0.id == preview.messageId && $0.role == "assistant" }) else {
            statusBanner = "目标消息或会话已不存在，无法应用。"
            return false
        }
        if preview.status == "applied" { return false }
        let msg = session.messages[idx]
        // 记录撤销快照
        lastProseRefineUndo = ProseRefineUndoRecord(
            sessionKey: preview.sessionKey, messageId: msg.id,
            previousContent: msg.content,
            previousAlternatives: msg.alternatives,
            previousAlternativeIndex: msg.alternativeIndex
        )
        var newMsg = msg
        var alts = msg.alternatives.isEmpty ? [msg.content] : msg.alternatives
        alts.append(preview.refinedText)
        newMsg.alternatives = alts
        newMsg.alternativeIndex = alts.count - 1
        newMsg.content = preview.refinedText

        mutateSession(key: session.key) { s in
            s.messages[idx] = newMsg
            s.updatedAt = isoNowString()
        }
        _ = persistSession(key: session.key)
        preview.status = "applied"
        proseRefinePreview = preview
        statusBanner = "精修已应用为新版本（共 \(alts.count) 个版本），可随时点「撤销应用」还原。"
        return true
    }

    /// 一键撤销最近一次精修应用，精确恢复原文与原版本索引。
    @discardableResult
    func undoProseRefine() -> Bool {
        guard let undo = lastProseRefineUndo else { return false }
        guard let idxSession = sessions.firstIndex(where: { $0.key == undo.sessionKey }),
              let idxMsg = sessions[idxSession].messages.firstIndex(where: { $0.id == undo.messageId }) else {
            lastProseRefineUndo = nil
            return false
        }
        mutateSession(key: undo.sessionKey) { s in
            var m = s.messages[idxMsg]
            m.content = undo.previousContent
            m.alternatives = undo.previousAlternatives
            m.alternativeIndex = undo.previousAlternativeIndex
            s.messages[idxMsg] = m
            s.updatedAt = isoNowString()
        }
        _ = persistSession(key: undo.sessionKey)
        lastProseRefineUndo = nil
        if proseRefinePreview?.messageId == undo.messageId {
            proseRefinePreview = nil
        }
        statusBanner = "已撤销精修，正文与版本记录已恢复原样。"
        return true
    }
}
