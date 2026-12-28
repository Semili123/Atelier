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
        FeatureRelocation(id: "status", legacyTabId: "status", legacyLabel: "酒馆状态", newHome: "右栏 · 酒馆状态", detail: "保留为右栏默认上下文页，顶部档案卡 + MVU 变量分组展示"),
        FeatureRelocation(id: "play", legacyTabId: "play", legacyLabel: "本局设置", newHome: "右栏 · 本局设置", detail: "保留为右栏第二个上下文页，对齐 DSH 的分组折叠表单（预设/候选/舞台/模型/功能）"),
        FeatureRelocation(id: "story", legacyTabId: "story", legacyLabel: "剧情工坊", newHome: "右栏 · 酒馆状态 分组 / 输入框「更多」", detail: "罗盘核对、导演状态放进状态页分组；剧情推进与检定动作收进输入框上方「更多」菜单"),
        FeatureRelocation(id: "library", legacyTabId: "library", legacyLabel: "人物卡库", newHome: "左栏「卡片」分段 + 卡片详情页", detail: "角色列表归入左栏分段；详情页展示立绘、开始游玩、基本信息、开场白与世界书"),
        FeatureRelocation(id: "gallery", legacyTabId: "gallery", legacyLabel: "画廊与配图", newHome: "中栏「画廊」页签 + 设置「语音与配图」", detail: "画廊作品展示放在正文同级页签；配图/TTS 接口与默认参数收进系统设置窗口"),
        FeatureRelocation(id: "cardlab", legacyTabId: "cardlab", legacyLabel: "改卡与体检", newHome: "卡片详情页「改卡与体检」入口", detail: "改卡是围绕某张卡的创作动作，挂在卡片详情而非全局右栏；批量体检规则放设置"),
        FeatureRelocation(id: "api", legacyTabId: "api", legacyLabel: "模型与 API", newHome: "设置窗口 · 模型", detail: "全局供应商、模型列表、接口地址收进 ⌘, 系统设置窗口；当前模型下拉留在输入框内"),
        FeatureRelocation(id: "generation", legacyTabId: "generation", legacyLabel: "生成参数", newHome: "设置窗口 · 生成", detail: "Temperature、上下文长度、思考深度等全局采样参数移入设置"),
        FeatureRelocation(id: "prompts", legacyTabId: "prompts", legacyLabel: "提示词预设", newHome: "设置窗口 · 提示词", detail: "预设管理与系统提示编辑移入设置；当前预设下拉保留在本局设置"),
        FeatureRelocation(id: "memory", legacyTabId: "memory", legacyLabel: "记忆与世界书", newHome: "设置窗口 · 记忆与世界书 + 状态页入口", detail: "全局/角色世界书条目与 RAG 配置移入设置；状态页保留本局已激活条目摘要"),
        FeatureRelocation(id: "extensions", legacyTabId: "extensions", legacyLabel: "扩展脚本", newHome: "设置窗口 · 扩展与数据", detail: "正则、快捷指令、STScript 扩展统一收进设置页管理；快捷指令入口留在输入框 + 菜单"),
        FeatureRelocation(id: "diagnostics", legacyTabId: "diagnostics", legacyLabel: "请求诊断", newHome: "设置窗口 · 扩展与数据", detail: "诊断日志与连接状态并入设置的扩展与数据分组，或 ⌘K 搜索直达"),
        FeatureRelocation(id: "appearance", legacyTabId: "appearance", legacyLabel: "外观主题", newHome: "设置窗口 · 外观 + 显示菜单", detail: "主题、阅读字号、字体风格放进外观页；切换深浅色也可从原生「显示」菜单直接切换"),
        FeatureRelocation(id: "data", legacyTabId: "data", legacyLabel: "数据备份", newHome: "设置窗口 · 扩展与数据 + 酒馆菜单", detail: "备份、在访达打开数据目录、重载磁盘数据放到原生菜单和设置中")
    ]
}
