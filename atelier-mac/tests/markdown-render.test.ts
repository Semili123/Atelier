import assert from "node:assert/strict";
import { test } from "node:test";
import { renderRichText } from "../src/format.ts";
import { expandMacros } from "../../atelier-core/src/macros.ts";
import { assemblePrompt } from "../../atelier-core/src/prompt.ts";
import { defaultPresets, defaultCharacters } from "../src/state.ts";

test("renderRichText：围栏代码块完整转义为 pre/code，不执行也不拆解内部标签", () => {
  const html = renderRichText("前文\n\n```html\n<body><script>alert(1)</script>\n**不应加粗**\n</body>\n```\n\n后文");
  assert.ok(html.includes("<pre"), "包含 pre 代码块容器");
  assert.ok(html.includes("&lt;script&gt;"), "script 标签被转义");
  assert.ok(!html.includes("<script>"), "不存在未转义的 script 标签");
  assert.ok(!html.includes("<strong>不应加粗</strong>"), "代码块内部不应用粗体语法");
  assert.ok(html.includes("前文") && html.includes("后文"));
});

test("renderRichText：粗体、斜体、行内代码、标题、无序与有序列表", () => {
  const html = renderRichText("### 标题\n\n这是 **粗体** 与 *斜体* 与 `a<b`。\n\n- 项目一\n- 项目二\n\n1. 第一步\n2. 第二步");
  assert.ok(html.includes("<h") && html.includes("标题"));
  assert.ok(html.includes("<strong>粗体</strong>"));
  assert.ok(html.includes("<em>斜体</em>"));
  assert.ok(html.includes("<code>a&lt;b</code>"));
  assert.ok(html.includes("<ul>") && html.includes("<li>项目一</li>"));
  assert.ok(html.includes("<ol>") && html.includes("<li>第一步</li>"));
});

test("renderRichText：表格渲染、白名单 HTML 单元格与链接协议白名单", () => {
  const html = renderRichText("| 名称 | 状态 |\n| --- | --- |\n| 好感 | <b>上升</b> |");
  assert.ok(html.includes("<table") && html.includes("<td>"));
  assert.ok(html.includes("<b>上升</b>"), "白名单标签 <b> 在表格内正常渲染");
  const link = renderRichText("[点我](javascript:alert(1)) 与 [官网](https://example.com)");
  assert.ok(!link.includes('href="javascript:'), "javascript: 协议被拒绝");
  assert.ok(link.includes('href="https://example.com"'));
});

test("renderRichText：普通对话保留 dialogue 高亮与粗体兼容", () => {
  const html = renderRichText("她轻声说：“你好”\n\n**第二段**");
  assert.ok(html.includes('class="dialogue"'));
  assert.ok(html.includes("<strong>第二段</strong>"));
});

test("{{original}} 宏：在卡片 system_prompt 覆盖时引用预设原 main 内容且只替换一次", () => {
  const r = expandMacros("{{original}}\n额外约束：{{original}}", { character: defaultCharacters()[0], original: "预设原主词" } as any);
  assert.equal(r.text, "预设原主词\n额外约束：");
  const card = { ...defaultCharacters()[0], systemPromptOverride: "{{original}}\n追加角色规则", promptConfig: undefined };
  const preset = { ...defaultPresets()[0], items: [
    { id: "main", identifier: "main", name: "main", content: "预设 MAIN 原文", enabled: true, order: 1, kind: "static" as const },
  ] };
  const out = assemblePrompt({ card, preset, model: { id: "gpt-4o-mini", contextWindow: 16384 }, messages: [] });
  assert.equal(out.messages[0]?.content, "预设 MAIN 原文\n追加角色规则");
});
