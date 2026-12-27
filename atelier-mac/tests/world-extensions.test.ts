import test from "node:test";
import assert from "node:assert/strict";
import { assemblePrompt, resolveWorldInfo, worldInfoMatches } from "../../atelier-core/src/prompt.ts";
import type { WorldInfoEntry } from "../../atelier-core/src/types.ts";
import { applyExtensions, EXTENSION_CATALOG, parseExtension } from "../src/extensions.ts";

const card = { id: "c", name: "林", description: "人物", personality: "", scenario: "", exampleDialogues: [], firstMessage: "", tags: [], specVersion: 3 as const, extensions: {}, visibility: "private" as const, createdAt: "", updatedAt: "" };
const messages = [{ id: "u", role: "user" as const, content: "下雨，走进书店", createdAt: "" }];
const entry = (id: string, extra: Partial<WorldInfoEntry> = {}): WorldInfoEntry =>
  ({ id, keys: ["雨"], content: "雨水", order: 1, enabled: true, ...extra });

test("selective logic and probability are respected", () => {
  assert.equal(worldInfoMatches(entry("a", { secondaryKeys: ["书店", "咖啡"], selectiveLogic: "all" }), card, messages), false);
  assert.equal(worldInfoMatches(entry("a", { secondaryKeys: ["咖啡"], selectiveLogic: "notAny" }), card, messages), true);
  const world = resolveWorldInfo([entry("a", { probability: 0 }), entry("b", { probability: 100 })], card, messages, "", 100);
  assert.deepEqual(world.selected.map(e => e.id), ["b"]);
  assert.equal(world.reasons.get("a"), "概率跳过");
});

test("groups, budget and recursive activation are consistent", () => {
  const entries = [entry("a", { group: "g" }), entry("b", { group: "g" }),
    entry("c", { keys: ["书架"], content: "隐藏线索", recursive: true }),
    entry("d", { constant: true, content: "书架", order: 0 })];
  const a = resolveWorldInfo(entries, card, messages, "", 100);
  assert.equal(a.selected.filter(e => e.group === "g").length, 1);
  assert.ok(a.selected.some(e => e.id === "c"));
  assert.deepEqual(a.selected, resolveWorldInfo(entries, card, messages, "", 100).selected);
  assert.equal(resolveWorldInfo(entries, card, messages, "", 0).selected.length, 0);
});

test("world insertion positions affect prompt order", () => {
  const preset = { id: "p", name: "p", systemPrompt: "系统", contextBudgetRatio: .25,
    maxContextTokens: 10240, worldInfo: [
      entry("before", { content: "前置", position: "beforeCharacter" }),
      entry("depth", { content: "深度", position: "depth", depth: 0 }),
      entry("after", { content: "后置" })] };
  const result = assemblePrompt({ card, preset, model: { id: "m", label: "m", family: "medium",
    contextWindow: 131072, pricePer1kInput: 0, pricePer1kOutput: 0, dailyFreeReplies: 0, supportsDeepThink: false }, messages });
  const orderedText = result.messages.map(m => m.content).join("\n");
  assert.match(orderedText, /前置[\s\S]*角色名[\s\S]*后置/);
  assert.equal(result.messages.at(-1)?.content, "深度");
});

test("extensions install as data and only enabled ones affect prompts", () => {
  const preset = { id: "p", name: "p", systemPrompt: "系统", contextBudgetRatio: .25, worldInfo: [] };
  const ext = parseExtension(EXTENSION_CATALOG[0]);
  assert.equal(applyExtensions(preset, [ext]).systemPrompt, "系统");
  ext.enabled = true;
  assert.match(applyExtensions(preset, [ext]).systemPrompt, /时间线/);
  assert.throws(() => parseExtension({ version: 1, id: "bad", name: "空" }));
  const weather = { ...parseExtension(EXTENSION_CATALOG[2]), enabled: true };
  assert.equal(applyExtensions(preset, [weather]).worldInfo[0].id, "extension:weather:0");
});

test("local RAG retrieves durable facts and recent matching chunks", async () => {
  const { retrieveMemory } = await import("../../atelier-core/src/memory-search.ts");
  const messages = [
    { id: "1", role: "user" as const, content: "林青答应明天去中央车站。", createdAt: "" },
    { id: "2", role: "assistant" as const, content: "天气很安静。", createdAt: "" },
    { id: "3", role: "user" as const, content: "我们现在讨论车站的见面安排。", createdAt: "" },
  ];
  const hits = retrieveMemory(messages, "车站见面", 2);
  assert.equal(hits.length, 2);
  assert.match(hits[0].message.content, /车站/);
});

test("extension scripts carry permissions and reject host APIs", async () => {
  const ext = parseExtension({ version: 1, id: "cleaner", name: "清洗", script: "return context.text.toUpperCase();", permissions: ["text"] });
  assert.deepEqual(ext.permissions, ["text"]);
  const { validateExtensionScript } = await import("../src/extension-sandbox.ts");
  const { executeExtensionScript } = await import("../src/extension-sandbox-executor.ts");
  assert.equal(validateExtensionScript("return context.text;"), undefined);
  // 不再依赖可被绕过的源码关键字黑名单：宿主 API 在 QuickJS VM 中物理不存在。
  const denied = await executeExtensionScript("return fetch('https://example.com');", { hook: "beforePrompt", text: "原文", messages: [] }, 500);
  assert.match(denied.error ?? "", /fetch/);
  assert.equal(denied.raw, undefined);
});
