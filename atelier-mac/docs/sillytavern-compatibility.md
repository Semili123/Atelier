# SillyTavern 兼容规格表

## 兼容基线

- 目标版本：**SillyTavern 1.20.1**（官方 GitHub 最新 release，`1.20.1`，2026-12-20）。
- 本表已对照 SillyTavern 1.20.1 官方源码校准（`script.js`、`macros.js`、`macros/definitions/*.js`、`variables.js`、`world-info.js`、`openai.js`、`extensions/regex/engine.js`、`character-card-parser.js`）。

## 状态标记

- ✅ **完全兼容**：有自动测试覆盖，行为与 ST 一致
- ⚠️ **部分兼容**：主流程可用，下方列出具体差异
- ❌ **不支持**：当前没有对应实现

## 自动验证

- 兼容对拍：`tests/st-compatibility.test.ts`（调用真实 `importCharacterCard` 与 `assemblePrompt`）
- 专项测试：
  - `tests/card-lossless.test.ts`（角色卡无损与 PNG 原图往返）
  - `tests/macros-st.test.ts`（ST 官方宏全集）
  - `tests/regex-st.test.ts` / `tests/regex-integration.test.ts`（ST 正则引擎与链路）
  - `tests/world-st.test.ts`（世界书匹配、深度合并、老式预设）
  - `tests/markdown-render.test.ts`（安全 Markdown 与 `{{original}}`）
  - `tests/export-card.test.ts`（导出防污染回归）
  - `tests/step5-macros-diagnostics.test.ts`（条件宏、变量简写与触发诊断）
  - `tests/step6-vector-ext.test.ts`（向量世界书、ST 正则往返与扩展权限过滤）
  - `tests/step7-chat-ops.test.ts` / `tests/step7-e2e.test.ts`（ST 聊天记录、跨角色移动、全局搜索与群聊）
  - `tests/dsh-alignment.test.ts`（剧情时间线检查点/回滚、迟到流丢弃与错误契约）
- 初始 Git 基线（`cbcc872`）为前端 205/205、Rust 31/31；安全加固后为前端 **210/210**，新增第一批/第二批酒馆玩法后为前端 **225/225**，新增第三批（剧情罗盘、故事导演 Guide 队列、AI 检定骰子、事实记忆簿，`tests/narrative-media.test.ts`）与第四批（API TTS 配音、API AI 配图与画廊、AI 改卡工作台与卡片体检）后为前端 **236/236**、Rust 常规 **36 通过 + 2 个手动联调测试忽略**。另有 `python3 scripts/verify_web_sandbox.py` 在真实 WKWebView 中验证 CSP 与 QuickJS WASM Worker。
- 样本目录：`tests/st-samples/`

---

## 1. 角色卡（CCv2 / CCv3）

| 能力 | 状态 | 说明 |
|---|---|---|
| JSON V2 根对象 / V3 `data` 包裹 | ✅ | 自动识别 `root.spec === "chara_card_v3"` 与 `spec_version` |
| PNG `tEXt` `chara` / `ccv3` 导入 | ✅ | `ccv3` 优先；`chara` 兼容旧工具；另支持未压缩 `iTXt` |
| PNG 导出内嵌结构 | ✅ | `chara` 块写**扁平 V2**（带 `spec: chara_card_v2`），`ccv3` 块写完整 V3，与 ST `character-card-parser.js` 一致 |
| PNG 底图无损 | ✅ | 未改封面时直接使用导入原图字节，不经 canvas 重编码；有立绘时优先立绘 |
| 未知字段与自定义 `extensions` 往返 | ✅ | `sourceData` 与 `extensions` 完整保留（含 `tavern_helper`、`world` 等扩展键） |
| `extensions.depth_prompt` | ✅ | 导入读取 `prompt/depth/role`（默认 `depth=4`、`role="system"`），按深度与角色注入历史，导出写回 |
| `depth_prompt` 在编辑器中查看/修改 | ✅ | 角色编辑器「提示词」页可直接编辑深度提示词与插入深度 |
| `system_prompt`（角色主提示覆盖） | ✅ | 非空时覆盖预设 `main`；预设 `forbid_overrides: true` 时不覆盖；支持 `{{original}}` 引用预设原文；卡片未写 `system_prompt` 时不会用默认词覆盖预设 |
| `post_history_instructions`（角色后置指令 PHI） | ✅ | 覆盖预设 `jailbreak` 条目（含深度注入位置）；无 `jailbreak` 条目时以深度 0 注入在历史之后；**不再误当作作者注**；不会重复注入 |
| `mes_example` `<START>` 块 | ✅ | 按 `<START>`（不区分大小写）切分为完整示例块；未编辑时导出**原始 `mes_example` 字符串逐字节一致**；编辑后按 ST `<START>\n` 格式拼接 |
| `alternate_greetings` | ✅ | 保留并导出；支持 `{{greeting::index}}` 取备选开场白 |
| `group_only_greetings` | ⚠️ | 通过 `sourceData` 原样保留并导出；群聊运行时尚不会自动选用为群聊开场白 |
| 角色卡正则 `extensions.regex_scripts` | ✅ | 原样保留并参与对话的提示词/显示过滤 |
| `extensions.world` 全局世界书绑定 | ✅ | 自动按名称关联已导入的全局世界书（`worldBooks` 同名书籍自动挂到 `card.worldBookIds`） |

## 2. 世界书（World Info）

| 能力 | 状态 | 说明 |
|---|---|---|
| `entries` 数组与字典、`key`/`keys`/`keysecondary` | ✅ | 兼容单个字符串关键词（自动视为单元素数组） |
| 字符串数字字段 | ✅ | `insertion_order`、`probability`、`sticky`、`cooldown`、`delay`、`scan_depth` 等支持字符串数字 |
| `selectiveLogic` 0..3 | ✅ | `AND_ANY / NOT_ALL / NOT_ANY / AND_ALL` 对应 `any / notAll / notAny / all` |
| `position` 0..7 | ✅ | 0/1 角色前后、2/3 作者注前后、4 深度注入、5/6 示例前后、7 outlet |
| 深度与角色 `depth` / `extensions.role` | ✅ | 深度公式与 ST 一致（`depth = i` 表示插入点之后保留 `i` 条历史）；`injection_order`（默认 100）从大到小排列，同深度同序同角色内容用 `\n` 合并为一条消息 |
| `match_whole_words` | ✅ | 按 ST 规则：多词退化为子串匹配；单词用 `(?:^\|\W)(key)(?:$\|\W)`（中文汉字属 `\W`，中文文本正常匹配） |
| `case_sensitive` / 正则键 `/pat/flags` | ✅ | 正则键不受整词限制 |
| 概率与重roll | ✅ | 预览固定结果；「重新生成」携带递增 `attempt` 重新掷骰，不会连续重roll同一结果 |
| 分组、优先级、评分、概率、sticky/cooldown/delay | ✅ | 均有覆盖测试 |
| 递归控制 `exclude_recursion` / `prevent_recursion` / `delay_until_recursion` | ✅ | 支持 |
| `triggers` 生成类型过滤 | ⚠️ | 字段映射与编辑器已支持（`triggers` ↔ `generationTypes`）；当前生成链路只传入 `normal` 与 `regenerate`，`quiet`/`continue`/`impersonate` 尚未细分 |
| `vectorized` 向量检索 | ⚠️ | 已接入向量召回与索引落盘：内置离线特征向量（默认）、Ollama `/api/embed`、OpenAI 兼容 `/embeddings` 三种来源，外部接口异常自动回退内置向量。内置向量是确定性特征哈希而非完整语义 embedding，跨同义词召回建议接语义模型 |

## 3. 提示词预设（Prompt Presets）

| 能力 | 状态 | 说明 |
|---|---|---|
| `prompts` + 按角色 `prompt_order` | ✅ | 未列入 `prompt_order` 或设为 `enabled: false` 的条目严格禁用；`chatHistory` 被移除时不强行塞回历史 |
| 老式顶层预设（无 `prompts` 但有 `main`/`jailbreak`） | ✅ | 自动构造条目列表与顺序导入 |
| `injection_position` / `injection_depth` / `injection_order` / `role` | ✅ | 深度注入遵循 ST 排序与合并规则 |
| `forbid_overrides` | ✅ | 为 true 时阻止角色 `system_prompt` / `post_history_instructions` 覆盖 `main` / `jailbreak` |
| 采样参数 `temperature` / `top_p` / `openai_max_context` / `openai_max_tokens` | ✅ | 映射到预设并在「使用预设采样参数」时生效 |
| `extensions.regex_scripts`（预设正则） | ✅ | 通过 `sourceSettings` 保留并参与提示词与显示过滤 |

## 4. 宏系统（已按 ST 1.20.1 `macros/definitions/*.js` 校准）

| 分类 | 状态 | 支持的宏与别名 |
|---|---|---|
| 身份与角色 | ✅ | `char`/`bot`、`user`、`group`/`charIfNotGroup`、`groupNotMuted`、`notChar`；`<CHAR>`、`<USER>`、`<BOT>`、`<GROUP>`、`<CHARIFNOTGROUP>`；`description`/`charDescription`、`personality`/`charPersonality`、`scenario`/`charScenario`、`persona`、`personaDescription` |
| 角色提示与备注 | ✅ | `charPrompt`、`charInstruction`（`charJailbreak`）、`postHistoryInstructions`、`charDepthPrompt`、`charCreatorNotes`（`creatorNotes`）、`charVersion`/`version`/`char_version` |
| 开场与示例 | ✅ | `charFirstMessage`/`greeting`（支持 `::index` 取备选开场）、`mesExamples`（格式化含 `<START>`）、`mesExamplesRaw`、`mes_example`（兼容别名） |
| 长度与聊天状态 | ✅ | `maxPrompt`/`maxPromptTokens`、`maxContext`/`maxContextTokens`、`maxResponse`/`maxResponseTokens`、`lastMessage`、`lastUserMessage`、`lastCharMessage`、`lastMessageId`、`allChatRange`、`lastSwipeId`、`currentSwipeId`、`model`、`lastGenerationType` |
| 格式与控制 | ✅ | `trim`（官方 legacy 语义：删除相邻换行）、`newline`、`space`（`count` 参数）、`noop`、`reverse`、`{{//...}}` 注释、`{{//}}...{{///}}` 块注释（内部宏不执行）、嵌套宏从内到外展开 |
| 随机与骰子 | ✅ | `roll`（支持 `{{roll 20}}` 自动转 `1d20`、`NdM+K` 公式）、`random`/`pick`（支持 `::` 或 `,` 分隔与 `\,` 转义） |
| 时间 | ✅ | `time`（含 `{{time::UTC±N}}`）、`time_UTC±N` 系列、`date`、`weekday`、`isotime`、`isodate`、`datetimeformat`（moment 常用格式 token）、`timeDiff` |
| 变量（本地会话 / 全局） | ✅ | `setvar`/`getvar`/`addvar`（数值相加、字符串拼接、数组追加）/`incvar`/`decvar`（返回新值）/`hasvar`/`varexists`/`deletevar`/`flushvar`/`setvarkey`/`getvarkey`；对应 `globalvar` 全套（`setglobalvar` 等、`addglobalvar`、`incglobalvar`、`decglobalvar`、`globalvarexists`、`deleteglobalvar`、`setglobalvarkey`） |

**条件宏与已知宏差异**：
- `{{if 条件}}...{{else}}...{{/if}}` 已支持（第 5 步）：支持 `!` 取反、`.var` 会话变量简写、`$var` 全局变量简写、嵌套宏条件与嵌套 `if`，且未选中分支惰性跳过（其中的 `setvar` 等副作用不会执行）。
- `{{original}}` 在单次 `expandMacros` 中替换一次（与 ST 相同），在提示词组装的 `main` 覆盖中生效。
- **仍不支持 STScript 脚本运行时**：`/if`、`/setvar` 等斜杠命令管道、闭包与 `/` 脚本编排不在 `expandMacros` 中执行。应用内的「指令市场 / 快捷指令」支持直接发送、带输入发送、填入输入框及纯文本提示重写，是 Atelier 自有机制，不等同于 STScript。
- 变量作用域中 `setvar` 写入会话变量（存于 `session.macroVariables.chat`），`$var` / `globalvar` 系列写入跨会话全局变量（`global`）。

## 5. 正则脚本（`regex_scripts`）

| 能力 | 状态 | 说明 |
|---|---|---|
| ST 字段解析 | ✅ | `scriptName`、`findRegex`（`/pat/flags` 或裸字符串，无 flags 默认非全局）、`replaceString`、`placement`（支持数组或单值）、`disabled`、`markdownOnly`、`promptOnly`、`runOnEdit`、`minDepth`/`maxDepth`、`trimStrings`、`substituteRegex`（0/1/2） |
| 作用域与优先级 | ✅ | 按 ST 顺序：全局（`textRules`）→ 角色卡 `extensions.regex_scripts` → 预设 `extensions.regex_scripts` |
| `promptOnly` / `markdownOnly` 作用范围 | ✅ | `promptOnly` 只作用于发给模型的文本；`markdownOnly` 只作用于界面显示；普通规则两边各自独立执行（与 ST 对最终提示词/显示的效果等价） |
| 深度过滤 `minDepth`/`maxDepth` | ✅ | 按历史消息倒数深度（最后一条为 0）精确过滤 |
| `trimStrings`、`{{match}}`、`$0`、`$1`、`$<name>` | ✅ | 与 ST `runRegexScript` 替换逻辑一致，替换结果再做宏展开 |
| 作用位置覆盖 | ⚠️ | 用户消息（placement 1）、AI 输出（placement 2）、世界书内容（placement 5）已接入；思考内容（6）与斜杠命令（3）未单独接入，但导入导出保留字段 |

## 6. 关于「酒馆助手」动态脚本 UI（安全边界说明）

部分 ST 卡（例如本机「母上攻略」）通过 `markdownOnly` 正则把占位符替换为：

````text
```html
<script>$('body').load('https://.../状态栏.html')</script>
```
````

这是酒馆第三方插件「Tavern Helper（酒馆助手）」动态加载远程网页并执行 jQuery 脚本的机制。

- **已生效**：卡自带的「去除变量更新」「对AI隐藏状态栏」等正则现在会正确清理提示词与显示文本中的 `<UpdateVariable>` 状态代码块；Markdown 代码块会作为代码正常展示（安全转义）。
- **刻意不执行**：直接运行来自远程 CDN 的任意 `<script>` 等同于把外部远程代码放进本机客户端，当前版本不会执行这类远程脚本，也不运行第三方 JS 插件运行时。纯 HTML 状态栏代码如需内嵌展示，后续可在隔离沙盒 iframe（无 Tauri IPC 权限）中实现。

## 7. 已在第 5–7 步补齐与仍未覆盖的兼容项

**已在第 5–7 步完成（原先规划项已落地）**：
- 第 5 步：`{{if}}` / `{{else}}` 条件宏、`.var` / `$var` 简写、惰性分支求值、世界书触发诊断面板。
- 第 6 步：`vectorized` 向量召回（内置 / Ollama / OpenAI 兼容 Embedding）与 `vectors/<namespace>.json` 索引落盘、ST 正则 JSON 导入导出、Atelier 自有受控扩展脚本钩子。
- 第 7 步：ST `.json` / `.jsonl` 聊天记录（含 `swipes`、`swipe_id`、`chat_metadata`）导入导出、跨角色移动会话、全局消息搜索跳转、多角色群聊（轮流 / 点名 / 指定发言）与安全 HTML 渲染。

**仍未覆盖（后续路线）**：
- **STScript 与第三方插件运行时**：`/命令` 斜杠脚本与闭包、Tavern Helper JS API、酒馆第三方扩展完整 API。导入 GitHub ST 仓库时只提取正则与纯文字快捷回复。
- **群聊专属开场与细粒度生成类型**：`group_only_greetings` 的运行时开场选用；世界书 `triggers` 中 `quiet` / `continue` / `impersonate` 的细分传入。
- **正则剩余 placement**：斜杠命令（3）与思考内容（6）单独接入。
- **动态状态栏卡片的富交互渲染**：依赖 Tavern Helper 远程脚本的卡片当前做安全降级（占位提示 + 导入警告）；无 Tauri IPC 权限的隔离 iframe 内嵌方案尚未实现。
