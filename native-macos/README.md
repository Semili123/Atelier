# Atelier Native（方案 B 原生 macOS 版）

这是 Atelier 的**纯 AppKit / SwiftUI 原生主界面**，不含 WKWebView、不使用 Tauri 网页壳，当前已接管统一发布流程（默认发布目标 `native`）：使用本机配置的模型接口流式生成，并把消息原子写回当前会话分片。

- 版本号唯一来源：`native-macos/VERSION`（`scripts/iterate_release.py` 自动升版并写入 Info.plist）。
- 对外产物：外层 `Atelier.app`、`Atelier-<version>-macos-arm64.zip`、`README.md`、`SHA256SUMS`。
- 旧 Tauri v0.7.0 源码保留，可用 `python3 scripts/iterate_release.py --target tauri` 走遗留打包链路。

## 设计目标

1. **功能整合（对齐 DeepSeek Harness 页面层级，吸收 SillyTavern / dsh-tavern 的核心对话体验）**
   - 当前阶段只保留可用的核心对话链路，已隐藏/移除入口：画廊、卡片浏览器/人物卡详情、右侧 Inspector、骰子与命令面板、工具栏更多菜单、设置窗口的提示词/世界书/外观/数据页签、输入区 `+` 快捷菜单（由 `AppFeatureFlags.swift` 控制）。相关数据层与部分视图源码仍保留，后续可按需恢复。
   - 左栏：按角色分组的游玩历史（标题 / 末条预览 / 条数，右键打开会话）、原生侧栏搜索、底部「设置 / 用户人格」栏。
   - 中栏：窗口标题显示角色名与「消息数 · 生成状态 / 归档状态」副标题，主体为对话正文 + **原生输入区**：材质圆角卡片、随内容动态增高的多行草稿（最多 6 行后内部滚动）、`+` 快捷短语/快捷指令菜单（来自 `library.json`）、当前模型下拉菜单、思考等级菜单（关闭 / 低 / 中 / 高）、流式 / 非流式切换、发送/停止按钮、生成状态文案（如「正在回复…（流式 · 思考 中）」）；底部状态条 `原生对话 · 会话分片随消息更新`。
   - 独立原生设置窗口（`⌘,`）：只保留「模型与 API」页。可管理多个 API 通道（新增/编辑/删除/设为当前；通道名称、协议 OpenAI 兼容 / Anthropic / Ollama、Base URL、API Key），支持「测试连接并获取模型」自动拉取；模型列表支持筛选、A→Z 排序、单个移除、手动添加；通道写回 `meta.json` 的 `providers` 与激活项并保留未知字段。
2. **真实对话链路**
   - **流式与非流式**：输入区可随时切换「流式 / 非流式」（偏好保存在本机 UserDefaults）。流式走 SSE 逐字追加；非流式等待完整回复后一次性写入，等待期间可停止并保留已发送的用户消息。OpenAI 兼容 `/chat/completions`（stream true/false）已真机联调；Ollama `/api/chat` 与 Anthropic `/messages` 已补流式/非流式请求体与完整 JSON 解析（仅自检覆盖，尚未真机联调）。
   - **模型选择**：输入区模型菜单按 API 通道分组，当前通道排在最前、当前会话模型置顶，其余按名称排序；选择其他通道的模型时会先切换当前通道，再把模型写入当前会话的 `modelId` 并原子写回该会话分片；同名模型优先匹配当前通道。
   - **思考等级**：关闭 / 低 / 中 / 高（`ThinkingLevel`），偏好保存在本机 UserDefaults；生成时按 provider 协议映射：OpenAI 兼容 `reasoning_effort`（或 `thinking:{type:enabled}`）、Anthropic `thinking.budget_tokens`（并保证 `max_tokens >= budget + 1024`）、Ollama `think`。开启思考时 OpenAI 兼容请求省略 `temperature` / `top_p` 以兼容推理模型，右栏「上一轮提示词」显示本轮传输方式与思考等级。
   - **提示词组装**（`ChatEngine.swift` 的 `PromptBuilder`）：预设系统提示词 + 角色卡描述/性格/场景 + 玩家人格 + 预设/角色内嵌世界书（关键词命中或常驻；常驻优先，按上下文预算 35%、上限 6000 字装填）+ 作者注 + 本轮快捷指令提示 + 最近历史（近似字符预算裁剪）；支持 `{{char}}` / `{{user}}` / `<BOT>` / `<USER>` 等基础宏。
   - **消息与存档**：发送时先追加用户消息并原子写回 `sessions/<角色>.json` 的 `current.messages`，随后流式或等完整回复后追加；切换模型时只写回该会话的 `current.modelId`；保留未知消息字段（如 MVU、图片等）。归档会话只读。写入前不触碰人物卡、预设、`media/` 与正式版钥匙串。
   - **SillyTavern 式消息操作**：复制最后一条回复；重新生成最后一条角色回复（旧版本保留为 `alternatives`，与 Tauri 数据模型一致）；`‹ n/m ›` 切换版本并写回 `alternativeIndex`；`⌘.` 停止生成并保留已生成部分；空会话「载入默认开场白」；人物卡 9 条开场白可「用此开场白开始」。
3. **真原生控件**
   - `NavigationSplitView` 原生侧边栏 + 原生窗口标题/副标题。
   - 正文使用 AppKit `NSScrollView` + `NSTextView`：宋体衬线排版、跨段落原生选择、内联 `⌘F` 查找栏、系统右键菜单，并在新消息/切换版本/流式生成时自动滚动到底部。
   - 原生菜单栏（中文「文件 / 编辑 / 显示 / 酒馆 / 窗口」）、`NSOpenPanel` / `NSSavePanel` / `NSAlert`、原生 `Settings` 场景窗口。

## 构建与运行

```bash
# 开发构建（输出 build/AtelierNative.app，bundle id: com.atelier.native-sample）
cd /Users/lew/Documents/Atelier/source/native-macos
./scripts/build_app.sh            # swift build + 22 项自检（数据解析 + 提示词/SSE + 流式/非流式与思考等级请求体/解析检查）+ 组装并签名
open -n build/AtelierNative.app

# 正式迭代发布（升版 → 编译自检 → 签名 → zip 解压复验 → 清理旧版）
cd /Users/lew/Documents/Atelier/source
python3 scripts/iterate_release.py
python3 scripts/check_release_needed.py
open -n ../Atelier.app
```

发布成功后脚本会清理 `native-macos/build/` 开发副本，顶层只保留当前版本；旧 zip 归档到 `archive/`（默认保留最近 1 个回滚包，`--keep-archives 0` 全部清理）。

测试/联调时可设置环境变量：
- `ATELIER_DATA_DIR=/tmp/.../data`：指向一份临时数据副本（`shards/` + `media/`），避免改到真实存档；
- `ATELIER_API_KEY=...`：优先于本地 Key 文件的 API Key（仅用于本机联调或自建网关）。
- 模型接口来自副本 `shards/meta.json` 的 `providers[].baseUrl` / `protocol` / `models` 与会话 `modelId`。

## 当前样品边界（重要）

- **数据写入范围**：会话只写当前进行中会话文件的 `current.messages` / `current.updatedAt` / `current.title` / `current.modelId`（原子写入并保留未知字段）；归档会话、人物卡 JSON、`library.json` 与 `media/` 保持只读；新增/编辑/删除 API 通道时会原子更新 `meta.json` 的 `providers` 与 `settings.activeProviderId / activeModel`（保留其他未知字段）。真机验证均在 `/tmp` 数据副本上完成。
- **API Key 存储**：原生版优先读取环境变量 `ATELIER_API_KEY`，其次读取数据目录的 `native-api-keys.json`（键 `provider:<通道ID>`，权限 `0600`，不写入 `shards/`）。启动、展示模型列表、保存通道与发消息都不再访问系统钥匙串，因此 ad-hoc 签名每次更新后不会因旧钥匙串条目反复弹出授权框；只有用户主动点击「读取旧版 Key」时，才会按需访问系统钥匙串一次并把 Key 复制进本地文件。旧版钥匙串条目保留不删。
- **已实现 vs 未桥接**：
  - 已实现（当前入口）：原生左侧历史 + 对话阅读区 + 输入区，真实流式/非流式对话（OpenAI 兼容，均已联调）、多 API 通道管理（新增/编辑/删除/切换/测试并获取模型，写回 `meta.json`）、输入区按通道分组的模型选择（仅当前会话写回）、思考等级（关闭/低/中/高）、停止/重新生成/多版本切换/复制、开场白载入、作者注、基础宏、会话原子写回、设置窗口模型列表筛选/排序/增删、本地 0600 Key 文件。世界书触发、提示词摘要、画廊、骰子、命令面板、快捷菜单、专注模式等代码保留但入口已通过 `AppFeatureFlags` 隐藏。
  - 尚未从 Tauri 版移植（下一步经引擎桥接层复用 `atelier-core` / Rust）：MVU 后台结算与事件回执、剧情罗盘/故事导演/AI 检定骰子联动、候选分支重写、记忆簿/RAG、改卡与体检、TTS/AI 配图写回、STScript 指令、正则脚本、多会话新建/分支管理、完整 `save_shard` 并发锁与外部 mtime 冲突检测。
- **没有假控件**：不在样品里放只改状态无消费方的开关或「下一阶段接入」提示按钮；未移植能力不提供入口。`script` 模式快捷指令不会出现在 `+` 菜单中。

## 快捷键

当前精简界面保留：

| 快捷键 | 作用 |
|---|---|
| `⌘↵` | 发送草稿并请求模型回复（`⇧↵` 在输入框内换行） |
| `⌘.` | 停止生成（保留已生成内容） |
| `⌘,` | 打开设置窗口（模型与 API Key） |
