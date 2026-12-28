import Foundation

struct FeatureRelocation: Identifiable, Hashable {
    let id: String
    let legacyTabId: String
    let legacyLabel: String
    let newHome: String
    let detail: String
}

enum FeatureConsolidation {
    // 对应 Atelier 右栏原有 14 个页签的完整去向：右栏只留 2 个当前局上下文页，其余归入独立设置窗口或对应内容区
    static let relocations: [FeatureRelocation] = [
        FeatureRelocation(id: "status", legacyTabId: "status", legacyLabel: "酒馆状态", newHome: "右栏 · 酒馆状态", detail: "右栏默认上下文页：档案卡、MVU 变量（磁盘数据或内存示例）、世界书摘要与掷骰"),
        FeatureRelocation(id: "play", legacyTabId: "play", legacyLabel: "本局设置", newHome: "右栏 · 本局设置", detail: "预设、前台模型、本地预览权限、当前会话只读信息；模型与预设同输入框/设置窗口共享状态"),
        FeatureRelocation(id: "story", legacyTabId: "story", legacyLabel: "剧情工坊", newHome: "右栏 · 酒馆状态 + 输入框「更多」", detail: "世界书摘要与骰子工具已可用；罗盘/导演/检定动作待引擎桥接后再接入，样品不放假开关"),
        FeatureRelocation(id: "library", legacyTabId: "library", legacyLabel: "人物卡库", newHome: "左栏「卡片」分段 + 右栏卡片详情", detail: "角色列表、立绘、开始游玩、真实字段（描述/性格/场景/创作者说明）、开场白预览、导出 JSON"),
        FeatureRelocation(id: "gallery", legacyTabId: "gallery", legacyLabel: "画廊与配图", newHome: "中栏「画廊」页签", detail: "只读展示角色立绘/头像，支持大图预览与导出；配图/TTS 设置待引擎桥接后再开放"),
        FeatureRelocation(id: "cardlab", legacyTabId: "cardlab", legacyLabel: "改卡与体检", newHome: "待引擎桥接（样品暂不提供改卡入口）", detail: "改卡与体检需要写回安全层和模型调用；样品删除了只弹提示的假入口"),
        FeatureRelocation(id: "api", legacyTabId: "api", legacyLabel: "模型与 API", newHome: "设置窗口 · 模型与 API（⌘,）", detail: "展示真实 provider 与模型列表；当前模型选择与输入框下拉、本局设置同步"),
        FeatureRelocation(id: "generation", legacyTabId: "generation", legacyLabel: "生成参数", newHome: "待引擎桥接（样品不提供无效参数页）", detail: "Temperature、上下文长度、思考深度需推理链路消费；样品不调用模型，不放无效果的滑杆"),
        FeatureRelocation(id: "prompts", legacyTabId: "prompts", legacyLabel: "提示词预设", newHome: "设置窗口 · 提示词 + 右栏本局设置", detail: "预设选择统一为同一份状态；系统提示词与作者注只读预览"),
        FeatureRelocation(id: "memory", legacyTabId: "memory", legacyLabel: "记忆与世界书", newHome: "设置窗口 · 记忆与世界书 + 状态页摘要", detail: "角色内嵌世界书条目可筛选查看；状态页展示前 8 条摘要并提供跳转"),
        FeatureRelocation(id: "extensions", legacyTabId: "extensions", legacyLabel: "扩展脚本", newHome: "设置窗口 · 扩展与数据 + 输入框快捷指令", detail: "快捷指令在输入框 + 菜单可直接填入；正则、STScript 等扩展编辑待桥接"),
        FeatureRelocation(id: "diagnostics", legacyTabId: "diagnostics", legacyLabel: "请求诊断", newHome: "设置窗口 · 扩展与数据（只读重载）+ 左栏读取错误提示", detail: "样品提供读取错误提示与磁盘分片重新加载；请求日志与连接诊断待引擎桥接"),
        FeatureRelocation(id: "appearance", legacyTabId: "appearance", legacyLabel: "外观主题", newHome: "设置窗口 · 外观 + 显示菜单", detail: "外观、阅读字号、宋体衬线即时生效；显示菜单可切换浅色/深色/跟随系统"),
        FeatureRelocation(id: "data", legacyTabId: "data", legacyLabel: "数据备份", newHome: "设置窗口 · 扩展与数据 + 酒馆菜单", detail: "数据目录只读、在访达打开、重新读取分片；导出人物卡副本可用")
    ]
}
