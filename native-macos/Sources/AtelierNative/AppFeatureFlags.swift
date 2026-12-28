import Foundation

/// 当前阶段只保留核心对话入口；高复杂功能视图已从主界面移除/保留在源码中，后续可按需恢复。
enum AppFeatureFlags {
    /// 输入区左侧「+」快捷短语/快捷指令菜单。
    static let quickActionsMenu = false
}
