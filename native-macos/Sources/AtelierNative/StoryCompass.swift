import AppKit
import Foundation
import SwiftUI

// MARK: - 剧情罗盘 2.0（A2）：近/中/远期路线目标、自动节拍核对、候选角标联动、一键分叉试玩

struct CompassRoute: Identifiable, Hashable {
    let id: String
    var title: String
    var detail: String
    var horizon: String // near / mid / far
    var kind: String // open 明线 / hidden 暗线盲盒
    var progress: Int // 0...100
    var status: String // active / done / archived
    var plannedBeats: Int
    var completedBeats: Int
    var keywords: [String]
    var createdAt: String
    var updatedAt: String

    init(
        id: String = "route-\(UUID().uuidString.lowercased())",
        title: String,
        detail: String = "",
        horizon: String = "near",
        kind: String = "open",
        progress: Int = 0,
        status: String = "active",
        plannedBeats: Int = 6,
        completedBeats: Int = 0,
        keywords: [String] = [],
        createdAt: String = isoNowString(),
        updatedAt: String = isoNowString()
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.horizon = ["near", "mid", "far"].contains(horizon) ? horizon : "near"
        self.kind = kind == "hidden" ? "hidden" : "open"
        self.progress = min(100, max(0, progress))
        self.status = ["active", "done", "archived"].contains(status) ? status : "active"
        self.plannedBeats = min(99, max(1, plannedBeats))
        self.completedBeats = max(0, completedBeats)
        self.keywords = keywords
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var horizonLabel: String {
        switch horizon {
        case "near": return "近期"
        case "mid": return "中期"
        default: return "远期"
        }
    }

    var isVisibleOpen: Bool { kind != "hidden" || status != "active" }

    func toDict() -> [String: Any] {
        [
            "id": id, "title": title, "detail": detail, "horizon": horizon,
            "kind": kind, "progress": progress, "status": status,
            "plannedBeats": plannedBeats, "completedBeats": completedBeats,
            "keywords": keywords, "createdAt": createdAt, "updatedAt": updatedAt
        ]
    }

    static func parse(_ raw: Any?) -> CompassRoute? {
        guard let d = raw as? [String: Any] else { return nil }
        let title = JSONField.string(d["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return CompassRoute(
            id: JSONField.string(d["id"], default: "route-\(UUID().uuidString.lowercased())"),
            title: title,
            detail: JSONField.string(d["detail"]),
            horizon: JSONField.string(d["horizon"], default: "near"),
            kind: JSONField.string(d["kind"], default: "open"),
            progress: JSONField.int(d["progress"]),
            status: JSONField.string(d["status"], default: "active"),
            plannedBeats: JSONField.int(d["plannedBeats"], default: 6),
            completedBeats: JSONField.int(d["completedBeats"]),
            keywords: JSONField.list(d["keywords"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
            createdAt: JSONField.string(d["createdAt"], default: isoNowString()),
            updatedAt: JSONField.string(d["updatedAt"], default: isoNowString())
        )
    }
}

struct CompassAuditRecord: Identifiable, Hashable {
    let id: String
    let at: String
    let round: Int
    let routeId: String
    let routeTitle: String
    let delta: Int
    let progressAfter: Int
    let verdict: String
    let note: String

    func toDict() -> [String: Any] {
        [
            "id": id, "at": at, "round": round, "routeId": routeId,
            "routeTitle": routeTitle, "delta": delta, "progressAfter": progressAfter,
            "verdict": verdict, "note": note
        ]
    }

    static func parseList(_ raw: Any?) -> [CompassAuditRecord] {
        JSONField.list(raw).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            let title = JSONField.string(d["routeTitle"])
            guard !title.isEmpty else { return nil }
            return CompassAuditRecord(
                id: JSONField.string(d["id"], default: UUID().uuidString),
                at: JSONField.string(d["at"], default: isoNowString()),
                round: JSONField.int(d["round"]),
                routeId: JSONField.string(d["routeId"]),
                routeTitle: title,
                delta: JSONField.int(d["delta"]),
                progressAfter: JSONField.int(d["progressAfter"]),
                verdict: JSONField.string(d["verdict"], default: "progress"),
                note: JSONField.string(d["note"])
            )
        }
    }
}

struct CompassState: Hashable {
    var routes: [CompassRoute] = []
    var auditLog: [CompassAuditRecord] = []
    var autoAudit: Bool = true
    var showCandidateBadges: Bool = true
    var preferredRouteId: String = "" // 分叉试玩重点探索路线
    var beatCounter: Int = 0
    var lastAuditSummary: String = ""

    func toDict() -> [String: Any] {
        var d: [String: Any] = [
            "routes": routes.map { $0.toDict() },
            "autoAudit": autoAudit, "showCandidateBadges": showCandidateBadges,
            "preferredRouteId": preferredRouteId, "beatCounter": beatCounter,
            "lastAuditSummary": lastAuditSummary
        ]
        if !auditLog.isEmpty {
            d["auditLog"] = Array(auditLog.suffix(40)).map {
                [
                    "id": $0.id, "at": $0.at, "round": $0.round, "routeId": $0.routeId,
                    "routeTitle": $0.routeTitle, "delta": $0.delta, "progressAfter": $0.progressAfter,
                    "verdict": $0.verdict, "note": $0.note
                ] as [String: Any]
            }
        }
        return d
    }

    static func parse(_ raw: Any?) -> CompassState {
        var s = CompassState()
        guard let d = raw as? [String: Any] else { return s }
        s.routes = JSONField.list(d["routes"]).compactMap { CompassRoute.parse($0) }
        s.auditLog = CompassAuditRecord.parseList(d["auditLog"])
        s.autoAudit = JSONField.bool(d["autoAudit"], default: true)
        s.showCandidateBadges = JSONField.bool(d["showCandidateBadges"], default: true)
        s.preferredRouteId = JSONField.string(d["preferredRouteId"])
        s.beatCounter = JSONField.int(d["beatCounter"])
        s.lastAuditSummary = JSONField.string(d["lastAuditSummary"])
        return s
    }
}

enum StoryCompassEngine {
    static func makeRoute(title: String, detail: String, horizon: String, kind: String, plannedBeats: Int = 6) -> CompassRoute? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let kw = ScriptEngine.extractKeywords(t + "\n" + detail, limit: 8)
        return CompassRoute(title: String(t.prefix(60)), detail: String(detail.prefix(500)), horizon: horizon, kind: kind, plannedBeats: plannedBeats, keywords: kw)
    }

    /// 明线直接注入目标与进度；暗线盲盒未揭晓前只给模糊伏笔提示；按近/中/远期分层。
    static func promptInjection(for state: CompassState) -> PromptInjection? {
        let active = state.routes.filter { $0.status == "active" }
        guard !active.isEmpty else { return nil }
        var lines: [String] = ["【剧情罗盘】多周期叙事目标与节奏核对（不要向玩家暴露路线标签或百分比）："]
        let groups: [(String, String, String)] = [
            ("near", "近期路线（未来 1-3 轮内重点推进）", "近期目标"),
            ("mid", "中期路线（约 4-12 轮铺垫与推进）", "中期目标"),
            ("far", "远期路线（长线伏笔与世界走向）", "远期目标")
        ]
        for (horizon, header, _) in groups {
            let list = active.filter { $0.horizon == horizon }
            guard !list.isEmpty else { continue }
            lines.append("\n\(header)：")
            for r in list.prefix(6) {
                let isHidden = r.kind == "hidden"
                if isHidden {
                    // 盲盒保密：只提示存在暗线氛围与克制伏笔，不泄露内容本体（代号用短编号而非标题）
                    lines.append("- [暗线盲盒·未揭晓] 存在一条尚未揭晓的潜在走向（节拍进度 \(r.progress)%）。本轮最多埋下 1 处若有似无的呼应细节，绝不可直接点破或让角色提前知情。")
                } else {
                    let tag = r.kind == "hidden" ? "（暗线已揭晓）" : ""
                    var line = "- \(tag)《\(r.title)》（进度 \(r.progress)%，已推进 \(r.completedBeats)/约 \(r.plannedBeats) 节拍）"
                    if !r.detail.isEmpty { line += "：\(String(r.detail.prefix(140)))" }
                    lines.append(line)
                }
            }
        }
        if !state.preferredRouteId.isEmpty,
           let focus = state.routes.first(where: { $0.id == state.preferredRouteId && $0.status == "active" }) {
            if focus.kind != "hidden" {
                lines.append("\n【本分支重点试玩路线】当前为「\(focus.title)」的试玩分支：请在顺应玩家行动的前提下，优先为该路线创造自然推进的契机与关键场景。")
            } else {
                lines.append("\n【本分支重点试玩路线】玩家正在试玩某条未揭晓路线：可在氛围与伏笔上更积极地呼应暗线走向，但揭晓节奏仍需自然。")
            }
        }
        lines.append("\n【节奏约束】让各周期目标交错推进，不要一轮内同时收束所有路线；暗线未达揭晓契机前保持悬念。")
        return PromptInjection(
            id: "story-compass-native",
            title: "剧情罗盘路线与节拍",
            content: lines.joined(separator: "\n"),
            priority: 80,
            position: "system",
            depth: 0,
            role: "system",
            maxTokens: 480
        )
    }

    /// 候选角标联动：为候选文本匹配最相关的活跃路线，返回（routeId, 角标文字）。
    static func badge(for candidateText: String, kind: String, in state: CompassState) -> (routeId: String, badge: String) {
        guard state.showCandidateBadges else { return ("", "") }
        let active = state.routes.filter { $0.status == "active" }
        guard !active.isEmpty else { return ("", kind == "scene" ? "场景切换" : "") }
        let hay = candidateText.lowercased()
        var bestRoute: CompassRoute? = nil
        var bestScore = 0
        for r in active {
            let kws = r.keywords.isEmpty ? ScriptEngine.extractKeywords(r.title + "\n" + r.detail, limit: 6) : r.keywords
            var score = 0
            for kw in kws where kw.count >= 2 && hay.contains(kw.lowercased()) { score += 1 }
            if hay.contains(r.title.lowercased()), r.title.count >= 2 { score += 3 }
            if score > bestScore {
                bestScore = score
                bestRoute = r
            }
        }
        guard let r = bestRoute, bestScore >= 1 else {
            return ("", kind == "scene" ? "场景切换" : "")
        }
        if r.kind == "hidden" { return (r.id, "暗线伏笔") }
        switch r.horizon {
        case "near": return (r.id, "罗盘·近期")
        case "mid": return (r.id, "罗盘·中期")
        default: return (r.id, "罗盘·远期")
        }
    }

    /// 本地确定性节拍核对：基于关键词命中更新路线进度，无需 API 即可在每一轮后自动执行。
    static func localBeatAudit(state: CompassState, replyText: String, playerText: String) -> (state: CompassState, summary: String) {
        var s = state
        let combined = (replyText + "\n" + playerText).lowercased()
        guard !combined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return (s, "本轮无文本，未核对罗盘") }
        s.beatCounter += 1
        let round = s.beatCounter
        var activeCount = 0
        var movedCount = 0
        var revealedTitles: [String] = []
        var now = isoNowString()

        for idx in s.routes.indices where s.routes[idx].status == "active" {
            activeCount += 1
            let r = s.routes[idx]
            let kws = r.keywords.isEmpty ? ScriptEngine.extractKeywords(r.title + "\n" + r.detail, limit: 6) : r.keywords
            let hits = kws.filter { combined.contains($0.lowercased()) }.count
            var delta = 0
            if hits >= 3 { delta = min(24, 10 + hits * 2) }
            else if hits == 2 { delta = 10 }
            else if hits == 1 { delta = 5 }

            // 节拍阈值提醒：超期未推进的近期目标提示需要收束或推进
            var note = hits > 0 ? "命中路线线索 \(hits) 项" : "本轮未直接命中路线关键词"
            if r.horizon == "near" && delta == 0 && s.beatCounter % 3 == 0 {
                note += "；近期路线已多拍未推进，下一轮宜给出契机"
            }

            if delta > 0 {
                let nextProgress = min(100, r.progress + delta)
                s.routes[idx].progress = nextProgress
                s.routes[idx].updatedAt = now
                movedCount += 1
                if nextProgress >= 100 {
                    s.routes[idx].status = "done"
                    note += "；路线已收束"
                    if r.kind == "hidden" {
                        s.routes[idx].kind = "open"
                        revealedTitles.append(r.title)
                        note += "（暗线已自动揭晓）"
                    }
                }
            }
            s.routes[idx].completedBeats += 1
            s.auditLog.append(CompassAuditRecord(
                id: "cau-\(UUID().uuidString.lowercased())",
                at: now, round: round, routeId: r.id, routeTitle: r.title,
                delta: delta, progressAfter: s.routes[idx].progress,
                verdict: delta >= 10 ? "progress" : (delta > 0 ? "touch" : "stalled"), note: note
            ))
        }
        s.auditLog = Array(s.auditLog.suffix(60))
        var summary = activeCount == 0 ? "当前没有进行中的路线" : "第 \(round) 拍核对：\(activeCount) 条活跃路线，\(movedCount) 条有推进"
        if !revealedTitles.isEmpty { summary += "；已揭晓暗线：\(revealedTitles.joined(separator: "、"))" }
        s.lastAuditSummary = summary
        now = isoNowString()
        return (s, summary)
    }

    static func buildModelAuditPrompt(state: CompassState, replyText: String, playerText: String) -> [ChatTurnMessage] {
        let sys = """
        你是剧情罗盘节拍审计器。根据玩家行动与本轮正文，核对每条给定活跃叙事路线的进度变化。
        只输出 JSON 对象：{"updates":[{"routeId":"原样ID","delta":整数,"verdict":"progress或touch或stalled或setback或complete","note":"20字内依据"}],"summary":"一句话整体节拍总结"}
        规则：delta 表示路线进度增减（-10 到 35，未涉及为 0，明显推进为 10-25，完成关键转折为 25-35 且 verdict 用 complete）；不要编造不存在的 routeId。
        """
        let active = state.routes.filter { $0.status == "active" }
        let routeLines = active.map { r in
            "- routeId=\(r.id) ｜\(r.horizonLabel)｜\(r.kind == "hidden" ? "暗线" : "明线")｜标题：\(r.title)｜详情：\(r.detail.prefix(120))｜当前进度：\(r.progress)%"
        }.joined(separator: "\n")
        let user = "【路线清单】\n\(routeLines)\n\n【玩家行动】\n\(String(playerText.prefix(1800)))\n\n【本轮正文】\n\(String(replyText.prefix(3600)))"
        return [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
    }

    static func applyModelAudit(raw: String, to state: CompassState) -> (state: CompassState, summary: String)? {
        guard let obj = StructuredJSON.extractObject(raw) else { return nil }
        var s = state
        let updates = JSONField.list(obj["updates"]).compactMap { $0 as? [String: Any] }
        let round = s.beatCounter + 1
        s.beatCounter = round
        let now = isoNowString()
        var applied = 0
        for u in updates {
            let rid = JSONField.string(u["routeId"])
            guard let idx = s.routes.firstIndex(where: { $0.id == rid && $0.status == "active" }) else { continue }
            var delta = max(-15, min(35, JSONField.int(u["delta"])))
            let verdict = JSONField.string(u["verdict"], default: "progress")
            if verdict == "complete" && delta < 25 { delta = 25 }
            let before = s.routes[idx].progress
            let after = min(100, max(0, before + delta))
            s.routes[idx].progress = after
            s.routes[idx].completedBeats += 1
            s.routes[idx].updatedAt = now
            if after >= 100 {
                s.routes[idx].status = "done"
                if s.routes[idx].kind == "hidden" { s.routes[idx].kind = "open" }
            }
            s.auditLog.append(CompassAuditRecord(
                id: "cau-\(UUID().uuidString.lowercased())",
                at: now, round: round, routeId: s.routes[idx].id, routeTitle: s.routes[idx].title,
                delta: after - before, progressAfter: after, verdict: verdict,
                note: JSONField.string(u["note"])
            ))
            applied += 1
        }
        s.auditLog = Array(s.auditLog.suffix(60))
        let summary = JSONField.string(obj["summary"]).trimmingCharacters(in: .whitespacesAndNewlines)
        s.lastAuditSummary = summary.isEmpty ? "模型节拍核对完成：更新 \(applied) 条路线" : summary
        return (s, s.lastAuditSummary)
    }

    /// 读取旧版 JS 罗盘插件 storage.json 中的 routes 并转换为新模型。
    static func parseLegacyRoutes(from data: Data) -> [CompassRoute] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let list = JSONField.list(obj["routes"])
        var out: [CompassRoute] = []
        for (i, raw) in list.enumerated() {
            guard let d = raw as? [String: Any] else { continue }
            let title = JSONField.string(d["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let done = JSONField.bool(d["done"])
            let revealed = JSONField.bool(d["revealed"], default: d["kind"] as? String != "hidden")
            let kind = (d["kind"] as? String == "hidden" && !revealed) ? "hidden" : "open"
            let horizon = i < 2 ? "near" : (i < 5 ? "mid" : "far")
            out.append(CompassRoute(
                title: title,
                detail: JSONField.string(d["detail"]),
                horizon: horizon,
                kind: kind,
                progress: done ? 100 : 0,
                status: done ? "done" : "active",
                keywords: ScriptEngine.extractKeywords(title + "\n" + JSONField.string(d["detail"]), limit: 8)
            ))
        }
        return out
    }
}

// MARK: - Store：原生剧情罗盘控制

extension Store {
    func compassPromptInjections(for session: SessionItem?) -> [PromptInjection] {
        guard let session, session.compassState.routes.contains(where: { $0.status == "active" }) else { return [] }
        guard let inj = StoryCompassEngine.promptInjection(for: session.compassState) else { return [] }
        return [inj]
    }

    func updateCompassState(for sessionKey: String? = nil, persist: Bool = true, _ body: (inout CompassState) -> Void) {
        guard let key = sessionKey ?? currentSession?.key else { return }
        mutateSession(key: key) { s in
            guard !s.isArchived else { return }
            body(&s.compassState)
            s.updatedAt = isoNowString()
        }
        if persist { _ = persistSession(key: key) }
    }

    func addCompassRoute(title: String, detail: String, horizon: String, kind: String, plannedBeats: Int = 6) {
        guard let route = StoryCompassEngine.makeRoute(title: title, detail: detail, horizon: horizon, kind: kind, plannedBeats: plannedBeats) else {
            statusBanner = "请填写路线目标标题。"
            return
        }
        guard currentSession != nil else { statusBanner = "请先选择一个会话。"; return }
        updateCompassState { st in st.routes.append(route) }
        statusBanner = "已添加\(route.horizonLabel)路线「\(route.title)」。"
    }

    func removeCompassRoute(_ routeId: String) {
        updateCompassState { st in st.routes.removeAll { $0.id == routeId } }
    }

    func revealCompassRoute(_ routeId: String) {
        updateCompassState { st in
            if let idx = st.routes.firstIndex(where: { $0.id == routeId }) {
                st.routes[idx].kind = "open"
                st.routes[idx].updatedAt = isoNowString()
            }
        }
        statusBanner = "已揭晓暗线并转为明线注入。"
    }

    func runLocalCompassBeatAudit(sessionKey: String, replyText: String, playerText: String) {
        guard let s = sessions.first(where: { $0.key == sessionKey }), s.compassState.autoAudit else { return }
        let active = s.compassState.routes.contains(where: { $0.status == "active" })
        guard active else { return }
        updateCompassState(for: sessionKey) { st in
            let (next, _) = StoryCompassEngine.localBeatAudit(state: st, replyText: replyText, playerText: playerText)
            st = next
        }
    }

    func enqueueCompassModelAudit(manual: Bool = true) {
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "请先选择一个进行中的会话。"
            return
        }
        guard session.compassState.routes.contains(where: { $0.status == "active" }) else {
            statusBanner = "当前没有进行中的罗盘路线可供核对。"
            return
        }
        let lastPlayer = session.messages.last(where: { $0.role == "user" })?.id ?? "manual-\(UUID().uuidString.prefix(6))"
        let taskId = enqueueBackgroundTask(
            kind: .compassAudit, sessionKey: session.key,
            title: "剧情罗盘节拍核对", detail: "核对近/中/远期路线进度",
            messageId: lastPlayer, manual: manual
        )
        statusBanner = taskId != nil ? "已提交罗盘节拍核对任务。" : "后台总开关已关闭，无法入队（可开启「手动」触发）。"
    }

    func performCompassAuditTask(sessionKey: String) async throws -> String {
        guard let session = sessions.first(where: { $0.key == sessionKey }) else { throw BackgroundEngineError.skipped("会话已不存在") }
        let active = session.compassState.routes.filter { $0.status == "active" }
        guard !active.isEmpty else { return "没有活跃路线，罗盘无需核对" }
        let lastPlayer = session.messages.last(where: { $0.role == "user" })?.content ?? ""
        let lastAssistant = session.messages.last(where: { $0.role == "assistant" })?.content ?? ""
        guard !lastAssistant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BackgroundEngineError.skipped("还没有角色回复可供节拍核对")
        }
        guard let config = backgroundModelConfig(maxTokens: 800, temperature: 0.2) else {
            throw BackgroundEngineError.noConfig("没有可用的后台模型配置，无法执行罗盘节拍核对")
        }
        let raw = try await ChatEngine.complete(config: config, messages: StoryCompassEngine.buildModelAuditPrompt(state: session.compassState, replyText: MessageTextSanitizer.displayText(lastAssistant), playerText: MessageTextSanitizer.displayText(lastPlayer)))
        guard let (next, summary) = StoryCompassEngine.applyModelAudit(raw: raw, to: session.compassState) else {
            throw BackgroundEngineError.failed("罗盘模型返回无法解析的核对 JSON")
        }
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }), !sessions[idx].isArchived else {
            throw BackgroundEngineError.skipped("会话已归档或删除")
        }
        sessions[idx].compassState = next
        sessions[idx].updatedAt = isoNowString()
        _ = persistSession(key: sessionKey)
        return summary
    }

    func importLegacyCompassIntoCurrentSession() {
        let url = dataDirectory.appendingPathComponent("plugins/story-compass/storage.json")
        guard let data = try? Data(contentsOf: url) else {
            statusBanner = "未找到旧版剧情罗盘数据文件。"
            return
        }
        let imported = StoryCompassEngine.parseLegacyRoutes(from: data)
        guard !imported.isEmpty else {
            statusBanner = "旧版剧情罗盘中没有可导入的路线。"
            return
        }
        updateCompassState { st in
            for r in imported where !st.routes.contains(where: { $0.title == r.title }) {
                st.routes.append(r)
            }
        }
        statusBanner = "已从旧版剧情罗盘导入 \(imported.count) 条路线（自动分配近期/中期/远期）。"
    }

    /// 一键分叉试玩：复制当前时间线到分支会话，并把该路线设为本分支重点探索目标。
    func startCompassTrialBranch(routeId: String, candidateText: String? = nil) {
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "归档会话不支持直接试玩，请先新建会话。"
            return
        }
        guard let route = session.compassState.routes.first(where: { $0.id == routeId }) else {
            statusBanner = "未找到所选罗盘路线。"
            return
        }
        captureAutoCheckpoint("罗盘分叉试玩前")
        let branchTitle = "罗盘试玩·\(String(route.title.prefix(12)))"
        guard let newKey = createBranch(from: session, upTo: nil, title: branchTitle) else { return }
        // createBranch 内部会刷新选中项；若未自动选中则显式选中
        if let idx = sessions.firstIndex(where: { $0.key == newKey }) {
            sessions[idx].compassState.preferredRouteId = routeId
            sessions[idx].updatedAt = isoNowString()
            _ = persistSession(key: newKey)
        }
        reloadKeepingSelection(newKey)
        if let text = candidateText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draftText = text
        }
        activeToolPanel = nil
        mainTab = .chat
        statusBanner = "已开启罗盘试玩分支「\(branchTitle)」，本分支将优先探索该路线\(candidateText == nil ? "。" : "，候选行动已填入输入框。")"
    }

    /// 依据罗盘近/中期目标给出可直接加入候选栏的路线方向文本。
    func compassDirectionCandidates() -> [(kind: String, title: String, text: String)] {
        guard let state = currentSession?.compassState else { return [] }
        var out: [(String, String, String)] = []
        for r in state.routes.filter({ $0.status == "active" && $0.kind != "hidden" }).prefix(6) {
            let hint = r.horizon == "near" ? "主动推动" : (r.horizon == "mid" ? "顺势铺垫" : "埋下伏笔呼应")
            out.append(("action", "推进·\(String(r.title.prefix(8)))", "\(hint)「\(r.title)」相关线索：\(r.detail.isEmpty ? "围绕「\(r.title)」采取下一步具体行动" : String(r.detail.prefix(60)))"))
        }
        if state.routes.contains(where: { $0.status == "active" && $0.kind == "hidden" }) {
            out.append(("action", "暗线呼应", "以行动留意并试探周围异常细节，给未揭晓的暗线埋下呼应（不直接点破）。"))
        }
        return out
    }
}
