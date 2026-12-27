# 第 5、6、7 步实现说明

## 第 5 步收尾（预设、宏与预览诊断）

- **条件宏 `{{if}}`**：支持 `{{if 条件}}则{{else}}否{{/if}}` 完整语法；支持 `!` 取反、`.var` 会话变量简写、`$var` 全局变量简写、嵌套宏条件（如 `{{if {{getvar::x}}}}`）与无参宏名条件（如 `{{if description}}`）。
- **惰性分支求值**：只展开被选中的分支；未选中分支中的 `setvar` 等副作用不会执行。
- **变量简写**：正文与条件中均支持 `{{.var}}`（会话）与 `{{$var}}`（全局）。
- **预设深度与顺序**：`injection_order`、`forbid_overrides` 已支持（见兼容规格表）；世界书扫描深度未显式指定时默认 **2**（与 ST `world_info_depth = 2` 一致）。
- **提示词预览诊断面板**：预览弹窗新增「世界书触发诊断」，逐条显示每个世界书条目是否注入、跳过原因（未命中 / 已停用 / 冷却中 / 概率跳过 / 分组跳过 / 预算不足 / 尚未到启用轮次等）与 token 占用，以及总注入占比。

## 第 6 步收尾（世界书向量、正则与扩展 API）

### 向量检索与索引落盘
- **持久化向量库**：Rust 新增向量存储（`src-tauri/src/vectors.rs`），按命名空间保存在应用数据目录 `vectors/<namespace>.json`，原子写入；支持增量覆盖（按 key）、删除、清空与余弦相似度 Top-K 检索。命名空间做白名单校验防路径穿越。
- **embedding 接口**：Rust 命令 `embed_texts` 支持 Ollama 原生 `/api/embed` 与 OpenAI 兼容 `/embeddings`（Bearer Key，按 `index` 排序还原）。
- **三种向量来源**（设置 → 记忆 →「向量检索」）：
  1. **本地内置向量**（默认，免模型离线可用）：384 维确定性字符/词特征向量，开箱即用，支持余弦相似度向量召回。注意它是特征哈希向量，跨同义词语义能力有限。
  2. **Ollama 本地语义模型**：连接本机 Ollama 的 `nomic-embed-text`、`bge-m3` 等语义向量模型，获得真正的同义词语义召回。
  3. **OpenAI 兼容 Embedding 接口**：连接任意兼容服务。
- **查询与预览**：向量得分在提示词组装前计算（内置向量同步计算；外部语义向量在发送前预热并缓存在内存与磁盘索引中，保证提示词预览同步可用）。外部接口异常时自动回退本地内置向量，不会阻断聊天。仅对 `vectorized: true` 的世界书条目生效。

### 正则剩余项
- 设置 → 扩展 → 已安装 →「管理正则文本规则」弹窗支持 **导入 ST 正则 JSON** 与 **导出 ST 正则 JSON**（数组或 `regex_scripts` 包装均兼容），未修改表达式时原样保留 `findRegex`。
- 语义严格对齐 ST：`markdownOnly` 仅排除提示词（即作用于显示），`promptOnly` 仅排除显示（即作用于提示词），两者均 `false` 时提示词与显示都生效；非全局规则（`flags` 留空 / `findRegex` 不带 `g`）只替换第一处。规则编辑弹窗可直接勾选「作用于模型提示词 / 作用于聊天显示」与消息范围（`scope` 修改后同步更新 `placement`）。`minDepth` / `maxDepth` / `substituteRegex` / `trimStrings` 原样保留。
- 正则作用位置覆盖用户输入（1）、AI 输出（2）、世界书内容（5）；斜杠命令（3）与思考内容（6）未单独接入（导入导出仍会保留其 placement 字段）。

### 受控扩展 API 扩充（沙盒内）
- 新增权限 `world`（设置 → 扩展 → 已安装，勾选「允许修改世界书」）。主线程对脚本返回结果做**强制权限过滤**，脚本无法越权。
- 沙盒 `context` 增加 `worldEntries`、`generationType`（`worldEntries` 仅在具备 `world` 权限时提供）。
- 新增 `beforeWorld` 钩子：生成前允许扩展修改世界书条目的 `content` / `order` / `enabled`。
- `beforePrompt` 扩展除返回字符串改写最后一条用户输入外，也可返回 `{ messages: [{ role, content }] }` 在具备 `messages` 权限时改写提示词消息数组。
- 原有 `afterResponse` 保持兼容。

## 第 7 步（聊天记录兼容与聊天体验）

### 1. ST 聊天记录无损导入导出
- **格式**：支持 ST `.json`（数组：首行元数据 + 消息行）与 `.jsonl`（首行 JSON + 消息 JSON 行）。
- **字段映射**：
  - `swipes` ↔ `alternatives`、`swipe_id` ↔ `alternativeIndex`；导出时保证 `swipes[swipe_id] === mes`。
  - `is_user` ↔ 角色；`is_system` → `isSystem` 且默认 `excludeFromContext`（界面可见，不进模型上下文）。
  - `chat_metadata` 完整保留并随导出写回；`branchFrom` 存入 `chat_metadata.branch_from` 供再次导入恢复分支来源。
  - 消息未知字段（`extra`、`swipe_info` 等）保存在 `sourceEntry`，导出时合并回填（仅更新可变字段）。
- **入口**：聊天头部「对话与分支」→ 底部「导入 / 导出 SillyTavern 聊天记录」。导入时优先按 `character_name` 匹配同名角色，找不到则归入当前角色并提示。

### 2. 跨角色移动与全局消息搜索
- **跨角色移动**：会话管理面板可选源会话与目标角色点击「移动」。被移动会话保留全部消息、swipes、分支与记忆字段；目标角色原有当前会话转入归档，源角色补新会话或归档会话顶上。
- **全局消息搜索**：左侧搜索框在过滤角色的同时，在列表顶部显示跨角色、跨当前与归档会话的消息片段命中（含群聊会话）。点击结果直接跳转到对应会话（归档会话会自动提为当前会话）并居中高亮该消息。

### 3. 多角色群聊
- **创建与管理**：左侧栏底部「群聊」按钮新建群聊（群名、至少 2 位成员、发言策略）；聊天头部「成员管理」可改名、增删成员、切换策略。删除角色时自动将其从所有群移除（空群自动删除）。
- **发言策略**：
  - 轮流发言（`round_robin`）：按成员顺序在发言角色间轮换，自动跳过已被删除的成员。
  - 点名优先（`mention`）：用户消息中 `@角色名`（或直接提及名字）的成员优先回答，无点名回退轮询。
  - 头部「自动发言 / 指定发言角色」下拉可手动指定下一位发言者。
- **触发方式**：在群聊输入框发消息会自动让一位符合策略的角色回答；点「下一位发言」让下一位角色接话。流式气泡只在所属群会话显示。
- **提示词组装**：当前只扮演选定的发言角色（注入群聊规则块与在场成员设定）；群会话合并各成员内嵌世界书（按内容去重）并送入模型；历史消息给模型时带「【发言者】」前缀以区分说话人（不修改存储原文）。
- **发言归属**：群聊 assistant 消息记录 `speakerId` / `speakerName` 并在气泡下方标注发言角色名。

### 4. 安全 HTML 渲染
- `sanitizeHtml` 白名单标签（文本样式、排版、表格、`details/summary` 折叠块、链接等）与受限属性（`class/title/align/colspan/rowspan/open` 与 CSS 白名单 `color/font-weight/text-align` 等）。
- `script/style/iframe/form/...` 连同内容彻底移除；所有 `on*` 事件、`javascript:` 链接、`url(...)` 样式一律剥离。
- 标签栈自动闭合，未知标签转义显示；围栏代码块在净化前抽取并完整转义（代码里的标签原样可见）。
- Markdown 与 HTML 可混排，链接仅允许 `http/https` 并带 `noopener noreferrer`。

## 本轮走查与实机验证修复记录

1. **事件分发嵌套错误**：第 7 步新增的群聊、全局搜索跳转、跨角色移动、ST 聊天导出事件曾被误放进 `if (rulesOpen && action?.includes("rule"))` 内，导致未开正则弹窗时全部失效。已改为顶层独立分支并补源码块回归断言；`export-st-rules` 改为导出当前草稿（避免已删规则复活）。
2. **群聊分片持久化缺失**：`storage.ts` 的 `meta` 分片此前未写 `groups` / `activeGroupId`，重启会丢群定义并连带丢弃 `group:` 会话。现已写入 `meta`（与 Rust `load_state_at` 的合并逻辑闭环），`normalizeState` 去重成员、清理无效群与已删群归档。群聊设置持久化已通过页面重载实测恢复。
3. **群/私切换与归属边界**：在群聊时点击侧栏角色可切回私聊（含点击当前高亮角色）；导入/新建角色自动退出群模式；群聊时侧栏不高亮单角色；群头部显示群名与策略；发言中气泡显示发言角色名；删除角色时清理空群的会话与归档；`moveSessionToCharacter` 同步更新 `characterId`、清除 `groupId`、拒绝原地无效移动，并先存草稿再切换。单角色私聊气泡不再重复显示 `【角色名】`（仅群聊显示）。
4. **正则往返有损修复**：修复 `markdownOnly` 导出被写成 `false`、普通 ST 规则只进显示不进提示词、非全局 `flags:""` 被强制加 `g`、改 `scope` 不更新 `placement` 四类问题；导出仅在 `saveCardFile` 返回 `true` 时弹成功提示；移除重复注册的 `change` 监听。
5. **补充宏支持**：`{{time::格式}}` 与 `{{date::格式}}` 支持自定义时间格式 token（如 `HH:mm:ss`、`YYYY/MM/DD`），更新 `st-compatibility.test.ts` 中已过时的「差距已知」占位断言。

## 验证与测试包

- `sh scripts/verify.sh`（位于 `source/scripts/verify.sh`）：依次检查 `atelier-core` / `atelier-mac` 的 `tsc --noEmit`、前端 `node --experimental-strip-types --test tests/*.test.ts` 和 Rust `cargo test --lib`。初始 Git 基线提交 `cbcc872` 为前端 **205/205**、Rust **31/31**；安全加固后为前端 **210/210**，新增第一批/第二批酒馆玩法后为前端 **225/225**，叠加第三批/第四批（叙事智能与 API TTS/配图/AI 改卡）后为前端 **236/236**、Rust 常规 **36 通过 + 2 个 `#[ignore]` 手动测试**（真实 API 联调与真实钥匙串 CRUD，避免日常构建触发系统授权框）。注意需先在 `atelier-core` 与 `atelier-mac` 各自执行过 `npm ci`/`npm install`，否则共享核心中的 `js-tiktoken` 解析会失败。
- 浏览器 E2E（`vite preview` 托管构建产物，DOM 级真实点击/文件对话框上传/下载落盘校验）在第 7 步迭代中已通过：新建群聊、添加/移出成员、保存群设置、刷新后群与 `activeGroupId` 恢复、切回私聊、导出/导入 ST `.json`、跨角色移动、全局搜索跳转、正则无损往返、世界书触发诊断面板、向量检索设置面板。当前 `tests/step7-e2e.test.ts` 与 `tests/workspace-flows.test.ts` 提供源码级回归断言；本仓库未内置 Playwright 依赖，重跑浏览器 DOM E2E 需另备浏览器自动化环境。
- 打包脚本：`atelier-mac/scripts/package-release.sh [迭代标签]` 默认标签为 `test`，输出到 `source/releases/Atelier-<version>-macos-<arch>-<标签>/`（含 `Atelier.app`、zip、`README.md` 与 `SHA256SUMS`）。脚本在打包前自动调用 `verify.sh`，且拒绝覆盖同名迭代目录，因此每次验证建议使用新标签（如 `baseline`、`hardened`）。
- 顶层 `Atelier/` 下曾存放一份手动归档的 `Atelier.app`、`Atelier-0.1.0-macos-arm64-test.zip` 与 `README.md`（2026-12-27 18:37 构建）；`source/releases/` 属于 `.gitignore` 忽略的本地产物目录，不再依赖清理后保留的旧迭代目录。

## 干净 release 构建与真实 API 联调

- 2026-12-27 基线干净打包：删除 `atelier-mac/dist` 后执行 `npm run build:tauri`（`target/release` 此前为空），Rust release 全量编译约 2 分 01 秒成功，生成 5.30 MiB 的 `Atelier.app`；随后 `sh scripts/package-release.sh baseline` 复跑 `verify.sh` 并输出到 `source/releases/Atelier-0.1.0-macos-arm64-baseline/`（含 zip 与 SHA256SUMS）。
- 真实接口联调脚本：`python3 scripts/live_api_check.py --model <模型ID>`（从本机 `com.atelier.mac` 的 `meta.json` 读取 provider，并从钥匙串读取 `provider:<id>` 密钥，不会打印密钥）。脚本执行被 `#[ignore]` 标记的 Rust 测试 `live_api_tests::live_provider_smoke`，直接驱动真实 Tauri `list_models` 与 `chat_stream` 命令和 `chat-stream` 事件通道。
- 本次实测：已配置 OpenAI 兼容网关的 `/models` 返回 13 个模型；`chat_stream` 使用 `DeepSeek-V4.1-Flash` 收到 HTTP 200 `text/event-stream`，返回 `"PONG"`，正常触发 `done` 且无 `ABORT_MAP` 残留。安全加固版联调进一步使用原生异步 Tauri `keychain_set/get/delete` 命令创建临时账号完成完整密钥往返（原始字节一致、删除后为 `None`）并自动清理，全程约 10 秒完成。该网关不提供 `/embeddings`（`bge-m3`、`text-embedding-3-small` 返回 HTTP 404），外部向量联调需另配支持 Embedding 的服务。

## 安全加固（CSP、扩展沙盒与原生钥匙串）

- **CSP**（`tauri.conf.json`）：由 `csp: null` 改为白名单策略：`script-src 'self' 'wasm-unsafe-eval'`（无 `'unsafe-eval'`、`'unsafe-inline'` 或远程脚本源）、`object-src/frame-src/base-uri/frame-ancestors/form-action` 均为 `'none'`、`connect-src` 限定为 `'self'`、Tauri IPC 源、HTTPS 与本地开发 WebSocket；图片保留 `data:`/`blob:`/http(s) 以兼容自定义远程头像，并添加 `<meta name="referrer" content="no-referrer">`。
- **扩展沙盒**：改为模块 Worker + `quickjs-emscripten-core`（仅打包单一 `@jitl/quickjs-wasmfile-release-sync` 变体，1 个约 503 KB 的 WASM + 约 53 KB Worker，主包基本不增重）。VM 无网络/DOM/宿主 API，内存上限 24 MB、栈 512 KB、CPU 中断预算加外层 Worker 兜底超时。新导入脚本默认权限降为 `["text"]`；未授权 `text` 不改原文，消息角色白名单化。新增 `tests/security-hardening.test.ts` 5 项专项测试。
- **原生钥匙串**：macOS 下通过 `security-framework`（`SecItem*` API）实现异步 Tauri 命令（`spawn_blocking`），校验账号格式与密钥长度；移除 `Command::new("security")`，密钥不再进入子进程 argv。前端 `bridge.ts` 在浏览器预览回退中改用内存 `Map`，密钥不再写入 `localStorage`；启动读取单个 provider 钥匙串失败仅记录警告而不阻断整个初始化。
- **真实 WebKit 验证**：`python3 scripts/verify_web_sandbox.py`（先 `npm run build:web`）用 `swiftc` 编译临时验证器启动 WKWebView，通过本地 HTTP 响应头下发与 Tauri 完全一致的 CSP。实测：主页面 `new Function` 抛 `EvalError`、无哈希内联脚本未执行、Worker 内 QuickJS WASM 正常返回结果且宿主全局 API 均为 `undefined`、死循环 **215 ms** 被中断、中断后下一脚本正常执行。日常使用需先安装 Xcode Command Line Tools（提供 `swiftc`）。
- 加固后的干净打包使用新迭代标签输出：`sh scripts/package-release.sh hardened` → `source/releases/Atelier-0.1.0-macos-arm64-hardened/`（保留 `baseline` 基线包与顶层历史测试包，便于对照）。首次在新版 App 内访问旧版 CLI 写入的钥匙串条目时，macOS 可能弹一次钥匙串访问授权，确认“始终允许”即可。

- **测试包整包签名**：发现默认 Tauri 未配置签名身份时只对二进制先签名再拷入 Resources，导致 `codesign --verify --deep --strict` 报资源签名不一致；已在 `bundle.macOS.signingIdentity` 显式配置 `"-"`（ad-hoc 整包签名），保留 `minimumSystemVersion: "10.15"`，并在 `package-release.sh` 加入打包前 `codesign --verify` 门禁。最终包严格签名校验、zip SHA-256 校验均通过。
