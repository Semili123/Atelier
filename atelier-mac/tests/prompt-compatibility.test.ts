import test from "node:test";
import assert from "node:assert/strict";
import { expandMacros } from "../../atelier-core/src/macros.ts";
import { parseSillyPreset, exportSillyPreset, orderedPromptItems } from "../../atelier-core/src/prompt-presets.ts";
import { assemblePrompt } from "../../atelier-core/src/prompt.ts";
import { countTokens, truncateTokens } from "../../atelier-core/src/tokenizer.ts";
import { movePromptItem, redactDiagnostic } from "../src/prompt-manager.ts";
import { parseSillyAssets } from "../src/silly-packages.ts";
import type { CharacterCard, ChatMessage, Preset } from "../../atelier-core/src/types.ts";

const character: CharacterCard = { id: "c", name: "林", description: "修复师", personality: "沉静", scenario: "雨夜",
  firstMessage: "你好，{{user}}", exampleDialogues: ["<USER>: 你好", "<BOT>: 欢迎"], tags: [], specVersion: 3,
  extensions: {}, visibility: "private", createdAt: "", updatedAt: "" };
const model = { id: "gpt-4o-mini", label: "", family: "medium" as const, contextWindow: 131072 as const,
  pricePer1kInput: 0, pricePer1kOutput: 0, dailyFreeReplies: 0, supportsDeepThink: false };
const smallWindowModel = { ...model, id: "small", contextWindow: 10240 as const };
const messages: ChatMessage[] = [{ id: "u", role: "user", content: "你好 {{char}}", createdAt: "" }];
const preset: Preset = { id: "p", name: "p", systemPrompt: "角色：{{char}}", worldInfo: [], contextBudgetRatio: .25 };

test("real BPE token count and clipping do not split unicode", () => {
  assert.equal(countTokens(""), 0);
  assert.equal(countTokens("hello world"), 2);
  assert.ok(countTokens("这是一段中文") > 3);
  assert.ok(countTokens("hello", "gpt-4o") >= 1);
  const clipped = truncateTokens("中文🙂abc", 2);
  assert.ok(clipped.length > 0);
  assert.ok(!/[\uD800-\uDBFF]$/.test(clipped));
  assert.ok(countTokens(clipped) <= 2);
});

test("ST macros expand for user messages, card data and unknown macro diagnostics", () => {
  const now = new Date("2026-12-26T08:00:00Z");
  const result = expandMacros("{{char}}/{{user}}/{{date_UTC+8}}/{{roll:1d6}}/{{unknownMacro}}", {
    character, userName: "阿宁", messages, now, random: () => .5,
  });
  assert.match(result.text, /林\/阿宁\/2026-12-26\/4/);
  assert.equal(result.diagnostics.length, 1);
  assert.equal(result.diagnostics[0].status, "unsupported");
  const variables = {};
  const mutation = expandMacros("{{setvar:chapter::2}}{{getvar:chapter}} {{incvar:chapter}}{{getvar:chapter}}", { character, variables });
  assert.equal(mutation.text, "2 33", "官方 ST：incvar 会输出自增后的新值");
  assert.deepEqual(variables, { chat: { chapter: 3 } });
  expandMacros("{{setglobalvar:g::7}}", { character, variables });
  assert.equal(expandMacros("{{getglobalvar:g}}", { character, variables }).text, "7");
  assert.equal(expandMacros("a {{// do not send}} b", { character }).text, "a  b");
});

test("legacy aliases and trim are preserved", () => {
  // ST legacy trim：只删除与 {{trim}} 相邻的换行（空格保留）
  const text = expandMacros("A\n\n{{trim}}\n\n{{char}}\n\n{{trim}}\n\nB <USER> <BOT> {{description}} {{random:a,b,c}}", {
    character, userName: "User", random: () => .9,
  }).text;
  assert.equal(text, "A林B User 林 修复师 c");
});

test("ST preset imports roles, depth, prompt order and preserves unknown settings", () => {
  const parsed = parseSillyPreset({ name: "ST", custom_flag: "keep", prompts: [
    { identifier: "main", name: "Main", content: "Main" },
    { identifier: "note", name: "Note", content: "Depth {{char}}", injection_position: 1, injection_depth: 0, role: "user" },
  ], prompt_order: [{ character_id: "c", order: [{ identifier: "note", enabled: true }, { identifier: "main", enabled: true }, { identifier: "chatHistory", enabled: true }] }] });
  assert.equal(parsed.sourceSettings.custom_flag, "keep");
  const output = exportSillyPreset({ ...preset, ...parsed, id: "p" });
  assert.equal(output.custom_flag, "keep");
  assert.equal(output.prompt_order[0].order[0].identifier, "note");
  const assembled = assemblePrompt({ card: character, preset: { ...preset, items: parsed.items, promptOrder: parsed.promptOrder }, model, messages, personaName: "阿宁" });
  assert.equal(assembled.messages.at(-1)?.role, "user");
  assert.equal(assembled.messages.at(-1)?.content, "Depth 林");
  assert.ok(assembled.messages.some(m => m.content === "你好 林"));
  assert.ok(assembled.tokenizer?.includes("o200k_base"));
});

test("ordered preset moves history and can disable builtin markers", () => {
  const parsed = parseSillyPreset({ prompts: [
    { identifier: "main", content: "Before" }, { identifier: "after", content: "After" }, { identifier: "chatHistory", marker: true },
  ], prompt_order: [{ character_id: "c", order: [
    { identifier: "main", enabled: true }, { identifier: "chatHistory", enabled: true }, { identifier: "after", enabled: true },
  ] }] });
  const items = orderedPromptItems({ ...preset, items: parsed.items, promptOrder: parsed.promptOrder }, "c");
  assert.deepEqual(items.map(i => i.id), ["main", "chatHistory", "after"]);
  const assembled = assemblePrompt({ card: character, preset: { ...preset, items: parsed.items, promptOrder: parsed.promptOrder }, model, messages });
  assert.equal(assembled.messages.at(-1)?.content, "After");
  const disabled = structuredClone(parsed.promptOrder);
  disabled.c = disabled.c.map(entry => ({ ...entry, enabled: entry.identifier !== "chatHistory" }));
  const noHistory = assemblePrompt({ card: character, preset: { ...preset, items: parsed.items, promptOrder: disabled }, model, messages });
  assert.ok(!noHistory.messages.some(m => m.content === "你好 林"));
});

test("default legacy presets keep character, world and author note positions", () => {
  const result = assemblePrompt({ card: character, preset: { ...preset, authorNote: { content: "作者注", depth: 0 }, worldInfo: [
    { id: "w", keys: [], content: "世界", order: 1, enabled: true, constant: true },
  ] }, model, messages });
  assert.ok(result.messages[0].content.includes("角色：林"));
  assert.ok(result.messages.some(message => message.content.includes("世界")));
  assert.equal(result.messages.at(-1)?.content, "作者注");
  assert.equal(result.totalTokens, result.messages.reduce((sum, m) => sum + countTokens(m.content, model.id) + 4, 0));
  const bounded = assemblePrompt({ card: character, preset: { ...preset, worldInfo: [{ id: "w", keys: [], content: "世界", order: 1, enabled: true, constant: true }] }, model: smallWindowModel, messages });
  assert.ok(bounded.totalTokens <= bounded.budgetTokens);
  assert.ok(bounded.layers.every(layer => countTokens(layer.content, smallWindowModel.id) === layer.tokens));
});

test("prompt UI moves items without equal-order ties and exports no credentials", () => {
  const parsed = parseSillyPreset({ prompts: [{ identifier: "a", content: "a" }, { identifier: "b", content: "b" }] });
  const editor = { presetId: "p", items: parsed.items };
  movePromptItem(editor, "b", -1);
  assert.deepEqual(editor.items.slice(0, 2).map(i => i.id), ["b", "a"]);
  assert.equal(redactDiagnostic({ apiKey: "sk-secret123", usage: { total_tokens: 3 }, text: "Bearer abcdef" }).includes("secret123"), false);
  assert.match(redactDiagnostic({ usage: { total_tokens: 3 } }), /total_tokens/);
});

test("SillyTavern prompt-only regex is no longer discarded", () => {
  const parsed = parseSillyAssets({ findRegex: "/foo/g", replaceString: "bar", placement: [2], promptOnly: true }, "x");
  assert.equal(parsed.rules.length, 1);
  assert.equal(parsed.rules[0].promptOnly, true);
});
