# 方案 B 第一步：参考 DeepSeek Harness 的功能整合与原生信息架构

## 一、为什么原来的三栏会显得「繁杂无序」

Atelier 原界面把 **14 个右栏页签**（`status, library, play, story, gallery, cardlab, api, generation, prompts, memory, extensions, diagnostics, appearance, data`）全部平铺在一个右栏里，同时左栏有分段与多组管理按钮、顶栏与输入框又各有十几个图标。

DSH 的整洁不是因为它功能少，而是因为它严格执行了三条**按生命周期分层**的规则：

1. **全局配置不进右栏**：模型/API、采样参数、外观、插件、语音、备份等「跨所有局共享的配置」，统一放进独立设置窗口（DSH 是左下角头像弹出的左侧图标导航大窗口；在 macOS 上对应**系统标准 `Settings` 窗口 `⌘,`**，左侧/顶部图标分类 + 右侧分组表单）。
2. **右栏只放「这一局」的上下文**：状态卡（MVU 变量、剧情时间地点）和「本局设置」（预设、候选数量、舞台、前后台模型、本局功能开关）。人物卡详情按需以带 `< 返回` 的详情页临时占用右栏，而不是长期霸占一个常驻页签。
3. **中栏只做阅读与行动**：内容区只保留 `对话 / 画廊` 两个同级页签；顶栏只留角色名、少量高频图标和 `…` 溢出菜单；输入区收拢成单一输入框，模型选择与权限/自动结算开关内嵌输入框底部。

## 二、原 14 个右栏页签的完整去向映射

| 原右栏页签 | 整合后位置（当前样品实况） | 说明 |
|---|---|---|
| 酒馆状态 `status` | **右栏 · 酒馆状态** | 默认上下文页：档案卡、磁盘 MVU 变量、世界书摘要（前 8 条 + 跳转全部） |
| 本局设置 `play` | **右栏 · 本局设置** | 只读展示来自存档的会话信息、预设（默认温度/系统提示词字数/作者注）、存档记录模型与全局激活模型 |
| 剧情工坊 `story` | 右栏「酒馆状态」世界书摘要 | 世界书摘要可查看；罗盘/导演/检定动作待引擎桥接后再接入 |
| 人物卡库 `library` | 左栏「卡片」分段 + 右栏卡片详情页 | 立绘、打开会话、角色描述/性格/场景/创作者说明、开场白文本、导出 JSON、查看世界书 |
| 画廊与配图 `gallery` | 中栏「画廊」页签 | 只读展示角色立绘/头像，支持大图预览与导出 PNG；配图/TTS 设置待引擎桥接后再开放 |
| 改卡与体检 `cardlab` | 待引擎桥接（样品暂不提供入口） | 需要写回安全层与模型调用；已删除只弹提示的假入口 |
| 模型与 API `api` | 设置窗口「模型与 API」（只读） | 展示 provider、全局激活模型与已配置模型列表；无引擎时不提供无效的切换操作 |
| 生成参数 `generation` | 待引擎桥接（样品不提供无效参数页） | 需要推理链路消费参数；已删除无效果的滑杆开关 |
| 提示词预设 `prompts` | 设置窗口「提示词」（只读浏览）+ 右栏本局设置 | 设置页可切换查看不同预设内容；会话实际预设从会话存档读取后显示在本局设置 |
| 记忆与世界书 `memory` | 设置窗口「记忆与世界书」+ 状态页摘要 | 117 条内嵌词条可筛选浏览；状态页保留摘要与「查看全部」跳转 |
| 扩展脚本 `extensions` | 待引擎桥接 | 快捷指令填充随输入框一并删除；正则/STScript 编辑待桥接 |
| 请求诊断 `diagnostics` | 左栏读取错误提示 + 设置窗口「数据」（只读重载） | 读取失败会在左栏提示；请求日志待引擎桥接 |
| 外观主题 `appearance` | 设置窗口「外观」+ 原生「显示」菜单 | 字号、宋体衬线与浅/深色外观真实生效 |
| 数据备份 `data` | 设置窗口「数据」+「酒馆」菜单 + 工具栏 `…` | 在访达打开数据目录、重新读取分片；导出人物卡副本 |

> 早期样品曾在设置窗口内放了一张静态「功能整合对照」Table，属于开发说明而非用户功能，二次审计时已删除；本表保留在文档中作为架构记录。

## 三、原生样品使用的真实 AppKit / SwiftUI 组件

| 区域 | 原生实现 | 不再有套壳感的具体表现 |
|---|---|---|
| 三栏框架 | `NavigationSplitView` + `.inspector` + `NSToolbar` | 系统侧栏材质、侧栏折叠按钮、原生工具栏统一样式、右栏 Inspector 原生分隔 |
| 正文阅读 | AppKit `NSScrollView` + `NSTextView` | 宋体原生排版与换行、跨消息原生拖选、系统词典/翻译/字体/服务右键菜单、内联查找栏 |
| 侧栏列表 | `List(selection:)` + `Section` + `DisclosureGroup` + `.searchable` | 系统选中胶囊、原生 disclosure 三角、原生搜索框、原生右键上下文菜单 |
| 表单与开关 | `Form` + `.formStyle(.grouped)` + `Toggle` + `Picker` | 与 macOS 系统「设置」完全一致的分组圆角卡片、原生蓝色 Switch、原生弹出下拉框 |
| 设置窗口 | SwiftUI `Settings` 场景 + `TabView` | 系统自动提供应用菜单 `设置… ⌘,`、独立偏好设置窗口与图标工具栏 |
| 文件与弹窗 | `NSOpenPanel` / `NSSavePanel` / `NSAlert` / `.sheet` | 原生模态暗化、系统打开/保存面板 |

## 四、验证记录

- 工程位置：`source/native-macos/`（Swift Package Manager executable，`swift build -c release`）。
- 构建脚本：`native-macos/scripts/build_app.sh`，自动执行 10 项自检（角色、会话、模型、人格、世界书、`media://` 图片解析、会话预设解析、正文与磁盘消息完全一致、重新读取不修改分片目录）。
- 二次审计（删除本地预览与无用功能）后的真机验证：
  - 主界面已无输入框、发送按钮、本地预览权限菜单与「本地预览 N 条」计数，底部为只读状态条；空会话提示只保留「查看人物卡详情」。
  - 右栏「本局设置」只读显示当前会话、预设（默认温度/系统提示词/作者注）、存档记录模型、全局激活模型与提供方。
  - 卡片详情按钮为「打开会话 / 导出 JSON… / 查看世界书…」，开场白只展示文本；已无预览按钮、改卡与体检、+ 剧本、+ 角色描述。
  - 设置窗口 5 个页签：模型与 API（只读）、提示词、记忆与世界书、外观、数据；已删除「生成」「语音与配图」「功能整合对照」。
- 真机验证：
  - 浅色/深色切换（原生「显示」菜单）与标准菜单栏（修复了重复「显示」菜单和 `⇧⌘D` 被系统折叠成大写 `D` 与 `⌘D` 冲突的问题）。
  - 右栏「酒馆状态 / 本局设置」切换、卡片详情返回式页、`⌘K` 面板（含 Esc 关闭）、原生设置窗口各页签切换与关闭、左栏底部「设置」按钮打开设置窗口。
  - 正文右键弹出的原生系统菜单包含词典「查询“伟”」与「翻译“伟”」。
- 数据安全：测试前后对 `~/Library/Application Support/com.atelier.mac/shards` 下 7 个文件计算 SHA-256 全量对比，**完全一致，零修改**。
- 对现有 Tauri 版本的影响：`native-macos/` 与 `docs/` 均不在 `scripts/iterate_release.py` 的 `RUNTIME_DIRS` / `RUNTIME_FILES` 中，因此 Tauri 源码哈希不变，外层目录仍只保留正式版 `Atelier.app`（v0.7.0）与对应 zip。原生样品独立放在 `source/native-macos/build/AtelierNative.app`（bundle id `com.atelier.native-sample`）。

## 五、下一阶段路线（从样品走向完整可用原生版）

1. **引擎桥接层（核心工作）**：Atelier 的提示词组装（宏替换、世界书注入、作者注深度、MVU 上下文）在 `atelier-core`（TypeScript）中，不能简单丢弃重写。两条可选路线：
   - **路线 B1（推荐）**：保留并裁剪现有 Rust/Tauri 核心为非 GUI 的本地回环 sidecar（仅监听 `127.0.0.1` 随机端口 + 一次性 token），暴露「构造提示词（调用现有 TS 逻辑）」「流式生成 `chat_stream`」「钥匙串读写」「分片原子写 `save_shard`」接口；SwiftUI 原生界面通过 URLSession SSE 订阅流式 token。这样网页层彻底消失，但 4 批沉淀的 TS 业务逻辑 100% 复用。
   - **路线 B2**：把 `atelier-core` 用 esbuild 打包为单文件 JS，通过 `JavaScriptCore` 在 Swift 进程内执行纯逻辑函数，网络与密钥走 Swift/Keychain 或 Rust FFI。无额外进程，但需要为 `JavaScriptCore` 提供少量 Node/browser 垫片。
2. **写回安全与并发保护**：原生写档必须复用 `save_shard` 原子写规则，并在打开时检测外部 mtime 变化，避免与旧版 Tauri 同时写同一角色/会话。
3. **分批把完整功能挂到已整合的原生位点**：候选项、剧情罗盘核对、后台 MVU 结算与 receipts、记忆簿、改卡与体检流式预览、TTS/配图 API 与画廊写入。


## 六、二次审计：删除「本地预览」与功能分类精简

用户指出「本地预览对对话没有用」，并发现大量内容是为样品展示而存在的占位。二次审计按「对只读浏览是否有真实作用」分类处理：

### 保留（按需分类）

| 分类 | 功能 | 状态 |
|---|---|---|
| 阅读核心 | 三栏原生窗口、正文 NSTextView 阅读（宋体/字号）、原生查找 ⌘F、右键词典/翻译、专注阅读模式 | 真实可用 |
| 会话与角色 | 左栏游玩/卡片分段与搜索、按角色分组的会话历史、人物卡详情（立绘、描述/性格/场景/创作者说明、开场白文本、标签）、打开磁盘会话、导出人物卡 JSON、预览外部角色卡 JSON（NSOpenPanel） | 真实可用 |
| 资料浏览 | 右栏酒馆状态（档案卡、真实 MVU 变量、世界书摘要）、设置窗口记忆与世界书（117 条可筛选）、提示词预设只读浏览、模型与 API 只读信息、右栏本局设置（来自存档的会话/预设/模型） | 真实只读展示 |
| 素材 | 中栏画廊（角色立绘/头像大图预览、导出 PNG） | 真实可用 |
| 外观与系统 | 浅色/深色/跟随系统（显示菜单 + 设置）、正文字号、宋体衬线、设置窗口 ⌘,、⌘K 命令面板、⌘D 独立骰子窗口、菜单栏中文菜单与快捷键 | 真实生效 |
| 数据安全 | 仅读取 shards/media、左栏读取错误提示、重新读取磁盘分片、在访达打开数据目录 | 真实可用 |

### 删除（无真实作用或与对话无关）

| 删除项 | 原因 |
|---|---|
| 本地预览权限（PreviewPermission、权限菜单、localMessages、appendLocalMessage、previewGreeting、清空预览） | 对真实对话无意义；不再伪造可发送状态 |
| 输入框整块（TextEditor、草稿、发送按钮、模型下拉、`+` 快捷指令菜单、「更多」草稿菜单） | 无生成引擎时没有消费方，保留就是假控件 |
| QuickCommand 解析与设置页快捷指令列表 | 只服务于输入框填充，随输入框删除 |
| 供示例用的 MVU 变量（localMvuOverrides、载入/清除按钮） | 假数据演示，不来自存档 |
| 右栏内联 d20/d100 | 与独立骰子窗口 ⌘D 重复，保留一个 |
| 设置窗口「功能整合对照」Table 与 FeatureConsolidation.swift | 开发说明文档，不是用户功能；保留在本文档 |
| 设置窗口「生成」「语音与配图」两页（已在前一次审计删除） | 无下游的假参数页 |
| 模型/预设可编辑选择器 | 无推理消费；改为只读展示，本局设置读取会话存档里的真实预设 |
| 左栏「原生样品」标签、「管理」按钮、卡片右键「打开当前会话」、开场白「预览」按钮、「新开游玩」误导入口 | 冗余或误导；「开始游玩」改为如实的「打开会话」，无会话时禁用 |

## 七、恢复对话聊天与对照 SillyTavern / dsh-tavern 的迭代

第六节把原生样品收得过于干净，连输入框与对话入口一并删除；用户明确反馈「删错了，把对话聊天重新加上」。本轮重新梳理了 `source/` 下的 Tauri 正式版（v0.7.0）、原生样品 `native-macos/`，以及本机参考项目 `/Users/lew/SillyTavern`（HEAD `591f1ebe6`，v1.20.0）与 `/Users/lew/.dsh/apps/dsh-tavern`（`dsh-profile-tavern` v3.7.0），把「只读浏览」升级为可真实对话的原生链路。

### 7.1 从参考项目吸收的做法

| 参考点 | 来源 | 本样品落地 |
|---|---|---|
| 回复多版本（swipe） | SillyTavern `alternatives` / `alternativeIndex` | `ChatMessage` 增加 `alternatives` / `alternativeIndex`，`重新生成` 追加版本，`‹ n/m ›` 切换并原子写回；与 Tauri 会话字段兼容 |
| 开场白 | SillyTavern `first_mes` / `alternate_greetings` | 空会话可「载入默认开场白」；人物卡详情的每条开场白在空会话下提供「用此开场白开始」 |
| 世界书关键词触发 | SillyTavern World Info（keys / constant / budget） | `PromptBuilder.triggeredLore` 扫描最近 6 条消息，命中关键词或常驻词条进入系统提示词；常驻优先，按上下文 35%（上限 6000 字）装填，避免 117 条全量撑爆上下文 |
| 宏与作者注 | SillyTavern `{{char}}` / `{{user}}`、`authorNote` | 宏在系统提示词/角色设定/世界书/作者注中展开；修复 `authorNote` 对象解析（之前只读 string 导致显示为空） |
| 上下文透明（「酒馆状态」） | dsh-tavern MVU / 本局状态 | 右栏「酒馆状态」新增「上一轮提示词」卡：模型、送入消息数与系统提示词字数、命中世界书条数与标题、上下文裁剪条数 |
| 快捷指令 | Atelier `library.json` | 恢复 `+` 菜单的真实数据消费：快捷短语插入草稿；`direct` / `fill` / `rewrite` 指令可用；`script` 模式不展示（未移植 STScript，不放假入口） |
| 流式与停止 | Tauri `chat_stream` / DSH 流式 | 原生 `URLSession.bytes` 流式消费 OpenAI 兼容 SSE；停止保留已生成部分；失败时保留草稿/已生成内容并在 Banner 给出原因 |

### 7.2 本轮代码改动

- 新增 `native-macos/Sources/AtelierNative/ChatEngine.swift`：纯逻辑 `PromptBuilder`（宏展开、世界书触发与预算、角色/玩家人格/作者注/历史裁剪），`ChatEngine` 流式客户端（OpenAI 兼容已验证；Ollama `/api/chat`、Anthropic `/messages` 基础适配未真机联调），以及可自检的 SSE 解析函数。
- `Models.swift`：`ChatMessage` 增加多版本字段与版本计算；`SessionItem.key` 稳定键；`QuickPhrase` / `QuickCommand` / `ProviderConfig` / `PromptSummary`；解析 `PresetInfo.worldEntries` 与 `authorNote` 对象。
- `DataStore.swift`：真实对话状态（`draftText / isGenerating / streamingText / promptSummary`）、`sendMessage / regenerateLast / switchAlternative / copyLastAssistant / stopGenerating / seedGreeting / saveAPIKey`；原子写回当前会话 `current` 分片并保留未知消息字段；归档会话只读；`NativeKeychain` 使用独立 service `com.atelier.native-sample`，不触碰正式版 `com.atelier.mac` 钥匙串；自检从 10 项扩到 17 项。
- `MainContentView.swift`：恢复 `ComposerFooter`（消息操作栏 + TextEditor + `+` 快捷菜单 + 发送/停止按钮），空状态恢复「载入默认开场白」，底部状态条改为「原生对话 · 会话分片随消息更新」。
- `NativeReadingView.swift`：渲染流式临时回复与「正在生成…」、消息版本角标；新消息/生成/切换版本/切换会话自动滚动到底部（改用 `scrollToEndOfDocument`）。
- `SettingsPanes.swift`：模型与 API 页增加 API Key SecureField + 保存到样品钥匙串；提示词页展示预设世界书条数；数据页说明会话写回范围。
- `InspectorPanelView.swift`：右栏新增上一轮提示词摘要、开场白快捷开始、会话写入状态。
- `SidebarView.swift`：会话行显示标题 / 末条预览 / 消息数。
- `AtelierNativeApp.swift`：去掉写死的窗口副标题，使「消息数 · 生成状态」副标题生效；重读菜单去掉「（只读）」。
- `scripts/build_app.sh`：自检说明更新，Info.plist 增加 `NSAllowsLocalNetworking` 以便本机模拟接口联调。

### 7.3 真机端到端验证（临时数据副本 + 本地模拟 OpenAI 服务）

- 自检：`SELF-TEST PASSED (17/17)`。
- 启动方式：`ATELIER_DATA_DIR=/tmp/atelier_native_e2e/data ATELIER_API_KEY=test-key`，副本 `meta.json` 的 `baseUrl` 指向 `http://127.0.0.1:8765/v1`，模拟服务逐字 SSE 返回。
- 发送消息：界面出现「正在回复…」与 `停止生成`，流式结束后用户消息与角色回复写入副本会话；请求体确认 `Authorization: Bearer test-key`、`model` 取会话记录模型、`messages` = `[system, 开场白 assistant, user]`；系统提示词 6,126 字（世界书预算生效前曾达 51,767 字/16+ 词条，已修正），右栏显示「命中世界书 9 条」、作者注已进入系统提示词。
- 重新生成：会话最后一条 assistant 写入 `alternatives`（2 项）与 `alternativeIndex=1`，界面出现 `‹ 2/2 ›` 与「版本 2/2」；点击左箭头后写回 `alternativeIndex=0`、界面变为「版本 1/2」。
- 停止生成：发送 `SLOW ...` 消息后点击 `停止生成`（或 `⌘.`），已生成的部分回复落盘、界面显示「已停止生成，已保留已生成内容。」。
- 空会话：选择「母上攻略」显示「开始你们的故事 / 载入默认开场白 / 查看人物卡详情」，点击「载入默认开场白」写入 1 条 assistant 并提示「已载入开场白，可以开始对话了。」。
- 设置窗口：`⌘,` 打开「模型与 API」，可见接口来源、协议、Base URL、激活模型、对话 API Key 输入框与「保存到样品钥匙串」；本轮端到端验证走 `ATELIER_API_KEY`，未实际写入钥匙串条目。
- 数据安全：真实用户目录 `~/Library/Application Support/com.atelier.mac/{shards,media}` 共 11 个文件在全部测试前后 SHA-256 对比完全一致；未读写正式版钥匙串。Tauri 产物与 v0.7.0 未受影响。

### 7.4 仍未桥接（下一步方向）

当前样品已把「聊天」做成真实可用的一环，但相对 Tauri 正式版仍有明确差距，不放假入口：
MVU 后台结算与事件回执、剧情罗盘/故事导演/AI 检定骰子联动、候选分支重写、记忆簿/RAG、改卡与体检、TTS/AI 配图写回、STScript 指令、正则脚本、多会话新建/分支管理、完整 `save_shard` 并发锁与外部 mtime 冲突检测，以及 Ollama/Anthropic 的真机联调。推荐下一步仍按路线 B1 接入本地 Rust/TS 引擎桥，由 `atelier-core` 统一提示词与 MVU 结算。

## 八、原生版接管统一发布（v0.8.0，2026-12-28）

用户要求「打包清理过时的版本，进行迭代」。此前 `native-macos/` 被排除在 `iterate_release.py` 指纹之外，导致原生版改动只停留在 `source/native-macos/build/` 开发构建，外层仍是旧 Tauri v0.7.0。本轮将统一发布目标切换为方案 B 原生版（第四节/第六节中「不触发 Tauri 发布指纹、外层仍为 v0.7.0」的阶段性描述由本节取代）：

- **发布工具**：`scripts/iterate_release.py` 默认 `--target native`；`native-macos/VERSION` 作为版本号唯一来源，`native-macos/scripts/build_app.sh` 读取它写入 `CFBundleShortVersionString` / `CFBundleVersion`。原生源码指纹范围：`native-macos/Sources/`、`Package.swift`、`scripts/build_app.sh`、图标 `atelier-mac/src-tauri/icons/icon.icns`（纯版本号变化被归一化忽略）。
- **打包链路**：Swift release 编译 → `SELF-TEST PASSED (17/17)` → 组装并 ad-hoc 签名 `AtelierNative.app` → 以 `Atelier.app` 名称复制到暂存目录 → `codesign --verify --deep --strict` → zip（`Atelier-0.8.0-macos-arm64.zip`）→ 解压后复验 codesign 与主二进制 SHA-256 → 写 README/SHA256SUMS 并校验 → 替换外层 `Atelier.app`、归档旧 zip、清理超量旧版。
- **清理结果**：`archive/` 仅保留最近 1 个历史回滚包 `Atelier-0.7.0-macos-arm64.zip`（旧 Tauri 完整版）；`Atelier-0.5.0` / `Atelier-0.6.0` 旧归档已清理；开发构建副本 `native-macos/build/` 打包成功后已清除；`archive/finder-duplicate-unpacks/` 与用户数据目录未触碰。
- **版本迭代**：首次从 Tauri 目标切换到 native 目标时脚本自动升 minor：`0.7.0 -> 0.8.0`。发布状态由 `RELEASE.json` 记录 `target: native`、版本、指纹与产物；Git 生成 `41cc68f feat(release): 原生方案 B 接管默认发布并接入自动版本迭代` 与 `90f864f chore(release): v0.8.0` 两个提交。
- **遗留入口**：旧 Tauri 源码保留；`--target tauri`（以及 `atelier-mac/package.json` 的 `build` / `package:release` / `iterate` 脚本）继续指向遗留 Tauri 打包链路；钩子、`check_release_needed.py` 与 `watch_and_release.py` 均自动跟随新的默认原生目标。
- **验证**：`python3 scripts/test_iterate_release.py` 8 项通过；`python3 scripts/check_release_needed.py` 返回 0；外层 `shasum -a 256 -c SHA256SUMS` 通过；顶层 `Atelier.app` Info.plist 显示 `Atelier` / `0.8.0`，`codesign --verify --deep --strict` 通过；zip 解压后 codesign 通过且主二进制哈希与顶层一致（`a60c163d...`）；顶层 `AtelierNative --self-test` 输出 `SELF-TEST PASSED (17/17)`。
- **注意**：本版仍使用样品专属钥匙串 `com.atelier.native-sample`，首次使用需在「设置 → 模型与 API」填入 API Key；旧 Tauri v0.7.0 可从 `archive/Atelier-0.7.0-macos-arm64.zip` 解压回退。

## 九、对话框模型/思考/流式控制与美化（v0.8.1，2026-12-28）

用户要求在原生版输入区提供**真实的模型选择、思考等级、流式/非流式切换**，并**美化对话框**；保留会话数据兼容、真实用户数据与正式版钥匙串不被触碰。

### 9.1 功能与交互

- **模型选择**：`SessionItem.modelId` 改为可变；`Store.setModelForCurrentSession(_:)` 仅更新当前会话模型并原子写回 `sessions/<角色>.json` 的 `current.modelId`（失败回滚，未知字段保留）；`providerForModel` / `resolveAPIKey(for:)` 按所选模型匹配对应 provider 的 Base URL、协议与 API Key（环境变量 `ATELIER_API_KEY` 或样品钥匙串 `com.atelier.native-sample` 的 `provider:<id>`），不改写全局 `activeModel` 与真实数据。
- **思考等级**：`Models.swift` 新增 `ThinkingLevel`（关闭/低/中/高；`apiEffort` 为 nil/low/medium/high，`thinkingBudget` 为 nil/1024/4096/8192）；`Store` 新增 `thinkingLevel` 并保存至 UserDefaults（`atelier.native.thinkingLevel`），首次加载从 `meta.json` 的 `settings.thinkingMode` / `deepThinking` / `thinkingEffort` 初始化。`beginGeneration` 按 provider 协议映射：OpenAI 兼容 `reasoning_effort` 或 `thinking:{type:enabled}`、Anthropic `thinking.budget_tokens`（且 `max_tokens >= budget + 1024`）、Ollama `think`；开启思考时 OpenAI 兼容请求省略 `temperature` / `top_p`。
- **流式 / 非流式**：`Store.streamEnabled`（默认 true，UserDefaults key `atelier.native.streamEnabled`）。流式保持 OpenAI 兼容 SSE 节流追加；非流式新增 `ChatEngine.complete` 及 `completeOpenAI/completeOllama/completeAnthropic`、`parseOpenAICompletion/parseOllamaCompletion/parseAnthropicCompletion`，请求 `stream:false` 并等待完整 JSON 后一次性落盘；等待期间可点停止或 `⌘.`，保留用户消息与生成状态提示。`ChatStreamConfig` 扩充 `stream / reasoningMode / reasoningEffort / thinkingBudget`，三协议请求体抽为 `buildOpenAIBody / buildOllamaBody / buildAnthropicBody` 供流式与非流式共用。
- **对话框美化（`MainContentView.swift` `ComposerFooter`）**：消息操作栏移到卡片上方；输入卡片使用 `.regularMaterial` 圆角 16、聚焦 accent 描边与阴影；输入框随内容动态增高（空 44pt，按行数增长，最多 6 行后内部滚动）；底部工具栏依次为 `+` 快捷菜单、模型胶囊菜单（cpu 图标 + 模型名 + ✓ 选中）、思考等级胶囊菜单（brain/brain.fill + `不思考` / `思考 · 中`）、流式切换胶囊（bolt.fill / bolt.slash + `流式` / `非流式`，激活 accent）、30pt 渐变圆形发送按钮 / 生成中红色停止按钮；保留 `⌘↵` 发送与 `⌘.` 停止；生成中禁用模型/思考/流式控件，并显示「正在回复…（流式 · 思考 中）」或「正在等待完整回复…（非流式 · 思考 中）」。
- **状态同步**：`PromptSummary` 新增 `streamed`、`thinking`；右栏「上一轮提示词」新增「传输」「思考」行；`SettingsPanes.swift` 在「已配置模型」加说明文字，并新增只读「对话框当前设置与采样」区（当前会话模型、思考等级、传输方式、采样说明）；非流式时窗口副标题显示「正在等待完整回复…」，阅读区占位文案与光标按传输方式区分。

### 9.2 自检与真机联调

- 自检从 17 项扩到 **22 项**：`SELF-TEST PASSED (22/22)`。新增 5 项覆盖 OpenAI 流式+思考等级（`reasoning_effort` 且省略 temperature）、OpenAI 非流式请求体（`stream:false` 且带采样参数）、OpenAI 兼容 `thinking.type=enabled`、Anthropic 流式思考预算（`budget_tokens=4096`、`max_tokens>=5120`、`stream:true`）、OpenAI 非流式完整 JSON 解析。
- 真机端到端在隔离数据副本 `/tmp/atelier_native_e2e/data*` + 本地 mock `127.0.0.1:8765` 验证：模型菜单选择后临时分片 `current.modelId` 写回；思考等级「中」写入 UserDefaults 并进入请求体；流式请求 `stream:true + reasoning_effort:medium`（不含 temperature/top_p），流式回复写入会话且不泄漏 `reasoning_content`；切换非流式后请求 `stream:false`，等待完整 JSON 解析并落盘；非流式等待期间点停止后显示「已停止生成。」且未追加 assistant；右栏「上一轮提示词」显示传输/思考摘要。
- **阅读区自动滚动修复**：排查发现 AppKit `NSTextView` 在 `setAttributedString` 后会异步按全文重排并撑高，旧实现用同步 `usedRect` 算高并调用 `scrollToEndOfDocument` 会在流式期间把阅读区留在旧高度对应位置。`NativeReadingView` 改为只维护宽度、让 `NSTextView` 自行纵向撑高，监听 textView / scrollView 的 `frameDidChangeNotification` 与下一拍 runloop 贴底；真机验证初始加载、流式生成中与完成后均保持底部。

### 9.3 发布与数据安全

- 真实数据目录 `~/Library/Application Support/com.atelier.mac/{shards,media}` 11 个文件在全部测试前后 SHA-256 对比一致；正式版 `com.atelier.mac` 钥匙串未触碰；`com.atelier.native-sample` 测试偏好已清理后由用户首次启动自行选择。
- 迭代发布：`native-macos/VERSION` 从 `0.8.0` 升至 `0.8.1`，经 `iterate_release.py` 完成 Swift release 编译、22 项自检、ad-hoc 签名、zip 集成校验与旧版清理；外层 `Atelier.app` / `Atelier-0.8.1-macos-arm64.zip` 更新，旧 `Atelier-0.8.0` 归档并裁掉过时回滚包。

## 十、精简界面与修复模型 API 可用性（v0.8.2，2026-12-28）

用户反馈「模型 API 无法使用」，要求先隐藏画廊与多余功能，保证程序能直接运行使用。

### 10.1 原因定位

- 真实配置 `meta.json` 使用 `provider-3c7d1135`（`protocol=openai`，`baseUrl=https://38.175.201.118/v1`）；`com.atelier.mac` 钥匙串中存在 `provider:provider-3c7d1135`（40 字节），而原生版只读自己的 `com.atelier.native-sample`，该 service 原本没有任何条目；因此发送时 `validateProviderAndKey` 判定缺少 API Key。
- 用现有 Key 直接请求上游 `/v1/models` 与 `/v1/chat/completions` 均返回 HTTP 200；把现有 Key 复制到 `com.atelier.native-sample/provider:provider-3c7d1135` 后，原生版真机发送（模型 `DeepSeek-Flash-1214`）返回「接口正常」并写回隔离副本。
- 修复：`NativeKeychain` 增加只读 `importLegacyKey(providerId:)`（先查 `com.atelier.mac` 的 `provider:<id>`，再兼容旧 `api_key`，只复制到原生条目，不改正式版）；`Store.importLegacyAPIKey()` 与设置页「读取正式版 Key」按钮接入；设置页显示 Key「已配置/未配置」状态。

### 10.2 界面精简（功能代码保留，入口隐藏）

- 新增 `AppFeatureFlags.swift`（控制输入区 `+` 快捷菜单）；当前阶段从界面移除/隐藏：画廊、卡片浏览/人物卡详情、右侧 Inspector（酒馆状态/本局设置/提示词摘要/世界书）、骰子与命令面板、工具栏查找/专注/更多菜单、App 自定义菜单、设置窗口除「模型与 API」外的 4 个页签、空状态「查看人物卡详情」。数据层与 Inspector/Sheets/设置其余页等源码仍保留，可从主界面入口恢复。
- 保留核心链路：左侧按角色分组的会话历史与搜索、正文阅读区、输入区（模型/思考/流式切换、发送/停止）、消息操作（复制/重新生成/版本切换）、设置窗口「模型与 API」。

### 10.3 验证

- `SELF-TEST PASSED (22/22)`；真机隔离副本（`/tmp/atelier_native_e2e/realcopy2`）使用真实接口与真实 Key 发送成功，界面无画廊/卡片/右栏入口，设置窗口仅保留接口与 API Key、可用模型。
- 发布 v0.8.2：升版、编译自检、签名、zip 复验、旧版归档清理；真实数据目录未触碰。

## 十一、多 API 通道、模型列表优化与本地 Key 文件

用户在 v0.8.2 之后要求「添加上接入不同模型 API 的通道」，随后要求「优化模型列表，同时想办法关掉每次启动都要用钥匙串的问题」。

- **多 API 通道**：设置页从只读单接口视图改为通道管理：列出所有通道（当前通道置顶；显示协议、Base URL、模型数、Key 已配置/缺少 Key），支持新增/编辑/删除（至少保留一个，删除前确认）/设为当前。编辑项包含名称、协议（OpenAI 兼容 / Anthropic / Ollama）、Base URL、API Key、模型列表；「测试连接并获取模型」按协议请求 `/models`（OpenAI/Anthropic）或 `/api/tags`（Ollama），成功后替换模型列表。保存时写回 `meta.json` 的 `providers`（保留已有 provider 的未知字段如 `modelPrompts`）和 `settings.activeProviderId / activeModel`，不触碰其他 `settings` 字段；删除通道只删除本机本地 Key 文件中的对应条目。
- **请求路由**：`providerForModel` 优先匹配当前通道；对话框模型菜单按通道分组展示（当前通道排第一），选择其他通道的模型时 `selectModel` 自动切换 `activeProviderId` 并更新当前会话 `modelId`；若保存/切换通道时当前会话模型不属于新通道，自动把当前会话模型切到新通道第一个模型，其他会话不变。
- **模型列表优化**：设置页用结构化列表替代原始多行文本框，支持筛选、A→Z 排序（去重）、单个移除、手动添加、清空；拉取接口后自动按名称排序。对话框模型菜单当前会话模型置顶、其余按本地化自然排序，降低 13+ 模型长菜单的查找成本。
- **关闭每次启动的钥匙串授权**：根因是原生版为 ad-hoc 签名，每次重新编译/发布签名的 cdhash 变化，而系统钥匙串条目的 ACL 绑定旧签名，启动时 `hasStoredAPIKey`/读 Key 触发系统密码弹窗并卡住主线程。修复为 `NativeSecretFile`：API Key 存入数据目录 `native-api-keys.json`（`provider:<id>` -> Key，原子写入，权限 `0600`，不放进 `shards/`），启动、设置页状态、保存通道、测试连接与发送请求全部只读该文件；`NativeKeychain` 仅在用户主动点击「读取旧版 Key」时访问一次，作为一次性迁移入口，旧钥匙串条目保留不删。真实用户现有 Key 已通过 `security` CLI 迁移到 `~/Library/Application Support/com.atelier.mac/native-api-keys.json`（0600，未输出明文），旧 Tauri 钥匙串与本机旧条目未改动。
- **验证**：`SELF_TEST PASSED (22/22)`；隔离副本 `/tmp/atelier_native_e2e/chtest`（含真实 `meta.json` 与 `native-api-keys.json` 副本）新构建启动未弹出 SecurityAgent，设置页显示「Key 已配置」，点击「测试连接并获取模型」成功获取 13→15 个模型且未访问钥匙串；新增测试通道写入 `meta.json`、保留 `modelPrompts` 与 18 个 settings 键、当前会话模型更新而其他会话不变；保存通道后模型列表保持完整；清理测试实例，未写入真实 `shards/`。

## 十二、API 通道表单优化与无用代码清理

用户反馈设置页「读取旧版 Key」报错，要求优化 API 通道形式、查明该功能作用并清理无用功能与代码。

- **读取旧版 Key 的作用与结论**：它是一次性迁移入口，仅在用户点击时按需读取旧版 Tauri 钥匙串 `com.atelier.mac` 或原生旧条目 `com.atelier.native-sample`（account=`provider:<id>` 或 `api_key`），复制到本地 `native-api-keys.json`。由于当前 Key 已迁到本地文件，而 ad-hoc 签名更新后旧钥匙串条目的 ACL 不再匹配、读取会触发密码框或返回空，该入口已失去作用并成为干扰，故连同 `NativeKeychain`、`importLegacyAPIKey`、`Security` 依赖一并删除；旧钥匙串条目本身未删。
- **API 通道表单**：由单列堆叠（通道列表 + 编辑表单 + 模型列表同处一页）改为原生分栏：左侧 236pt 通道列表（当前标记、协议/Base URL、模型数、Key 状态；点击切换编辑，右键可设为当前/删除）；右侧固定顶栏（通道标题、当前标记、设为当前/删除）与底栏（测试连接并获取模型/取消/保存更改），中间 grouped Form 编辑连接信息与模型列表。切换通道或新建时重置表单滚动位置；输入框统一左对齐，占位文本正确显示在框内；测试连接/保存结果显示在底栏上方并可关闭。
- **无引用功能清理**：删除 `InspectorPanelView.swift`、`Sheets.swift`、`AppFeatureFlags.swift`；删除旧设置页（Prompt/Lore/Appearance/Data）与 Sidebar 卡片列表；清理 Store 中旧界面状态与无调用方法（`openCardDetail`、`exportCardJSON`、`openDataFolderInFinder`、`saveAPIKey`、`hasStoredAPIKey()`、`importLegacyAPIKey`、快捷短语/指令读取与应用、缓存图片、mvuStatData 解析），简化 `CharacterCard` / `SessionItem` / `PromptSummary` 数据模型，移除 `PromptBuilder` 已无入口的 `extraInstruction` 参数。
- **验证**：`SELF-TEST PASSED (22/22)`（原快捷短语自检替换为当前 API 通道与模型路由自检）；隔离副本 `/tmp/atelier_native_e2e/ui_check` 新构建实测：设置窗口分栏布局正常，无钥匙串弹窗；点击「测试连接并获取模型」拉取 15 个模型并显示在列表；点击「保存更改」写回 `meta.json`（15 个模型，保留 `modelPrompts` 与 18 个 settings 键），`native-api-keys.json` 仍为 0600；点击「新增通道」进入新通道编辑态正常。真实 `shards/` 未被测试写入。

## 十三、去除模型排序、逐模型显示开关与恢复全部隐藏功能

用户在 v0.8.4 后要求「把排序去除了，同时 api 模型可选定是否显示，把隐藏的所有功能都显示出来，并列表出来」。

- **去除排序**：设置页模型列表移除「A→Z 排序」按钮与 `sortedUnique`；测试连接拉取、手动添加、保存、读取统一改为仅去重、保持 API 返回/用户维护的原始顺序。对话框模型菜单也移除按名称排序与当前模型置顶，按通道原始顺序列出（当前通道仍排在最前）。
- **API 模型显示开关**：`ProviderConfig` 增加 `hiddenModels: [String]`（`visibleModels` 计算属性过滤）；设置页每个模型行前有眼睛图标与「显示」复选框，隐藏后行变灰并标「已隐藏」，顶部显示「共 N 个模型 · 显示 M 个」，有隐藏项时出现「全部显示」；移除模型时同步清理隐藏项，测试连接只保留仍存在的隐藏项，新拉取模型默认显示。保存写回 `meta.json` 的 `providers[].hiddenModels`（为空则删除该键），保留 `modelPrompts` 与 `settings` 等其他字段。对话框模型菜单仅显示已勾选模型；若当前会话使用后来被隐藏的模型，则保留该项并标注「（已隐藏）」；通道无可见模型时显示「未显示任何模型」入口跳到模型设置。
- **恢复全部隐藏功能**（此前 v0.8.1–v0.8.4 隐藏/删除的原生能力）：
  1. 左栏「游玩 / 卡片」分段切换与人物卡库（头像、世界书条数、开场白数、右键查看详情/打开会话/导出 JSON）；「选择人物卡 · 新开游玩」入口与 `⌘N`。
  2. 中栏「对话 / 画廊」下划线双页签；画廊展示全部人物卡立绘/头像与各会话对话图片，支持 sheet 预览、「在访达中显示」与「导出原图…」。
  3. 右栏 Inspector：「酒馆状态」（当前档案、MVU 状态、世界书折叠列表、上一轮提示词摘要）与「本局设置」（模型/通道、阅读外观、设置入口）；人物卡详情（头像、立绘、标签、创建者备注、全部开场白可用此开场白开始、内嵌世界书、导出角色卡 JSON）。
  4. 命令面板（`⌘K`，含对话/画廊切换、右侧栏页签、五个设置页签、人物卡操作、数据目录与重载等命令）与命运骰子（`⌘D`，含优势/劣势）。
  5. 输入区 `+` 快捷短语/快捷指令菜单（读取 `library.json` 的 `quickPhrases` / `quickCommands`，支持 fill 填入草稿与 direct 发送/重写，恢复 `PromptBuilder.extraInstruction` 的 `[本轮指令]` 拼接）。
  6. 设置窗口恢复为五页签：模型与 API（保留 v0.8.4 分栏表单）、提示词（预设浏览、系统提示词、作者注）、记忆与世界书（角色内嵌与预设世界书切换 + 筛选）、外观（跟随系统/浅色/深色、字号、宋体排版、实时预览）、数据（数据目录、在访达中打开、重载分片、加载概况）。
  7. 工具栏（正文查找、命令面板、右侧栏开关、更多菜单：数据目录/重载/卡片详情/导出/骰子/主题/宋体/专注阅读）；自定义酒馆菜单（`⌘1` 酒馆状态、`⌘2` 本局设置、`⌘3` 画廊、`⌘D`、`⌘K`、`⌥⌘F`、`⌥⌘R`、`⌥⌘V`、`⌃⌘F`）；文件菜单「预览外部人物卡 JSON…」（`⌘O`，只读不写入）。
- **验证**：编译自检 `SELF-TEST PASSED (25/25)`（新增模型显示过滤且保留原顺序、快捷指令进入系统提示词、快捷短语/可运行指令解析 8/3 三项）。隔离副本 `/tmp/atelier_native_e2e/ui_v085` 实测：主界面恢复三栏与「人物卡」入口；画廊显示 4 张真实立绘/头像；卡片库显示 2 张卡（30/117 条世界书、9/2 个开场白）；人物卡详情显示 9 条开场白；`⌘K` 命令面板与 `⌘D` 骰子正常打开；`+` 快捷菜单显示 8 条快捷短语与 3 条可运行指令；本局设置显示本轮模型/通道/阅读外观；设置五个页签全部可打开；在模型列表取消第一项「显示」后计数变为可见 12/13、保存后副本 `meta.json` 写入 `hiddenModels: ["DeepSeek-Flash-1214"]` 且 13 个模型顺序、`modelPrompts`、18 个 settings 键完整保留；重启后拦截 `DeepSeek-Flash-Fuck` 的模型菜单不再出现该项，其余模型顺序不变。真实用户 `shards/` 与 `native-api-keys.json` 未被测试写入。

## 十四、API 生图画廊、统一人物卡侧栏与无感换模型（v0.8.6）

v0.8.5 交付后用户指出三处偏差：画廊展示的是人物卡立绘/头像而非调用 API 绘画；左栏「游玩 / 卡片」两个分段割裂；每次在对话栏换模型都会弹出「当前会话模型已切换为…」提示。

- **API 生图画廊**（`GalleryEngine.swift` + `DataStore.swift` + `MainContentView.swift`）：
  - 新建 `GalleryEngine`：把任意 Base URL 归一化为 OpenAI 兼容 `/images/generations`（去尾斜杠、剥离 `/chat/completions` 或 `/completions`、已是生图地址则原样保留），请求体 `{model, prompt, n:1}`，`size`/`quality` 为 auto/默认时省略；超时 180 秒；解析 `data[].b64_json` 或 `data[].url`（下载图片时不带 API Key），限制 25 MB，按魔数识别 PNG/JPEG/GIF/WebP；同时提供画面规划提示词构造、JSON 计划解析（`prompt`/`negative`/`caption`）、失败回退清洗正文（移除 think/变量/选项标签、代码块与 HTML）与画风/反向词合并等可自检纯函数。
  - `ChatMessage` 增加 `imageRefs`（持久化 `images: ["media://…"]`）、`imageMeta`（prompt/model/size/negativePrompt/caption）与 `excludeFromContext`；`parseSession`/`persistSession` 读写这些字段并保留未知存量字段；`PromptBuilder` 跳过 `excludeFromContext` 消息，`regenerateLast`/`switchAlternative`/`lastAssistantMessage`/`isLastMessageAssistant` 均跳过配图消息；对话正文由 `NativeReadingView` 以「AI 绘画」独立消息显示并标注模型/尺寸与「不进入模型上下文」。
  - 中栏画廊改为 **AI 绘画工作台**：顶部一行生图模型（按通道分组，默认优先名字含 image / dall-e / gpt-image / flux / seedream / imagen / cogview / stable-diffusion 等的模型，也可选任意模型）、尺寸（1024x1024 / 1024x1792 / 1792x1024 / 1024x768 / 768x1024 / auto）、画质（默认 / standard / hd / low / medium / high）、「每轮自动配图」复选框、「画风与反向词」内联展开区（全局画风与反向词，保存到 UserDefaults）；提示词输入框留空则取当前会话最新一条非配图角色正文，先由聊天模型规划画面提示词（失败回退清洗正文），填写则直接作为画面提示词；「生成配图」调用后台任务，绘制中变为「停止绘制」可取消（取消不报错）；顶部错误/成功提示可点击关闭。
  - 生成结果写入数据目录 `media/<16位token>-<4位随机>.<ext>`，作为 `role:"assistant", excludeFromContext:true, content:"🎨 caption", images:["media://…"], imageMeta:…` 的独立配图消息追加到当前会话并原子写回分片；支持「每轮自动配图」（角色回复完成且未停止时根据该条回复自动生成），生成期间若锚点剧情已被用户改动则丢弃本次结果，避免错配；重绘（`reusePrompt` + `replaceMessageId`）会原地替换该配图消息的 `images`/`imageMeta`，画廊只聚合当前会话中带 `imageMeta`/`excludeFromContext`/`imageRefs` 的消息（最新在前），不再显示角色卡立绘或头像；每张图可预览大图与完整提示词、复制提示词、在访达显示、导出原图、原提示词重绘并替换（重绘中显示遮罩）。`galleryModel`/尺寸/画质/画风/反向词/自动配图开关存 UserDefaults；`galleryPrompt` 为临时草稿。修复了 SwiftUI `.fixedSize(vertical:true)` 多行文本嵌在 NavigationSplitView 内容中导致整窗被撑高、三栏整体垂直错位的布局问题（改用固定行或拆行，并给画廊内容加 `maxHeight: .infinity` 约束）。
  - 真实接口联调（隔离副本 `/tmp/atelier_native_e2e/ui_v086`，副本 `media/` 新增，真实 `shards/`/Key 未动）：网关 `https://38.175.201.118/v1` 的 `GPT-Image-2.6` `/images/generations` 成功返回 PNG（约 1.7–1.8 MB，1024x1024），两轮写入 `media/04cad45132824ba7-2cf9.png`、`media/b4ff3e70d4494502-2629.png` 并出现在画廊网格（标题「剧情配图」、副标题 `GPT-Image-2.6 · 1024x1024`、重绘按钮）与对话正文；后续验证中画面规划聊天请求也返回有效 JSON（图注「室友撞见视频定格」）；长英文提示词请求较慢，实测中途停止可立即恢复「生成配图」按钮并显示「已取消绘制。」。
- **统一侧栏（`SidebarView.swift`）**：删除 `SidebarMode` 枚举与 `Store.sidebarMode` 及 `⌘N` 对其的引用；左栏头部显示「N 张卡 · M 个游玩」与「选择人物卡 · 新开游玩」按钮；列表按人物卡分组，卡头行（`CardGroupRow`，不可选中）显示头像、卡名、`N 个游玩 · M 条世界书`、折叠箭头与详情激活标记，点按打开右栏人物卡详情（含开场白与「用此开场白开始」），右键可打开详情、最近游玩、折叠/展开、导出角色卡 JSON；其下缩进列出该卡的会话行（保留多选标签 `sess:<key>`、右键打开会话/查看本局设置/打开人物卡详情/导出 JSON）；无会话显示「暂无游玩记录」提示；搜索同时匹配卡名/标签/描述与会话标题/预览；折叠状态默认展开并记住本次会话内的折叠。
- **无感换模型（`DataStore.swift`）**：`setModelForCurrentSession` 不再设置 `statusBanner`，成功写入后清空旧横幅；`selectModel` 跨通道切换调用 `setActiveProvider(_:announce: false)`，不再留下「当前 API 通道已切换为…」提示；设置页显式切换通道/保存/删除仍通过 `announce: true` 或自身状态保留提示；`ChatEngineError.missingAPIKey` 过期「读取正式版 Key」文案改为「设置 → 模型与 API 填入 API Key」。
- **自检验证**：`bash native-macos/scripts/build_app.sh` 编译零警告，`SELF-TEST PASSED (33/33)`：新增 8 项检查（生图端点归一化；生图请求体省略规则与 n=1；响应解析 b64/url 与 error 抛出；PNG/JPEG/WebP 魔数识别；画面规划 JSON 解析、失败回退清洗正文、画风/反向词合并；生图模型识别；配图消息 `excludeFromContext` 不进入提示词；切换模型不产生状态横幅）。隔离副本界面验证：统一侧栏 2 张卡/2 个游玩正常分组；画廊空状态与已有配图网格布局正常，展开画风设置不引起窗口尺寸异常；真实 API 生图写入本地副本并显示于画廊和对话正文；绘制中「停止绘制」取消正常；测试进程已清理，正式版进程未受影响。

## 十五、开场白/回复控制标签清理：修复不同开场白出现「乱码」（v0.8.7）

用户反馈选择不同开场白后正文出现大段类似 JSON Patch 的「乱码」。检查真实角色卡与当前会话发现，「母上攻略」的 8 条备选开场白（以及另一张角色卡）末尾均附带 MVU 变量脚本：`<UpdateVariable><Analysis>…</Analysis><JSONPatch>[…]</JSONPatch></UpdateVariable><StatusPlaceHolderImpl/>`，正文本身为正常剧情。旧 Tauri 版渲染时会用 `stripMvuBlocks` 和后端状态栏提取隐藏这些块；原生版 `seedGreeting()` 直接把开场白原文写入消息，`NativeReadingView` 又直接绘制 `msg.content`，导致这些控制块被原样显示。已存在的会话分片里也留有同样的原始文本。

- **修复方式**：新增 `MessageTextSanitizer`（`native-macos/Sources/AtelierNative/MessageTextSanitizer.swift`），以大小写不敏感正则清理已知运行时控制块：成对块 `<UpdateVariable>` / `<JSONPatch>` / `<Analysis>` / `<initvar>` / `<status_current_variables>` / `<think>`（含被截断未闭合时一直清理到文末），以及 `<StatusPlaceHolderImpl/>` 自闭合/成对/孤立标签；统一处理 CRLF→LF、行尾空白与移除标签后的多余空行。只做展示层与上下文层清理，**不改写磁盘中的原始消息**（保留 MVU 初始化数据，便于与旧 Tauri 版互通）。
- **应用范围**：`NativeReadingView` 的普通消息与流式正文；`SessionItem.previewLine` 侧栏会话预览；`InspectorPanelView` 人物卡开场白预览；`DataStore.copyLastAssistant()` 复制最后回复；`PromptBuilder` 历史消息进入模型上下文前同样过滤，避免残余控制块被模型模仿。人物卡详情开场白仍可正常点「用此开场白开始」，现有已写入原始标签的会话无需迁移，升级后直接干净显示。
- **验证**：`build_app.sh` 在隔离数据副本运行自检，`SELF-TEST PASSED (37/37)`，新增 4 项：开场白 MVU 变量块与 `StatusPlaceHolderImpl/` 从显示正文清除且保留剧情、未闭合/小写变量块与空行清理、历史开场白清理后再进入模型上下文、全部真实人物卡开场白清理后无控制标签残留（已扫描两张真实人物卡的 12 条开场白全部通过；卡内正常的 `<user>` 文本不会被误删）。隔离副本数据目录验证不含真实 `shards/` 改写。版本升至 v0.8.7 并重新打包发布。
