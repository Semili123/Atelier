import SwiftUI

// MARK: - P1-1 状态栏 StatusHUD：地图 / 角色数据 / 好感度 的原生常驻粉条

/// 显示在聊天区与输入框之间的紧凑状态栏（对应 SillyTavern 社区常见的「状态栏 / 小状态面版」）。
/// 数据直接来自当前会话已结算的 MVU `stat_data`，复用 `MvuEngine.buildStatusViewModel`。
/// 字段映射沿用已内置的 MVU 规则（时间 / 标签 / 分组卡片 / 进度条 / 布尔胶囊 / 最近变化 +N）。
struct StatusHUDView: View {
    @EnvironmentObject var store: Store
    @State private var expanded = false
    @AppStorage("atelier.statusHUDEnabled") private var hudEnabled = true

    private var vm: MvuEngine.StatusViewModel {
        let raw = store.currentSession?.mvuStatData ?? [:]
        guard !raw.isEmpty else { return .empty }
        let ext = store.currentCharacter?.parsedDshTavernExtension()
        let masked = MvuRules.maskForDisplay(raw, external: ext)
        let receipts = MvuRules.maskReceipts(store.currentSession?.mvuReceipts ?? [], statData: raw, external: ext)
        return MvuEngine.buildStatusViewModel(statData: masked, receipts: receipts)
    }

    var body: some View {
        let model = vm
        if hudEnabled && !model.groups.isEmpty && store.mainTab == .chat {
            VStack(spacing: 0) {
                // 折叠条：时间摘要 + 变化数 + 展开按钮
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "gauge.with.needle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Brand.accent)
                        Text(model.timeSummary)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if model.changedCount > 0 {
                            Text("本轮变化 \(model.changedCount)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.orange.opacity(0.14)))
                        }
                        if expanded {
                            Spacer(minLength: 4)
                            ForEach(model.tags.prefix(6), id: \.self) { tag in
                                Text(tag)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
                            }
                        } else {
                            ForEach(model.groups.prefix(4)) { g in
                                Text("\(g.icon) \(g.title)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                        }
                        Image(systemName: expanded ? "chevron.down" : "chevron.up")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("展开/收起状态栏（数据来自本会话 MVU stat_data）")

                if expanded {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(model.groups) { group in
                                groupCard(group)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.72))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 0.6)
            )
            .padding(.horizontal, 22)
            .padding(.bottom, 4)
        }
    }

    @ViewBuilder
    private func groupCard(_ group: MvuEngine.GroupCard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(group.icon) \(group.title)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(group.rows) { row in rowView(row) }
            ForEach(group.subgroups) { sub in
                if !sub.title.isEmpty {
                    Text(sub.title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary.opacity(0.85)).padding(.top, 2)
                }
                ForEach(sub.rows) { row in rowView(row) }
            }
        }
        .padding(8)
        .frame(minWidth: 120, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.035)))
    }

    @ViewBuilder
    private func rowView(_ row: MvuEngine.Row) -> some View {
        HStack(spacing: 6) {
            Text(row.label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let b = row.boolValue {
                Text(b ? "是" : "否")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(b ? Brand.accent : .secondary)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill((b ? Brand.accent : Color.secondary).opacity(0.14)))
            } else {
                Text(row.valueText)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            if let d = row.delta, !d.isEmpty {
                Text(d)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(row.deltaTone == "pos" ? Color.green : (row.deltaTone == "neg" ? Color.red : Color.secondary))
            }
            Spacer(minLength: 2)
        }
        if let p = row.progress {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(Brand.accent.opacity(0.85))
                        .frame(width: max(2, geo.size.width * CGFloat(min(1, max(0, p)))))
                }
            }
            .frame(height: 4)
        }
    }
}