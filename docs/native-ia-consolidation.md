# 方案 B 第一步：参考 DeepSeek Harness 的功能整合与原生信息架构

## 一、为什么原来的三栏会显得「繁杂无序」

Atelier 原界面把 **14 个右栏页签**（`status, library, play, story, gallery, cardlab, api, generation, prompts, memory, extensions, diagnostics, appearance, data`）全部平铺在一个右栏里，同时左栏有分段与多组管理按钮、顶栏与输入框又各有十几个图标。

DSH 的整洁不是因为它功能少，而是因为它严格执行了三条**按生命周期分层**的规则：

1. **全局配置不进右栏**：模型/API、采样参数、外观、插件、语音、备份等「跨所有局共享的配置」，统一放进独立设置窗口（DSH 是左下角头像弹出的左侧图标导航大窗口；在 macOS 上对应**系统标准 `Settings` 窗口 `⌘,`**，左侧/顶部图标分类 + 右侧分组表单）。
2. **右栏只放「这一局」的上下文**：状态卡（MVU 变量、剧情时间地点）和「本局设置」（预设、候选数量、舞台、前后台模型、本局功能开关）。人物卡详情按需以带 `< 返回` 的详情页临时占用右栏，而不是长期霸占一个常驻页签。
3. **中栏只做阅读与行动**：内容区只保留 `对话 / 画廊` 两个同级页签；顶栏只留角色名、少量高频图标和 `…` 溢出菜单；输入区收拢成单一输入框，模型选择与权限/自动结算开关内嵌输入框底部。

## 二、原 14 个右栏页签的完整去向映射

| 原右栏页签 | 整合后位置 | 说明 |
|---|---|---|
| 酒馆状态 `status` | **右栏 · 酒馆状态** | 默认上下文页，含档案卡、MVU 变量、世界书摘要与快捷检定 |
| 本局设置 `play` | **右栏 · 本局设置** | 对齐 DSH 截图 3：预设、候选数量、舞台、前台/后台模型、功能开关、前台/后台工具折叠组 |
| 剧情工坊 `story` | 右栏「酒馆状态」分组 + 输入框「更多」菜单 | 罗盘/导演属于剧情状态；推进与检定属于行动入口 |
| 人物卡库 `library` | 左栏「卡片」分段 + 右栏卡片详情页 | 列表在左栏；立绘、开始游玩、基本信息、开场白列表在右栏详情页（对齐 DSH 截图 2） |
| 画廊与配图 `gallery` | 中栏「画廊」页签 + 设置「语音与配图」 | 作品浏览放在中栏；配图/TTS 接口与默认参数放设置 |
| 改卡与体检 `cardlab` | 卡片详情页入口 | 改卡是围绕单张卡的动作，挂在卡片详情而非全局右栏 |
| 模型与 API `api` | 设置窗口「模型与 API」 | 供应商与模型列表进设置；当前模型下拉留在输入框 |
| 生成参数 `generation` | 设置窗口「生成」 | Temperature、上下文长度、思考开关 |
| 提示词预设 `prompts` | 设置窗口「提示词」 | 预设系统提示/作者注管理；当前预设下拉在本局设置 |
| 记忆与世界书 `memory` | 设置窗口「记忆与世界书」+ 状态页摘要 | 117 条内嵌词条可筛选浏览；状态页保留本局启用摘要 |
| 扩展脚本 `extensions` | 设置窗口「扩展与数据」+ 输入框 `+` 菜单 | 脚本管理进设置；高频快捷指令留在输入框 `+` |
| 请求诊断 `diagnostics` | 设置窗口「扩展与数据」 | 合并诊断入口，也可通过 `⌘K` 搜索直达 |
| 外观主题 `appearance` | 设置窗口「外观」+ 原生「显示」菜单 | 字号与衬线字体进外观页；浅/深色切换进系统「显示」菜单 |
| 数据备份 `data` | 设置窗口「扩展与数据」+「酒馆」菜单 | 访达打开数据目录、重读磁盘分片、导出副本 |

这张映射表已内置在原生样品里：**设置窗口（`⌘,`）→ 最右侧「功能整合对照」页签**，用系统 `NSTableView` 展示，无需打开文档即可核对。

## 三、原生样品使用的真实 AppKit / SwiftUI 组件

| 区域 | 原生实现 | 不再有套壳感的具体表现 |
|---|---|---|
| 三栏框架 | `NavigationSplitView` + `.inspector` + `NSToolbar` | 系统侧栏材质、侧栏折叠按钮、原生工具栏统一样式、右栏 Inspector 原生分隔 |
| 正文阅读 | AppKit `NSScrollView` + `NSTextView` | 宋体原生排版与换行、跨消息原生拖选、系统词典/翻译/字体/服务右键菜单、内联查找栏 |
| 侧栏列表 | `List(selection:)` + `Section` + `DisclosureGroup` + `.searchable` | 系统选中胶囊、原生 disclosure 三角、原生搜索框、原生右键上下文菜单 |
| 表单与开关 | `Form` + `.formStyle(.grouped)` + `Toggle` + `Picker` | 与 macOS 系统「设置」完全一致的分组圆角卡片、原生蓝色 Switch、原生弹出下拉框 |
| 设置窗口 | SwiftUI `Settings` 场景 + `TabView` | 系统自动提供应用菜单 `设置… ⌘,`、独立偏好设置窗口与图标工具栏 |
| 表格 | SwiftUI `Table`（底层 `NSTableView`） | 原生交替行底色、列头与滚动条 |
| 文件与弹窗 | `NSOpenPanel` / `NSSavePanel` / `NSAlert` / `.sheet` | 原生模态暗化、系统打开/保存面板 |

## 四、验证记录

- 工程位置：`source/native-macos/`（Swift Package Manager executable，`swift build -c release`）。
- 构建脚本：`native-macos/scripts/build_app.sh`，自动执行 10 项自检（角色、会话、模型、人格、世界书、`media://` 图片解析、14 项映射完整性与无重复、预览不修改分片目录 mtime）。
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
