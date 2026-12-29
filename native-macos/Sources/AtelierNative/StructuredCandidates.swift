import Foundation
import SwiftUI

// MARK: - 结构化候选项 2.0（A5）：固定模式（4 行动 + 1 场景切换）与大量模式（多角色/事件/场景）

struct StructuredCandidate: Identifiable, Equatable, Hashable {
    let id: String
    var kind: String // action / scene / npc / event / dialogue
    var title: String
    var text: String
    var badge: String // 罗盘联动角标（如 罗盘·近期 / 暗线伏笔 / 场景切换）
    var routeId: String

    init(
        id: String = "sc-\(UUID().uuidString.lowercased())",
        kind: String,
        title: String,
        text: String,
        badge: String = "",
        routeId: String = ""
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.text = text
        self.badge = badge
        self.routeId = routeId
    }

    var kindLabel: String {
        switch kind {
        case "scene": return "场景"
        case "npc": return "他角"
        case "event": return "事件"
        case "dialogue": return "台词"
        default: return "行动"
        }
    }

    var kindSymbol: String {
        switch kind {
        case "scene": return "map"
        case "npc": return "person.2"
        case "event": return "sparkles"
        case "dialogue": return "quote.bubble"
        default: return "arrow.right.circle"
        }
    }

    var tint: Color {
        switch kind {
        case "scene": return .purple
        case "npc": return .teal
        case "event": return .orange
        case "dialogue": return .indigo
        default: return .accentColor
        }
    }
}

enum StructuredCandidateEngine {
    static let validKinds = ["action", "scene", "npc", "event", "dialogue"]

    static func normalizeKind(_ raw: String) -> String? {
        switch raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "action", "player", "move", "player_action", "行动": return "action"
        case "scene", "scene_switch", "switch", "transition", "场景", "场景切换": return "scene"
        case "npc", "other", "npc_action", "character", "其他角色", "他角": return "npc"
        case "event", "twist", "incident", "事件": return "event"
        case "dialogue", "line", "speech", "台词": return "dialogue"
        default: return nil
        }
    }

    private static func cleanText(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 去掉模型偶发的序号前缀（如 "1. "、"1）"、"①"）
        if let re = try? NSRegularExpression(pattern: #"^\s*(?:\d{1,2}[.、)）]\s*|[-*•]\s*)"#),
           let m = re.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)),
           let r = Range(m.range, in: t) {
            t = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        t = MessageTextSanitizer.displayText(t)
        if (t.hasPrefix("「") && t.hasSuffix("」")) || (t.hasPrefix("“") && t.hasSuffix("”")) || (t.hasPrefix("\"") && t.hasSuffix("\"")) {
            if t.count > 4 { t = String(t.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return String(t.prefix(220))
    }

    /// JSON / 工具参数解析与字段校验、去重。返回未按模式配额裁剪的合法候选列表。
    static func parseItems(raw: String, compass: CompassState) -> [StructuredCandidate] {
        var items: [[String: Any]] = []
        if let obj = StructuredJSON.extractObject(raw), JSONField.list(obj["candidates"]).isEmpty == false {
            items = JSONField.list(obj["candidates"]).compactMap { $0 as? [String: Any] }
        } else if let arr = StructuredJSON.extractArray(raw) {
            items = arr.compactMap { $0 as? [String: Any] }
        }
        var out: [StructuredCandidate] = []
        for item in items {
            guard let kind = normalizeKind(JSONField.string(item["kind"])) else { continue }
            let text = cleanText(JSONField.string(item["text"]))
            guard text.count >= 4, text.count <= 220 else { continue }
            if out.contains(where: { CandidateEngine.isSimilar($0.text, text) || $0.text == text }) { continue }
            var title = cleanText(JSONField.string(item["title"]))
            if title.isEmpty { title = String(text.prefix(10)) }
            title = String(title.prefix(14))
            let (rid, badge) = StoryCompassEngine.badge(for: text + " " + title, kind: kind, in: compass)
            out.append(StructuredCandidate(kind: kind, title: title, text: text, badge: badge, routeId: rid))
        }
        return out
    }

    /// 按模式配额筛选并兜底，保证少量模式严格为「4 条行动 + 1 条场景切换」，大量模式多类型均衡。
    static func enforceQuota(items: [StructuredCandidate], mode: String, compass: CompassState) -> [StructuredCandidate] {
        var out: [StructuredCandidate] = []
        func attachBadge(_ c: StructuredCandidate) -> StructuredCandidate {
            if !c.badge.isEmpty { return c }
            var copy = c
            let (rid, badge) = StoryCompassEngine.badge(for: c.text + " " + c.title, kind: c.kind, in: compass)
            copy.routeId = rid
            copy.badge = badge
            return copy
        }

        if mode != "rich" {
            // 少量固定模式：恰好 4 条 action + 1 条 scene
            var actions = items.filter { $0.kind == "action" }
            let scenes = items.filter { $0.kind == "scene" }
            // 若 action 不足，从非 scene 类型补充
            if actions.count < 4 {
                for extra in items where extra.kind != "scene" {
                    if actions.count >= 4 { break }
                    if !actions.contains(where: { CandidateEngine.isSimilar($0.text, extra.text) }) {
                        var copy = extra
                        copy.kind = "action"
                        copy.title = copy.title.isEmpty ? String(copy.text.prefix(10)) : copy.title
                        actions.append(copy)
                    }
                }
            }
            let fallbackActions = [
                ("主动试探", "用一句具体的问话或动作试探对方此刻的态度与底线，观察细节反应。"),
                ("顺势推进", "顺着当前对话中最关键的矛盾点迈出下一步，推动事情朝目标方向发生。"),
                ("留意环境", "先不急着表态，仔细观察周围环境的异常与可用的物件，寻找有利条件。"),
                ("转变策略", "改变当前僵持的应对方式，用出人意料但合乎人设的行动打破局面。")
            ]
            var usedActions: [StructuredCandidate] = []
            for a in actions where usedActions.count < 4 {
                if !usedActions.contains(where: { CandidateEngine.isSimilar($0.text, a.text) }) {
                    usedActions.append(a)
                }
            }
            for fb in fallbackActions where usedActions.count < 4 {
                usedActions.append(StructuredCandidate(kind: "action", title: fb.0, text: fb.1))
            }
            out.append(contentsOf: usedActions.prefix(4).map(attachBadge))

            let scene = scenes.first ?? StructuredCandidate(
                kind: "scene", title: "切换场景",
                text: "【场景切换】将时间自然推进到下一个关键时段（或转入另一处相关地点），用环境变化开启下一幕剧情。"
            )
            out.append(attachBadge(scene))
            return out
        }

        // 大量模式：多角色行动 / 事件 / 场景 + 玩家行动 / 台词，按类型轮转交错排列
        var pools: [String: [StructuredCandidate]] = [:]
        for k in validKinds { pools[k] = items.filter { $0.kind == k } }
        // 补充默认他角与事件方向，防止模型只返回玩家行动导致类型单一
        if (pools["npc"]?.count ?? 0) < 2 {
            let fallbackNPCs = [
                ("他角推进", "让在场角色主动发起一个新动作或抛出一个问题，改变当前对话节奏。"),
                ("他角回应", "让相关角色因上一条消息做出情绪或立场上的具体反应（表情、动作或台词）。")
            ]
            for f in fallbackNPCs {
                pools["npc", default: []].append(StructuredCandidate(kind: "npc", title: f.0, text: f.1))
            }
        }
        if (pools["scene"]?.count ?? 0) < 1 {
            pools["scene"] = [StructuredCandidate(kind: "scene", title: "转换场景", text: "【场景切换】转入另一处相关地点或跳至数小时后，用新的时空环境推进局势。")]
        }
        if (pools["event"]?.count ?? 0) < 1 {
            pools["event"] = [StructuredCandidate(kind: "event", title: "突发契机", text: "安排一个合乎当前场景逻辑的小插曲或外部消息传来，打破平静并制造新选择。")]
        }
        let order: [(String, Int)] = [("action", 5), ("npc", 4), ("event", 3), ("scene", 3), ("dialogue", 3)]
        for (k, quota) in order {
            out.append(contentsOf: (pools[k] ?? []).prefix(quota).map(attachBadge))
        }
        return out
    }

    static func buildMessages(context: String, charName: String, userName: String, mode: String, compass: CompassState, scriptHint: String) -> [ChatTurnMessage] {
        let sys: String
        if mode == "rich" {
            sys = """
            你是角色扮演候选项生成器。基于给定最近剧情，生成 15-20 条结构化的下一步剧情候选方向（不是正文）。
            只输出 JSON 对象：{"candidates":[{"kind":"action|npc|event|scene|dialogue","title":"8字内标签","text":"具体内容"}]}
            字段含义：
            - action：玩家（\(userName)）接下来可采取的具体行动或话语（30-90字），4-6 条；
            - npc：其他角色（如 \(charName) 或在场配角）可能做出的主动行动/回应（35-100字），3-5 条；
            - event：自然发生的剧情事件或外部契机（35-100字），2-4 条；
            - scene：切换场景或推进时间的方向（35-90字），2-3 条；
            - dialogue：值得尝试的关键台词方向（20-70字），1-3 条。
            要求：候选之间策略明显不同、贴合当前处境与人物关系，不写完整段落正文，不加序号。
            """
        } else {
            sys = """
            你是角色扮演玩家候选行动生成器。为玩家（\(userName)）生成固定模式的候选方向：恰好 4 条行动 + 1 条场景切换。
            只输出 JSON 对象：{"candidates":[{"kind":"action","title":"短标签","text":"..."}, ... ,{"kind":"scene","title":"场景","text":"..."}]}
            硬性要求：前 4 项的 kind 全部为 "action"（玩家接下来可执行的具体行动或发言，30-90 字，策略互不相同：如正面推进、谨慎试探、情感互动、临场应变）；第 5 项 kind 必须为 "scene"（场景切换方向，40-100 字）。不要输出其他任何 kind 或多余文字。
            """
        }
        var user = "角色名：\(charName)，玩家名：\(userName)\n\n【最近剧情片段】\n\(context)"
        let activeTitles = compass.routes.filter { $0.status == "active" && $0.kind != "hidden" }.prefix(4).map { $0.title }
        if !activeTitles.isEmpty {
            user += "\n\n【可参考的进行中路线方向】\(activeTitles.joined(separator: "、"))（可自然呼应，不必全部提及）"
        }
        if !scriptHint.isEmpty {
            user += "\n\n【剧本候选约束】\(scriptHint)"
        }
        return [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
    }

    /// OpenAI function calling 工具定义（原生工具模式候选提交）。
    static func submitToolSpec() -> [[String: Any]] {
        [[
            "type": "function",
            "function": [
                "name": "submit_candidates",
                "description": "提交结构化剧情候选方向列表",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "candidates": [
                            "type": "array",
                            "items": [
                                "type": "object",
                                "properties": [
                                    "kind": ["type": "string", "enum": validKinds],
                                    "title": ["type": "string"],
                                    "text": ["type": "string"]
                                ] as [String: Any],
                                "required": ["kind", "title", "text"]
                            ] as [String: Any]
                        ]
                    ] as [String: Any],
                    "required": ["candidates"]
                ] as [String: Any]
            ] as [String: Any]
        ]]
    }

    static func contextDigest(for session: SessionItem) -> String {
        let recent = session.messages
            .filter { !$0.excludeFromContext && ($0.role == "user" || $0.role == "assistant") }
            .suffix(3)
        return recent.map { m in
            let who = m.role == "user" ? "玩家" : (m.speakerName.isEmpty ? "角色" : m.speakerName)
            return "\(who)：\(MessageTextSanitizer.displayText(m.content))"
        }.joined(separator: "\n")
        .suffix(2200).description
    }
}

// MARK: - Store：后台任务生成与候选面板状态

extension Store {
    func candidateDisplayModeLabel(_ mode: String) -> String {
        switch mode {
        case "small": return "固定模式（4 行动 + 1 场景）"
        case "rich": return "丰富模式（多角色/事件/场景）"
        default: return "经典模式（3 条轻量回复）"
        }
    }

    func setCandidateDisplayMode(_ mode: String) {
        let clean = ["small", "rich", "legacy"].contains(mode) ? mode : "small"
        candidateDisplayMode = clean
        persistMetaSettings()
    }

    /// 结构化候选统一入口：走后台任务队列（带后台模型、工具/JSON 校验、取消与重试）。
    func generateStructuredCandidates(mode rawMode: String = "small", extraInstruction: String = "") {
        let mode = rawMode == "rich" ? "rich" : "small"
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "请先选择一个进行中的会话。"
            return
        }
        let lastId = session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })?.id ?? session.id
        isGeneratingCandidates = true
        let taskId = enqueueBackgroundTask(
            kind: .candidateGen, sessionKey: session.key,
            title: mode == "rich" ? "结构化候选（丰富模式）" : "结构化候选（固定模式）",
            detail: mode + (extraInstruction.isEmpty ? "" : "\u{1F}" + extraInstruction),
            messageId: lastId, continueAfter: false, manual: true
        )
        if taskId == nil {
            isGeneratingCandidates = false
            statusBanner = "结构化候选生成未能入队。"
        } else {
            statusBanner = "已在后台生成\(candidateDisplayModeLabel(mode))…"
        }
    }

    func performCandidateGenTask(sessionKey: String, mode rawModeSpec: String) async throws -> String {
        let modeParts = rawModeSpec.components(separatedBy: "\u{1F}")
        let rawMode = modeParts.first ?? "small"
        let mode = rawMode == "rich" ? "rich" : "small"
        let userExtraInstruction = modeParts.count > 1 ? modeParts.dropFirst().joined(separator: "\u{1F}") : ""
        guard let session = sessions.first(where: { $0.key == sessionKey }), !session.isArchived else {
            throw BackgroundEngineError.skipped("会话不存在或已归档，丢弃候选结果")
        }
        let lastAssistant = session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })?.content ?? ""
        guard !lastAssistant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BackgroundEngineError.skipped("还没有角色回复可作为候选依据")
        }
        let cfg = backgroundModelConfig(maxTokens: mode == "rich" ? 1800 : 900, temperature: 0.85) ?? memoryModelConfig(maxTokens: mode == "rich" ? 1800 : 900, temperature: 0.85)
        guard let cfg else {
            throw BackgroundEngineError.noConfig("没有可用的模型配置，无法生成结构化候选")
        }
        let personaName = resolvedPersonaName(for: session)
        let charName = resolvedCharacterName(for: session)
        let context = StructuredCandidateEngine.contextDigest(for: session)
        let extraBase = scriptCandidateExtra(for: session)
        let scriptHint = [extraBase, userExtraInstruction].filter { !$0.isEmpty }.joined(separator: "\n")
        let promptMessages = StructuredCandidateEngine.buildMessages(context: context, charName: charName, userName: personaName, mode: mode, compass: session.compassState, scriptHint: scriptHint)

        var parsedItems: [StructuredCandidate] = []
        let proto = cfg.provider.protocolName.lowercased()
        // 1. 原生工具调用模式（OpenAI 兼容系协议）：用 submit_candidates 提交，参数走严格 JSON 校验
        if proto == "openai" || proto.isEmpty || proto == "deepseek" || proto == "openrouter" {
            do {
                let apiMessages: [[String: Any]] = promptMessages.map { ["role": $0.role, "content": $0.content] }
                let toolConfig = ChatStreamConfig(
                    provider: cfg.provider, apiKey: cfg.apiKey, model: cfg.model,
                    temperature: cfg.temperature, topP: cfg.topP,
                    maxTokens: mode == "rich" ? 2200 : 1100,
                    stream: false, reasoningMode: nil, reasoningEffort: nil, thinkingBudget: nil
                )
                let reply = try await ChatEngine.completeWithTools(config: toolConfig, messages: apiMessages, tools: StructuredCandidateEngine.submitToolSpec())
                if let call = reply.toolCalls.first(where: { $0.name == "submit_candidates" }) ?? reply.toolCalls.first {
                    parsedItems = StructuredCandidateEngine.parseItems(raw: call.arguments, compass: session.compassState)
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                // 上游不支持 tools：回退到纯 JSON 文本输出模式
                parsedItems = []
            }
        }

        // 2. JSON 模式（工具无返回或非 OpenAI 协议）
        if parsedItems.isEmpty {
            let raw = try await ChatEngine.complete(config: cfg, messages: promptMessages)
            parsedItems = StructuredCandidateEngine.parseItems(raw: raw, compass: session.compassState)
        }

        let quota = StructuredCandidateEngine.enforceQuota(items: parsedItems, mode: mode, compass: session.compassState)
        guard !quota.isEmpty else {
            throw BackgroundEngineError.failed("候选生成结果未通过格式校验，未覆盖现有候选。")
        }
        publishStructuredCandidates(quota, sessionKey: sessionKey)
        return "已生成 \(quota.count) 条结构化候选（\(mode == "rich" ? "丰富模式" : "固定 4+1 模式")）。"
    }

    func publishStructuredCandidates(_ items: [StructuredCandidate], sessionKey: String) {
        structuredCandidatesMap[sessionKey] = items
        if currentSession?.key == sessionKey {
            structuredCandidates = items
            candidateReplies = items.map { $0.text }
        }
    }

    func syncStructuredCandidatesForCurrentSession() {
        let key = currentSession?.key
        let items = key.flatMap { structuredCandidatesMap[$0] } ?? []
        structuredCandidates = items
        if candidateDisplayMode != "legacy" && !items.isEmpty {
            candidateReplies = items.map { $0.text }
        }
    }

    /// 点击候选时根据类型转换为玩家可发送的文本（场景/他角/事件用明确的叙事指令包装，玩家可在输入框再改）。
    func textForSendingCandidate(_ candidate: StructuredCandidate) -> String {
        switch candidate.kind {
        case "scene":
            let body = candidate.text.replacingOccurrences(of: "【场景切换】", with: "").trimmingCharacters(in: .whitespaces)
            return "【切换场景】\(body)"
        case "npc":
            return "（镜头转向相关角色：\(candidate.text)）"
        case "event":
            return "（剧情契机：\(candidate.text)）"
        default:
            return candidate.text
        }
    }
}

/// 候选项 2.0 面板：压缩为输入框上方的一行工具，候选列表只在生成后展开。
struct StructuredCandidatePanel: View {
    @EnvironmentObject private var store: Store

    private var hasContent: Bool {
        !store.structuredCandidates.isEmpty || !store.candidateReplies.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    if store.candidateDisplayMode == "legacy" {
                        store.generateCandidateRepliesLegacy()
                    } else {
                        store.generateStructuredCandidates(mode: store.candidateDisplayMode)
                    }
                } label: {
                    HStack(spacing: 4) {
                        if store.isGeneratingCandidates {
                            LamplitBreathingGlyph(icon: "wand.and.stars", tint: Brand.accent, size: 10.5)
                        } else {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        Text(store.isGeneratingCandidates ? "生成中…" : (hasContent ? "再生成候选项" : "生成候选项"))
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    .foregroundStyle(canGenerate ? Color.primary : Color.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(canGenerate ? Color.primary.opacity(0.06) : Color.primary.opacity(0.035))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(canGenerate ? 0.45 : 0.28), lineWidth: 0.75)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!canGenerate)
                .help("以你的身份生成几条候选发言，点击候选项填入输入框；不自动发送")
                .motion(Motion.fade, value: store.isGeneratingCandidates)

                if hasContent {
                    Text("\(store.candidateReplies.count) 条")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                Spacer(minLength: 4)

                Picker("候选模式", selection: Binding(
                    get: { store.candidateDisplayMode },
                    set: { store.setCandidateDisplayMode($0) }
                )) {
                    Text("4+1 固定").tag("small")
                    Text("丰富模式").tag("rich")
                    Text("经典 3 条").tag("legacy")
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(width: 108)
                .font(.caption2)
                .disabled(store.isGeneratingCandidates)
                .help("候选发言的生成数量与模式")

                if hasContent {
                    Button("清空") { store.clearCandidateReplies() }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 2)

            if hasContent {
                if !store.candidateReplies.isEmpty {
                    if store.candidateDisplayMode != "legacy" && !store.structuredCandidates.isEmpty {
                        let items = store.structuredCandidates
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(items) { item in
                                    candidateCard(item)
                                }
                            }
                            .padding(.vertical, 1)
                        }
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(store.candidateReplies.enumerated()), id: \.offset) { _, text in
                                    Button {
                                        store.draftText = text
                                    } label: {
                                        Text(text)
                                            .font(.caption)
                                            .lineLimit(1)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(Color.secondary.opacity(0.08), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
        .padding(.bottom, 2)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
        .animation(.easeOut(duration: 0.16), value: hasContent)
    }

    private var canGenerate: Bool {
        !store.isGenerating
            && !store.isGeneratingCandidates
            && store.currentSession != nil
            && store.currentSession?.isArchived != true
            && store.lastAssistantMessage != nil
    }

    private func candidateCard(_ item: StructuredCandidate) -> some View {
        Button {
            store.draftText = store.textForSendingCandidate(item)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: item.kindSymbol)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(item.tint)
                    Text(item.kindLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(item.tint)
                    Text(item.title)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if !item.badge.isEmpty && item.kind != "scene" {
                        Text(item.badge)
                            .font(.system(size: 9, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(.orange)
                    } else if !item.badge.isEmpty && item.kind == "scene" {
                        Text(item.badge)
                            .font(.system(size: 9, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.purple.opacity(0.14), in: Capsule())
                            .foregroundStyle(.purple)
                    }
                }
                Text(item.text)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: 210, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.14), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help("点击填入输入框（可修改后再发送）")
    }
}
