import AppKit
import Foundation
import JavaScriptCore
import SwiftUI
import UniformTypeIdentifiers

extension Store {
    func isLocalBaseURL(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return lower.contains("localhost") || lower.contains("127.0.0.1") || lower.contains("[::1]")
    }

    func hasStoredAPIKey(for providerId: String) -> Bool {
        if let env = ProcessInfo.processInfo.environment["ATELIER_API_KEY"], !env.isEmpty { return true }
        return NativeSecretStore.hasSecret(dataDirectory: dataDirectory, account: "provider:\(providerId)")
    }

    func apiKeyForProviderID(_ providerId: String) -> String {
        if let env = ProcessInfo.processInfo.environment["ATELIER_API_KEY"], !env.isEmpty { return env }
        return NativeSecretStore.read(dataDirectory: dataDirectory, account: "provider:\(providerId)") ?? ""
    }

    func resolveAPIKey(for provider: ProviderConfig) -> String {
        apiKeyForProviderID(provider.id)
    }

    // MARK: - 多 API 通道管理（写回 meta.json，保留未知字段）

    func newProviderId() -> String {
        "provider-\(UUID().uuidString.prefix(8).lowercased())"
    }

    private func rebuildModels() {
        var list: [String] = []
        for p in providers {
            for m in p.models where !list.contains(m) { list.append(m) }
        }
        if !activeModel.isEmpty && !list.contains(activeModel) { list.insert(activeModel, at: 0) }
        models = list
    }

    private func persistProviders(_ newProviders: [ProviderConfig], activeProviderId newActiveId: String, activeModel newActiveModel: String) -> Bool {
        let metaURL = shardsDirectory.appendingPathComponent("meta.json")
        do {
            let data = try Data(contentsOf: metaURL)
            guard var meta = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                statusBanner = "保存通道失败：meta.json 格式异常。"
                return false
            }
            var oldById: [String: [String: Any]] = [:]
            for raw in JSONField.list(meta["providers"]) {
                if let d = raw as? [String: Any], !JSONField.string(d["id"]).isEmpty {
                    oldById[JSONField.string(d["id"])] = d
                }
            }
            var rawProviders: [[String: Any]] = []
            for p in newProviders {
                var d = oldById[p.id] ?? [:]
                d["id"] = p.id
                d["name"] = p.name
                d["protocol"] = p.protocolName
                d["baseUrl"] = p.baseURL
                d["models"] = p.models
                let hidden = p.hiddenModels.filter { p.models.contains($0) }
                if hidden.isEmpty {
                    d.removeValue(forKey: "hiddenModels")
                } else {
                    d["hiddenModels"] = hidden
                }
                rawProviders.append(d)
            }
            meta["providers"] = rawProviders
            var settings = JSONField.dict(meta["settings"])
            settings["activeProviderId"] = newActiveId
            settings["activeModel"] = newActiveModel
            meta["settings"] = settings
            let out = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try out.write(to: metaURL, options: .atomic)
            return true
        } catch {
            statusBanner = "保存通道失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func saveProvider(_ provider: ProviderConfig, apiKey: String, makeActive: Bool) -> Bool {
        let name = provider.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let proto = provider.protocolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var models: [String] = []
        for raw in provider.models {
            let m = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !m.isEmpty && !models.contains(m) { models.append(m) }
        }
        guard !provider.id.isEmpty, !name.isEmpty, !base.isEmpty, !proto.isEmpty, !models.isEmpty else {
            statusBanner = "请填写通道名称、Base URL、协议，以及至少一个模型。"
            return false
        }
        let hidden = provider.hiddenModels.filter { models.contains($0) }
        let cleaned = ProviderConfig(id: provider.id, name: name, protocolName: proto, baseURL: base, models: models, hiddenModels: hidden)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            guard NativeSecretStore.save(dataDirectory: dataDirectory, account: "provider:\(cleaned.id)", secret: key) else {
                statusBanner = "保存通道失败：无法写入本机密钥文件（\(NativeSecretStore.lastErrorMessage ?? "未知错误")）。"
                return false
            }
        }
        var newProviders = providers
        if let idx = newProviders.firstIndex(where: { $0.id == cleaned.id }) {
            newProviders[idx] = cleaned
        } else {
            newProviders.append(cleaned)
        }
        let newActiveId = (makeActive || !newProviders.contains(where: { $0.id == activeProviderId }))
            ? cleaned.id
            : activeProviderId
        let activeProvider = newProviders.first(where: { $0.id == newActiveId }) ?? newProviders[0]
        var newActiveModel = activeModel
        if makeActive || newActiveId != activeProviderId || newActiveModel.isEmpty || !activeProvider.models.contains(newActiveModel) {
            newActiveModel = activeProvider.visibleModels.first ?? activeProvider.models.first ?? newActiveModel
        }
        guard persistProviders(newProviders, activeProviderId: newActiveId, activeModel: newActiveModel) else { return false }
        let activeChanged = newActiveId != activeProviderId
        providers = newProviders
        activeProviderId = newActiveId
        activeModel = newActiveModel
        providerName = activeProvider.name
        rebuildModels()
        if makeActive || activeChanged {
            applyActiveProviderModelToCurrentSession(activeProvider)
        }
        if !key.isEmpty { secretStorageNotice = nil }
        statusBanner = "已保存 API 通道：\(cleaned.name)"
        return true
    }

    @discardableResult
    func setActiveProvider(_ providerId: String, announce: Bool = true) -> Bool {
        guard let p = providers.first(where: { $0.id == providerId }) else { return false }
        guard p.id != activeProviderId else { return true }
        let newModel = p.visibleModels.first ?? p.models.first ?? activeModel
        guard persistProviders(providers, activeProviderId: p.id, activeModel: newModel) else { return false }
        activeProviderId = p.id
        activeModel = newModel
        providerName = p.name
        rebuildModels()
        applyActiveProviderModelToCurrentSession(p)
        autoApplyContextWindow(for: newModel)
        if announce { statusBanner = "当前 API 通道已切换为 \(p.name)" }
        return true
    }

    private func applyActiveProviderModelToCurrentSession(_ provider: ProviderConfig) {
        guard let session = currentSession, !session.isArchived, !isGenerating,
              let first = provider.visibleModels.first ?? provider.models.first else { return }
        if !provider.models.contains(session.modelId) {
            setModelForCurrentSession(first)
        }
    }

    @discardableResult
    func deleteProvider(_ providerId: String) -> Bool {
        guard providers.count > 1 else {
            statusBanner = "至少保留一个 API 通道。"
            return false
        }
        guard let idx = providers.firstIndex(where: { $0.id == providerId }) else { return false }
        var newProviders = providers
        let removed = newProviders.remove(at: idx)
        var newActiveId = activeProviderId
        if newActiveId == providerId { newActiveId = newProviders[0].id }
        let activeProvider = newProviders.first(where: { $0.id == newActiveId }) ?? newProviders[0]
        var newActiveModel = activeModel
        if newActiveId != activeProviderId || !activeProvider.models.contains(newActiveModel) {
            newActiveModel = activeProvider.visibleModels.first ?? activeProvider.models.first ?? newActiveModel
        }
        guard persistProviders(newProviders, activeProviderId: newActiveId, activeModel: newActiveModel) else { return false }
        providers = newProviders
        activeProviderId = newActiveId
        activeModel = newActiveModel
        providerName = activeProvider.name
        rebuildModels()
        _ = NativeSecretStore.delete(dataDirectory: dataDirectory, account: "provider:\(removed.id)")
        statusBanner = "已删除 API 通道：\(removed.name)"
        return true
    }

    func validateProviderAndKey() -> (ProviderConfig, String, String)? {
        let model = currentModelForSession.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            statusBanner = "当前没有可用模型。"
            return nil
        }
        guard let provider = providerForModel(model) else {
            statusBanner = "没有可用的模型接口，请检查 meta.json。"
            return nil
        }
        let key = resolveAPIKey(for: provider)
        let proto = provider.protocolName.lowercased()
        if proto != "ollama" && key.trimmingCharacters(in: .whitespaces).isEmpty && !isLocalBaseURL(provider.baseURL) {
            statusBanner = ChatEngineError.missingAPIKey.errorDescription
            return nil
        }
        return (provider, model, key)
    }
}
