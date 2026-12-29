import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 中等项面板通用标题

private struct MediumPanelHeader: View {
    let title: String
    let detail: String
    let icon: String
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Brand.accent)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct MediumNotice: View {
    let text: String?
    var body: some View {
        if let text, !text.isEmpty {
            Text(text)
                .font(.caption)
                .foregroundStyle(Brand.accent)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - B6 有声书模式

struct AudiobookPanel: View {
    @EnvironmentObject var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MediumPanelHeader(title: "有声书", detail: "把当前会话正文按段落自动分页，逐页朗读；支持自动翻页与按角色绑定系统语音。", icon: "headphones")
                let pages = store.audiobookPages
                let idx = min(max(0, store.audiobookPageIndex), max(0, pages.count - 1))
                HStack(spacing: 8) {
                    Button("上一页") { store.audiobookPrevPage(autoPlay: store.isAudiobookPlaying) }
                        .lmButton(.soft, size: .small)
                        .disabled(pages.count <= 1)
                    Button(store.isAudiobookPlaying ? "暂停" : "播放本页") { store.audiobookTogglePlay() }
                        .lmButton(.primary, size: .small)
                    Button("下一页") { store.audiobookNextPage(autoPlay: store.isAudiobookPlaying) }
                        .lmButton(.soft, size: .small)
                        .disabled(pages.count <= 1)
                    Text("第 \(idx + 1)/\(max(1, pages.count)) 页")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Toggle("播完自动翻到下一页继续朗读", isOn: Binding(
                    get: { store.audiobookAutoNext },
                    set: { store.audiobookAutoNext = $0; _ = store.persistMetaSettings() }
                ))
                .font(.caption)
                MediumNotice(text: store.audiobookNotice)

                if let page = store.audiobookCurrentPage, !page.text.isEmpty {
                    Text(page.text)
                        .font(.system(size: 12.5))
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                } else {
                    Text("当前会话没有可朗读正文。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()
                Text("角色音色（系统语音 identifier，留空用全局默认）")
                    .font(.system(size: 12, weight: .semibold))
                ForEach(store.currentGroup.map { store.groupMembers($0) } ?? (store.currentCharacter.map { [$0] } ?? [])) { c in
                    HStack(spacing: 6) {
                        Text(c.name).font(.caption).frame(width: 84, alignment: .leading)
                        TextField("系统语音 identifier", text: Binding(
                            get: { store.ttsCharacterVoices[c.name] ?? "" },
                            set: { store.ttsCharacterVoices[c.name] = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        Button("保存") { store.setCharacterVoice(character: c.name, voiceIdentifier: store.ttsCharacterVoices[c.name] ?? "") }
                            .lmButton(.soft, size: .mini)
                    }
                }
                if let voices = Optional(TTSEngine.systemVoices().prefix(8)) {
                    Text("可用示例：" + voices.map { "\($0.name)（\($0.identifier.prefix(18))…）" }.joined(separator: " / "))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(3)
                }
            }
            .padding(14)
        }
    }
}

// MARK: - B8 人物档案

struct NPCProfilePanel: View {
    @EnvironmentObject var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MediumPanelHeader(title: "人物档案", detail: "自动识别新登场人物并用后台模型生成档案；同名去重，最近被提到的人物会在生成时注入提示词。", icon: "person.crop.rectangle.stack.fill")
                HStack(spacing: 8) {
                    Button(store.isExtractingNPCProfiles ? "正在生成…" : "扫描最近回复生成档案") { store.startExtractNPCProfiles() }
                        .lmButton(.primary, size: .small)
                        .disabled(store.isExtractingNPCProfiles || store.currentSession == nil)
                    Spacer()
                }
                .padding(.vertical, 2)
                Toggle("回复完成后自动识别新人物并生成档案", isOn: Binding(
                    get: { store.autoNPCProfiles },
                    set: { store.autoNPCProfiles = $0; _ = store.persistMetaSettings() }
                ))
                .font(.caption)
                Toggle("生成时去重注入最近提及的人物档案", isOn: Binding(
                    get: { store.npcProfileInjection },
                    set: { store.npcProfileInjection = $0; _ = store.persistMetaSettings() }
                ))
                .font(.caption)
                MediumNotice(text: store.npcProfileNotice)
                if let session = store.currentSession {
                    if session.npcProfiles.isEmpty {
                        Text("还没有人物档案。点击上方按钮从最近一条角色回复中提取。")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(session.npcProfiles) { p in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(p.name).font(.system(size: 12.5, weight: .semibold))
                                        Spacer()
                                        Button("删除") { store.removeNPCProfile(p.id) }
                                            .lmButton(.danger, size: .mini)
                                    }
                                    if !p.traits.isEmpty { Text("性格：" + p.traits).font(.caption) }
                                    if !p.appearance.isEmpty { Text("外貌：" + p.appearance).font(.caption).foregroundStyle(.secondary) }
                                    if !p.relationship.isEmpty { Text("关系：" + p.relationship).font(.caption).foregroundStyle(.secondary) }
                                    if !p.secret.isEmpty { Text("隐秘：" + p.secret).font(.caption).foregroundStyle(Brand.accent) }
                                    if !p.notes.isEmpty { Text("备注：" + p.notes).font(.caption2).foregroundStyle(.tertiary) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
    }
}

// MARK: - B7 翻译 + 图片 Caption

struct TranslateCaptionPanel: View {
    @EnvironmentObject var store: Store
    @State private var selectedMessageId: String = ""

    private var candidates: [ChatMessage] {
        (store.currentSession?.messages ?? []).filter { !$0.excludeFromContext && !$0.content.isEmpty }.suffix(20).reversed().map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MediumPanelHeader(title: "翻译与配图描述", detail: "用当前模型翻译指定消息（结果写入该消息并随分片保存）；也可为配图生成画面描述（Caption）。", icon: "character.bubble")
                Text("翻译").font(.system(size: 12, weight: .semibold))
                Picker("消息", selection: $selectedMessageId) {
                    Text("选择一条消息").tag("")
                    ForEach(candidates, id: \.id) { m in
                        Text("\(m.role == "user" ? "玩家" : "角色")：\(String(MessageTextSanitizer.displayText(m.content).prefix(22)))").tag(m.id)
                    }
                }
                .font(.caption)
                HStack(spacing: 8) {
                    Picker("目标语言", selection: Binding(
                        get: { store.translationTargetLanguage },
                        set: { store.translationTargetLanguage = $0 }
                    )) {
                        ForEach(TranslateCaptionEngine.languages, id: \.self) { Text($0).tag($0) }
                    }
                    .frame(width: 160)
                    Picker("风格", selection: Binding(
                        get: { store.translationStyle },
                        set: { store.translationStyle = $0 }
                    )) {
                        ForEach(TranslateCaptionEngine.styles, id: \.self) { Text($0).tag($0) }
                    }
                    .frame(width: 140)
                }
                .labelsHidden()
                HStack(spacing: 8) {
                    Button(store.isTranslatingMessage ? "翻译中…" : "翻译所选消息") {
                        guard !selectedMessageId.isEmpty else { store.translationNotice = "请先选择一条消息。"; return }
                        store.translateMessage(messageId: selectedMessageId)
                    }
                    .lmButton(.primary, size: .small)
                    .disabled(store.isTranslatingMessage || selectedMessageId.isEmpty)
                    Button("清除译文") {
                        guard !selectedMessageId.isEmpty else { return }
                        store.clearTranslation(messageId: selectedMessageId)
                    }
                    .lmButton(.soft, size: .small)
                    .disabled(selectedMessageId.isEmpty)
                }
                MediumNotice(text: store.translationNotice)
                if let m = store.currentSession?.messages.first(where: { $0.id == selectedMessageId }), !m.translation.isEmpty {
                    Text("译文：\n" + m.translation)
                        .font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                }

                Divider()
                Text("图片 Caption").font(.system(size: 12, weight: .semibold))
                Button(store.isCaptioningImage ? "描述中…" : "为最后一张配图生成画面描述") { store.captionCurrentOrLastImage() }
                    .lmButton(.soft, size: .small)
                    .disabled(store.isCaptioningImage || store.currentSession == nil)
                Toggle("配图完成后自动生成画面描述", isOn: Binding(
                    get: { store.autoCaptionImages },
                    set: { store.autoCaptionImages = $0; _ = store.persistMetaSettings() }
                ))
                .font(.caption)
                MediumNotice(text: store.captionNotice)
                if let session = store.currentSession, let imgMsg = session.messages.last(where: { !$0.imageURLs.isEmpty }) {
                    Text("最近配图：\((imgMsg.imageMeta?.caption ?? "（无描述）").prefix(80))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(14)
        }
    }
}

// MARK: - B11 书签 / 临时聊天 / SillyTavern 导入导出 / 资源库

struct BookmarksPanel: View {
    @EnvironmentObject var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MediumPanelHeader(title: "会话周边", detail: "消息书签、临时聊天、SillyTavern 会话导入导出与资源库总览。", icon: "bookmark.fill")
                HStack(spacing: 8) {
                    Button("给最后一条回复加书签") {
                        guard let session = store.currentSession, let last = session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext }) else { return }
                        let added = store.toggleBookmark(sessionKey: session.key, messageId: last.id)
                        store.statusBanner = added ? "已为最后一条回复添加书签。" : "已取消这条消息的书签。"
                    }
                    .lmButton(.primary, size: .small)
                    Spacer()
                }
                let items = store.sessionBookmarks
                if items.isEmpty {
                    Text("还没有书签。浏览会话时点击上方按钮或消息操作菜单可添加。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(items, id: \.bookmark.id) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("\(item.session.displayTitle) · \(item.bookmark.createdAt.prefix(16))")
                                        .font(.caption2).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("打开") {
                                        if let s = store.sessions.first(where: { $0.key == item.session.key }) { store.selectSession(s) }
                                    }
                                    .lmButton(.soft, size: .mini)
                                    Button("删除") { store.removeBookmark(sessionKey: item.session.key, bookmarkId: item.bookmark.id) }
                                        .lmButton(.danger, size: .mini)
                                }
                                Text(item.preview.isEmpty ? "（无内容）" : item.preview).font(.caption).lineLimit(2)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                        }
                    }
                }

                Divider()
                Text("临时聊天").font(.system(size: 12, weight: .semibold))
                if store.hasActiveTemporarySession {
                    Button("退出并删除临时聊天") { store.exitTemporaryChat() }
                        .lmButton(.danger, size: .small)
                } else {
                    Button("从当前会话开启临时聊天") { store.startTemporaryChat() }
                        .lmButton(.soft, size: .small)
                        .disabled(store.currentSession == nil)
                }
                Text("临时聊天会复制当前上下文用于试演，退出即删除；若中途切回正式会话，侧栏仍会标出临时会话，可从菜单退出清理。")
                    .font(.caption2).foregroundStyle(.tertiary)

                Divider()
                Text("SillyTavern 会话兼容").font(.system(size: 12, weight: .semibold))
                HStack(spacing: 8) {
                    Button("导出当前会话（JSON）") { store.exportCurrentSessionAsST(jsonl: false) }
                        .lmButton(.soft, size: .small)
                    Button("导出 JSONL") { store.exportCurrentSessionAsST(jsonl: true) }
                        .lmButton(.soft, size: .small)
                }
                Button("导入 SillyTavern 聊天（.json / .jsonl）…") { importChatPanel() }
                    .lmButton(.primary, size: .small)
                Text("导入会为当前人物卡新建会话并保留 swipes（多版本回复）；导出兼容 ST chat 数组字段。")
                    .font(.caption2).foregroundStyle(.tertiary)

                Divider()
                Text("资源库总览").font(.system(size: 12, weight: .semibold))
                let rows: [(String, Int, String)] = [
                    ("角色卡", store.characters.count, "card"),
                    ("预设", store.presets.count, "preset"),
                    ("世界书", store.worldBooks.count, "lore"),
                    ("正则规则", store.textRules.count, "regex"),
                    ("剧情指引模板", store.guideLibraryTemplates.count, "guide"),
                    ("自定义 Skill", store.customSkills.count, "skill"),
                    ("TTS 本地模型", store.ttsLocalModels.count, "tts"),
                    ("已装插件", store.plugins.count, "plugin")
                ]
                VStack(spacing: 4) {
                    ForEach(rows, id: \.0) { row in
                        HStack {
                            Text(row.0).font(.caption)
                            Spacer()
                            Text("\(row.1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Button("管理") {
                                switch row.2 {
                                case "card": store.sidebarSelection = "cards"
                                case "regex": store.openToolPanel("regex")
                                case "guide": store.openToolPanel("guide")
                                case "skill": store.openToolPanel("skill")
                                case "plugin": store.settingsTab = "plugins"; openNativeSettingsWindow()
                                case "tts": store.settingsTab = "tts"; openNativeSettingsWindow()
                                case "preset": store.settingsTab = "prompts"; openNativeSettingsWindow()
                                case "lore": store.settingsTab = "lore"; openNativeSettingsWindow()
                                default: break
                                }
                            }
                            .lmButton(.soft, size: .mini)
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    private func importChatPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, UTType(filenameExtension: "jsonl") ?? .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.importSillyTavernChat(from: url)
    }
}

// MARK: - B12 性能观测

struct PerformancePanel: View {
    @EnvironmentObject var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MediumPanelHeader(title: "性能观测", detail: "记录每次生成的首 Token 延迟、总耗时、估算 Token、上下文前缀复用率（缓存命中近似），并显示进程内存。", icon: "speedometer")
                let s = store.perfSummary
                HStack(spacing: 8) {
                    metricCard("生成次数", "\(s.count)")
                    metricCard("首 Token", "\(s.avgFirstTokenMs) ms")
                    metricCard("平均耗时", "\(s.avgDurationMs) ms")
                    metricCard("缓存命中", String(format: "%.0f%%", s.avgCacheHit * 100))
                }
                HStack(spacing: 8) {
                    metricCard("常驻内存", String(format: "%.0f MB", PerformanceMetrics.residentMemoryMB()))
                    metricCard("启动时长", String(format: "%.0f ms", store.launchDurationSeconds * 1000))
                    Spacer()
                    Button("清空记录") { store.perfRecords.removeAll(); store.lastPromptTurnsForPerf = []; _ = store.persistMetaSettings() }
                        .lmButton(.soft, size: .mini)
                }
                if store.perfRecords.isEmpty {
                    Text("还没有生成性能记录，发送一条消息后这里会出现统计。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 4) {
                        ForEach(store.perfRecords.prefix(20)) { r in
                            HStack(spacing: 6) {
                                Text(r.at.suffix(8)).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                                Text(r.model).font(.caption2).lineLimit(1).frame(maxWidth: 110, alignment: .leading)
                                Text("首 \(r.firstTokenMs)ms").font(.caption2.monospacedDigit())
                                Text("总 \(r.durationMs)ms").font(.caption2.monospacedDigit())
                                Text("\(r.promptTokens) tok").font(.caption2.monospacedDigit())
                                Text(String(format: "命中 %.0f%%", r.cacheHitRatio * 100)).font(.caption2.monospacedDigit()).foregroundStyle(Brand.accent)
                                Spacer()
                            }
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor).opacity(0.55)))
                }
            }
            .padding(14)
        }
    }

    private func metricCard(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13, weight: .semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
    }
}

// MARK: - B4 全局消息搜索

struct GlobalSearchSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var hits: [GlobalSearchEngine.Hit] {
        GlobalSearchEngine.search(query, sessions: store.sessions, characters: store.characters)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Brand.accent)
                Text("全局消息搜索").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("关闭") { dismiss() }.lmButton(.soft, size: .mini)
            }
            TextField("输入关键词，搜索所有角色、群聊与归档会话…", text: $query)
                .textFieldStyle(.roundedBorder)
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("支持跨会话搜索正文；结果会显示会话名、角色与上下文片段，点击即可打开对应会话。")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            } else if hits.isEmpty {
                Text("没有找到包含「\(query)」的消息。").font(.caption).foregroundStyle(.secondary)
                Spacer()
            } else {
                Text("找到 \(hits.count) 条结果").font(.caption2).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(hits) { hit in
                            Button {
                                if let s = store.sessions.first(where: { $0.key == hit.sessionKey }) {
                                    store.selectSession(s)
                                    dismiss()
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(hit.sessionTitle).font(.caption).fontWeight(.semibold)
                                        Text(hit.role == "user" ? "玩家" : "角色").font(.caption2).foregroundStyle(.secondary)
                                        Spacer()
                                        Text(hit.date.prefix(16)).font(.caption2).foregroundStyle(.tertiary)
                                    }
                                    Text(hit.snippet).font(.caption).foregroundStyle(.primary).lineLimit(3).multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(minWidth: 560, minHeight: 460)
    }
}