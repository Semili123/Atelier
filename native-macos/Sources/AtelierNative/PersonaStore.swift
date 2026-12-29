import Foundation

// MARK: - 玩家身份（玩家名字 / 人设）管理

extension Store {
    private func normalizedPersonaName(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "玩家" : t
    }

    /// 把当前默认人格名同步到 `personaName`（侧栏底部、群聊、快捷回复等处使用）。
    func syncPersonaNameFromDefault() {
        if let p = userPersonas.first(where: { $0.id == defaultPersonaId }) ?? userPersonas.first {
            personaName = normalizedPersonaName(p.name)
        } else {
            personaName = "玩家"
        }
    }

    /// 新建或修改玩家身份。`id == nil` 时新建；名字允许任意非空文本（空白回退为「玩家」）。
    @discardableResult
    func savePersona(id: String?, name: String, description: String, makeDefault: Bool = false) -> String? {
        let finalName = normalizedPersonaName(name)
        let desc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedId: String
        if let id, let idx = userPersonas.firstIndex(where: { $0.id == id }) {
            var p = userPersonas[idx]
            p.name = finalName
            p.description = desc
            userPersonas[idx] = p
            savedId = p.id
        } else {
            let newId = "persona-\(UUID().uuidString.prefix(8).lowercased())"
            userPersonas.append(UserPersona(id: newId, name: finalName, description: desc, placement: "story", depth: 4))
            savedId = newId
        }
        if makeDefault || defaultPersonaId.isEmpty || !userPersonas.contains(where: { $0.id == defaultPersonaId }) {
            defaultPersonaId = savedId
        }
        syncPersonaNameFromDefault()
        guard persistLibrary() else {
            statusBanner = "玩家身份写入 library.json 失败：\(statusBanner ?? "未知错误")"
            return nil
        }
        statusBanner = "已保存玩家身份「\(finalName)」。"
        return savedId
    }

    @discardableResult
    func setDefaultPersona(_ id: String) -> Bool {
        guard let p = userPersonas.first(where: { $0.id == id }) else { return false }
        defaultPersonaId = id
        personaName = normalizedPersonaName(p.name)
        guard persistLibrary() else { return false }
        statusBanner = "已将「\(personaName)」设为默认玩家身份。"
        return true
    }

    @discardableResult
    func deletePersona(_ id: String) -> Bool {
        guard let idx = userPersonas.firstIndex(where: { $0.id == id }) else { return false }
        let removedName = userPersonas[idx].name
        userPersonas.remove(at: idx)
        if defaultPersonaId == id {
            defaultPersonaId = userPersonas.first?.id ?? ""
        }
        // 清理仍绑定到被删身份的会话（内存 + 对应分片）。
        let boundKeys = sessions.filter { $0.contextBinding?.personaId == id }.map { $0.key }
        for key in boundKeys {
            guard let idx = sessions.firstIndex(where: { $0.key == key }), var binding = sessions[idx].contextBinding else { continue }
            binding.personaId = ""
            sessions[idx].contextBinding = (binding.personaId.isEmpty && binding.worldBookIds.isEmpty && binding.promptOverrides.isEmpty) ? nil : binding
            _ = persistSession(key: key)
        }
        syncPersonaNameFromDefault()
        guard persistLibrary() else { return false }
        statusBanner = "已删除玩家身份「\(removedName)」。"
        return true
    }

    /// 为某一局绑定玩家身份；`personaId` 为空表示跟随默认身份。
    @discardableResult
    func setPersona(_ personaId: String, forSessionKey key: String) -> Bool {
        guard let idx = sessions.firstIndex(where: { $0.key == key }) else { return false }
        guard !sessions[idx].isArchived else {
            statusBanner = "归档会话只读，无法更改本局身份。"
            return false
        }
        var binding = sessions[idx].contextBinding ?? SessionContextBinding(personaId: "", worldBookIds: [], promptOverrides: [:])
        binding.personaId = personaId
        sessions[idx].contextBinding = (binding.personaId.isEmpty && binding.worldBookIds.isEmpty && binding.promptOverrides.isEmpty) ? nil : binding
        guard persistSession(key: key) else { return false }
        let name = resolvedPersonaName(for: sessions.first(where: { $0.key == key }))
        statusBanner = "本局玩家身份已设为「\(name)」。"
        return true
    }
}