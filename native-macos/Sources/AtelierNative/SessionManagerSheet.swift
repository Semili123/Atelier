import SwiftUI

struct SessionManagerSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var renameText: String = ""
    @State private var renameKey: String = ""
    @State private var editMsgId: String? = nil
    @State private var editText: String = ""
    @State private var branchTitle: String = ""
    @State private var deleteTarget: SessionItem? = nil
    @State private var showDeleteConfirm = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("会话管理 · 分支 · 时间线检查点", systemImage: "clock.arrow.circlepath")
                    .font(.headline)
                Spacer()
                if store.currentCharacter != nil || store.currentGroup != nil {
                    Button("新建当前角色会话") {
                        if let cid = store.currentSession?.characterId {
                            _ = store.createNewSession(for: cid)
                        }
                    }
                    .lmButton(.secondary, size: .small)
                }
                Button("手动检查点") {
                    store.addManualCheckpoint(label: "手动检查点")
                }
                .lmButton(.secondary, size: .small)
                .disabled(store.currentSession == nil)
                Button("完成") { dismiss() }
                    .lmButton(.primary, size: .small)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
            Divider()
            HSplitView {
                leftList.frame(minWidth: 240, idealWidth: 280, maxWidth: 360)
                rightPane.frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 900, height: 620)
        .onAppear {
            if store.selectedSessionKey == nil { store.selectedSessionKey = store.currentSession?.key }
        }
        .alert("确认删除会话？", isPresented: $showDeleteConfirm) {
            Button("删除", role: .destructive) {
                if let s = deleteTarget { _ = store.deleteSession(s) }
                deleteTarget = nil
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: { Text("会删除会话分片中的该会话记录；可在数据页先把数据目录备份到本地。") }
    }

    private var leftList: some View {
        VStack(spacing: 0) {
            List {
                ForEach(store.sessions.sorted { $0.updatedAt > $1.updatedAt }) { s in
                    sessionRow(s)
                }
            }
            if !renameKey.isEmpty {
                Divider()
                HStack {
                    TextField("会话标题", text: $renameText)
                    Button("保存") {
                        if let target = store.sessions.first(where: { $0.key == renameKey }) {
                            _ = store.renameSession(target, title: renameText)
                        }
                        renameKey = ""
                    }
                    Button("取消") { renameKey = "" }
                }
                .padding(8)
            }
        }
    }

    private func sessionRow(_ s: SessionItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(s.displayTitle)
                    .font(.system(size: 12.5, weight: store.selectedSessionKey == s.key ? .semibold : .regular))
                    .foregroundStyle(s.isArchived ? .secondary : .primary)
                    .lineLimit(1)
                if s.isArchived { Image(systemName: "archivebox").font(.caption2).foregroundStyle(.secondary) }
                Spacer()
            }
            Text("\(s.messages.count) 条 · \(s.updatedAt)").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { store.selectSession(s) }
        .listRowBackground(store.selectedSessionKey == s.key ? Color.accentColor.opacity(0.18) : Color.clear)
        .contextMenu {
            Button("打开会话") { store.selectSession(s) }
            Button("重命名…") { renameKey = s.key; renameText = s.displayTitle }
            Button("归档 / 取消归档") { _ = store.toggleArchive(s) }
            Menu("移动到角色…") {
                ForEach(store.characters.filter { $0.id != s.characterId }) { c in
                    Button(c.name) { _ = store.moveSession(s, toCharacterId: c.id) }
                }
            }
            Button("删除…") { deleteTarget = s; showDeleteConfirm = true }
        }
    }

    private var rightPane: some View {
        Group {
            if let s = store.currentSession {
                sessionPane(s)
            } else {
                ContentUnavailableView("选择左侧会话", systemImage: "bubble.left.and.bubble.right")
            }
        }
    }

    private func sessionPane(_ s: SessionItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(s.displayTitle).font(.title3.bold())
                if s.isArchived { Text("归档只读").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("重命名…") { renameKey = s.key; renameText = s.displayTitle }
                Button("归档 / 取消归档") { _ = store.toggleArchive(s) }
                Button("另存为新分支") {
                    _ = store.createBranch(from: s, upTo: s.messages.count - 1, title: "\(s.displayTitle) · 分支")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            messageList(s)
        }
    }

    private func messageList(_ s: SessionItem) -> some View {
        List {
            Section("消息（\(s.messages.count)）") {
                ForEach(Array(s.messages.enumerated()), id: \.element.id) { idx, msg in
                    messageRow(session: s, index: idx, msg: msg)
                }
            }
            checkpointSection(s)
            backupSection()
        }
    }

    private func messageRow(session: SessionItem, index idx: Int, msg: ChatMessage) -> some View {
        let speakerText = msg.role == "user" ? store.personaName : (msg.speakerName.isEmpty ? (store.currentCharacter?.name ?? store.currentGroup?.name ?? "角色") : msg.speakerName)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(speakerText).font(.caption.bold())
                Text(msg.createdAt).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if editMsgId == msg.id {
                    Button("保存") {
                        _ = store.editMessage(msg.id, newContent: editText)
                        editMsgId = nil
                    }
                    Button("取消") { editMsgId = nil }
                } else {
                    Button("编辑") { editMsgId = msg.id; editText = msg.content }
                        .disabled(session.isArchived)
                    Button("删除") { _ = store.deleteMessage(msg.id) }
                        .disabled(session.isArchived)
                }
                Button("从此分支") {
                    _ = store.createBranch(from: session, upTo: idx, title: "\(session.displayTitle) · 分支")
                    dismiss()
                }
            }
            if editMsgId == msg.id {
                TextEditor(text: $editText).frame(minHeight: 60).font(.callout)
            } else {
                Text(MessageTextSanitizer.displayText(msg.content)).font(.callout).lineLimit(3)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func checkpointSection(_ s: SessionItem) -> some View {
        Section("时间线检查点（\(s.timeline?.checkpoints.count ?? 0)）") {
            let cps = s.timeline?.checkpoints ?? []
            if cps.isEmpty {
                Text("还没有检查点。发送消息、重新生成前会自动保存检查点。").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(cps.reversed()) { cp in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cp.label).font(.callout)
                        Text("\(cp.messages.count) 条消息 · \(formattedDate(cp.at, style: .full))").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("回滚到此") { _ = store.rollbackToCheckpoint(cp.id) }
                        .disabled(s.isArchived)
                }
            }
            if s.timeline?.undo != nil {
                Button("撤销上次回滚") { _ = store.undoLastRollback() }
            }
        }
    }

    @ViewBuilder
    private func backupSection() -> some View {
        if let auto = store.lastAutoBackupAt {
            Section("自动备份") {
                Text("最近自动备份：\(formattedDate(FormattingHelpers.fullFormatter.string(from: auto), style: .full))")
                    .font(.caption).foregroundStyle(.secondary)
                Button("恢复最近自动备份") { _ = store.restoreLatestAutoBackup() }
            }
        }
    }
}
