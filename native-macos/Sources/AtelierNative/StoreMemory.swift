import Foundation

extension Store {
    // MARK: - 提示词组装入口

    func buildPromptForCurrent(
        character: CharacterCard,
        session: SessionItem?,
        history: [ChatMessage],
        extraInstruction: String = "",
        generationType: String = "normal"
    ) -> PromptBuilder.Result {
        let persona = userPersonas.first(where: { $0.id == (session?.contextBinding?.personaId ?? defaultPersonaId) }) ?? userPersonas.first
        let bindingWorldIds = session?.contextBinding?.worldBookIds ?? []
        let effectiveBudgetRatio = (currentPreset?.usePresetSampling == true) ? currentPreset!.contextBudgetRatio : contextBudgetRatio
        let result = PromptEngine.assemble(PromptEngine.Input(
            card: character,
            preset: currentPreset,
            userName: persona?.name ?? personaName,
            userDescription: persona?.description ?? "",
            history: history,
            contextLength: contextLength,
            extraInstruction: extraInstruction,
            worldBooks: worldBooks,
            sessionWorldBookIds: bindingWorldIds,
            memorySummary: session?.memorySummary ?? "",
            memoryBook: memoryEnhancement ? (session?.memoryBook ?? []) : [],
            ragDocuments: ragEnabled ? ragDocuments : [],
            sessionMacroVariables: session?.macroVariables ?? [:],
            globalMacroVariables: globalMacroVariables,
            extensions: extensions,
            textRules: textRules,
            model: currentModelForSession,
            contextBudgetRatio: effectiveBudgetRatio,
            ragTopK: ragTopK,
            vectorEnabled: vectorSearchEnabled,
            sessionMessages: history,
            loreScanDepth: loreScanDepth,
            loreBudgetRatio: loreBudgetRatio,
            loreMaxEntries: loreMaxEntries,
            generationType: generationType
        ))
        let hooked = applyExtensionBeforePrompt(result, characterName: character.name, userName: persona?.name ?? personaName)
        promptDiagnostics = hooked.diagnostics
        return hooked
    }

    func refreshPromptDiagnostics() {
        if currentGroup != nil {
            refreshGroupDiagnostics()
            return
        }
        guard let character = currentCharacter else {
            statusBanner = "当前没有人物卡，无法生成提示词诊断。"
            return
        }
        let session = currentSession
        _ = buildPromptForCurrent(character: character, session: session, history: session?.messages ?? [])
        statusBanner = "已生成上一轮提示词诊断。"
    }

    // MARK: - 记忆总结 / 事实记忆簿

    func memoryModelConfig(maxTokens: Int, temperature: Double) -> ChatStreamConfig? {
        let model = currentModelForSession
        guard let provider = providerForModel(model) else {
            memoryNotice = "没有可用的模型接口，无法整理记忆。"
            return nil
        }
        let key = resolveAPIKey(for: provider)
        if provider.protocolName.lowercased() != "ollama" && key.isEmpty && !isLocalBaseURL(provider.baseURL) {
            memoryNotice = "当前接口缺少 API Key，无法整理记忆。"
            return nil
        }
        return ChatStreamConfig(provider: provider, apiKey: key, model: model, temperature: temperature, topP: 0.9, maxTokens: maxTokens, stream: false, reasoningMode: nil, reasoningEffort: nil, thinkingBudget: nil)
    }

    func startSummarizeMemory() {
        guard !isMemoryBusy, let session = currentSession, !session.isArchived, !session.messages.isEmpty else {
            memoryNotice = "当前会话没有可总结的对话。"
            return
        }
        guard let config = memoryModelConfig(maxTokens: 1400, temperature: 0.3) else { return }
        let messages = MemoryEngine.buildSummaryPrompt(messages: session.messages, existing: session.memorySummary)
        let key = session.key
        isMemoryBusy = true
        memoryNotice = "正在总结剧情记忆…"
        Task { [weak self] in
            do {
                let text = try await ChatEngine.complete(config: config, messages: messages).trimmingCharacters(in: .whitespacesAndNewlines)
                await MainActor.run {
                    guard let self else { return }
                    if let idx = self.sessions.firstIndex(where: { $0.key == key }) {
                        self.sessions[idx].memorySummary = text
                        self.sessions[idx].updatedAt = isoNowString()
                        _ = self.persistSession(key: key)
                    }
                    self.isMemoryBusy = false
                    self.memoryNotice = "剧情记忆总结已更新（\(text.count) 字），并写入当前会话。"
                }
            } catch {
                await MainActor.run {
                    self?.isMemoryBusy = false
                    self?.memoryNotice = "记忆总结失败：\(error.localizedDescription)"
                }
            }
        }
    }

    func startExtractMemoryFacts() {
        guard !isMemoryBusy, let session = currentSession, !session.isArchived, !session.messages.isEmpty else {
            memoryNotice = "当前会话没有可提取事实的对话。"
            return
        }
        guard let config = memoryModelConfig(maxTokens: 1200, temperature: 0.2) else { return }
        let messages = MemoryEngine.buildFactPrompt(messages: session.messages, existing: session.memoryBook)
        let key = session.key
        isMemoryBusy = true
        memoryNotice = "正在从对话中提取长期事实…"
        Task { [weak self] in
            do {
                let raw = try await ChatEngine.complete(config: config, messages: messages)
                await MainActor.run {
                    guard let self else { return }
                    guard let idx = self.sessions.firstIndex(where: { $0.key == key }) else { self.isMemoryBusy = false; return }
                    let existing = self.sessions[idx].memoryBook
                    let newFacts = MemoryEngine.parseFacts(raw, existing: existing)
                    self.sessions[idx].memoryBook = MemoryEngine.deduplicateFacts(existing + newFacts)
                    self.sessions[idx].updatedAt = isoNowString()
                    _ = self.persistSession(key: key)
                    self.isMemoryBusy = false
                    self.memoryNotice = newFacts.isEmpty ? "本次未发现新的长期事实。" : "已提取并写入 \(newFacts.count) 条事实记忆。"
                }
            } catch {
                await MainActor.run {
                    self?.isMemoryBusy = false
                    self?.memoryNotice = "事实提取失败：\(error.localizedDescription)"
                }
            }
        }
    }

    func addMemoryFact(_ content: String, category: String = "fact") {
        guard let session = currentSession, !session.isArchived else { memoryNotice = "归档会话只读。"; return }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let fact = MemoryFact(content: trimmed, category: category)
        mutateSession(key: session.key) { s in
            s.memoryBook = MemoryEngine.deduplicateFacts(s.memoryBook + [fact])
            s.updatedAt = isoNowString()
        }
        _ = persistSession(key: session.key)
        memoryNotice = "已加入事实记忆簿。"
    }

    func toggleMemoryFact(_ factId: String) {
        guard let session = currentSession, !session.isArchived else { return }
        mutateSession(key: session.key) { s in
            if let i = s.memoryBook.firstIndex(where: { $0.id == factId }) {
                s.memoryBook[i].enabled.toggle()
                s.memoryBook[i].updatedAt = isoNowString()
            }
        }
        _ = persistSession(key: session.key)
    }

    func togglePinMemoryFact(_ factId: String) {
        guard let session = currentSession, !session.isArchived else { return }
        mutateSession(key: session.key) { s in
            if let i = s.memoryBook.firstIndex(where: { $0.id == factId }) {
                s.memoryBook[i].pinned.toggle()
                s.memoryBook[i].updatedAt = isoNowString()
            }
        }
        _ = persistSession(key: session.key)
    }

    func deleteMemoryFact(_ factId: String) {
        guard let session = currentSession, !session.isArchived else { return }
        mutateSession(key: session.key) { s in
            s.memoryBook.removeAll { $0.id == factId }
            s.updatedAt = isoNowString()
        }
        _ = persistSession(key: session.key)
        memoryNotice = "已删除事实记忆。"
    }

    func clearMemorySummary() {
        guard let session = currentSession, !session.isArchived else { return }
        mutateSession(key: session.key) { s in
            s.memorySummary = ""
            s.updatedAt = isoNowString()
        }
        _ = persistSession(key: session.key)
        memoryNotice = "已清空剧情记忆总结。"
    }

    // MARK: - RAG 文档 / 向量索引

    func addRagDocument(title: String, content: String, tags: String = "", source: String = "手动添加") {
        let body = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let doc = RagDocument(
            id: "rag-\(UUID().uuidString.lowercased())",
            title: title.trimmingCharacters(in: .whitespaces).isEmpty ? "文档 \(ragDocuments.count + 1)" : title,
            content: body,
            source: source,
            tags: tags.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " }).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
            enabled: true
        )
        ragDocuments.append(doc)
        _ = persistLibrary()
        scheduleVectorRebuild(silent: true)
        memoryNotice = "已添加 RAG 文档「\(doc.title)」，正在后台更新向量索引。"
    }

    func deleteRagDocument(_ id: String) {
        ragDocuments.removeAll { $0.id == id }
        _ = persistLibrary()
        scheduleVectorRebuild(silent: true)
        memoryNotice = "已删除 RAG 文档，正在后台更新向量索引。"
    }

    func toggleRagDocument(_ id: String) {
        if let i = ragDocuments.firstIndex(where: { $0.id == id }) {
            ragDocuments[i].enabled.toggle()
            _ = persistLibrary()
            scheduleVectorRebuild(silent: true)
            memoryNotice = ragDocuments[i].enabled ? "已启用文档，正在后台更新向量索引。" : "已停用文档，正在后台更新向量索引。"
        }
    }

    /// 收集当前需要写入向量索引的世界书条目与 RAG 文档（纯数据快照，可安全传给后台线程）。
    func vectorIndexPayload() -> (world: [(String, String)], rag: [(String, String)]) {
        var worldItems: [(String, String)] = []
        for wb in worldBooks {
            for e in wb.entries where e.enabled && e.vectorized {
                worldItems.append((e.id, e.title + "\n" + e.content))
            }
        }
        for c in characters {
            for e in c.loreEntries where e.enabled && e.vectorized {
                worldItems.append((e.id, e.title + "\n" + e.content))
            }
        }
        let ragItems = ragDocuments.filter { $0.enabled }.map { ($0.id, $0.title + "\n" + $0.tags.joined(separator: " ") + "\n" + $0.content) }
        return (worldItems, ragItems)
    }

    /// 后台异步入队重建向量索引：RAG 增删切换与手动重建都不再阻塞主线程；
    /// 连续操作会以最新 generation 合并，只落盘最后一次结果。
    func scheduleVectorRebuild(silent: Bool = false) {
        vectorRebuildGeneration += 1
        let gen = vectorRebuildGeneration
        let payload = vectorIndexPayload()
        let dir = dataDirectory
        isVectorIndexing = true
        if !silent { memoryNotice = "正在后台重建本地向量索引…" }
        DispatchQueue.global(qos: .userInitiated).async {
            var errorMessage: String?
            do {
                if !payload.world.isEmpty {
                    _ = try VectorIndexStore.save(namespace: "worldbook", items: payload.world, dataDirectory: dir)
                }
                if !payload.rag.isEmpty {
                    _ = try VectorIndexStore.save(namespace: "rag", items: payload.rag, dataDirectory: dir)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.vectorRebuildGeneration == gen else { return }
                self.isVectorIndexing = false
                if let errorMessage {
                    self.memoryNotice = "重建向量索引失败：\(errorMessage)"
                } else if !silent {
                    self.memoryNotice = "已重建本地向量索引：\(payload.world.count) 条向量世界书、\(payload.rag.count) 条 RAG 文档。"
                }
            }
        }
    }

    @discardableResult
    func rebuildVectorIndices(silent: Bool = false) -> Int {
        let payload = vectorIndexPayload()
        do {
            if !payload.world.isEmpty {
                _ = try VectorIndexStore.save(namespace: "worldbook", items: payload.world, dataDirectory: dataDirectory)
            }
            if !payload.rag.isEmpty {
                _ = try VectorIndexStore.save(namespace: "rag", items: payload.rag, dataDirectory: dataDirectory)
            }
            if !silent { memoryNotice = "已重建本地向量索引：\(payload.world.count) 条向量世界书、\(payload.rag.count) 条 RAG 文档。" }
            return payload.world.count + payload.rag.count
        } catch {
            memoryNotice = "重建向量索引失败：\(error.localizedDescription)"
            return 0
        }
    }
}
