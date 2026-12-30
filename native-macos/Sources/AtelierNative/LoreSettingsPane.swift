import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 世界书与记忆（对齐 SillyTavern World Info / dsh-tavern）

struct LoreSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var sourceKind: String = "character" // character / preset / worldbook
    @State private var selectedCharacterId: String = ""
    @State private var selectedPresetId: String = ""
    @State private var selectedWorldBookId: String = ""
    @State private var searchText: String = ""
    @State private var filterMode: String = "all" // all / enabled / constant / keyword
    @State private var editingEntry: LoreEntry? = nil
    @State private var pendingDeleteEntry: LoreEntry? = nil
    @State private var pendingDeleteWB: WorldBookInfo? = nil
    @State private var notice: String? = nil
    @State private var noticeIsError: Bool = false
    @State private var didLoad = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detailPane
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            selectedCharacterId = store.currentCharacter?.id ?? store.characters.first?.id ?? ""
            selectedPresetId = store.currentPreset?.id ?? store.presets.first?.id ?? ""
            selectedWorldBookId = store.worldBooks.first?.id ?? ""
        }
        .onDisappear { _ = store.persistMetaSettings() }
        .sheet(item: $editingEntry) { entry in
            LoreEntryEditorSheet(original: entry, isNew: !currentEntries.contains(where: { $0.id == entry.id })) { saved in
                var list = currentEntries
                if let idx = list.firstIndex(where: { $0.id == saved.id }) { list[idx] = saved } else { list.append(saved) }
                setEntries(list)
                notice = "词条「\(saved.title)」已保存。"; noticeIsError = false
            }
        }
        .confirmationDialog(
            "删除世界书词条？",
            isPresented: Binding(get: { pendingDeleteEntry != nil }, set: { if !$0 { pendingDeleteEntry = nil } }),
            presenting: pendingDeleteEntry
        ) { e in
            Button("删除「\(e.title)」", role: .destructive) { deleteEntry(e) }
            Button("取消", role: .cancel) { pendingDeleteEntry = nil }
        } message: { e in
            Text("词条将从当前世界书来源中移除，且不可撤销。")
        }
        .confirmationDialog(
            "删除独立世界书？",
            isPresented: Binding(get: { pendingDeleteWB != nil }, set: { if !$0 { pendingDeleteWB = nil } }),
            presenting: pendingDeleteWB
        ) { wb in
            Button("删除「\(wb.name)」", role: .destructive) { deleteWorldBook(wb) }
            Button("取消", role: .cancel) { pendingDeleteWB = nil }
        } message: { wb in
            Text("将删除该世界书及其中 \(wb.entries.count) 条词条，已绑定它的会话会自动忽略它。")
        }
    }

    // MARK: 左侧来源列表

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("世界书与记忆")
                    .font(.system(size: 14, weight: .semibold))
                Text("酒馆 World Info 语义")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 10)

            Picker("来源", selection: $sourceKind) {
                Text("角色").tag("character")
                Text("预设").tag("preset")
                Text("独立").tag("worldbook")
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.bottom, 9)

            ScrollView {
                LazyVStack(spacing: 6) {
                    if sourceKind == "character" {
                        if store.characters.isEmpty {
                            emptySourceHint("还没有人物卡")
                        }
                        ForEach(store.characters) { c in
                            sourceRow(
                                title: c.name,
                                count: c.loreEntries.count,
                                active: c.id == effectiveCharacterId,
                                icon: "person.fill",
                                activeTag: store.currentCharacter?.id == c.id ? "当前" : nil
                            ) { selectedCharacterId = c.id }
                        }
                    } else if sourceKind == "preset" {
                        if store.presets.isEmpty { emptySourceHint("还没有预设") }
                        ForEach(store.presets) { p in
                            sourceRow(
                                title: p.name,
                                count: p.worldEntries.count,
                                active: p.id == effectivePresetId,
                                icon: "text.alignleft",
                                activeTag: p.id == store.activePresetId ? "当前" : nil
                            ) { selectedPresetId = p.id }
                        }
                    } else {
                        if store.worldBooks.isEmpty { emptySourceHint("还没有独立世界书\n点击下方新建或导入") }
                        ForEach(store.worldBooks) { wb in
                            let bound = isBound(wb.id)
                            sourceRow(
                                title: wb.name,
                                count: wb.entries.count,
                                active: wb.id == effectiveWorldBookId,
                                icon: "book.closed.fill",
                                activeTag: bound ? "已绑定" : nil
                            ) { selectedWorldBookId = wb.id }
                            .contextMenu {
                                Button("删除世界书…", role: .destructive) { pendingDeleteWB = wb }
                            }
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.bottom, 12)
            }

            Divider()
            VStack(spacing: 6) {
                if sourceKind == "worldbook" {
                    Button {
                        let wb = store.addWorldBook(name: "新世界书 \(store.worldBooks.count + 1)")
                        selectedWorldBookId = wb.id
                        notice = "已新建世界书「\(wb.name)」。"; noticeIsError = false
                    } label: {
                        Label("新建世界书", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .lmButton(.primary, size: .small)
                }
                Button {
                    importWorldBook()
                } label: {
                    Label("导入酒馆世界书 JSON…", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .lmButton(.secondary, size: .small)
            }
            .padding(10)
        }
        .frame(width: 232)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.34))
    }

    private func emptySourceHint(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }

    private func sourceRow(title: String, count: Int, active: Bool, icon: String, activeTag: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.accent.opacity(active ? 0.18 : 0.09))
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(title)
                            .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                            .lineLimit(1)
                        if let activeTag { SettingsTag(text: activeTag, color: Brand.accent) }
                        Spacer(minLength: 0)
                    }
                    Text("\(count) 条词条")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(active ? Brand.accent.opacity(0.12) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(active ? Brand.accent.opacity(0.35) : Color.primary.opacity(0.055), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 右侧详情

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let notice { SettingsNotice(text: notice, isError: noticeIsError) }
                SettingsCard("匹配与扫描", subtitle: "对齐酒馆：按最近 N 条消息扫描、世界书独立 Token 预算、单轮条目上限；触发类型支持普通/继续/扮演/滑动/重生成。", icon: "scope") {
                    LoreScanSettingsBody()
                }
                entriesCard
                bindingCard
                SettingsCard("记忆增强与 RAG 向量检索", subtitle: "原「扩展与语音」合并页已拆分：语音朗读、群聊、插件、正则文本各自独立；记忆增强与 RAG 合并在这里。", icon: "brain.head.profile") {
                    MemoryRAGSettingsBody()
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(sourceName)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                    SettingsTag(text: sourceKindLabel, color: Brand.accent)
                }
                Text("\(currentEntries.count) 条词条 · \(currentEntries.filter { $0.enabled }.count) 条启用 · 当前生效 \(currentEntries.filter { $0.enabled && $0.constant }.count) 条常驻")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                exportCurrentWorldBook()
            } label: {
                Label("导出 JSON", systemImage: "square.and.arrow.up")
            }
            .lmButton(.secondary, size: .small)
            Button {
                editingEntry = LoreEntry(id: "lore-\(UUID().uuidString.prefix(8))", title: "", keys: [], content: "", enabled: true)
            } label: {
                Label("添加词条", systemImage: "plus")
            }
            .lmButton(.primary, size: .small)
            .disabled(sourceKind == "worldbook" && effectiveWorldBookId.isEmpty)
        }
    }

    private var entriesCard: some View {
        SettingsCard("词条列表", subtitle: "支持常驻 / 关键词、次关键词与 selectiveLogic、概率、分组权重、递归、正则、大小写与全词匹配、位置/深度/角色/顺序。", icon: "list.bullet.rectangle") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                        TextField("筛选标题、触发词或正文…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.tertiary)
                            }.buttonStyle(.plain)
                        }
                    }
                    .settingsFieldBackground()
                    .frame(maxWidth: .infinity)

                    Menu {
                        Button("全部词条") { filterMode = "all" }
                        Button("仅启用") { filterMode = "enabled" }
                        Button("仅常驻") { filterMode = "constant" }
                        Button("仅关键词触发") { filterMode = "keyword" }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                            Text(filterLabel)
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }

                HStack(spacing: 6) {
                    Text("显示 \(filteredEntries.count) / 共 \(currentEntries.count) 条")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        Button("全部启用") { setEnabled(nil, enabled: true) }
                        Button("全部停用") { setEnabled(nil, enabled: false) }
                        Divider()
                        Button("对当前筛选结果启用") { setEnabled(filteredEntries.map(\.id), enabled: true) }
                        Button("对当前筛选结果停用") { setEnabled(filteredEntries.map(\.id), enabled: false) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "checklist")
                            Text("批量")
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("批量启用 / 停用词条")
                    if !searchText.isEmpty || filterMode != "all" {
                        Button("清除筛选") { searchText = ""; filterMode = "all" }
                            .lmButton(.ghost, size: .mini)
                    }
                }
                loreStatsRow

                if filteredEntries.isEmpty {
                    VStack(spacing: 7) {
                        Image(systemName: currentEntries.isEmpty ? "book.closed" : "line.3.horizontal.decrease.circle")
                            .font(.system(size: 22)).foregroundStyle(.tertiary)
                        Text(currentEntries.isEmpty ? "这个世界书还没有词条。点击右上角「添加词条」开始编写，或导入酒馆 World Info JSON。" : "没有符合当前搜索与筛选条件的词条")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                } else {
                    LazyVStack(spacing: 5) {
                        ForEach(filteredEntries) { entry in
                            entryRow(entry)
                        }
                    }
                }
            }
        }
    }

    private func entryRow(_ entry: LoreEntry) -> some View {
        let posLabel = lorePositionLabel(entry.position)
        return HStack(alignment: .top, spacing: 9) {
            Button {
                var list = currentEntries
                if let idx = list.firstIndex(where: { $0.id == entry.id }) {
                    list[idx] = LoreEntry(
                        id: entry.id, title: entry.title, keys: entry.keys, content: entry.content,
                        enabled: !entry.enabled, constant: entry.constant,
                        secondaryKeys: entry.secondaryKeys, selectiveLogic: entry.selectiveLogic,
                        position: entry.position, depth: entry.depth, role: entry.role,
                        order: entry.order, probability: entry.probability,
                        group: entry.group, groupWeight: entry.groupWeight,
                        sticky: entry.sticky, cooldown: entry.cooldown, delay: entry.delay,
                        caseSensitive: entry.caseSensitive, wholeWord: entry.wholeWord,
                        excludeRecursion: entry.excludeRecursion, preventRecursion: entry.preventRecursion,
                        triggers: entry.triggers, vectorized: entry.vectorized
                    )
                    setEntries(list)
                }
            } label: {
                Image(systemName: entry.enabled ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(entry.enabled ? Brand.accent : .secondary)
                    .padding(.top, 1)
            }
            .buttonStyle(.plain)
            .help(entry.enabled ? "停用词条" : "启用词条")

            Button {
                editingEntry = entry
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(entry.title.isEmpty ? "未命名词条" : entry.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        SettingsTag(text: entry.constant ? "常驻" : "关键词", color: entry.constant ? .blue : Brand.accent)
                        SettingsTag(text: posLabel, color: .secondary)
                        if entry.position == 4 || entry.position == 2 || entry.position == 3 {
                            SettingsTag(text: "深度 \(entry.depth)", color: .orange)
                        }
                        if entry.probability < 100 { SettingsTag(text: "\(entry.probability)%", color: .purple) }
                        Text("≈\(TokenEstimator.estimate(entry.content)) t")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                        if !entry.group.isEmpty { SettingsTag(text: "组 \(entry.group)", color: .teal) }
                        if entry.preventRecursion || entry.excludeRecursion { SettingsTag(text: "递归保护", color: .indigo) }
                        Spacer(minLength: 0)
                    }
                    if !entry.keys.isEmpty {
                        Text("触发词：" + entry.keys.prefix(8).joined(separator: "、") + (entry.keys.count > 8 ? "…" : ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !entry.secondaryKeys.isEmpty {
                        Text("附加词：" + entry.secondaryKeys.prefix(6).joined(separator: "、") + " · " + selectiveLogicLabel(entry.selectiveLogic))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(entry.content.replacingOccurrences(of: "\n", with: " "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击编辑词条")

            HStack(spacing: 2) {
                Text("序 \(entry.order)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .frame(width: 42, alignment: .trailing)
                Button { editingEntry = entry } label: {
                    Image(systemName: "pencil").font(.system(size: 10.5)).frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                Button { pendingDeleteEntry = entry } label: {
                    Image(systemName: "trash").font(.system(size: 10.5)).frame(width: 22, height: 22).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .opacity(entry.enabled ? 1 : 0.58)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }

    private var bindingCard: some View {
        SettingsCard("本局绑定世界书", subtitle: "勾选的独立世界书会加入当前会话的提示词匹配池；不勾选则只读取角色内嵌与预设世界书。", icon: "link") {
            VStack(alignment: .leading, spacing: 8) {
                if let session = store.currentSession {
                    Text("当前会话：\(session.displayTitle) · 已绑定 \(effectiveBindingIds.count) 本")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if store.worldBooks.isEmpty {
                        Text("还没有独立世界书。切换到「独立」来源新建或导入酒馆 World Info JSON。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 8) {
                            ForEach(store.worldBooks) { wb in
                                Toggle(isOn: Binding(
                                    get: { effectiveBindingIds.contains(wb.id) },
                                    set: { on in toggleBinding(wb.id, on) }
                                )) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(wb.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                        Text("\(wb.entries.count) 条词条").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                .toggleStyle(.checkbox)
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                            }
                        }
                    }
                } else {
                    Text("打开一个会话后，可在这里为它绑定独立世界书。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: 数据派生与操作

    private var effectiveCharacterId: String {
        if store.characters.contains(where: { $0.id == selectedCharacterId }) { return selectedCharacterId }
        return store.currentCharacter?.id ?? store.characters.first?.id ?? ""
    }
    private var effectivePresetId: String {
        if store.presets.contains(where: { $0.id == selectedPresetId }) { return selectedPresetId }
        return store.currentPreset?.id ?? store.presets.first?.id ?? ""
    }
    private var effectiveWorldBookId: String {
        if store.worldBooks.contains(where: { $0.id == selectedWorldBookId }) { return selectedWorldBookId }
        return store.worldBooks.first?.id ?? ""
    }

    private var currentEntries: [LoreEntry] {
        switch sourceKind {
        case "character": return store.characters.first(where: { $0.id == effectiveCharacterId })?.loreEntries ?? []
        case "preset": return store.presets.first(where: { $0.id == effectivePresetId })?.worldEntries ?? []
        default: return store.worldBooks.first(where: { $0.id == effectiveWorldBookId })?.entries ?? []
        }
    }

    private func setEntries(_ entries: [LoreEntry]) {
        switch sourceKind {
        case "character":
            let id = effectiveCharacterId
            guard !id.isEmpty else { return }
            _ = store.saveCharacterLoreEntries(characterId: id, entries: entries)
        case "preset":
            let id = effectivePresetId
            guard !id.isEmpty else { return }
            _ = store.updatePreset(id) { $0.worldEntries = entries }
        default:
            let id = effectiveWorldBookId
            guard !id.isEmpty else { return }
            _ = store.updateWorldBook(id) { $0.entries = entries }
        }
    }

    private var sourceName: String {
        switch sourceKind {
        case "character":
            return store.characters.first(where: { $0.id == effectiveCharacterId })?.name ?? "未选择角色"
        case "preset":
            return store.presets.first(where: { $0.id == effectivePresetId })?.name ?? "未选择预设"
        default:
            return store.worldBooks.first(where: { $0.id == effectiveWorldBookId })?.name ?? "尚未选择世界书"
        }
    }

    private var sourceKindLabel: String {
        switch sourceKind {
        case "character": return "角色内嵌"
        case "preset": return "预设世界书"
        default: return "独立世界书"
        }
    }

    private var filterLabel: String {
        switch filterMode {
        case "enabled": return "仅启用"
        case "constant": return "仅常驻"
        case "keyword": return "仅关键词"
        default: return "全部词条"
        }
    }

    private var filteredEntries: [LoreEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return currentEntries.filter { e in
            if filterMode == "enabled" && !e.enabled { return false }
            if filterMode == "constant" && !e.constant { return false }
            if filterMode == "keyword" && e.constant { return false }
            if q.isEmpty { return true }
            return e.title.localizedCaseInsensitiveContains(q)
                || e.keys.joined(separator: " ").localizedCaseInsensitiveContains(q)
                || e.secondaryKeys.joined(separator: " ").localizedCaseInsensitiveContains(q)
                || e.content.localizedCaseInsensitiveContains(q)
        }
    }

    private var effectiveBindingIds: [String] {
        store.currentSession?.contextBinding?.worldBookIds ?? []
    }

    private func isBound(_ wbId: String) -> Bool {
        effectiveBindingIds.contains(wbId)
    }

    private func toggleBinding(_ wbId: String, _ on: Bool) {
        var ids = effectiveBindingIds
        if on { if !ids.contains(wbId) { ids.append(wbId) } }
        else { ids.removeAll { $0 == wbId } }
        if store.updateCurrentSessionWorldBookBinding(ids: ids) {
            notice = on ? "已将世界书绑定到当前会话。" : "已解除当前会话的世界书绑定。"
            noticeIsError = false
        }
    }

    private var loreStatsRow: some View {
        let all = currentEntries
        let enabled = all.filter { $0.enabled }
        let constTokens = enabled.filter { $0.constant }.reduce(0) { $0 + TokenEstimator.estimate($1.content) }
        let keyTokens = enabled.filter { !$0.constant }.reduce(0) { $0 + TokenEstimator.estimate($1.content) }
        let totalTokens = constTokens + keyTokens
        let allTokens = all.reduce(0) { $0 + TokenEstimator.estimate($1.content) }
        let longest = all.max { TokenEstimator.estimate($0.content) < TokenEstimator.estimate($1.content) }
        let avg = all.isEmpty ? 0 : allTokens / all.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                loreStatChip(title: "启用词条", value: "\(enabled.count) / \(all.count)")
                loreStatChip(title: "常驻消耗", value: "≈\(constTokens) t", tint: .blue)
                loreStatChip(title: "关键词上限", value: "≈\(keyTokens) t", tint: Brand.accent)
                loreStatChip(title: "启用合计", value: "≈\(totalTokens) t", tint: .orange)
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                loreStatChip(title: "全部词条估算", value: "≈\(allTokens) t")
                loreStatChip(title: "平均每条", value: "≈\(avg) t")
                loreStatChip(title: "预算占比", value: "\(Int((store.loreBudgetRatio * 100).rounded()))% 上下文 · 单轮 ≤\(store.loreMaxEntries) 条")
                if let l = longest, !l.title.isEmpty {
                    loreStatChip(title: "最长词条", value: "\(l.title)（≈\(TokenEstimator.estimate(l.content)) t）", tint: .purple)
                }
                Spacer(minLength: 0)
            }
            if totalTokens > 0 {
                GeometryReader { geo in
                    let constFrac = CGFloat(constTokens) / CGFloat(max(1, totalTokens))
                    HStack(spacing: 1) {
                        RoundedRectangle(cornerRadius: 2).fill(Color.blue.opacity(0.55)).frame(width: geo.size.width * constFrac)
                        RoundedRectangle(cornerRadius: 2).fill(Brand.accent.opacity(0.65))
                    }
                }
                .frame(height: 5)
                Text("蓝色为常驻词条、主题色为关键词词条（启用状态下的估算 Token 占比，单轮实际由预算与上限裁剪）")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.03)))
    }

    private func loreStatChip(title: String, value: String, tint: Color = .secondary) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 9.5)).foregroundStyle(.tertiary)
            Text(value).font(.system(size: 11.5, weight: .semibold, design: .rounded)).foregroundStyle(tint == .secondary ? Color.primary : tint).lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func setEnabled(_ ids: [String]?, enabled: Bool) {
        let target = ids.map(Set.init)
        var changed = 0
        let updated = currentEntries.map { e -> LoreEntry in
            guard (target == nil || target!.contains(e.id)), e.enabled != enabled else { return e }
            changed += 1
            return LoreEntry(
                id: e.id, title: e.title, keys: e.keys, content: e.content,
                enabled: enabled, constant: e.constant,
                secondaryKeys: e.secondaryKeys, selectiveLogic: e.selectiveLogic,
                position: e.position, depth: e.depth, role: e.role,
                order: e.order, probability: e.probability,
                group: e.group, groupWeight: e.groupWeight,
                sticky: e.sticky, cooldown: e.cooldown, delay: e.delay,
                caseSensitive: e.caseSensitive, wholeWord: e.wholeWord,
                excludeRecursion: e.excludeRecursion, preventRecursion: e.preventRecursion,
                triggers: e.triggers, vectorized: e.vectorized
            )
        }
        guard changed > 0 else { notice = "没有需要变更的词条。"; noticeIsError = false; return }
        setEntries(updated)
        notice = "已\(enabled ? "启用" : "停用") \(changed) 条词条。"; noticeIsError = false
    }

    private func deleteEntry(_ e: LoreEntry) {
        pendingDeleteEntry = nil
        setEntries(currentEntries.filter { $0.id != e.id })
        notice = "已删除词条「\(e.title)」。"; noticeIsError = false
    }

    private func deleteWorldBook(_ wb: WorldBookInfo) {
        pendingDeleteWB = nil
        if store.deleteWorldBook(wb.id) {
            if selectedWorldBookId == wb.id { selectedWorldBookId = store.worldBooks.first?.id ?? "" }
            notice = "已删除世界书「\(wb.name)」。"; noticeIsError = false
        }
    }

    private func importWorldBook() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "导入 SillyTavern World Info / 世界书 JSON"
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            let books = store.importWorldBookJSON(data, fallbackName: url.deletingPathExtension().lastPathComponent)
            if let first = books.first {
                sourceKind = "worldbook"
                selectedWorldBookId = first.id
                notice = "已导入世界书「\(first.name)」：\(first.entries.count) 条词条" + (books.count > 1 ? "（共 \(books.count) 本）" : "") + "。"
                noticeIsError = false
            } else {
                notice = "无法解析该世界书 JSON（支持 entries 数组/字典或酒馆 World Info 格式）。"; noticeIsError = true
            }
        }
    }

    private func exportCurrentWorldBook() {
        let wb = WorldBookInfo(id: "export", name: sourceName, entries: currentEntries)
        guard let data = store.exportWorldBookJSON(wb) else { notice = "导出失败。"; noticeIsError = true; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(sourceName)-worldbook.json"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url, options: .atomic)
                notice = "已导出世界书：\(url.lastPathComponent)（\(currentEntries.count) 条词条）。"; noticeIsError = false
            } catch {
                notice = "导出失败：\(error.localizedDescription)"; noticeIsError = true
            }
        }
    }

    private func lorePositionLabel(_ pos: Int) -> String {
        switch pos {
        case 0: return "角色前"
        case 1: return "角色后"
        case 2: return "作者注顶"
        case 3: return "作者注底"
        case 4: return "深度注入"
        case 5: return "示例顶"
        case 6: return "示例底"
        case 7: return "Outlet"
        default: return "角色前"
        }
    }

    private func selectiveLogicLabel(_ logic: Int) -> String {
        switch logic {
        case 1: return "NOT ALL"
        case 2: return "NOT ANY"
        case 3: return "AND ALL"
        default: return "AND ANY"
        }
    }
}

// MARK: - 世界书词条编辑弹窗

struct LoreEntryEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let original: LoreEntry
    let isNew: Bool
    let onSave: (LoreEntry) -> Void

    @State private var title: String = ""
    @State private var keysText: String = ""
    @State private var secondaryText: String = ""
    @State private var content: String = ""
    @State private var enabled: Bool = true
    @State private var constant: Bool = false
    @State private var position: Int = 0
    @State private var depth: Int = 4
    @State private var role: Int = 0
    @State private var order: Int = 100
    @State private var probability: Double = 100
    @State private var selectiveLogic: Int = 0
    @State private var group: String = ""
    @State private var groupWeight: Int = 100
    @State private var caseSensitive: Bool = false
    @State private var wholeWord: Bool = false
    @State private var excludeRecursion: Bool = false
    @State private var preventRecursion: Bool = false
    @State private var sticky: Int = 0
    @State private var cooldown: Int = 0
    @State private var delay: Int = 0
    @State private var restrictTriggers: Bool = false
    @State private var selectedTriggers: Set<Int> = []
    @State private var vectorized: Bool = false
    @State private var automationId: String = ""
    @State private var groupOverride: Bool = false
    @State private var useGroupScoring: Bool = false
    @State private var delayUntilRecursion: Int = 0
    @State private var didLoad = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNew ? "添加世界书词条" : "编辑世界书词条")
                        .font(.system(size: 16, weight: .semibold))
                    Text("字段对齐 SillyTavern World Info；也可用于角色内嵌与预设世界书")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !isNew {
                    Text("ID \(original.id.suffix(8))")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }
                Button("关闭") { dismiss() }.lmButton(.ghost, size: .small)
            }
            .padding(18)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsCard("基础", icon: "text.cursor") {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 10) {
                                labeledField("标题 / 备注") {
                                    TextField("", text: $title, prompt: Text("如：家族关系 / 安诺的过去"))
                                        .textFieldStyle(.plain).settingsFieldBackground()
                                }
                                labeledField("顺序（越大越靠后）") {
                                    TextField("", value: $order, format: .number)
                                        .textFieldStyle(.plain).settingsFieldBackground()
                                        .frame(width: 90)
                                }
                            }
                            labeledField("主关键词（逗号或换行分隔）") {
                                TextField("", text: $keysText, prompt: Text("如：安诺, 妹妹, Anno"))
                                    .textFieldStyle(.plain).settingsFieldBackground()
                            }
                            labeledField("附加关键词（配合 selectiveLogic）") {
                                TextField("", text: $secondaryText, prompt: Text("可选：如：房间, 学校"))
                                    .textFieldStyle(.plain).settingsFieldBackground()
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("词条正文").font(.caption).foregroundStyle(.secondary)
                                TextEditor(text: $content)
                                    .font(.system(size: 12.5))
                                    .scrollContentBackground(.hidden)
                                    .padding(6)
                                    .frame(minHeight: 148)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1))
                            }
                            HStack(spacing: 16) {
                                Toggle("启用词条", isOn: $enabled)
                                Toggle("常驻（无需关键词）", isOn: $constant)
                                Toggle("向量检索", isOn: $vectorized)
                                Spacer()
                            }
                            .font(.callout)
                        }
                    }

                    SettingsCard("注入位置与预算", icon: "arrow.down.to.line") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                labeledField("注入位置") {
                                    Picker("注入位置", selection: $position) {
                                        Text("角色前（0）").tag(0)
                                        Text("角色后（1）").tag(1)
                                        Text("作者注顶（2）").tag(2)
                                        Text("作者注底（3）").tag(3)
                                        Text("深度注入（4）").tag(4)
                                        Text("示例顶（5）").tag(5)
                                        Text("示例底（6）").tag(6)
                                        Text("Outlet（7，不注入）").tag(7)
                                    }
                                    .labelsHidden().pickerStyle(.menu).frame(maxWidth: 230)
                                }
                                labeledField("深度（距末尾消息数）") {
                                    Stepper(value: $depth, in: 0...64) {
                                        Text("\(depth) 条前").font(.callout.monospacedDigit())
                                    }
                                    .disabled(position != 4 && position != 2 && position != 3)
                                }
                                labeledField("角色") {
                                    Picker("角色", selection: $role) {
                                        Text("系统").tag(0)
                                        Text("用户").tag(1)
                                        Text("助手").tag(2)
                                    }
                                    .labelsHidden().pickerStyle(.menu).frame(width: 100)
                                    .disabled(position != 4)
                                }
                            }
                            HStack(spacing: 12) {
                                labeledField("触发概率 \(Int(probability))%") {
                                    Slider(value: $probability, in: 1...100, step: 1)
                                }
                                labeledField("组权重") {
                                    Stepper(value: $groupWeight, in: 1...200) {
                                        Text("\(groupWeight)").font(.callout.monospacedDigit())
                                    }
                                }
                                labeledField("分组") {
                                    TextField("", text: $group, prompt: Text("同组只取最高权重"))
                                        .textFieldStyle(.plain).settingsFieldBackground()
                                        .frame(width: 130)
                                }
                            }
                            labeledField("多关键词逻辑（selectiveLogic）") {
                                Picker("selectiveLogic", selection: $selectiveLogic) {
                                    Text("AND ANY · 至少命中一个附加词").tag(0)
                                    Text("NOT ALL · 并非全部附加词命中").tag(1)
                                    Text("NOT ANY · 不命中任何附加词").tag(2)
                                    Text("AND ALL · 全部附加词都命中").tag(3)
                                }
                                .labelsHidden().pickerStyle(.menu).frame(maxWidth: 290)
                            }
                        }
                    }

                    SettingsCard("匹配与递归", icon: "checkmark.seal") {
                        VStack(alignment: .leading, spacing: 9) {
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 7) {
                                Toggle("区分大小写", isOn: $caseSensitive)
                                Toggle("全词匹配", isOn: $wholeWord)
                                Toggle("阻止继续递归", isOn: $preventRecursion)
                                Toggle("不参与递归扫描", isOn: $excludeRecursion)
                            }
                            .font(.callout)
                            HStack(spacing: 14) {
                                labeledField("Sticky") {
                                    Stepper(value: $sticky, in: 0...64) { Text("\(sticky) 轮").font(.callout.monospacedDigit()) }
                                }
                                labeledField("Cooldown") {
                                    Stepper(value: $cooldown, in: 0...64) { Text("\(cooldown) 轮").font(.callout.monospacedDigit()) }
                                }
                                labeledField("Delay") {
                                    Stepper(value: $delay, in: 0...64) { Text("\(delay) 条消息").font(.callout.monospacedDigit()) }
                                }
                            }
                            Toggle("限制触发类型（默认所有场景都允许）", isOn: $restrictTriggers)
                                .font(.callout)
                            if restrictTriggers {
                                HStack(spacing: 12) {
                                    ForEach([(0, "普通"), (1, "继续"), (2, "扮演"), (3, "滑动"), (4, "重生成"), (5, "安静")], id: \.0) { item in
                                        Toggle(item.1, isOn: Binding(
                                            get: { selectedTriggers.contains(item.0) },
                                            set: { on in if on { selectedTriggers.insert(item.0) } else { selectedTriggers.remove(item.0) } }
                                        ))
                                        .toggleStyle(.checkbox).font(.caption)
                                    }
                                }
                            }
                            HStack(spacing: 12) {
                                labeledField("自动化标签 automationId") {
                                    TextField("", text: $automationId, prompt: Text("留空=始终可触发"))
                                        .textFieldStyle(.plain).settingsFieldBackground()
                                        .frame(width: 150)
                                }
                                labeledField("递归延迟层 delayUntilRecursion") {
                                    Stepper(value: $delayUntilRecursion, in: 0...3) {
                                        Text(delayUntilRecursion == 0 ? "关闭" : "第 \(delayUntilRecursion) 层起").font(.callout)
                                    }
                                }
                            }
                            HStack(spacing: 16) {
                                Toggle("分组强制胜出（groupOverride）", isOn: $groupOverride)
                                Toggle("分组按权重评分抽取（useGroupScoring）", isOn: $useGroupScoring)
                            }
                            .font(.callout)
                            Text("说明：支持 ST 长尾字段——automationId 过滤、groupOverride 强制胜出、useGroupScoring 加权评分、delayUntilRecursion 递归层延迟、触发类型过滤与预设块「禁止覆盖」。")
                                .font(.caption2).foregroundStyle(.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(18)
            }
            Divider()
            HStack {
                Spacer()
                Button("取消") { dismiss() }.lmButton(.secondary, size: .small)
                Button("保存词条") { save() }.lmButton(.primary, size: .small)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
        }
        .frame(width: 700, height: 650)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            title = original.title
            keysText = original.keys.joined(separator: ", ")
            secondaryText = original.secondaryKeys.joined(separator: ", ")
            content = original.content
            enabled = original.enabled
            constant = original.constant
            position = original.position
            depth = max(0, original.depth)
            role = original.role
            order = original.order
            probability = Double(max(1, min(100, original.probability)))
            selectiveLogic = original.selectiveLogic
            group = original.group
            groupWeight = max(1, original.groupWeight)
            caseSensitive = original.caseSensitive
            wholeWord = original.wholeWord
            excludeRecursion = original.excludeRecursion
            preventRecursion = original.preventRecursion
            sticky = original.sticky
            cooldown = original.cooldown
            delay = original.delay
            let parsed = original.triggers.compactMap { Int($0) }
            restrictTriggers = !parsed.isEmpty
            selectedTriggers = Set(parsed)
            vectorized = original.vectorized
            automationId = original.automationId
            groupOverride = original.groupOverride
            useGroupScoring = original.useGroupScoring
            delayUntilRecursion = max(0, original.delayUntilRecursion)
        }
    }

    @ViewBuilder
    private func labeledField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }

    private func splitList(_ text: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        let parts = text.components(separatedBy: CharacterSet(charactersIn: ",，;；\n"))
        for raw in parts {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty && !seen.contains(t) { seen.insert(t); out.append(t) }
        }
        return out
    }

    private func save() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = LoreEntry(
            id: original.id,
            title: t.isEmpty ? "未命名词条" : t,
            keys: splitList(keysText),
            content: content.trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: enabled,
            constant: constant,
            secondaryKeys: splitList(secondaryText),
            selectiveLogic: max(0, min(3, selectiveLogic)),
            position: max(0, min(7, position)),
            depth: max(0, depth),
            role: max(0, min(2, role)),
            order: order,
            probability: max(1, min(100, Int(probability.rounded()))),
            group: group.trimmingCharacters(in: .whitespacesAndNewlines),
            groupWeight: max(1, groupWeight),
            sticky: max(0, sticky),
            cooldown: max(0, cooldown),
            delay: max(0, delay),
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            excludeRecursion: excludeRecursion,
            preventRecursion: preventRecursion,
            triggers: restrictTriggers ? selectedTriggers.sorted().map(String.init) : [],
            vectorized: vectorized,
            automationId: automationId.trimmingCharacters(in: .whitespacesAndNewlines),
            groupOverride: groupOverride,
            useGroupScoring: useGroupScoring,
            groupScoring: useGroupScoring ? "weighted" : "",
            delayUntilRecursion: max(0, delayUntilRecursion)
        )
        onSave(entry)
        dismiss()
    }
}

// MARK: - 扫描参数（本地草稿 + 防抖提交，拖动时不重算整页）

struct LoreScanSettingsBody: View {
    @EnvironmentObject var store: Store
    @State private var depthDraft: Double = 12
    @State private var budgetDraft: Double = 0.25
    @State private var maxEntriesDraft: Int = 24
    @State private var didLoad = false

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                Text("扫描深度")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 76, alignment: .leading)
                Slider(value: $depthDraft, in: 2...30, step: 1)
                Text("最近 \(Int(depthDraft)) 条")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 68, alignment: .trailing)
            }
            HStack(spacing: 12) {
                Text("预算占比")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 76, alignment: .leading)
                Slider(value: $budgetDraft, in: 0.05...0.50, step: 0.05)
                Text("\(Int((budgetDraft * 100).rounded()))% 上下文")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 84, alignment: .trailing)
            }
            HStack(spacing: 12) {
                Text("条目上限")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 76, alignment: .leading)
                Stepper(value: $maxEntriesDraft, in: 1...64) {
                    Text("单轮最多 \(maxEntriesDraft) 条")
                        .font(.callout.monospacedDigit())
                }
                Spacer()
            }
            Toggle("启用世界书递归扫描（默认关闭；开启后已激活条目的内容可再次触发其它关键词条目）", isOn: Binding(
                get: { store.loreRecursive },
                set: { on in
                    guard store.loreRecursive != on else { return }
                    store.loreRecursive = on
                    _ = store.persistMetaSettings()
                }
            ))
            .font(.caption)
            Text("参数会在停止拖动约 0.35 秒后自动保存，避免拖动时整页重绘造成卡顿。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            depthDraft = Double(store.loreScanDepth)
            budgetDraft = store.loreBudgetRatio
            maxEntriesDraft = store.loreMaxEntries
        }
        .task(id: "\(Int(depthDraft))|\(Int((budgetDraft * 100).rounded()))|\(maxEntriesDraft)") {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            commit()
        }
    }

    private func commit() {
        let depth = max(2, min(30, Int(depthDraft)))
        let budget = max(0.05, min(0.50, (budgetDraft * 100).rounded() / 100))
        let maxEntries = max(1, min(64, maxEntriesDraft))
        var changed = false
        if store.loreScanDepth != depth { store.loreScanDepth = depth; changed = true }
        if abs(store.loreBudgetRatio - budget) > 0.001 { store.loreBudgetRatio = budget; changed = true }
        if store.loreMaxEntries != maxEntries { store.loreMaxEntries = maxEntries; changed = true }
        if changed { _ = store.persistMetaSettings() }
    }
}

// MARK: - 记忆增强与 RAG（从扩展与语音页迁移而来）

struct MemoryRAGSettingsBody: View {
    @EnvironmentObject var store: Store
    @State private var ragTitle = ""
    @State private var ragContent = ""
    @State private var ragTags = ""
    @State private var newFact = ""
    @State private var embeddingProviderDraft = ""
    @State private var embeddingModelDraft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("启用记忆增强（发送前按相似度召回记忆事实与长程历史片段）", isOn: $store.memoryEnhancement)
            Toggle("启用 RAG 文档注入", isOn: $store.ragEnabled)
            Toggle("启用向量检索（世界书 vectorized 条目与 RAG 文档）", isOn: $store.vectorSearchEnabled)
            VStack(alignment: .leading, spacing: 6) {
                Text("向量嵌入来源").font(.caption.bold())
                HStack(spacing: 8) {
                    Picker("", selection: $embeddingProviderDraft) {
                        Text("本地特征哈希（384 维 · 离线）").tag("")
                        ForEach(store.providers.filter { p in
                            let raw = p.protocolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                            return raw.isEmpty || raw == "openai" || raw == "ollama"
                        }) { p in
                            Text("\(p.name)（\(p.protocolName.uppercased())）").tag(p.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 240)
                    TextField("Embedding 模型（如 text-embedding-3-small / nomic-embed-text）", text: $embeddingModelDraft)
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                    Button(store.isVectorIndexing ? "索引更新中…" : "保存并重建索引") {
                        store.updateEmbeddingSettings(providerId: embeddingProviderDraft, model: embeddingModelDraft)
                    }
                    .lmButton(.secondary, size: .small)
                    .disabled(store.isVectorIndexing)
                }
                Text("当前索引：\(store.vectorIndexStatus)。选择提供商后使用其已保存的 API Key 调用 Embedding 接口（OpenAI 兼容 /embeddings、Ollama /api/embed），离线或失败时自动回退本地哈希。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .onAppear {
                embeddingProviderDraft = store.embeddingProviderId
                embeddingModelDraft = store.embeddingModel
            }
            .onChange(of: embeddingProviderDraft) { _, newValue in
                guard !newValue.isEmpty, embeddingModelDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                if let p = store.providers.first(where: { $0.id == newValue }) {
                    let proto = p.protocolName.lowercased()
                    embeddingModelDraft = proto == "ollama" ? "nomic-embed-text" : "text-embedding-3-small"
                }
            }
            HStack(spacing: 10) {
                Text("RAG 召回数量：\(store.ragTopK)")
                    .font(.callout.monospacedDigit())
                Stepper("", value: $store.ragTopK, in: 1...16).labelsHidden()
                Spacer()
            }
            HStack(spacing: 8) {
                Button(store.isMemoryBusy ? "处理中…" : "立即总结当前会话") { store.startSummarizeMemory() }
                    .lmButton(.primary, size: .small)
                    .disabled(store.isMemoryBusy || store.currentSession == nil)
                Button(store.isMemoryBusy ? "处理中…" : "提取记忆事实") { store.startExtractMemoryFacts() }
                    .lmButton(.secondary, size: .small)
                    .disabled(store.isMemoryBusy || store.currentSession == nil)
                Button(store.isVectorIndexing ? "索引更新中…" : "重建向量索引") { store.scheduleVectorRebuild(silent: false) }
                    .lmButton(.secondary, size: .small)
                    .disabled(store.isVectorIndexing)
                Spacer()
                Button("清空记忆总结") { store.clearMemorySummary() }
                    .lmButton(.ghost, size: .small)
            }
            if let notice = store.memoryNotice, !notice.isEmpty {
                SettingsNotice(text: notice)
            }
            if let s = store.currentSession, !s.memorySummary.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("当前会话记忆总结").font(.caption.bold())
                    Text(s.memorySummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(6)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.7)))
            }
            if let s = store.currentSession, !s.memoryBook.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("记忆簿（\(s.memoryBook.count) 条）").font(.caption.bold())
                    LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(s.memoryBook) { fact in
                        HStack(alignment: .top, spacing: 6) {
                            Toggle("", isOn: Binding(
                                get: { fact.enabled },
                                set: { _ in store.toggleMemoryFact(fact.id) }
                            )).labelsHidden()
                            Button(fact.pinned ? "已置顶" : "置顶") { store.togglePinMemoryFact(fact.id) }
                                .font(.caption2)
                                .buttonStyle(.borderless)
                            Text(fact.content).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            Spacer()
                            Button("删除", role: .destructive) { store.deleteMemoryFact(fact.id) }
                                .font(.caption2)
                                .buttonStyle(.borderless)
                        }
                    }
                    }
                }
            }
            MemoryUpgradePanel()
            HStack(spacing: 8) {
                TextField("手动添加一条记忆事实", text: $newFact)
                    .textFieldStyle(.plain)
                    .settingsFieldBackground()
                Button("添加") {
                    store.addMemoryFact(newFact)
                    newFact = ""
                }
                .lmButton(.secondary, size: .small)
                .disabled(newFact.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Divider()
            Text("RAG 文档（\(store.ragDocuments.count)）").font(.caption.bold())
            if store.ragDocuments.isEmpty {
                Text("还没有 RAG 文档，可在下方添加。").font(.caption).foregroundStyle(.tertiary)
            }
            LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(store.ragDocuments) { doc in
                HStack(alignment: .top, spacing: 6) {
                    Toggle("", isOn: Binding(
                        get: { doc.enabled },
                        set: { _ in store.toggleRagDocument(doc.id) }
                    )).labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(doc.title).font(.caption.bold())
                        Text(doc.content).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Button("删除", role: .destructive) { store.deleteRagDocument(doc.id) }
                        .font(.caption2)
                        .buttonStyle(.borderless)
                }
            }
            }
            VStack(alignment: .leading, spacing: 6) {
                TextField("文档标题", text: $ragTitle)
                    .textFieldStyle(.plain).settingsFieldBackground()
                TextField("标签（空格或逗号分隔）", text: $ragTags)
                    .textFieldStyle(.plain).settingsFieldBackground()
                TextEditor(text: $ragContent)
                    .font(.callout)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(minHeight: 60)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1))
                Button("添加 RAG 文档（后台更新索引）") {
                    store.addRagDocument(title: ragTitle, content: ragContent, tags: ragTags)
                    ragTitle = ""; ragTags = ""; ragContent = ""
                }
                .lmButton(.secondary, size: .small)
                .disabled(ragContent.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .font(.callout)
    }
}
