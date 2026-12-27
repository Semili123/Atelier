# Atelier 扩展示例与兼容边界

Atelier 支持三类可复用内容：**声明式扩展包**（提示词 + 世界书）、**可选的 Atelier 沙盒脚本**，以及从 SillyTavern 仓库/JSON **导入的正则与纯文字快捷回复**。扩展默认关闭，导入后需在「设置 → 扩展 → 已安装」手动启用。

## 1. 声明式扩展包

最小可用示例：

```json
{
  "version": 1,
  "id": "city-notes",
  "name": "城市设定",
  "description": "在提到车站时补充背景。",
  "prompt": "保持场景中的地理位置一致。",
  "worldInfo": [
    {
      "id": "station",
      "title": "中央车站",
      "keys": ["中央车站"],
      "content": "中央车站位于旧城区的东侧。",
      "order": 100,
      "enabled": true
    }
  ]
}
```

字段规则（以 `parseExtension` 为准）：

| 字段 | 必填 | 说明 |
|---|---|---|
| `version` | 是 | 固定为 `1` |
| `id` | 是 | 1–80 位字母、数字、下划线或连字符，首字符须为字母或数字；同 id 需先移除旧版才能重装 |
| `name` | 是 | 非空，最长 80 字符 |
| `description` | 否 | 最长 300 字符 |
| `prompt` | 条件必填 | 非空提示词片段，拼入预设 `systemPrompt`；与 `worldInfo`、`script` 三者至少一项非空 |
| `worldInfo` | 条件必填 | 最多 200 条世界书条目；每条须有非空 `content`，且为常驻（`constant: true`）或至少有 1 个关键词。支持 `secondaryKeys`、`selectiveLogic`、`probability`、`group` / `groupWeight`、`position` / `depth`、`scanDepth`、`maxTokens` 等字段 |
| `script` | 条件必填 | 可选 JavaScript 脚本文本，最长 20 KB（见下节） |
| `permissions` | 否 | 权限数组，取值 `"text"`、`"messages"`、`"world"`；未填写时解析默认值为最小权限 `["text"]`（`messages` 与 `world` 需在扩展卡片单独勾选授权） |
| `enabled` | 否 | 导入结果固定初始化为 `false`，避免导入即执行 |

声明式扩展不需要脚本权限。世界书条目注入后会使用 `extension:<扩展id>:<序号>` 形式的内部 id，避免与其他世界书冲突。

## 2. 沙盒脚本（Atelier 自有接口，非 ST 插件 API）

含 `script` 的扩展会在三个生成阶段各执行一次脚本主体，脚本可直接读取参数 `context` 并 `return`：

- `beforeWorld`：世界书解析前触发，可通过返回 `worldEntries`（需 `"world"` 权限）调整条目 `content` / `order` / `enabled`。
- `beforePrompt`：提示词发送前触发，默认处理最后一条用户消息 `text`；返回 `messages`（需 `"messages"` 权限）可改写提示词消息数组。
- `afterResponse`：模型流结束、正文落盘前触发，可返回修改后的正文 `text`。

`context` 字段：`hook`、`text`、`messages`、`worldEntries`、`characterName`、`userName`、`generationType`（当前为 `normal` 或 `regenerate`）。未授权 `"text"` 时返回文本不会生效（保留原文），未授权 `"messages"` 时 `messages` 为空数组，未授权 `"world"` 时 `worldEntries` 为空数组。

返回值支持字符串或对象：

```json
{
  "text": "改写后的正文",
  "messages": [{ "role": "system", "content": "补充指令" }],
  "worldEntries": [{ "id": "w1", "content": "调整后的设定", "order": 100, "enabled": true }]
}
```

运行时限制与隔离机制：

- **QuickJS WASM 虚拟机**：脚本不再通过宿主 `new Function` 执行，而是运行在独立 Worker 内的 QuickJS WebAssembly 虚拟机中。VM 全局作用域不存在 `fetch`、`XMLHttpRequest`、`WebSocket`、`document`、`window`、`process`、`importScripts`、`postMessage` 或 Tauri IPC 句柄；源码关键字黑名单已移除（不依赖可被编码/间接引用绕过的正则匹配）。
- **CSP 配合**：桌面端配置 `script-src 'self' 'wasm-unsafe-eval'`，禁止 JS `eval`/`new Function` 与无哈希内联脚本（仅在 WASM 虚拟机内部编译脚本）；同时禁用 `object-src`、`frame-src`、`frame-ancestors`、`base-uri` 和 `form-action`。
- **资源与超时限制**：虚拟机内存上限 24 MB、栈上限 512 KB；QuickJS 中断处理器按 CPU 时间预算（默认 1200 ms）终止死循环；外层 Worker 另设兜底超时并在结束后销毁。脚本必须**同步返回**，返回 Promise 会报错并回退原文。
- **权限与输入输出校验**：主线程对结果做二次权限过滤；`text` 最长 100,000 字符；消息角色仅接受 `system`、`user`、`assistant`，单条内容最长 50,000 字符，最多 200 条；世界书 `order` 取整并限制在 ±1,000,000。传入脚本前的上下文也会按权限裁剪（消息最多最近 40 条，总上下文 JSON 不超过 1 MB），超限安全跳过并保留原文。
- 超时或报错会回退原文并在扩展卡片记录最近运行日志（最多保留 8 条/扩展）。脚本源码上限 20 KB，且不得包含空字节。
- **兼容边界**：这是面向 Atelier 文本处理钩子的隔离运行时，不是 ST 第三方插件运行时：不支持 jQuery、`SillyTavern.getContext()`、Tavern Helper API、斜杠命令脚本或酒馆插件事件总线。第三方 ST 仓库中的 JS 扩展不会执行。

## 3. 导入 SillyTavern 资源

「扩展 → 导入」提供两种入口：

1. **GitHub 仓库**：填写仓库地址 →「读取仓库资源」→ 勾选候选 JSON → 导入。当前只识别其中的 **ST 正则脚本** 与 **纯文字快捷回复**；检测到 `manifest.json` 时会提示，但不会加载其中声明的 JavaScript 插件。
2. **本地 JSON**：导入 ST 正则 `regex_scripts`（数组或包装对象均可），或在「管理正则文本规则」中单独导入/导出 ST 正则文件。

## 4. 密钥与浏览器开发模式

桌面版（Tauri）的模型 API Key 通过 Rust 命令写入 macOS 钥匙串（service 为 `com.atelier.mac`，account 为 `provider:<providerId>`），不会写入 `library.json` / `meta.json` 分片。纯浏览器 `vite dev` 预览没有 Tauri IPC，密钥仅存放在当前页面内存的 `Map` 中（刷新即失），**不会写入 `localStorage`**。桌面端通过原生 Security Framework（`SecItemAdd`/`SecItemUpdate`/`SecItemCopyMatching`/`SecItemDelete`）读写钥匙串，密钥不再作为命令行参数传给 `/usr/bin/security`。由旧版 CLI 写入的条目首次被新版 App 原生 API 访问时，macOS 可能弹出一次“钥匙串访问授权”框，点“始终允许”后不再重复提示。
