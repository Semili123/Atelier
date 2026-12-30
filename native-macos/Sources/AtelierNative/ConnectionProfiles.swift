import Foundation

/// P2-11：连接配置档案（通道 + 模型 + 提示词预设 + 思考等级 + 流式开关），可一键切换。
struct ConnectionProfile: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString.lowercased()
    var name: String
    var providerId: String
    var model: String
    var presetId: String
    var thinkingLevel: String
    var streamEnabled: Bool
}

enum ConnectionProfileEngine {
    /// 按模型 ID 推断上下文窗口（保守值，用于自动设置 contextLength）。
    static func recommendedContextWindow(for model: String) -> Int {
        let m = model.lowercased()
        if m.contains("gemini-1.5-pro") { return 2_000_000 }
        if m.contains("gemini") { return 1_048_576 }
        if m.contains("claude") { return 200_000 }
        if m.contains("gpt-4.1") || m.contains("gpt-4o") || m.contains("gpt-5") || m.hasPrefix("o1") || m.hasPrefix("o3") || m.hasPrefix("o4") { return 128_000 }
        if m.contains("gpt-3.5") || m.contains("gpt-35") { return 16_384 }
        if m.contains("deepseek") { return 64_000 }
        if m.contains("qwen") || m.contains("qwq") { return 32_768 }
        if m.contains("kimi") || m.contains("moonshot") { return 128_000 }
        if m.contains("glm") || m.contains("chatglm") { return 128_000 }
        if m.contains("llama-3") || m.contains("llama3") || m.contains("llama-4") { return 128_000 }
        if m.contains("mistral") || m.contains("mixtral") { return 32_000 }
        if m.contains("gemma") { return 8_192 }
        return 8_192
    }
}

extension Store {
    func loadConnectionProfiles(from settings: [String: Any]) {
        let raw = JSONField.list(settings["connectionProfiles"])
        connectionProfiles = raw.compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            let pid = JSONField.string(d["providerId"])
            let model = JSONField.string(d["model"])
            guard !pid.isEmpty || !model.isEmpty else { return nil }
            return ConnectionProfile(
                id: JSONField.string(d["id"], default: UUID().uuidString.lowercased()),
                name: JSONField.string(d["name"], default: "配置"),
                providerId: pid,
                model: model,
                presetId: JSONField.string(d["presetId"]),
                thinkingLevel: JSONField.string(d["thinkingLevel"], default: ThinkingLevel.off.rawValue),
                streamEnabled: JSONField.bool(d["streamEnabled"], default: true)
            )
        }
        activeConnectionProfileId = JSONField.string(settings["activeConnectionProfileId"])
        autoContextLength = JSONField.bool(settings["autoContextLength"], default: true)
    }

    func saveSettingsPatch(_ patch: [String: Any]) {
        let metaURL = shardsDirectory.appendingPathComponent("meta.json")
        do {
            let data = (try? Data(contentsOf: metaURL)) ?? Data()
            var meta = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            var settings = JSONField.dict(meta["settings"])
            for (k, v) in patch { settings[k] = v }
            meta["settings"] = settings
            let out = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try out.write(to: metaURL, options: .atomic)
        } catch {
            statusBanner = "保存设置失败：\(error.localizedDescription)"
        }
    }

    private func persistConnectionProfiles() {
        let list: [[String: Any]] = connectionProfiles.map { p in
            ["id": p.id, "name": p.name, "providerId": p.providerId, "model": p.model,
             "presetId": p.presetId, "thinkingLevel": p.thinkingLevel, "streamEnabled": p.streamEnabled]
        }
        saveSettingsPatch(["connectionProfiles": list, "activeConnectionProfileId": activeConnectionProfileId, "autoContextLength": autoContextLength])
    }

    @discardableResult
    func saveConnectionProfile(name: String) -> Bool {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleaned.isEmpty ? "配置 \(connectionProfiles.count + 1)" : cleaned
        let profile = ConnectionProfile(
            name: finalName,
            providerId: activeProviderId,
            model: currentModelForSession,
            presetId: activePresetId,
            thinkingLevel: thinkingLevel.rawValue,
            streamEnabled: streamEnabled
        )
        connectionProfiles.append(profile)
        activeConnectionProfileId = profile.id
        persistConnectionProfiles()
        statusBanner = "已保存连接配置「\(finalName)」"
        return true
    }

    @discardableResult
    func applyConnectionProfile(_ id: String) -> Bool {
        guard let p = connectionProfiles.first(where: { $0.id == id }) else { return false }
        guard !isGenerating else { statusBanner = "正在生成中，暂时无法切换连接配置。"; return false }
        if !p.providerId.isEmpty, providers.contains(where: { $0.id == p.providerId }) {
            _ = setActiveProvider(p.providerId, announce: false)
        }
        if !p.model.isEmpty {
            if let prov = providers.first(where: { $0.models.contains(p.model) }) {
                _ = selectModel(p.model, providerId: prov.id)
            } else {
                setModelForCurrentSession(p.model)
            }
        }
        if !p.presetId.isEmpty, presets.contains(where: { $0.id == p.presetId }) || stContextPresets.contains(where: { $0.id == p.presetId }) {
            activePresetId = p.presetId
        }
        if let lv = ThinkingLevel(rawValue: p.thinkingLevel) { setThinkingLevel(lv) }
        if streamEnabled != p.streamEnabled { setStreamEnabled(p.streamEnabled) }
        activeConnectionProfileId = p.id
        persistConnectionProfiles()
        statusBanner = "已切换连接配置「\(p.name)」"
        return true
    }

    func deleteConnectionProfile(_ id: String) {
        connectionProfiles.removeAll { $0.id == id }
        if activeConnectionProfileId == id { activeConnectionProfileId = "" }
        persistConnectionProfiles()
    }

    /// P2-11：按模型自动设置上下文窗口（autoContextLength 开启时由模型切换调用）。
    func autoApplyContextWindow(for model: String, force: Bool = false) {
        guard force || autoContextLength else { return }
        let rec = ConnectionProfileEngine.recommendedContextWindow(for: model)
        guard rec != contextLength else { return }
        contextLength = rec
        saveSettingsPatch(["contextLength": rec])
    }
}
