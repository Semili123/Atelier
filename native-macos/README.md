# Atelier Native（方案 B 原生 macOS 版）

> **项目定位：开源（MIT，见仓库根 `LICENSE`）、仅支持 macOS（不跨平台）、永久免费（无付费档）。**
> 从源码构建：`cd source/native-macos && swift build -c release`（macOS 14+，Apple Silicon，无第三方 Swift 依赖），或用 `./scripts/build_app.sh` 生成 `build/AtelierNative.app`。

这是 Atelier 的**纯 AppKit / SwiftUI 原生主界面**，不含 WKWebView、不使用 Tauri 网页壳，当前已接管统一发布流程（默认发布目标 `native`）：使用本机配置的模型接口流式生成，并把消息原子写回当前会话分片。

- 版本号唯一来源：`native-macos/VERSION`（`scripts/iterate_release.py` 自动升版并写入 Info.plist）。
- 对外产物：外层 `Atelier.app`、`Atelier-<version>-macos-arm64.zip`、`README.md`、`SHA256SUMS`。
- 旧 Tauri v0.7.0 源码保留，可用 `python3 scripts/iterate_release.py --target tauri` 走遗留打包链路。

## 设计目标

1. **功能整合（对齐 DeepSeek Harness 页面层级，吸收 SillyTavern / dsh-tavern 的核心对话体验）**
   - 已恢复此前隐藏的全部原生功能并保留 v0.8.4 的 API 通道分栏表单、v0.8.5 的逐模型显示开关与无排序模型列表：人物卡详情、右侧 Inspector（酒馆状态 / 本局设置）、命运骰子、命令面板、输入区 `+` 快捷短语/快捷指令菜单、设置窗口的提示词/记忆与世界书/外观/数据页签、酒馆菜单与外部人物卡 JSON 只读预览。
   - 左栏（v0.8.6 整合）：不再有「游玩 / 卡片」分段，改为统一的「人物卡 + 其游玩会话」分组列表——每张卡一行头像、卡名、「N 个游玩 · M 条世界书」与折叠指示，点按打开右栏人物卡详情（开场白/世界书/人物设定），右键打开详情、最近游玩、导出角色卡；其下缩进列出属于该卡的会话（标题 / 末条预览 / 条数，右键打开会话、本局设置、导出）；无会话时显示「暂无游玩记录」提示；原生侧栏搜索同时匹配卡名/标签/描述和会话标题/预览；底部保留「设置 / 用户人格」栏。
   - 中栏：下划线式「对话 / 画廊」双页签与右上「人物卡」入口；对话页为正文 + **原生输入区**：材质圆角卡片、动态增高草稿、`+` 快捷菜单、当前模型下拉菜单（仅显示已勾选“显示”的模型，保持通道原始顺序）、思考等级菜单（关闭 / 低 / 中 / 高）、流式 / 非流式切换、发送/停止按钮；**画廊（v0.8.6）是 API AI 绘画工作台**：可直接输入画面提示词或留空自动取当前会话最新剧情，由聊天模型规划画面提示词（失败回退清洗后的正文），调用所选生图模型（默认优先 `GPT-Image-*` / `flux` 等生图模型，也可选任意通道模型）的 OpenAI 兼容 `/images/generations` 生成图片，兼容 `b64_json` 与 `url` 返回；顶部可切模型/尺寸（1024x1024、1024x1792、1792x1024、1024x768、768x1024、auto）/画质、展开「画风与反向词」、开关「每轮自动配图」，绘制中可停止；图片保存到数据目录 `media/`，作为 `excludeFromContext` 的独立配图消息追加到当前会话（不进入模型上下文）；网格只聚合当前会话由 API 生成的配图（最新在前），支持预览大图与提示词、「在访达中显示」、「导出原图…」、复制提示词与「用原提示词重绘并替换」；工具栏提供查找、命令面板、右侧栏开关与「更多」菜单（数据目录、重载、卡片详情、导出、骰子、命令面板、主题、宋体、专注阅读）。
   - 右栏 Inspector：「酒馆状态」（当前档案、MVU 剧情状态、世界书折叠列表、上一轮提示词摘要）与「本局设置」（存档模型/本轮会话模型/API 通道、阅读外观、设置入口）；打开人物卡详情后显示头像、立绘、标签、创建者备注、全部开场白（可用指定开场白开始）与该卡世界书。
   - 独立原生设置窗口（`⌘,`）：`TabView` 五个原生页签——「模型与 API」「提示词」「记忆与世界书」「外观」「数据」。「模型与 API」采用左侧 236pt 通道列表 + 右侧编辑区分栏布局；模型列表支持筛选、逐模型「显示」复选框（`hiddenModels` 写回 `meta.json`）、「全部显示」、单个移除、手动添加与测试连接拉取，**不做排序、保持 API 返回/用户维护顺序**；通道写回 `meta.json` 的 `providers` 与激活项并保留未知字段。
2. **真实对话链路**
   - **流式与非流式**：输入区可随时切换「流式 / 非流式」（偏好保存在本机 UserDefaults）。流式走 SSE 逐字追加；非流式等待完整回复后一次性写入，等待期间可停止并保留已发送的用户消息。OpenAI 兼容 `/chat/completions`（stream true/false）已真机联调；Ollama `/api/chat` 与 Anthropic `/messages` 已补流式/非流式请求体与完整 JSON 解析（仅自检覆盖，尚未真机联调）。
   - **模型选择与显示开关**：输入区模型菜单按 API 通道分组，当前通道排在最前；**仅列出已勾选「显示」的模型，并保持通道原始顺序（不排序）**；如果当前会话正在使用后来被隐藏的模型，会保留它并标注「（已隐藏）」。选择其他通道的模型时会先静默切换当前通道，再把模型写入当前会话的 `modelId` 并原子写回该会话分片；同名模型优先匹配当前通道。**换模型为无感操作**：不弹出「当前会话模型已切换为…」或「当前 API 通道已切换为…」提示，同时清除旧横幅，只更新输入区模型胶囊和菜单勾选。
   - **思考等级**：关闭 / 低 / 中 / 高（`ThinkingLevel`），偏好保存在本机 UserDefaults；生成时按 provider 协议映射：OpenAI 兼容 `reasoning_effort`（或 `thinking:{type:enabled}`）、Anthropic `thinking.budget_tokens`（并保证 `max_tokens >= budget + 1024`）、Ollama `think`。开启思考时 OpenAI 兼容请求省略 `temperature` / `top_p` 以兼容推理模型，右栏「上一轮提示词」显示本轮传输方式与思考等级。
   - **提示词组装**（`ChatEngine.swift` 的 `PromptBuilder`）：预设系统提示词 + 角色卡描述/性格/场景 + 玩家人格 + 预设/角色内嵌世界书（关键词命中或常驻；常驻优先，按上下文预算 35%、上限 6000 字装填）+ 作者注 + 快捷指令的 `[本轮指令]` + 最近历史（近似字符预算裁剪）；支持 `{{char}}` / `{{user}}` / `<BOT>` / `<USER>` 等基础宏。
   - **消息与存档**：发送时先追加用户消息并原子写回 `sessions/<角色>.json` 的 `current.messages`，随后流式或等完整回复后追加；切换模型时只写回该会话的 `current.modelId`；保留未知消息字段（如 MVU、图片等）。AI 配图消息持久化 `images: ["media://…"]`、`imageMeta`（prompt/model/size/negativePrompt/caption）与 `excludeFromContext: true`，`PromptBuilder`、重新生成、多版本切换与「最后一条角色回复」判断都会跳过配图消息；配图在对话正文中以「AI 绘画」独立展示消息显示并标注不进入模型上下文。**开场白/回复中的控制标签（v0.8.7）**：`<UpdateVariable>`、`<JSONPatch>`、`<Analysis>`、`<initvar>`、`<status_current_variables>`、`<StatusPlaceHolderImpl/>`、`<think>` 等运行时块只在显示、流式输出、复制、侧栏预览、人物卡开场白预览和发送给模型的上下文中由 `MessageTextSanitizer` 清理，并统一处理 CRLF 与多余空行；磁盘里的消息原文保持不变。归档会话只读。
   - **SillyTavern 式消息操作**：复制最后一条回复；重新生成最后一条角色回复（旧版本保留为 `alternatives`，与 Tauri 数据模型一致）；`‹ n/m ›` 切换版本并写回 `alternativeIndex`；`⌘.` 停止生成并保留已生成部分；空会话「载入默认开场白」；人物卡 9 条开场白可「用此开场白开始」。
3. **真原生控件**
   - `NavigationSplitView` 原生侧边栏 + 原生窗口标题/副标题。
   - 正文使用 AppKit `NSScrollView` + `NSTextView`：宋体衬线排版、跨段落原生选择、内联 `⌘F` 查找栏、系统右键菜单，并在新消息/切换版本/流式生成时自动滚动到底部。
   - 原生菜单栏（中文「文件 / 编辑 / 显示 / 酒馆 / 窗口」）、`NSOpenPanel` / `NSSavePanel` / `NSAlert`、原生 `Settings` 场景窗口。

## 构建与运行

```bash
# 开发构建（输出 build/AtelierNative.app，bundle id: com.atelier.native-sample）
cd /Users/lew/Documents/Atelier/source/native-macos
./scripts/build_app.sh            # swift build + 37 项自检（数据解析 + 提示词/SSE + 请求体/解析 + 模型显示开关与快捷指令 + 生图端点/请求体/响应解析/魔数/画面规划/配图排除上下文/静默换模型 + 开场白控制标签清理）+ 组装并签名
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

- **数据写入范围**：会话只写当前进行中会话文件的 `current.messages` / `current.updatedAt` / `current.title` / `current.modelId`（原子写入并保留未知字段）；人物卡 JSON、`library.json` 与原有 `media/` 人物卡图片保持只读；**AI 绘画会在 `media/` 新增 `AtelierNative` 生成的图片文件**（重绘替换只更新对应配图消息引用，不删除旧文件）；新增/编辑/删除 API 通道或切换模型「显示」时原子更新 `meta.json` 的 `providers`（含 `hiddenModels`，为空时删除该键）与 `settings.activeProviderId / activeModel`（保留其他未知字段）。同步到旧 Tauri 版时，`ChatMessage.images` 字段与 `media://<filename>` 引用保持兼容。真机验证均在 `/tmp` 数据副本上完成。
- **API Key 存储**：原生版优先读取环境变量 `ATELIER_API_KEY`，其次读取数据目录的 `native-api-keys.json`（键 `provider:<通道ID>`，权限 `0600`，不写入 `shards/`）。启动、设置页状态、保存通道、测试连接与发消息全程不访问系统钥匙串；旧版钥匙串导入按钮及 `NativeKeychain` / `importLegacyAPIKey` 代码已删除，避免 ad-hoc 签名变更后弹出授权框。
- **已实现 vs 未桥接**：
  - 已实现（当前入口）：三栏原生界面（人物卡+游玩会话统一侧栏、对话/画廊中栏、酒馆状态/本局设置/人物卡详情右栏）、真实流式/非流式对话（OpenAI 兼容，均已联调）、多 API 通道管理（左列右编辑，新增/编辑/删除/切换/测试并获取模型，写回 `meta.json`）、逐模型显示开关（`hiddenModels`，对话框模型菜单过滤且保留原始顺序，无排序）、无感换模型（不弹切换提示）、思考等级（关闭/低/中/高）、停止/重新生成/多版本切换/复制、默认与指定开场白（展示/复制/上下文均过滤 MVU 控制标签与状态占位符）、命令面板（⌘K）、命运骰子（⌘D）、快捷短语/快捷指令、**API AI 绘画与当前会话配图画廊**（提示词/剧情规划、模型/尺寸/画质/画风/反向词、每轮自动配图、停止绘制、预览与导出原图、复制提示词、原提示词重绘替换、本地 `media/` 保存与排除模型上下文）、人物卡详情与导出 JSON、预设/角色世界书浏览、外观设置、数据设置、外部人物卡 JSON 只读预览、本地 0600 Key 文件。
  - 尚未从 Tauri 版移植（下一步经引擎桥接层复用 `atelier-core` / Rust）：MVU 后台结算与事件回执、剧情罗盘/故事导演/AI 检定骰子联动、候选分支重写、记忆簿/RAG、改卡与体检、TTS 角色配音、STScript 指令、正则脚本、多会话新建/分支管理、完整 `save_shard` 并发锁与外部 mtime 冲突检测。
- **没有假控件**：不在样品里放只改状态无消费方的开关或「下一阶段接入」提示按钮；未移植能力不提供入口。

## 快捷键

当前快捷键：

| 快捷键 | 作用 |
|---|---|
| `⌘↵` | 发送草稿并请求模型回复（`⇧↵` 在输入框内换行） |
| `⌘.` | 停止生成（保留已生成内容） |
| `⌘,` | 打开设置窗口（模型与 API / 提示词 / 世界书 / 外观 / 数据） |
| `⌘K` | 命令面板与快速跳转 |
| `⌘D` | 命运骰子检定 |
| `⌘1` / `⌘2` / `⌘3` | 酒馆状态 / 本局设置 / 画廊 |
| `⌘N` / `⌘O` | 选择人物卡新开游玩 / 预览外部人物卡 JSON |
| `⌥⌘F` | 在对话正文中查找 |
| `⌥⌘R` | 重新读取磁盘分片 |
| `⌥⌘V` | 显示/隐藏右侧栏 |
| `⌃⌘F` | 专注阅读模式 |
