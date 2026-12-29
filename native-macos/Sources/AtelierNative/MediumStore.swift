import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
extension Store {
    // MARK: - B10 插件写入记忆簿

    @discardableResult
    func addMemoryFactFromPlugin(_ text: String) -> Bool {
        guard let session = currentSession, !session.isArchived else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let fact = MemoryFact(content: trimmed, category: "plugin", sourceMessageId: session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })?.id)
        mutateSession(key: session.key) { s in s.memoryBook.append(fact) }
        return persistSession(key: session.key)
    }

    // MARK: - B12 性能观测

    func recordGenerationPerf(text: String) {
        guard let start = generationStartTime else { return }
        let now = Date()
        let durationMs = max(0, Int(now.timeIntervalSince(start) * 1000))
        let firstTokenMs: Int
        if let ft = generationFirstTokenTime {
            firstTokenMs = max(0, Int(ft.timeIntervalSince(start) * 1000))
        } else {
            firstTokenMs = durationMs
        }
        let promptTurns = currentGenerationPromptTurns
        let promptTokens = TokenEstimator.estimate(promptTurns, model: currentGenerationModel)
        let hit = PerformanceMetrics.cachePrefixRatio(previous: lastPromptTurnsForPerf, current: promptTurns)
        let record = PerfRecord(
            id: "perf-\(UUID().uuidString.lowercased().prefix(8))",
            at: isoNowString(),
            model: currentGenerationModel,
            durationMs: durationMs,
            firstTokenMs: firstTokenMs,
            promptTokens: promptTokens,
            outputChars: text.count,
            cacheHitRatio: hit,
            streaming: currentGenerationIsStream
        )
        perfRecords.insert(record, at: 0)
        if perfRecords.count > 60 { perfRecords.removeLast(perfRecords.count - 60) }
        _ = persistMetaSettings()
        lastPromptTurnsForPerf = promptTurns
        generationStartTime = nil
        generationFirstTokenTime = nil
    }

    var perfSummary: (count: Int, avgFirstTokenMs: Int, avgDurationMs: Int, avgCacheHit: Double) {
        PerformanceMetrics.summary(perfRecords)
    }

    // MARK: - B8 人物档案自动设计

    func generateNPCProfiles(for session: SessionItem, messageId: String, manual: Bool) {
        guard !isExtractingNPCProfiles else { return }
        guard let cfg = backgroundModelConfig(maxTokens: 700, temperature: 0.4) ?? foregroundChatConfig(maxTokens: 700, temperature: 0.4) else {
            if manual { npcProfileNotice = "没有可用的模型接口，请先在设置中配置模型与 API Key。" }
            return
        }
        guard let msg = session.messages.first(where: { $0.id == messageId }) else { return }
        let replyText = MessageTextSanitizer.displayText(msg.content)
        let known = session.npcProfiles.map { $0.name }
        let charName = characters.first(where: { $0.id == session.characterId })?.name ?? currentCharacter?.name ?? "角色"
        let names = NPCProfileEngine.extractCandidateNames(from: replyText, known: known, charName: charName, userName: personaName)
        guard !names.isEmpty else {
            if manual { npcProfileNotice = "最近一条回复里没有发现新的有名有姓人物。" }
            return
        }
        isExtractingNPCProfiles = true
        npcProfileNotice = "正在为 \(names.joined(separator: "、")) 生成人物档案…"
        let key = session.key
        let prompt = NPCProfileEngine.buildPrompt(names: names, replyText: replyText, charName: charName)
        Task { [weak self] in
            do {
                let raw = try await ChatEngine.complete(config: cfg, messages: prompt)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    let parsed = NPCProfileEngine.parseProfiles(raw, names: names, messageId: messageId)
                    self.isExtractingNPCProfiles = false
                    guard !parsed.isEmpty else {
                        if manual { self.npcProfileNotice = "模型没有返回可解析的人物档案。" }
                        return
                    }
                    guard let idx = self.sessions.firstIndex(where: { $0.key == key }) else { return }
                    let merged = NPCProfileEngine.merge(existing: self.sessions[idx].npcProfiles, new: parsed)
                    let added = merged.count - self.sessions[idx].npcProfiles.count
                    self.sessions[idx].npcProfiles = merged
                    self.sessions[idx].updatedAt = isoNowString()
                    _ = self.persistSession(key: key)
                    self.npcProfileNotice = added > 0 ? "已新增 \(added) 位人物档案并去重注入。" : "已更新 \(parsed.count) 位人物档案。"
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isExtractingNPCProfiles = false
                    if manual { self?.npcProfileNotice = "人物档案生成失败：\(error.localizedDescription)" }
                }
            }
        }
    }

    func startExtractNPCProfiles() {
        guard let session = currentSession else { npcProfileNotice = "请先选择会话。"; return }
        guard let last = session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext }) else {
            npcProfileNotice = "当前会话还没有角色回复。"
            return
        }
        generateNPCProfiles(for: session, messageId: last.id, manual: true)
    }

    func removeNPCProfile(_ id: String) {
        guard let session = currentSession else { return }
        let key = session.key
        mutateSession(key: key) { s in s.npcProfiles.removeAll { $0.id == id } }
        _ = persistSession(key: key)
    }

    // MARK: - B7 翻译 + 图片 Caption

    func translateMessage(messageId: String) {
        guard !isTranslatingMessage, let session = currentSession else { return }
        guard let msg = session.messages.first(where: { $0.id == messageId }) else { return }
        let text = MessageTextSanitizer.displayText(msg.content).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !msg.excludeFromContext else { translationNotice = "这条消息没有可翻译的正文。"; return }
        guard let cfg = foregroundChatConfig(maxTokens: 1400, temperature: 0.2) ?? backgroundModelConfig(maxTokens: 1400, temperature: 0.2) ?? memoryModelConfig(maxTokens: 1400, temperature: 0.2) else {
            translationNotice = "没有可用的模型接口，请先配置模型与 API Key。"
            return
        }
        isTranslatingMessage = true
        translationNotice = "正在翻译为\(translationTargetLanguage)…"
        let key = session.key
        let messages = TranslateCaptionEngine.buildTranslateMessages(text: text, targetLanguage: translationTargetLanguage, style: translationStyle)
        Task { [weak self] in
            do {
                let raw = try await ChatEngine.complete(config: cfg, messages: messages)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isTranslatingMessage = false
                    let cleaned = TranslateCaptionEngine.cleanTranslation(raw)
                    guard !cleaned.isEmpty else { self.translationNotice = "模型返回空译文。"; return }
                    if let idx = self.sessions.firstIndex(where: { $0.key == key }),
                       let mi = self.sessions[idx].messages.firstIndex(where: { $0.id == messageId }) {
                        self.sessions[idx].messages[mi].translation = cleaned
                        _ = self.persistSession(key: key)
                    }
                    self.translationNotice = "翻译完成（\(cleaned.count) 字）。"
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isTranslatingMessage = false
                    self?.translationNotice = "翻译失败：\(error.localizedDescription)"
                }
            }
        }
    }

    func clearTranslation(messageId: String) {
        guard let session = currentSession else { return }
        let key = session.key
        mutateSession(key: key) { s in
            if let i = s.messages.firstIndex(where: { $0.id == messageId }) { s.messages[i].translation = "" }
        }
        _ = persistSession(key: key)
        translationNotice = "已清除译文。"
    }

    /// 用当前支持视觉的 OpenAI 兼容模型为配图生成 caption（B7）。
    func captionImage(messageId: String, overrideSessionKey: String? = nil) async {
        let activeSession = overrideSessionKey.flatMap { k in sessions.first(where: { $0.key == k }) } ?? currentSession
        guard !isCaptioningImage, let session = activeSession else { return }
        guard let msg = session.messages.first(where: { $0.id == messageId }), let firstURL = msg.imageURLs.first else {
            captionNotice = "找不到可描述的配图。"
            return
        }
        guard let data = try? Data(contentsOf: firstURL), !data.isEmpty else {
            captionNotice = "配图文件不可读。"
            return
        }
        guard let provider = providers.first(where: { $0.id == activeProviderId }) ?? providers.first else {
            captionNotice = "没有可用的模型通道。"
            return
        }
        let key = resolveAPIKey(for: provider)
        if provider.protocolName.lowercased() != "ollama" && key.trimmingCharacters(in: .whitespaces).isEmpty && !isLocalBaseURL(provider.baseURL) {
            captionNotice = "当前通道缺少 API Key。"
            return
        }
        let mime = ImageProviderEngine.mimeType(from: data)
        let built = TranslateCaptionEngine.buildCaptionRequest(
            protocolName: provider.protocolName,
            baseURL: provider.baseURL,
            model: activeModel,
            apiKey: key,
            mime: mime,
            base64: data.base64EncodedString()
        )
        guard let url = URL(string: built.url) else { captionNotice = "接口地址无效。"; return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        for (k, v) in built.headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try? JSONSerialization.data(withJSONObject: built.body)
        isCaptioningImage = true
        captionNotice = "正在为配图生成画面描述…"
        let targetSessionKey = session.key
        defer { isCaptioningImage = false }
        do {
            let (respData, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                captionNotice = "配图描述失败：HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
                return
            }
            let raw = TranslateCaptionEngine.parseCaptionResponse(protocolName: provider.protocolName, data: respData)
            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                captionNotice = "配图描述响应无法解析。"
                return
            }
            let cleaned = TranslateCaptionEngine.cleanCaption(raw)
            guard !cleaned.isEmpty else { captionNotice = "模型没有返回画面描述。"; return }
            if let idx = sessions.firstIndex(where: { $0.key == targetSessionKey }),
               let mi = sessions[idx].messages.firstIndex(where: { $0.id == messageId }) {
                var meta = sessions[idx].messages[mi].imageMeta ?? MessageImageMeta(prompt: "", model: activeModel, size: "", negativePrompt: "", caption: cleaned)
                meta.caption = cleaned
                sessions[idx].messages[mi].imageMeta = meta
                sessions[idx].messages[mi].content = "🎨 \(cleaned)"
                _ = persistSession(key: targetSessionKey)
            }
            captionNotice = "画面描述已写入配图：\(cleaned.prefix(30))…"
        } catch {
            captionNotice = "配图描述失败：\(error.localizedDescription)"
        }
    }

    func captionCurrentOrLastImage() {
        guard let session = currentSession else { captionNotice = "请先选择会话。"; return }
        guard let target = session.messages.last(where: { !$0.imageURLs.isEmpty }) else {
            captionNotice = "当前会话还没有配图。"
            return
        }
        Task { [weak self] in await self?.captionImage(messageId: target.id) }
    }

    // MARK: - P2 配图任务队列

    var galleryPendingCount: Int { galleryJobs.filter { $0.status == .pending }.count }
    var galleryRunningJob: GalleryJob? { galleryJobs.first(where: { $0.status == .running }) }

    @discardableResult
    func enqueueGalleryJob(
        prompt: String,
        sessionKey: String,
        auto: Bool = false,
        anchorMessageId: String? = nil,
        reusePrompt: String? = nil,
        replaceMessageId: String? = nil
    ) -> GalleryJob {
        let job = GalleryJob(
            prompt: prompt, sessionKey: sessionKey, auto: auto,
            anchorMessageId: anchorMessageId, reusePrompt: reusePrompt, replaceMessageId: replaceMessageId,
            status: .pending
        )
        galleryJobs.insert(job, at: 0)
        // 防止队列无限增长：仅保留最近 30 条记录
        while galleryJobs.count > 30 {
            if let drop = galleryJobs.lastIndex(where: { $0.status != .pending && $0.status != .running }) {
                galleryJobs.remove(at: drop)
            } else { break }
        }
        return job
    }

    func runGalleryJob(_ job: GalleryJob) {
        if let idx = galleryJobs.firstIndex(where: { $0.id == job.id }) {
            galleryJobs[idx].status = .running
            galleryJobs[idx].error = nil
        }
        galleryTask = Task { [weak self] in
            guard let self else { return }
            let ok = await self.generateGalleryImage(
                auto: job.auto,
                anchorMessageId: job.anchorMessageId,
                reusePrompt: job.reusePrompt,
                replaceMessageId: job.replaceMessageId,
                sessionKey: job.sessionKey,
                customPrompt: job.prompt
            )
            let cancelled = Task.isCancelled
            self.galleryTask = nil
            if let idx = self.galleryJobs.firstIndex(where: { $0.id == job.id }) {
                self.galleryJobs[idx].status = cancelled ? .cancelled : (ok ? .succeeded : .failed)
                self.galleryJobs[idx].error = ok ? nil : (self.galleryError ?? (cancelled ? "已取消" : "生成失败"))
            }
            self.startNextGalleryJobIfNeeded()
        }
    }

    func startNextGalleryJobIfNeeded() {
        guard galleryTask == nil, !isGeneratingImage else { return }
        guard let idx = galleryJobs.lastIndex(where: { $0.status == .pending }) else { return }
        var next = galleryJobs[idx]
        next.status = .running
        galleryJobs[idx] = next
        runGalleryJob(next)
    }

    func retryGalleryJob(_ id: String) {
        guard let idx = galleryJobs.firstIndex(where: { $0.id == id }) else { return }
        guard galleryJobs[idx].status == .failed || galleryJobs[idx].status == .cancelled else { return }
        galleryJobs[idx].status = .pending
        galleryJobs[idx].error = nil
        startNextGalleryJobIfNeeded()
    }

    func removeGalleryJob(_ id: String) {
        guard let idx = galleryJobs.firstIndex(where: { $0.id == id }), galleryJobs[idx].status != .running else { return }
        galleryJobs.remove(at: idx)
    }

    func clearFinishedGalleryJobs() {
        galleryJobs.removeAll { $0.status == .succeeded || $0.status == .failed || $0.status == .cancelled }
    }

    // MARK: - B11 会话书签 / 临时聊天 / 资源库

    func toggleBookmark(sessionKey: String, messageId: String, note: String = "") -> Bool {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }) else { return false }
        if let bIdx = sessions[idx].bookmarks.firstIndex(where: { $0.messageId == messageId }) {
            sessions[idx].bookmarks.remove(at: bIdx)
            _ = persistSession(key: sessionKey)
            return false
        }
        sessions[idx].bookmarks.append(SessionBookmark(messageId: messageId, note: note))
        _ = persistSession(key: sessionKey)
        return true
    }

    func isBookmarked(sessionKey: String, messageId: String) -> Bool {
        sessions.first(where: { $0.key == sessionKey })?.bookmarks.contains(where: { $0.messageId == messageId }) ?? false
    }

    func removeBookmark(sessionKey: String, bookmarkId: String) {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }) else { return }
        sessions[idx].bookmarks.removeAll { $0.id == bookmarkId }
        _ = persistSession(key: sessionKey)
    }

    var sessionBookmarks: [(session: SessionItem, bookmark: SessionBookmark, preview: String)] {
        var out: [(SessionItem, SessionBookmark, String)] = []
        for s in sessions {
            for b in s.bookmarks {
                let preview = s.messages.first(where: { $0.id == b.messageId }).map { String(MessageTextSanitizer.displayText($0.content).prefix(80)) } ?? "消息已不存在"
                out.append((s, b, preview))
            }
        }
        return out
    }

    /// 从当前会话开启临时聊天：复制近期上下文，退出时删除，不污染正式会话。
    func startTemporaryChat() {
        guard let cur = currentSession, !cur.isTemporary else {
            statusBanner = "当前已经是临时聊天，或没有可复制的会话。"
            return
        }
        tempChatBackupSessionKey = cur.key
        _ = persistMetaSettings()
        let title = "临时聊天 · " + cur.displayTitle
        guard let key = createNewSession(
            for: cur.characterId,
            title: title,
            copyMessages: cur.messages,
            copyMemorySummary: cur.memorySummary,
            copyMemoryBook: cur.memoryBook,
            presetId: cur.presetId,
            copyScriptState: cur.scriptState,
            copyCompassState: cur.compassState,
            copyFatePoints: cur.fatePoints,
            copyMemorySnapshots: cur.memorySnapshots
        ) else { return }
        mutateSession(key: key) { s in
            s.isTemporary = true
            s.npcProfiles = cur.npcProfiles
            s.bookmarks = []
        }
        _ = persistSession(key: key)
        if let s = sessions.first(where: { $0.key == key }) { selectSession(s) }
        statusBanner = "已开启临时聊天（不记入正式会话，退出即删除）。"
    }

    var activeTemporarySessions: [SessionItem] { sessions.filter { $0.isTemporary } }
    var activeTempSession: SessionItem? { activeTemporarySessions.first }
    var hasActiveTemporarySession: Bool { !activeTemporarySessions.isEmpty }

    func exitTemporaryChat() {
        let temps = activeTemporarySessions
        guard !temps.isEmpty else {
            tempChatBackupSessionKey = nil
            _ = persistMetaSettings()
            statusBanner = "当前没有临时聊天。"
            return
        }
        let currentNormalKey = (currentSession?.isTemporary == false) ? currentSession?.key : nil
        let backup = tempChatBackupSessionKey
        for t in temps {
            guard let live = sessions.first(where: { $0.key == t.key }) else { continue }
            _ = deleteSession(live)
        }
        tempChatBackupSessionKey = nil
        _ = persistMetaSettings()
        if let cur = currentNormalKey, let s = sessions.first(where: { $0.key == cur && !$0.isTemporary }) {
            selectSession(s)
        } else if let backup, let s = sessions.first(where: { $0.key == backup && !$0.isTemporary }) {
            selectSession(s)
        } else if let s = sessions.first(where: { !$0.isTemporary && !$0.isArchived }) ?? sessions.first(where: { !$0.isTemporary }) {
            selectSession(s)
        }
        statusBanner = "已退出临时聊天（临时会话已删除）。"
    }

    /// 启动时清理上次异常退出遗留的临时会话；临时聊天永不跨重启保留。
    func purgeTemporarySessionsOnLaunch() {
        guard hasActiveTemporarySession else {
            if tempChatBackupSessionKey != nil {
                tempChatBackupSessionKey = nil
                _ = persistMetaSettings()
            }
            return
        }
        let backup = tempChatBackupSessionKey
        for key in activeTemporarySessions.map({ $0.key }) {
            guard let live = sessions.first(where: { $0.key == key }) else { continue }
            _ = deleteSession(live)
        }
        tempChatBackupSessionKey = nil
        _ = persistMetaSettings()
        if let backup, let s = sessions.first(where: { $0.key == backup && !$0.isTemporary }) {
            selectSession(s)
        }
    }

    /// 跨角色移动会话（B4）：复制消息/记忆到目标角色分片，再从原分片删除。
    @discardableResult
    func moveSession(_ session: SessionItem, toCharacterId targetId: String) -> Bool {
        guard targetId != session.characterId, characters.contains(where: { $0.id == targetId }) else {
            statusBanner = "目标角色不存在或与当前角色相同。"
            return false
        }
        if currentSession?.key == session.key { _ = persistSession(key: session.key) }
        guard let newKey = createNewSession(
            for: targetId,
            title: session.title,
            copyMessages: session.messages,
            copyMemorySummary: session.memorySummary,
            copyMemoryBook: session.memoryBook,
            presetId: session.presetId,
            copyScriptState: session.scriptState,
            copyCompassState: session.compassState,
            copyFatePoints: session.fatePoints,
            copyMemorySnapshots: session.memorySnapshots
        ) else { return false }
        mutateSession(key: newKey) { s in
            s.macroVariables = session.macroVariables
            s.npcProfiles = session.npcProfiles
            s.bookmarks = session.bookmarks
            s.timeline = session.timeline
            s.contextBinding = session.contextBinding
        }
        _ = persistSession(key: newKey)
        _ = deleteSession(session)
        if let moved = sessions.first(where: { $0.key == newKey }) { selectSession(moved) }
        statusBanner = "已将会话「\(session.displayTitle)」移动到角色「\(characters.first(where: { $0.id == targetId })?.name ?? targetId)」。"
        return true
    }

    // MARK: - B4 SillyTavern 会话导入 / 导出

    func exportCurrentSessionAsST(jsonl: Bool = false) {
        guard let session = currentSession else { statusBanner = "没有可导出的会话。"; return }
        let charName = currentCharacter?.name ?? "角色"
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(session.displayTitle).\(jsonl ? "jsonl" : "json")"
        panel.allowedContentTypes = jsonl ? [UTType.jsonlFallback] : [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data: Data
        if jsonl {
            data = Data(SessionCompatEngine.exportToJSONL(session, characterName: charName, userName: personaName).utf8)
        } else {
            let arr = SessionCompatEngine.exportToST(session, characterName: charName, userName: personaName)
            data = (try? JSONSerialization.data(withJSONObject: arr, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        }
        do {
            try data.write(to: url, options: .atomic)
            statusBanner = "已导出 SillyTavern 会话：\(url.lastPathComponent)"
        } catch {
            statusBanner = "导出失败：\(error.localizedDescription)"
        }
    }

    func importSillyTavernChat(from url: URL, characterId: String? = nil) {
        let raw: String
        do { raw = try String(contentsOf: url, encoding: .utf8) } catch {
            statusBanner = "读取失败：\(error.localizedDescription)"
            return
        }
        let parsed = SessionCompatEngine.parseSTChat(raw)
        guard !parsed.isEmpty else { statusBanner = "未在文件中找到 SillyTavern 消息（支持 JSON 数组 / JSONL）。"; return }
        guard let charId = characterId ?? currentCharacter?.id ?? characters.first?.id else {
            statusBanner = "请先导入至少一张人物卡，再导入聊天记录。"
            return
        }
        let title = url.deletingPathExtension().lastPathComponent
        let session = SessionCompatEngine.makeSession(from: parsed, charId: charId, title: title)
        guard let key = createNewSession(for: charId, title: title) else { return }
        mutateSession(key: key) { s in
            s.messages = session.messages
            s.title = title
        }
        _ = persistSession(key: key)
        if let imported = sessions.first(where: { $0.key == key }) { selectSession(imported) }
        statusBanner = "已导入 SillyTavern 会话「\(title)」，共 \(parsed.count) 条消息。"
    }

    // MARK: - B6 有声书模式

    var audiobookPages: [AudiobookPage] {
        guard let session = currentSession else { return [] }
        return AudiobookEngine.paginate(messages: session.messages)
    }

    var audiobookCurrentPage: AudiobookPage? {
        let pages = audiobookPages
        guard !pages.isEmpty else { return nil }
        return pages[min(max(0, audiobookPageIndex), pages.count - 1)]
    }

    func audiobookPlayCurrent() {
        let pages = audiobookPages
        guard !pages.isEmpty, !pages.isEmpty else { audiobookNotice = "当前会话没有可朗读的正文。"; return }
        let idx = min(max(0, audiobookPageIndex), pages.count - 1)
        audiobookPageIndex = idx
        let page = pages[idx]
        guard !page.text.isEmpty else { audiobookNotice = "当前页为空。"; return }
        let speaker = page.sourceMessageIds.compactMap { id in currentSession?.messages.first(where: { $0.id == id })?.speakerName }.first(where: { !$0.isEmpty })
        let charName = speaker ?? currentCharacter?.name ?? ""
        let voice = speaker.flatMap { ttsCharacterVoices[$0] } ?? ttsCharacterVoices[charName]
        speakText(page.text, characterName: charName, voice: voice)
        isAudiobookPlaying = true
        audiobookNotice = "有声书第 \(idx + 1)/\(pages.count) 页正在播放。"
    }

    func audiobookTogglePlay() {
        if isAudiobookPlaying || isSpeaking {
            isAudiobookPlaying = false
            stopSpeaking()
            audiobookNotice = "已暂停有声书。"
        } else {
            audiobookPlayCurrent()
        }
    }

    func audiobookNextPage(autoPlay: Bool = false) {
        let pages = audiobookPages
        guard !pages.isEmpty else { return }
        audiobookPageIndex = (audiobookPageIndex + 1) % pages.count
        if autoPlay { audiobookPlayCurrent() }
    }

    func audiobookPrevPage(autoPlay: Bool = false) {
        let count = audiobookPages.count
        guard count > 0 else { return }
        audiobookPageIndex = (audiobookPageIndex - 1 + count) % count
        if autoPlay { audiobookPlayCurrent() }
    }

    /// 由 TTS 播完回调触发：自动翻到下一页并继续播放。
    func handleTTSPlaybackFinished() {
        guard isAudiobookPlaying, audiobookAutoNext else { return }
        let count = audiobookPages.count
        guard count > 1 else {
            isAudiobookPlaying = false
            audiobookNotice = "有声书播放完成。"
            return
        }
        let next = audiobookPageIndex + 1
        if next >= count {
            isAudiobookPlaying = false
            audiobookNotice = "有声书已读到最后一页。"
            return
        }
        audiobookPageIndex = next
        audiobookPlayCurrent()
    }

    func setCharacterVoice(character: String, voiceIdentifier: String) {
        let name = character.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if voiceIdentifier.isEmpty { ttsCharacterVoices.removeValue(forKey: name) } else { ttsCharacterVoices[name] = voiceIdentifier }
        _ = persistMetaSettings()
    }

    // MARK: - B9 群聊自动续写

    func scheduleGroupAutoChainIfNeeded(sessionKey: String) {
        guard let session = sessions.first(where: { $0.key == sessionKey }), session.characterId.hasPrefix("group:") else { return }
        let gid = String(session.characterId.dropFirst("group:".count))
        guard let group = groups.first(where: { $0.id == gid }) else { return }
        let maxAuto = GroupChatEngine.autoChainCount(group)
        guard maxAuto > 0 else { return }
        if groupAutoChainRemaining <= 0 { groupAutoChainRemaining = maxAuto }
        guard groupAutoChainRemaining > 0 else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            await MainActor.run { self?.startNextGroupAutoReply(sessionKey: sessionKey) }
        }
    }

    func startNextGroupAutoReply(sessionKey: String) {
        guard !isGenerating, groupAutoChainRemaining > 0 else { return }
        guard let session = sessions.first(where: { $0.key == sessionKey }), !session.isArchived, session.characterId.hasPrefix("group:") else { groupAutoChainRemaining = 0; return }
        let gid = String(session.characterId.dropFirst("group:".count))
        guard let group = groups.first(where: { $0.id == gid }), let (provider, model, key) = validateProviderAndKey() else { groupAutoChainRemaining = 0; return }
        let members = groupMembers(group)
        guard !members.isEmpty else { groupAutoChainRemaining = 0; return }
        let orderedIds = GroupChatEngine.orderedMembers(group, memberIds: members.map { $0.id })
        let ordered = orderedIds.compactMap { id in members.first(where: { $0.id == id }) }
        let lastSpeakerName = session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })?.speakerName ?? ""
        let currentIdx = ordered.firstIndex(where: { $0.name == lastSpeakerName }) ?? -1
        let voices = ordered.map { group.memberWeights[$0.id] ?? 100 }
        let weights = Dictionary(uniqueKeysWithValues: zip(ordered.indices, voices))
        let seed = session.messages.count * 131 + (lastSpeakerName.hashValue & 0xFFFF)
        let nextIdx = GroupChatEngine.nextSpeakerIndex(current: currentIdx, order: Array(ordered.indices), weights: weights, seed: seed)
        guard ordered.indices.contains(nextIdx) else { groupAutoChainRemaining = 0; return }
        let speaker = ordered[nextIdx]
        groupAutoChainRemaining -= 1
        var g = group
        g.currentSpeakerId = speaker.id
        updateGroup(g)
        let built = buildGroupPrompt(group: g, session: session, speaker: speaker, history: session.messages)
        promptDiagnostics = built.diagnostics
        pendingSpeakerName = speaker.name
        beginGeneration(sessionKey: session.key, target: .append, prompt: built, provider: provider, model: model, apiKey: key)
    }
}

extension UTType {
    static var jsonlFallback: UTType { UTType(filenameExtension: "jsonl") ?? .plainText }
}