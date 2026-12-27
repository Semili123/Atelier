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
| `group_only_greetings` | ✅ | 通过 `sourceData` 保留导出（群聊运行时尚未支持） |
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
| `triggers` 生成类型过滤 | ⚠️ | 字段支持，当前发送类型传入 `normal` 与 `regenerate`（`quiet`/`continue`/`impersonate` 场景未细分） |
| `vectorized` 真向量检索 | ❌ | 当前 `vectorized` 仍用词法相似度（未接 embedding 服务） |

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

**已知宏差异（⚠️）**：
- `{{original}}` 在单次 `expandMacros` 中替换一次（与 ST 相同），在提示词组装的 `main` 覆盖中生效。
- `{{if}}` / `{{else}}` 条件宏、STScript 斜杠命令闭包属于 STScript 脚本运行时，当前不支持（会保留原文并给出诊断提示）。
- 变量作用域中 `setvar` 写入会话变量（对应 ST 的 `ctx.variables.local` 在当前会话中的持久存储，本项目存于 `session.macroVariables.chat`），跨会话全局变量存 `global`。

## 5. 正则脚本（`regex_scripts`）

| 能力 | 状态 | 说明 |
|---|---|---|
| ST 字段解析 | ✅ | `scriptName`、`findRegex`（`/pat/flags` 或裸字符串，无 flags 默认非全局）、`replaceString`、`placement`（支持数组或单值）、`disabled`、`markdownOnly`、`promptOnly`、`runOnEdit`、`minDepth`/`maxDepth`、`trimStrings`、`substituteRegex`（0/1/2） |
| 作用域与优先级 | ✅ | 按 ST 顺序：全局（`textRules`）→ 角色卡 `extensions.regex_scripts` → 预设 `extensions.regex_scripts` |
| `promptOnly` / `markdownOnly` 作用范围 | ✅ | `promptOnly` 只作用于发给模型的文本；`markdownOnly` 只作用于界面显示；普通规则两边各自独立执行（与 ST 对最终提示词/显示的效果等价） |
| 深度过滤 `minDepth`/`maxDepth` | ✅ | 按历史消息倒数深度（最后一条为 0）精确过滤 |
| `trimStrings`、`{{match}}`、`$0`、`$1`、`$<name>` | ✅ | 与 ST `runRegexScript` 替换逻辑一致，替换结果再做宏展开 |
| 作用位置覆盖 | ✅ | 用户消息（placement 1）、AI 输出（placement 2）、世界书内容（placement 5）；思考内容正则（6）与斜杠命令（3）未单独接入 |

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

## 7. 仍未覆盖的兼容项（后续步骤）

- **聊天记录互通**：ST `.json` 聊天记录导入/导出、`swipes` 结构互通（第 7 步）。
- **群聊与多角色**：群聊设置、`group_only_greetings` 运行时选用、`{{group}}` 成员列表（第 7 步）。
- **向量记忆与外部向量库**：`vectorized` 世界书真 embedding、Vector Storage（第 6 步扩展）。
- **STScript 与插件运行时**：`{{if}}` 条件宏、`/命令` 斜杠脚本、Tavern Helper JS API、酒馆第三方扩展完整 API。
