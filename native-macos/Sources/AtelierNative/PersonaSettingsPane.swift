import SwiftUI

/// 玩家身份设置：可以给「user / 玩家」起任意名字，并管理多个人格与每局绑定。
struct PersonaSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var selectedId: String? = nil
    @State private var isNew: Bool = true
    @State private var draftName: String = ""
    @State private var draftDescription: String = ""
    @State private var draftIsDefault: Bool = false
    @State private var hasLoaded: Bool = false
    @State private var pendingDelete: UserPersona? = nil

    var body: some View {
        SettingsPageScaffold(
            "玩家身份",
            subtitle: "设置你自己的名字（可任意填写）。角色卡里的 {{user}} / <user>、你的发言、提示词、世界书与候选发言都会使用这个身份；每局也可以单独选择不同身份。"
        ) {
            currentCard
            listCard
            editorCard
        }
        .onAppear {
            if !hasLoaded {
                hasLoaded = true
                loadInitial()
            }
        }
        .alert(
            "删除玩家身份？",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { persona in
            Button("删除「\(persona.name)」", role: .destructive) { confirmDelete(persona) }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: { persona in
            Text("将删除身份「\(persona.name)」。绑定该身份的会话会自动改回默认身份，其他身份与对话不受影响。")
        }
    }

    private var defaultPersona: UserPersona? {
        store.userPersonas.first(where: { $0.id == store.defaultPersonaId }) ?? store.userPersonas.first
    }

    // MARK: 当前身份概览

    private var currentCard: some View {
        let currentName = defaultPersona?.name ?? store.personaName
        let effectiveName = store.resolvedPersonaName(for: store.currentSession)
        return SettingsCard("当前生效身份", subtitle: "默认身份用于所有未单独指定身份的会话；本局绑定优先于默认身份。", icon: "person.crop.circle.fill") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(Brand.accent.opacity(0.16))
                        .frame(width: 36, height: 36)
                        .overlay(
                            Text(String(currentName.prefix(1)))
                                .font(.headline)
                                .foregroundStyle(Brand.accent)
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(currentName)
                            .font(.system(size: 15, weight: .semibold))
                        Text(defaultPersona == nil
                             ? "尚未创建已保存的身份 · 新会话暂时使用「玩家」"
                             : "默认玩家身份 · 共 \(store.userPersonas.count) 个身份")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if defaultPersona != nil {
                        Text("当前生效：\(effectiveName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let session = store.currentSession {
                    HStack(spacing: 10) {
                        Text("本局使用身份")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 96, alignment: .leading)
                        Picker("", selection: Binding(
                            get: { session.contextBinding?.personaId ?? "" },
                            set: { newValue in
                                _ = store.setPersona(newValue, forSessionKey: session.key)
                            }
                        )) {
                            Text("跟随默认（\(currentName)）").tag("")
                            ForEach(store.userPersonas) { p in
                                Text(p.name).tag(p.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .disabled(session.isArchived || store.userPersonas.isEmpty)
                        Spacer()
                        if session.isArchived {
                            Text("归档会话只读")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("尚未选择会话；默认身份仍会用于新会话和角色卡里的身份宏。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: 身份列表

    private var listCard: some View {
        SettingsCard("身份列表", subtitle: "选择一个身份进行编辑；默认身份用于所有未单独绑定的会话。", icon: "person.2.fill") {
            VStack(alignment: .leading, spacing: 8) {
                if store.userPersonas.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                        Text("还没有已保存的玩家身份，在下方填写名字创建第一个即可。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                } else {
                    HStack {
                        Text("共 \(store.userPersonas.count) 个身份")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            beginNew()
                        } label: {
                            Label("新建身份", systemImage: "plus.circle.fill")
                        }
                        .lmButton(.soft, size: .mini)
                    }
                    ForEach(store.userPersonas) { persona in
                        personaRow(persona)
                    }
                }
            }
        }
    }

    private func personaRow(_ persona: UserPersona) -> some View {
        let isDefault = persona.id == defaultPersona?.id
        let isSelected = !isNew && selectedId == persona.id
        return HStack(spacing: 10) {
            Circle()
                .fill(isDefault ? Brand.accent.opacity(0.18) : Color.secondary.opacity(0.14))
                .frame(width: 28, height: 28)
                .overlay(
                    Text(String(persona.name.prefix(1)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isDefault ? Brand.accent : .secondary)
                )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(persona.name)
                        .font(.system(size: 13.5, weight: .medium))
                        .lineLimit(1)
                    if isDefault {
                        Text("默认")
                            .font(.caption2)
                            .foregroundStyle(Brand.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Brand.accent.opacity(0.13), in: Capsule())
                    }
                }
                if !persona.description.isEmpty {
                    Text(persona.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            if isSelected {
                Label("编辑中", systemImage: "pencil")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Brand.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Brand.accent.opacity(0.12), in: Capsule())
            } else {
                Button("编辑") { selectForEdit(persona) }
                    .lmButton(.ghost, size: .mini)
            }
            if !isDefault {
                Button("设为默认") {
                    _ = store.setDefaultPersona(persona.id)
                    if !isNew, selectedId == persona.id { draftIsDefault = true }
                }
                .lmButton(.ghost, size: .mini)
            }
            Button("删除") { pendingDelete = persona }
                .lmButton(.ghost, size: .mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Brand.accent.opacity(0.10) : Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? Brand.accent.opacity(0.55) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { selectForEdit(persona) }
    }

    // MARK: 编辑区

    private var editorCard: some View {
        let editingName = store.userPersonas.first(where: { $0.id == selectedId })?.name ?? ""
        let isEditingDefault = !isNew && selectedId == defaultPersona?.id
        let trimmedName = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        return SettingsCard(
            isNew ? "新建玩家身份" : "编辑玩家身份「\(editingName)」",
            subtitle: "名字可以任意填写，例如「龙飞」「阿明」或你喜欢的任何称呼。",
            icon: isNew ? "plus.circle.fill" : "pencil"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("名字")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .leading)
                    TextField("可任意填写，例如：龙飞", text: $draftName)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .settingsFieldBackground()
                        .onSubmit { savePersona() }
                }
                HStack(alignment: .top, spacing: 10) {
                    Text("玩家设定")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .leading)
                        .padding(.top, 6)
                    TextEditor(text: $draftDescription)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 76, maxHeight: 120)
                        .settingsFieldBackground()
                    Text("可选：外貌、身份、性格等，会作为玩家设定注入提示词。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 180, alignment: .leading)
                        .padding(.top, 6)
                }
                HStack(spacing: 8) {
                    if isEditingDefault {
                        Label("当前默认身份", systemImage: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(Brand.accent)
                    } else if isNew && store.userPersonas.isEmpty {
                        Label("首个身份将自动设为默认", systemImage: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(Brand.accent)
                    } else {
                        Toggle("设为默认玩家身份", isOn: $draftIsDefault)
                            .toggleStyle(.checkbox)
                            .font(.callout)
                    }
                    Spacer()
                    Text("当前生效：\(store.resolvedPersonaName(for: store.currentSession))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Button(isNew ? "创建身份" : "保存修改") {
                        savePersona()
                    }
                    .lmButton(.primary, size: .small)
                    .disabled(trimmedName.isEmpty)
                    .help(trimmedName.isEmpty ? "请先填写玩家名字" : (isNew ? "创建并保存这个玩家身份" : "保存对当前身份的修改"))
                    if isNew && !store.userPersonas.isEmpty {
                        Button("取消新建") {
                            loadInitial()
                        }
                        .lmButton(.ghost, size: .small)
                    }
                    if trimmedName.isEmpty {
                        Text("请先填写玩家名字")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: 动作

    private func loadInitial() {
        if let def = defaultPersona {
            selectForEdit(def)
        } else {
            beginNew()
        }
    }

    private func selectForEdit(_ persona: UserPersona) {
        isNew = false
        selectedId = persona.id
        draftName = persona.name
        draftDescription = persona.description
        draftIsDefault = persona.id == defaultPersona?.id
    }

    private func beginNew() {
        isNew = true
        selectedId = nil
        draftName = ""
        draftDescription = ""
        draftIsDefault = store.userPersonas.isEmpty
    }

    private func savePersona() {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let editingCurrentDefault = !isNew && selectedId == defaultPersona?.id
        guard let savedId = store.savePersona(
            id: isNew ? nil : selectedId,
            name: trimmed,
            description: draftDescription,
            makeDefault: draftIsDefault || editingCurrentDefault
        ) else { return }
        if let saved = store.userPersonas.first(where: { $0.id == savedId }) {
            selectForEdit(saved)
        }
    }

    private func confirmDelete(_ persona: UserPersona) {
        pendingDelete = nil
        let wasSelected = !isNew && selectedId == persona.id
        _ = store.deletePersona(persona.id)
        if store.userPersonas.isEmpty {
            beginNew()
        } else if wasSelected {
            loadInitial()
        } else if let def = defaultPersona, !isNew, selectedId == def.id {
            draftIsDefault = true
        }
    }
}