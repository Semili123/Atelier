# Atelier Native（方案 B 原生 macOS 版）

这是 Atelier 的**纯 AppKit / SwiftUI 原生主界面**，不含 WKWebView、不使用 Tauri 网页壳，当前已接管统一发布流程（默认发布目标 `native`）：使用本机配置的模型接口流式生成，并把消息原子写回当前会话分片。

- 版本号唯一来源：`native-macos/VERSION`（`scripts/iterate_release.py` 自动升版并写入 Info.plist）。
- 对外产物：外层 `Atelier.app`、`Atelier-<version>-macos-arm64.zip`、`README.md`、`SHA256SUMS`。
- 旧 Tauri v0.7.0 源码保留，可用 `python3 scripts/iterate_release.py --target tauri` 走遗留打包链路。

## 设计目标

1. **功能整合（对齐 DeepSeek Harness 页面层级，吸收 SillyTavern / dsh-tavern 的核心对话体验）**
   - 左栏：`游玩 / 卡片` 分段、「浏览人物卡」入口、按角色分组的游玩历史（标题 / 末条预览 / 条数，右键可打开会话、查看本局设置、导出角色卡）、原生侧栏搜索、底部「设置 / 用户人格」栏。
   - 中栏：工具栏角色标题与「消息数 · 生成状态 / 归档状态」副标题 + 查找 / 专注模式 / `…` 菜单；下划线 `对话 / 画廊` 两个页签。对话页为正文 + **原生输入区**：材质圆角卡片、随内容动态增高的多行草稿（最多 6 行后内部滚动）、`+` 快捷短语/快捷指令菜单（来自 `library.json`）、当前模型下拉菜单、思考等级菜单（关闭 / 低 / 中 / 高）、流式 / 非流式切换、发送/停止按钮、生成状态文案（如「正在回复…（流式 · 思考 中）」）；底部状态条 `原生对话 · 会话分片随消息更新`。
   - 右栏（原生 Inspector）：`酒馆状态`（档案卡、磁盘 MVU 变量、**上一轮提示词摘要：送入消息数 / 系统提示词字数 / 命中世界书词条 / 上下文裁剪**、世界书摘要）与 `本局设置`（来自存档的会话、预设、记录模型、全局激活模型、写回状态）；点击「人物卡」出现人物卡详情（立绘、描述/性格/场景/创作者说明、开场白；空会话可直接「用此开场白开始」）。
   - 独立原生设置窗口（`⌘,`）5 个页签：模型与 API（真实读写当前接口信息，**可填写并保存样品专属 API Key**）、提示词、记忆与世界书、外观、数据。
2. **真实对话链路**
   - **流式与非流式**：输入区可随时切换「流式 / 非流式」（偏好保存在本机 UserDefaults）。流式走 SSE 逐字追加；非流式等待完整回复后一次性写入，等待期间可停止并保留已发送的用户消息。OpenAI 兼容 `/chat/completions`（stream true/false）已真机联调；Ollama `/api/chat` 与 Anthropic `/messages` 已补流式/非流式请求体与完整 JSON 解析（仅自检覆盖，尚未真机联调）。
   - **模型选择**：输入区模型菜单列出 `meta.json` 中当前所有已配置模型；切换只改当前会话的 `modelId` 并原子写回该会话分片，同时按模型匹配对应 provider 的 Base URL / 协议 / API Key；不改写全局 `activeModel`。
   - **思考等级**：关闭 / 低 / 中 / 高（`ThinkingLevel`），偏好保存在本机 UserDefaults；生成时按 provider 协议映射：OpenAI 兼容 `reasoning_effort`（或 `thinking:{type:enabled}`）、Anthropic `thinking.budget_tokens`（并保证 `max_tokens >= budget + 1024`）、Ollama `think`。开启思考时 OpenAI 兼容请求省略 `temperature` / `top_p` 以兼容推理模型，右栏「上一轮提示词」显示本轮传输方式与思考等级。
   - **提示词组装**（`ChatEngine.swift` 的 `PromptBuilder`）：预设系统提示词 + 角色卡描述/性格/场景 + 玩家人格 + 预设/角色内嵌世界书（关键词命中或常驻；常驻优先，按上下文预算 35%、上限 6000 字装填）+ 作者注 + 本轮快捷指令提示 + 最近历史（近似字符预算裁剪）；支持 `{{char}}` / `{{user}}` / `<BOT>` / `<USER>` 等基础宏。
   - **消息与存档**：发送时先追加用户消息并原子写回 `sessions/<角色>.json` 的 `current.messages`，随后流式或等完整回复后追加；切换模型时只写回该会话的 `current.modelId`；保留未知消息字段（如 MVU、图片等）。归档会话只读。写入前不触碰人物卡、预设、`media/` 与正式版钥匙串。
   - **SillyTavern 式消息操作**：复制最后一条回复；重新生成最后一条角色回复（旧版本保留为 `alternatives`，与 Tauri 数据模型一致）；`‹ n/m ›` 切换版本并写回 `alternativeIndex`；`⌘.` 停止生成并保留已生成部分；空会话「载入默认开场白」；人物卡 9 条开场白可「用此开场白开始」。
3. **真原生控件**
   - `NavigationSplitView` + 原生 `NSToolbar` + `.inspector` 系统右栏。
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
- `ATELIER_API_KEY=...`：优先于钥匙串的 API Key（仅用于本机联调或自建网关）。
- 模型接口来自副本 `shards/meta.json` 的 `providers[].baseUrl` / `protocol` / `models` 与会话 `modelId`。

## 当前样品边界（重要）

- **数据写入范围**：只写当前进行中会话文件的 `current.messages` / `current.updatedAt` / `current.title`，以及用户切换模型时的 `current.modelId`（原子写入并保留未知字段）；归档会话、人物卡 JSON、`library.json`、`meta.json` 与 `media/` 保持只读。真机验证均在 `/tmp` 数据副本上完成，真实用户数据目录 11 个文件测试前后 SHA-256 全量一致。
- **API Key 隔离**：设置页保存到样品专属钥匙串 `service=com.atelier.native-sample`（account=`provider:<id>`），或读取 `ATELIER_API_KEY`；**不读取、不修改**正式版 Atelier 的 `com.atelier.mac` 钥匙串条目。最终合并时由 Rust 侧统一钥匙串。本轮端到端验证使用 `ATELIER_API_KEY`，设置页钥匙串保存按钮未在测试中实际写入。
- **已实现 vs 未桥接**：
  - 已实现：三栏原生界面、真实流式/非流式对话（OpenAI 兼容，两种模式均已联调）、输入区模型选择（仅当前会话写回）、思考等级（关闭/低/中/高）、停止/重新生成/多版本切换/复制、开场白载入、世界书关键词触发与预算裁剪、作者注、基础宏、会话原子写回、上一轮提示词摘要、快捷短语/快捷指令（`direct` / `fill` / `rewrite` 且非 `script` 模式）、原生设置/查找/骰子/命令面板/画廊、亮暗外观与专注模式。
  - 尚未从 Tauri 版移植（下一步经引擎桥接层复用 `atelier-core` / Rust）：MVU 后台结算与事件回执、剧情罗盘/故事导演/AI 检定骰子联动、候选分支重写、记忆簿/RAG、改卡与体检、TTS/AI 配图写回、STScript 指令、正则脚本、多会话新建/分支管理、完整 `save_shard` 并发锁与外部 mtime 冲突检测。
- **没有假控件**：不在样品里放只改状态无消费方的开关或「下一阶段接入」提示按钮；未移植能力不提供入口。`script` 模式快捷指令不会出现在 `+` 菜单中。

## 快捷键

| 快捷键 | 作用 |
|---|---|
| `⌘↵` | 发送草稿并请求模型回复（`⇧↵` 在输入框内换行） |
| `⌘.` | 停止生成（保留已生成内容） |
| `⌘1` / `⌘2` | 右栏「酒馆状态」/「本局设置」 |
| `⌘3` | 中栏「画廊」 |
| `⌘K` | 原生快速命令与跳转面板（支持中文 IME 保护、方向键、回车、Esc） |
| `⌘,` | 打开独立原生设置窗口 |
| `⌘N` / `⌥⌘E` / `⌘O` | 打开人物卡库 / 导出当前人物卡 JSON / 用 `NSOpenPanel` 预览外部角色卡 JSON |
| `⌘D` | 命运骰子检定窗口 |
| `⌥⌘T` | 深色外观（其他外观切换在原生「显示」菜单） |
| `⌘⌥V` | 显示 / 隐藏右侧栏 |
| `⌥⌘F` | 在正文中查找（工具栏放大镜同功能） |
| `⇧⌘F` | 专注阅读模式 |
| `⌥⌘R` | 重新读取磁盘分片 |
