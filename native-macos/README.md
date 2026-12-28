# Atelier Native（方案 B 原生 macOS 样品）

这是 Atelier 的**纯 AppKit / SwiftUI 原生主界面样品**，不含 WKWebView、不使用 Tauri 网页壳，也不属于 Tauri 运行时打包指纹范围。

## 设计目标

1. **功能整合（对齐 DeepSeek Harness 页面层级）**
   - 左栏：`游玩 / 卡片` 分段、新开游玩入口、按角色分组的游玩历史、原生侧栏搜索、底部「设置 / 用户人格」栏。
   - 中栏：工具栏角色标题与副标题 + 少量图标按钮 + `…` 菜单；下划线 `对话 / 画廊` 两个页签；底部「生成候选项 / 重新生成正文 / 更多」+ 圆角输入框（内嵌快捷指令 `+`、本局开关菜单、前台模型下拉、圆形发送按钮）。
   - 右栏（原生 Inspector）：仅保留 `酒馆状态` 与 `本局设置` 两个当前局上下文页；点击「人物卡」按需出现带 `< 返回` 的卡片详情页（立绘 + 开始游玩 + 基本信息 + 开场白）。
   - 独立原生设置窗口（`⌘,`）：模型与 API、生成、提示词、记忆与世界书（真实展示 117 条内嵌词条）、外观、语音与配图、扩展与数据、功能整合对照（原生 `Table`）。
2. **真原生控件**
   - `NavigationSplitView` + 原生 `NSToolbar` + `.inspector` 系统右栏。
   - 正文使用 AppKit `NSScrollView` + `NSTextView`：宋体衬线排版、跨段落原生选择、内联 `⌘F` 查找栏，以及系统右键菜单（词典查询、翻译、字体、拼写、服务）。
   - 原生菜单栏（中文「文件 / 编辑 / 显示 / 酒馆 / 窗口」）、`NSOpenPanel` 导入预览、`NSSavePanel` 导出副本、原生 `Settings` 场景窗口。

## 构建与运行

```bash
cd /Users/lew/Documents/Atelier/source/native-macos
./scripts/build_app.sh            # swift build + 10 项只读自检 + 组装并签名 build/AtelierNative.app
open -n build/AtelierNative.app   # 独立 bundle id: com.atelier.native-sample
```

## 当前样品边界（重要）

- **严格只读用户数据**：从 `~/Library/Application Support/com.atelier.mac/shards` 与 `media/` 读取真实角色卡、头像立绘、会话正文、世界书、预设和模型列表；绝不执行 `save_shard` / `delete_shard`，不触碰钥匙串。已通过前后全部分片 SHA-256 对比验证零修改。
- **输入框发送为本地内存预览**：为在视觉上呈现多轮排版，输入文字会追加到内存预览流（界面标注「本地预览」），退出样品即消失，不触发付费 API，也不写回存档。
- **尚未接入推理/写回引擎桥**：MVU 后台结算、提示词组装（`atelier-core` TS 逻辑）、Rust `chat_stream` 流式生成、记忆与世界书提示词注入，需要在样品方向确认后通过下一阶段的桥接方案接入（推荐：原生壳 + 本地回环 Rust 桥服务或复用既有 Rust 二进制 sidecar，复用 `atelier-core` 提示词组装结果；钥匙串继续走 Rust 侧读取，不让 Swift 侧接触明文密钥）。

## 快捷键

| 快捷键 | 作用 |
|---|---|
| `⌘1` / `⌘2` | 右栏「酒馆状态」/「本局设置」 |
| `⌘3` | 中栏「画廊」 |
| `⌘K` | 原生快速命令与跳转面板（支持中文 IME 保护、方向键、回车、Esc） |
| `⌘,` | 打开独立原生设置窗口 |
| `⌘,` 菜单外左栏按钮 | 左下角「设置」同样打开原生设置窗口 |
| `⌘N` / `⌘O` | 选择人物卡新开游玩 / 用 `NSOpenPanel` 预览外部角色卡 JSON |
| `⌘D` | 命运骰子检定窗口 |
| `⌥⌘T` | 深色外观（其他外观切换在原生「显示」菜单） |
| `⌘⌥V` | 显示 / 隐藏右侧栏 |
