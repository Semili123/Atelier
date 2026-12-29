import SwiftUI

/// 玩家身份设置：可以给「user / 玩家」起任意名字，并管理多个人格与每局绑定。
struct PersonaSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var selectedId: String? = nil
    @State private var isNew: Bool = true
    @State private var draftName: String = ""
    @State private var draftDescription: String = ""
    @State private var hasLoaded: Bool = false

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
    }

    // MARK: 当前身份概览

    private var currentCard: some View {
        SettingsCard("当前生效身份", subtitle: "默认身份用于所有未单独指定身份的会话；本局绑定优先于默认身份。", icon: "person.crop.circle.fill") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(Brand.accent.opacity(0.16))
                        .frame(width: 36, height: 36)
                        .overlay(
                            Text(String(store.resolvedPersonaName(for: store.currentSession).prefix(1)))
                                .font(.headline)
                                .foregroundStyle(Brand.accent)
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.personaName)
                            .font(.system(size: 15, weight: .semibold))
                        Text("默认玩家名 · 可在下方直接改名")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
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
                            Text("跟随默认（\(store.personaName)）").tag("")
                            ForEach(store.userPersonas) { p in
                                Text(p.name).tag(p.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .disabled(session.isArchived)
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
        SettingsCard("身份列表", subtitle: "可以创建多个人格（不同名字 / 设定），并把常用的设为默认。", icon: "person.2.fill") {
            VStack(alignment: .leading, spacing: 8) {
                if store.userPersonas.isEmpty {
                    Text("还没有玩家身份。点击下方「新建身份」或直接在编辑区填写名字后保存。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(store.userPersonas) { persona in
                        personaRow(persona)
                    }
                }
                Divider()
                HStack {
                    Button {
                        isNew = true
                        selectedId = nil
                        draftName = ""
                        draftDescription = ""
                    } label: {
                        Label("新建身份", systemImage: "plus.circle.fill")
                    }
                    .lmButton(.soft, size: .mini)
                    Spacer()
                    if let status = store.statusBanner, !status.isEmpty {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private func personaRow(_ persona: UserPersona) -> some View {
        let isDefault = persona.id == store.defaultPersonaId || (store.defaultPersonaId.isEmpty && store.userPersonas.first?.id == persona.id)
        let isSelected = !isNew && selectedId == persona.id
        return HStack(spacing: 10) {
            Circle()
                .fill(Color.secondary.opacity(0.16))
                .frame(width: 28, height: 28)
                .overlay(Text(String(persona.name.prefix(1))).font(.caption.weight(.semibold)))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(persona.name)
                        .font(.system(size: 13.5, weight: .medium))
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
            Button("编辑") {
                isNew = false
                selectedId = persona.id
                draftName = persona.name
                draftDescription = persona.description
            }
            .lmButton(.ghost, size: .mini)
            if !isDefault {
                Button("设为默认") {
                    _ = store.setDefaultPersona(persona.id)
                }
                .lmButton(.ghost, size: .mini)
            }
            Button("删除") {
                if selectedId == persona.id { isNew = true; selectedId = nil; draftName = ""; draftDescription = "" }
                _ = store.deletePersona(persona.id)
            }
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
    }

    // MARK: 编辑区

    private var editorCard: some View {
        SettingsCard(isNew ? "新建玩家身份" : "编辑玩家身份", subtitle: "名字可以任意填写，例如「龙飞」「阿明」或你喜欢的任何称呼。", icon: "pencil") {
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
                        .onSubmit { savePersona(makeDefault: false) }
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
                HStack(spacing: 10) {
                    Button(isNew ? "保存新身份" : "保存修改") {
                        savePersona(makeDefault: false)
                    }
                    .lmButton(.primary, size: .small)
                    Button("保存并设为默认") {
                        savePersona(makeDefault: true)
                    }
                    .lmButton(.soft, size: .small)
                    Spacer()
                    Text("当前生效：\(store.resolvedPersonaName(for: store.currentSession))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func loadInitial() {
        if let def = store.userPersonas.first(where: { $0.id == store.defaultPersonaId }) ?? store.userPersonas.first {
            isNew = false
            selectedId = def.id
            draftName = def.name
            draftDescription = def.description
        } else {
            isNew = true
            selectedId = nil
            draftName = store.personaName == "玩家" ? "" : store.personaName
            draftDescription = ""
        }
    }

    private func savePersona(makeDefault: Bool) {
        guard let savedId = store.savePersona(
            id: isNew ? nil : selectedId,
            name: draftName,
            description: draftDescription,
            makeDefault: makeDefault
        ) else { return }
        if let saved = store.userPersonas.first(where: { $0.id == savedId }) {
            isNew = false
            selectedId = saved.id
            draftName = saved.name
            draftDescription = saved.description
        }
    }
}