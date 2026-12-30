import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension Store {
    // MARK: - API 绘画与画廊

    var galleryModelChoices: [(provider: ProviderConfig, models: [String])] {
        providers.map { (provider: $0, models: $0.models) }.filter { !$0.models.isEmpty }
    }

    var suggestedImageModel: String {
        let all = providers.flatMap { $0.models }
        if let img = all.first(where: { GalleryEngine.isImageModel($0) }) { return img }
        if !currentModelForSession.isEmpty, models.contains(currentModelForSession) { return currentModelForSession }
        return all.first ?? models.first ?? ""
    }

    func ensureGalleryModelSelection() {
        if !galleryModel.isEmpty, models.contains(galleryModel) { return }
        let suggestion = suggestedImageModel
        if galleryModel != suggestion { galleryModel = suggestion }
    }

    func selectGalleryModel(_ model: String) {
        if galleryModel != model { galleryModel = model }
    }

    private func plannerModelChoice() -> String {
        let all = providers.flatMap { $0.models }
        if let chat = all.first(where: { !GalleryEngine.isImageModel($0) }) { return chat }
        return currentModelForSession.isEmpty ? (all.first ?? "") : currentModelForSession
    }

    /// 供界面调用：启动后台配图任务；已有任务运行时自动加入 P2 队列，按顺序执行。
    func startGalleryGeneration(
        auto: Bool = false,
        anchorMessageId: String? = nil,
        reusePrompt: String? = nil,
        replaceMessageId: String? = nil
    ) {
        guard let session = currentSession, !session.isArchived else {
            if !auto { galleryError = "请选择一个进行中的会话再生成配图。" }
            return
        }
        let busy = galleryTask != nil || isGeneratingImage
        if busy {
            if !auto {
                let promptSnapshot = galleryPrompt
                _ = enqueueGalleryJob(prompt: promptSnapshot, sessionKey: session.key, auto: false, anchorMessageId: anchorMessageId, reusePrompt: reusePrompt, replaceMessageId: replaceMessageId)
                galleryPrompt = ""
                let pending = galleryJobs.filter { $0.status == .pending }.count
                galleryNotice = "已加入配图队列（前面还有 \(pending) 项排队）。"
                galleryError = nil
            } else {
                enqueueGalleryJob(prompt: "", sessionKey: session.key, auto: true, anchorMessageId: anchorMessageId, reusePrompt: nil, replaceMessageId: nil)
            }
            return
        }
        let promptSnapshot = auto ? "" : galleryPrompt
        let job = GalleryJob(prompt: promptSnapshot, sessionKey: session.key, auto: auto, anchorMessageId: anchorMessageId, reusePrompt: reusePrompt, replaceMessageId: replaceMessageId, status: .running)
        galleryJobs.insert(job, at: 0)
        if !auto { galleryPrompt = "" }
        runGalleryJob(job)
    }

    func cancelGalleryGeneration() {
        guard let task = galleryTask else { return }
        task.cancel()
        galleryTask = nil
        galleryNotice = "正在取消绘制…"
    }

    /// 生成一张 API 配图：写入 media/<file>，并在目标会话追加 excludeFromContext 的独立配图消息（或原地重绘指定配图）。
    /// 返回是否成功；供队列推进状态。
    @discardableResult
    func generateGalleryImage(
        auto: Bool = false,
        anchorMessageId: String? = nil,
        reusePrompt: String? = nil,
        replaceMessageId: String? = nil,
        sessionKey: String? = nil,
        customPrompt: String? = nil
    ) async -> Bool {
        guard !isGeneratingImage else {
            if !auto { galleryNotice = "当前已有配图正在绘制，请稍候…" }
            return false
        }
        let activeSession = sessionKey.flatMap { key in sessions.first(where: { $0.key == key }) } ?? currentSession
        guard let session = activeSession, !session.isArchived else {
            if !auto { galleryError = "请选择一个进行中的会话再生成配图。" }
            return false
        }
        ensureGalleryModelSelection()
        let modelName = galleryModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let providerKind = ImageProviderKind(rawValue: galleryProviderKind) ?? .openai
        let provider: ProviderConfig?
        let key: String
        if providerKind == .openai {
            guard !modelName.isEmpty, let p = providers.first(where: { $0.models.contains(modelName) }) ?? providerForModel(modelName) else {
                if !auto { galleryError = "请先在设置 → 模型与 API 添加可用的生图模型。" }
                return false
            }
            provider = p
            let k = resolveAPIKey(for: p)
            if p.protocolName.lowercased() != "ollama" && k.trimmingCharacters(in: .whitespaces).isEmpty && !isLocalBaseURL(p.baseURL) {
                if !auto { galleryError = "未找到 API 密钥。请在设置 → 模型与 API 填入该通道的 API Key。" }
                return false
            }
            key = k
        } else {
            let firstProvider = providers.first
            provider = firstProvider
            key = firstProvider.map { resolveAPIKey(for: $0) } ?? ""
        }

        let replaceMsg = replaceMessageId.flatMap { id in session.messages.first(where: { $0.id == id && !$0.imageURLs.isEmpty }) }
        let anchorMsg: ChatMessage? = {
            if replaceMessageId != nil, let m = replaceMsg { return m }
            if let id = anchorMessageId, let m = session.messages.first(where: { $0.id == id && !$0.excludeFromContext }) { return m }
            return session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext && !$0.content.isEmpty })
                ?? session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })
        }()
        let anchorContent = anchorMsg?.content
        let sessionCharacter = characters.first(where: { $0.id == session.characterId }) ?? currentCharacter
        let sceneRaw = anchorMsg?.content ?? sessionCharacter?.scenario ?? sessionCharacter?.description ?? ""
        let sceneText = GalleryEngine.stripSceneText(sceneRaw)
        let characterName = sessionCharacter?.name ?? "角色"
        let customInstruction = (customPrompt ?? galleryPrompt).trimmingCharacters(in: .whitespacesAndNewlines)

        isGeneratingImage = true
        galleryError = nil
        galleryNotice = auto ? nil : "正在调用 \(modelName) 绘制画面…"
        galleryRedrawingId = replaceMessageId
        defer {
            isGeneratingImage = false
            galleryRedrawingId = nil
        }

        var plan: GalleryImagePlan
        if let reuse = reusePrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !reuse.isEmpty {
            plan = GalleryImagePlan(prompt: reuse, negative: nil, caption: replaceMsg?.imageMeta?.caption ?? "剧情配图")
        } else if !customInstruction.isEmpty {
            plan = GalleryImagePlan(prompt: customInstruction, negative: nil, caption: String(customInstruction.prefix(16)))
        } else {
            plan = await planImageAsync(
                characterName: characterName,
                userName: personaName,
                sceneText: sceneText,
                stylePrompt: galleryStylePrompt,
                customInstruction: ""
            )
        }
        if Task.isCancelled {
            galleryError = nil
            if !auto { galleryNotice = "已取消绘制。" }
            return false
        }
        let merged = GalleryEngine.mergePrompt(plan: plan, stylePrompt: galleryStylePrompt, negativePrompt: galleryNegativePrompt)
        let caption = plan.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "剧情配图" : String(plan.caption.prefix(30))
        let finalSize = GalleryEngine.sizes.contains(gallerySize) ? gallerySize : "1024x1024"
        let finalQuality = galleryQuality == "默认" ? "" : galleryQuality

        do {
            let generated: GalleryGeneratedImage
            if providerKind == .openai, let provider {
                generated = try await GalleryEngine.generate(
                    provider: provider,
                    model: modelName,
                    apiKey: key,
                    prompt: merged.prompt,
                    size: finalSize,
                    quality: finalQuality
                )
            } else {
                let endpoint: String
                switch providerKind {
                case .comfyui: endpoint = galleryComfyEndpoint
                case .novelai: endpoint = galleryNovelAIEndpoint.isEmpty ? galleryImageCustomEndpoint : galleryNovelAIEndpoint
                case .gemini: endpoint = galleryGeminiEndpoint.isEmpty ? galleryImageCustomEndpoint : galleryGeminiEndpoint
                case .customHTTP: endpoint = galleryImageCustomEndpoint
                case .openai: endpoint = provider?.baseURL ?? ""
                }
                let refPath = galleryComfyReferenceImagePath.trimmingCharacters(in: .whitespacesAndNewlines)
                let refData = !refPath.isEmpty ? try? Data(contentsOf: URL(fileURLWithPath: refPath)) : nil
                let cfg = ImageProviderConfig(
                    kind: providerKind,
                    endpoint: endpoint,
                    apiKey: key,
                    model: providerKind == .comfyui ? (galleryComfyModel.isEmpty ? modelName : galleryComfyModel) : (modelName.isEmpty ? "image" : modelName),
                    workflowJSON: galleryComfyWorkflow,
                    customBodyTemplate: galleryImageCustomBody,
                    negativePrompt: galleryNegativePrompt,
                    size: finalSize,
                    quality: finalQuality,
                    referenceImageData: refData,
                    referenceImageFilename: refPath.isEmpty ? "reference.png" : URL(fileURLWithPath: refPath).lastPathComponent,
                    referenceImageName: "",
                    loraName: galleryComfyLoRAName.trimmingCharacters(in: .whitespacesAndNewlines),
                    loraStrength: galleryComfyLoRAStrength
                )
                generated = try await ImageProviderEngine.generate(cfg, prompt: merged.prompt, negative: galleryNegativePrompt)
            }
            guard let live = sessions.first(where: { $0.key == session.key }), !live.isArchived else {
                if !auto { galleryError = "目标会话已被删除或归档，这张配图已丢弃。" }
                return false
            }
            if let anchorId = anchorMsg?.id, anchorId != (replaceMessageId ?? ""),
               let liveAnchor = live.messages.first(where: { $0.id == anchorId }),
               liveAnchor.content != anchorContent {
                if !auto { galleryError = "生成期间原剧情已变更，这张配图已丢弃。" }
                return false
            }
            guard let (ref, url) = try saveGalleryImage(generated) else {
                throw GalleryEngineError.server("无法写入 media 目录。")
            }
            let meta = MessageImageMeta(prompt: merged.prompt, model: modelName, size: finalSize, negativePrompt: merged.negative ?? "", caption: caption)
            let now = FormattingHelpers.nowISO()
            if let replaceId = replaceMessageId, live.messages.contains(where: { $0.id == replaceId }) {
                mutateSession(key: session.key) { s in
                    guard let idx = s.messages.firstIndex(where: { $0.id == replaceId }) else { return }
                    s.messages[idx].imageRefs = [ref]
                    s.messages[idx].imageURLs = [url]
                    s.messages[idx].imageMeta = meta
                    s.messages[idx].content = "🎨 \(caption)"
                    s.updatedAt = now
                }
            } else {
                let msg = ChatMessage(
                    id: "msg-\(UUID().uuidString.lowercased())",
                    role: "assistant",
                    content: "🎨 \(caption)",
                    createdAt: now,
                    imageURLs: [url],
                    imageRefs: [ref],
                    imageMeta: meta,
                    excludeFromContext: true
                )
                mutateSession(key: session.key) { s in
                    s.messages.append(msg)
                    s.updatedAt = now
                }
            }
            _ = persistSession(key: session.key)
            if autoCaptionImages || session.autoCaptionImages {
                let targetId = replaceMessageId ?? live.messages.last(where: { !$0.imageURLs.isEmpty })?.id ?? ""
                if !targetId.isEmpty {
                    Task { [weak self] in await self?.captionImage(messageId: targetId, overrideSessionKey: session.key) }
                }
            }
            galleryError = nil
            if !auto { galleryNotice = "已生成配图「\(caption)」并保存到本地 media。" }
            return true
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                galleryError = nil
                galleryNotice = auto ? nil : "已取消绘制。"
                return false
            }
            galleryNotice = nil
            galleryError = "配图生成失败：\(error.localizedDescription)"
            return false
        }
    }

    private func planImageAsync(characterName: String, userName: String, sceneText: String, stylePrompt: String, customInstruction: String) async -> GalleryImagePlan {
        let fallback = GalleryEngine.fallbackPlan(sceneText: sceneText)
        let plannerModel = plannerModelChoice()
        guard !plannerModel.isEmpty, let provider = providerForModel(plannerModel) else { return fallback }
        let key = resolveAPIKey(for: provider)
        if provider.protocolName.lowercased() != "ollama" && key.trimmingCharacters(in: .whitespaces).isEmpty && !isLocalBaseURL(provider.baseURL) { return fallback }
        let cfg = ChatStreamConfig(
            provider: provider,
            apiKey: key,
            model: plannerModel,
            temperature: 0.6,
            topP: 0.95,
            maxTokens: 900,
            stream: false,
            reasoningMode: nil,
            reasoningEffort: nil,
            thinkingBudget: nil
        )
        do {
            let raw = try await ChatEngine.complete(config: cfg, messages: GalleryEngine.plannerMessages(
                characterName: characterName,
                userName: userName,
                sceneText: sceneText,
                stylePrompt: stylePrompt,
                customInstruction: customInstruction
            ))
            return GalleryEngine.parsePlan(raw, fallbackScene: sceneText)
        } catch {
            return fallback
        }
    }

    private func saveGalleryImage(_ image: GalleryGeneratedImage) throws -> (ref: String, url: URL)? {
        let mediaDir = dataDirectory.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let ext = GalleryEngine.fileExtension(forMime: image.mimeType)
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16)
        let rand = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(4))
        let filename = "\(token)-\(rand).\(ext)"
        let url = mediaDir.appendingPathComponent(filename)
        try image.data.write(to: url, options: .atomic)
        return ("media://\(filename)", url)
    }
}
