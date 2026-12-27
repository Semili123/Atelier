import test from "node:test";
import assert from "node:assert/strict";
import type { CharacterCard, ChatSession, Preset, WorldInfoEntry } from "../../atelier-core/src/types.ts";
import { assemblePrompt } from "../../atelier-core/src/prompt.ts";
import {
  activateCardVersion, cardVersionsFor, ensureInitialVersion, previewCardVersion,
  recordCardVersion, renameCardVersion, snapshotCard,
} from "../src/card-versions.ts";
import {
  normalizeSessionBinding, readContextBindingForm, resolveSessionContext, saveSessionContextBinding,
} from "../src/context-binding.ts";
import { makeRequestDiagnostic } from "../src/prompt-manager.ts";
import { createSession, defaultPresets, defaultState, normalizeState } from "../src/state.ts";

function worldEntry(id: string, content: string): WorldInfoEntry {
  return { id, keys: ["钥匙"], content, order: 1, enabled: true, constant: true };
}

function sampleCard(overrides: Partial<CharacterCard> = {}): CharacterCard {
  const ts = "2026-01-01T00:00:00.000Z";
  return {
    id: "char-a", name: "阿青", description: "旧版设定", personality: "", scenario: "",
    firstMessage: "主开场", exampleDialogues: [], tags: [], specVersion: 3, extensions: {},
    visibility: "private", createdAt: ts, updatedAt: ts,
    avatarUrl: "data:image/png;base64,AAAA",
    ...overrides,
  };
}

test("角色卡版本：记录变更、去重、重命名、只读预览与切换保留媒体", () => {
  const state = defaultState();
  const card = sampleCard();
  state.characters = [card];

  ensureInitialVersion(state, card);
  ensureInitialVersion(state, card);
  assert.equal(cardVersionsFor(state, card.id).length, 1);
  assert.equal(cardVersionsFor(state, card.id)[0].name, "初始版本");
  assert.equal(state.cardVersionActive?.[card.id], cardVersionsFor(state, card.id)[0].id);

  // 快照不保存媒体字段
  const snapshot = snapshotCard(card);
  assert.equal(snapshot.avatarUrl, undefined);
  assert.equal(card.avatarUrl, "data:image/png;base64,AAAA");

  recordCardVersion(state, card, "save");
  assert.equal(cardVersionsFor(state, card.id).length, 1, "内容未变化不生成重复版本");

  card.description = "新版设定";
  card.updatedAt = "2026-01-02T00:00:00.000Z";
  const second = recordCardVersion(state, card, "save");
  assert.equal(cardVersionsFor(state, card.id).length, 2);
  assert.equal(second.name, "版本 2");
  assert.equal(state.cardVersionActive?.[card.id], second.id);

  assert.equal(renameCardVersion(state, card.id, second.id, "  夏日线  "), true);
  assert.equal(second.name, "夏日线");
  assert.equal(renameCardVersion(state, card.id, second.id, "   "), false);
  assert.equal(renameCardVersion(state, "no-card", second.id, "x"), false);

  const first = cardVersionsFor(state, card.id)[0];
  const preview = previewCardVersion(state, card.id, first.id);
  assert.equal(preview?.snapshot.description, "旧版设定");
  assert.equal(state.cardVersionActive?.[card.id], second.id, "预览不切换当前版本");

  const activated = activateCardVersion(state, card, first.id);
  assert.equal(activated?.id, first.id);
  assert.equal(card.description, "旧版设定");
  assert.equal(card.avatarUrl, "data:image/png;base64,AAAA", "切换版本保留封面");
  assert.equal(state.cardVersionActive?.[card.id], first.id);
  assert.equal(state.characters[0], card, "原地更新角色对象");
  assert.equal(activateCardVersion(state, card, "missing"), null);
});

test("角色卡版本、按开场对话记录经 normalizeState 容错恢复", () => {
  const state = defaultState();
  const card = state.characters[0];
  ensureInitialVersion(state, card);
  card.description = "新版";
  recordCardVersion(state, card, "save");
  state.cardConversations = { [card.id]: [{ sessionId: "s-1", greetingIndex: 2, createdAt: "2026-01-01T00:00:00.000Z" }] };

  const restored = normalizeState(structuredClone(state));
  assert.equal(cardVersionsFor(restored, card.id).length, 2);
  assert.equal(restored.cardConversations?.[card.id]?.[0]?.greetingIndex, 2);
  assert.ok(restored.cardVersionActive?.[card.id]);

  // 会话上的绑定在加载时规范化，并同步化解已失效的预设 id
  const withBinding = structuredClone(state);
  withBinding.sessions[card.id].contextBinding = {
    embeddedWorldbook: false, worldBookIds: [" b ", "b"] as string[],
    personaMode: "custom", promptPresetId: "preset-missing",
  };
  const restoredBinding = normalizeState(withBinding).sessions[card.id].contextBinding;
  assert.equal(restoredBinding?.embeddedWorldbook, false);
  assert.deepEqual(restoredBinding?.worldBookIds, ["b"]);
  assert.equal(restoredBinding?.promptPresetId, null);

  const dirty = structuredClone(state) as unknown as Record<string, unknown>;
  dirty.cardVersions = {
    [card.id]: [
      null,
      { id: "", snapshot: {} },
      { id: "ver-ok", name: "  ", createdAt: 1, source: 2, snapshot: sampleCard() },
    ],
    bad: "nope",
  };
  dirty.cardVersionActive = { [card.id]: "ver-ok", empty: 3 };
  dirty.cardConversations = {
    [card.id]: [
      { sessionId: "s-1", greetingIndex: -4, createdAt: "x" },
      { sessionId: "s-1", greetingIndex: 1 },
      { sessionId: "", greetingIndex: 0 },
      "bad",
    ],
  };
  const cleaned = normalizeState(dirty);
  assert.equal(cleaned.cardVersions?.[card.id]?.length, 1);
  assert.equal(cleaned.cardVersions?.[card.id]?.[0].name, "版本");
  assert.equal(cleaned.cardVersions?.bad, undefined);
  assert.deepEqual(cleaned.cardVersionActive, { [card.id]: "ver-ok" });
  assert.deepEqual(cleaned.cardConversations?.[card.id]?.map(item => [item.sessionId, item.greetingIndex]), [["s-1", 0]]);
});

test("会话绑定固定卡版本：使用旧版正文，缺失版本给出 warning 并跳过卡片正文", () => {
  const state = defaultState();
  const card = sampleCard();
  state.characters = [card];
  const preset = defaultPresets()[0];
  state.presets = [preset];
  state.activePresetId = preset.id;
  ensureInitialVersion(state, card);
  const initial = cardVersionsFor(state, card.id)[0];
  card.description = "CURRENT_CARD_DESCRIPTION";
  recordCardVersion(state, card, "save");

  const session = createSession(card, preset.id, "gpt-4o-mini");
  saveSessionContextBinding(state, session, { cardVersionId: initial.id });
  const resolved = resolveSessionContext(state, session, card);
  assert.equal(resolved.cardVersion?.id, initial.id);
  assert.equal(resolved.card.description, "旧版设定");
  assert.equal(resolved.warnings.length, 0);

  const assembled = assemblePrompt({
    card: resolved.card,
    preset: resolved.preset,
    model: { id: "gpt-4o-mini", label: "", family: "medium", contextWindow: 131072, pricePer1kInput: 0, pricePer1kOutput: 0, dailyFreeReplies: 0, supportsDeepThink: false },
    messages: session.messages,
    persona: resolved.persona,
    personaName: resolved.personaName,
    guide: resolved.guide,
  });
  const allText = assembled.messages.map(m => m.content).join("\n");
  assert.match(allText, /旧版设定/);
  assert.doesNotMatch(allText, /CURRENT_CARD_DESCRIPTION/);

  session.contextBinding = { ...session.contextBinding, cardVersionId: "ver-gone" };
  const missing = resolveSessionContext(state, session, card);
  assert.equal(missing.cardVersion, undefined);
  assert.ok(missing.warnings.some(w => w.includes("版本不存在")));
  assert.equal(missing.card.description, "");
  assert.equal(missing.card.personality, "");
  assert.equal(missing.card.scenario, "");
  assert.equal(missing.card.firstMessage, "");
});

test("会话绑定世界书：关闭内嵌书、独立多选书与预设齐套", () => {
  const state = defaultState();
  const preset: Preset = {
    id: "p-world", name: "世界预设", systemPrompt: "SYS", contextBudgetRatio: 0.6,
    worldInfo: [worldEntry("preset-entry", "PRESET_WORLD")],
  };
  state.presets = [preset];
  state.activePresetId = preset.id;
  const card = sampleCard({
    promptConfig: { systemPrompt: "CARD_SYS", worldInfo: [worldEntry("card-entry", "CARD_EMBEDDED")] },
    worldBookIds: ["book-a"],
  });
  state.characters = [card];
  state.worldBooks = [
    { id: "book-a", name: "书 A", entries: [worldEntry("a-entry", "BOOK_A")] },
    { id: "book-b", name: "书 B", entries: [worldEntry("b-entry", "BOOK_B")] },
  ];
  const session = createSession(card, preset.id, "gpt-4o-mini");

  const all = resolveSessionContext(state, session, card);
  assert.equal(all.embeddedWorldbook, true);
  assert.deepEqual(all.worldBookIds, ["book-a"]);
  const allContents = all.preset.worldInfo.map(e => e.content);
  assert.ok(allContents.includes("CARD_EMBEDDED"));
  assert.ok(allContents.includes("BOOK_A"));
  assert.ok(!allContents.includes("BOOK_B"));
  assert.ok(all.worldSources.some(source => source.kind === "embedded" && source.entries === 1));
  assert.ok(all.worldSources.some(source => source.kind === "book" && source.id === "book-a"));

  saveSessionContextBinding(state, session, { embeddedWorldbook: false, worldBookIds: ["book-b"] });
  const restricted = resolveSessionContext(state, session, card);
  assert.equal(restricted.embeddedWorldbook, false);
  assert.deepEqual(restricted.worldBookIds, ["book-b"]);
  const restrictedContents = restricted.preset.worldInfo.map(e => e.content);
  assert.ok(!restrictedContents.includes("CARD_EMBEDDED"));
  assert.ok(!restrictedContents.includes("BOOK_A"));
  assert.ok(restrictedContents.includes("PRESET_WORLD"));
  assert.ok(restrictedContents.includes("BOOK_B"));
  assert.ok(!restricted.worldSources.some(source => source.kind === "embedded"));

  // 绑定失效资源时给出 warning，不影响其余来源
  saveSessionContextBinding(state, session, {
    embeddedWorldbook: true, worldBookIds: ["book-missing"], promptPresetId: "preset-missing",
  });
  const warnings = resolveSessionContext(state, session, card);
  assert.ok(warnings.warnings.some(w => w.includes("世界书不存在")));
  assert.ok(warnings.warnings.some(w => w.includes("提示词预设不存在")));
  assert.equal(warnings.presetId, preset.id);
  assert.ok(warnings.preset.worldInfo.some(e => e.content === "CARD_EMBEDDED"));
});

test("会话绑定人设：none / 人设库 / 自定义 / 缺失来源回退", () => {
  const state = defaultState();
  const card = sampleCard();
  state.characters = [card];
  state.userPersonas = [
    { id: "persona-1", name: "小满", description: "LIBRARY_PERSONA", placement: "depth", depth: 2 },
  ];
  const session = createSession(card, state.activePresetId, "gpt-4o-mini");
  session.persona = "OLD_PERSONA";
  session.personaId = "persona-1";
  session.personaName = "旧名";

  // 默认绑定会从旧会话字段推出 library 模式
  const initial = resolveSessionContext(state, session, card);
  assert.equal(initial.personaSource, "library");
  assert.equal(initial.persona, "LIBRARY_PERSONA");
  assert.equal(initial.personaName, "小满");
  assert.equal(initial.personaPlacement, "depth");
  assert.equal(initial.personaDepth, 2);

  saveSessionContextBinding(state, session, { personaMode: "custom", personaName: "旅行者", personaText: "CUSTOM_PERSONA" });
  const custom = resolveSessionContext(state, session, card);
  assert.equal(custom.personaSource, "custom");
  assert.equal(custom.persona, "CUSTOM_PERSONA");
  assert.equal(custom.personaName, "旅行者");
  assert.equal(session.persona, "CUSTOM_PERSONA");
  assert.equal(session.personaId, undefined);

  saveSessionContextBinding(state, session, { personaMode: "none" });
  const none = resolveSessionContext(state, session, card);
  assert.equal(none.personaSource, "none");
  assert.equal(none.persona, "");
  assert.equal(session.persona, "");

  // 人设库条目被删除但会话里仍有旧文本时保留并标注缺失
  session.persona = "KEEP_FALLBACK";
  saveSessionContextBinding(state, session, { personaMode: "library", personaId: "persona-gone" });
  const missing = resolveSessionContext(state, session, card);
  assert.equal(missing.personaSource, "missing");
  assert.equal(missing.persona, "KEEP_FALLBACK");

  session.persona = "";
  saveSessionContextBinding(state, session, { personaMode: "library", personaId: "persona-gone" });
  const empty = resolveSessionContext(state, session, card);
  assert.equal(empty.personaSource, "missing");
  assert.equal(empty.persona, "");
});

test("会话绑定常驻指导与提示词预设：仅启用时注入且只影响当前会话", () => {
  const state = defaultState();
  const base: Preset = { id: "p-base", name: "基础", systemPrompt: "BASE_SYS", contextBudgetRatio: 0.6, worldInfo: [] };
  const alt: Preset = { id: "p-alt", name: "替换", systemPrompt: "ALT_SYS", contextBudgetRatio: 0.6, worldInfo: [] };
  state.presets = [base, alt];
  state.activePresetId = base.id;
  const card = sampleCard();
  state.characters = [card];
  const session = createSession(card, base.id, "gpt-4o-mini");

  saveSessionContextBinding(state, session, { guideEnabled: true, guide: "保持冷峻克制的文风", promptPresetId: alt.id });
  let resolved = resolveSessionContext(state, session, card);
  assert.equal(resolved.presetId, alt.id);
  assert.equal(resolved.preset.systemPrompt, "ALT_SYS");
  assert.equal(resolved.guide.enabled, true);

  const model = { id: "gpt-4o-mini", label: "", family: "medium" as const, contextWindow: 131072 as const, pricePer1kInput: 0, pricePer1kOutput: 0, dailyFreeReplies: 0, supportsDeepThink: false };
  const enabled = assemblePrompt({
    card: resolved.card, preset: resolved.preset, model, messages: session.messages,
    persona: resolved.persona, personaName: resolved.personaName, guide: resolved.guide,
  });
  const enabledText = enabled.messages.map(m => m.content).join("\n");
  assert.match(enabledText, /ALT_SYS/);
  assert.match(enabledText, /【常驻指导】/);
  assert.match(enabledText, /保持冷峻克制的文风/);

  saveSessionContextBinding(state, session, { guideEnabled: false });
  resolved = resolveSessionContext(state, session, card);
  assert.equal(resolved.guide.enabled, false);
  const disabled = assemblePrompt({
    card: resolved.card, preset: resolved.preset, model, messages: session.messages,
    persona: resolved.persona, personaName: resolved.personaName, guide: resolved.guide,
  });
  assert.doesNotMatch(disabled.messages.map(m => m.content).join("\n"), /常驻指导/);

  // 固定块即使超出预算也会被保留（与常驻世界书不同，常驻指导不静默丢弃）
  const tight = assemblePrompt({
    card: resolved.card,
    preset: { ...resolved.preset, maxContextTokens: 12, contextBudgetRatio: 0.5 },
    model,
    messages: session.messages,
    guide: { enabled: true, content: "必须出现" },
  });
  assert.ok(tight.messages.some(m => m.content.includes("必须出现")));
  assert.ok(tight.totalTokens > tight.budgetTokens);
});

test("绑定与请求诊断数据契约：normalize 容错、表单读取与诊断保留最终消息和 warning", () => {
  const normalized = normalizeSessionBinding({
    cardVersionId: "  v1  ",
    embeddedWorldbook: false,
    worldBookIds: [" b ", "b", ""],
    personaMode: "custom",
    personaName: "x".repeat(200),
    personaText: "P",
    guideEnabled: true,
    guide: "G",
    promptPresetId: "  preset-1 ",
  });
  assert.equal(normalized.cardVersionId, "v1");
  assert.equal(normalized.embeddedWorldbook, false);
  assert.deepEqual(normalized.worldBookIds, ["b"]);
  assert.equal(normalized.personaMode, "custom");
  assert.equal(normalized.personaName?.length, 120);
  assert.equal(normalized.promptPresetId, "preset-1");
  const fallback = normalizeSessionBinding({ personaMode: "weird" as never });
  assert.equal(fallback.personaMode, "library");
  assert.equal(fallback.embeddedWorldbook, true);

  // 简化 DOM 查询对象验证表单读取
  const values: Record<string, string> = {
    "#binding-version": "ver-1", "#binding-persona-mode": "custom", "#binding-persona-id": "",
    "#binding-persona-name": " 阿宁 ", "#binding-persona-text": "我行我素", "#binding-guide": "短句",
    "#binding-preset": "p-alt",
  };
  const checks: Record<string, boolean> = {
    "#binding-embedded-worldbook": false, "#binding-guide-enabled": true,
  };
  const fakeRoot = {
    querySelector(selector: string) {
      if (selector in values) return { value: values[selector] };
      if (selector in checks) return { checked: checks[selector] };
      return null;
    },
    querySelectorAll(selector: string) {
      if (selector !== 'input[name="binding-worldbook"]:checked') return [];
      return [{ value: "book-b" }, { value: "book-a" }];
    },
  } as unknown as ParentNode;
  const form = readContextBindingForm(fakeRoot);
  assert.equal(form.cardVersionId, "ver-1");
  assert.equal(form.embeddedWorldbook, false);
  assert.deepEqual(form.worldBookIds, ["book-b", "book-a"]);
  assert.equal(form.personaMode, "custom");
  assert.equal(form.personaName, "阿宁");
  assert.equal(form.personaText, "我行我素");
  assert.equal(form.guideEnabled, true);
  assert.equal(form.guide, "短句");
  assert.equal(form.promptPresetId, "p-alt");

  const state = defaultState();
  const card = sampleCard();
  const preset = defaultPresets()[0];
  const session: ChatSession = createSession(card, preset.id, "gpt-4o-mini");
  const model = { id: "gpt-4o-mini", label: "", family: "medium" as const, contextWindow: 131072 as const, pricePer1kInput: 0, pricePer1kOutput: 0, dailyFreeReplies: 0, supportsDeepThink: false };
  const assembled = assemblePrompt({ card, preset, model, messages: session.messages });
  assembled.warnings = ["测试 warning"];
  const diagnostic = makeRequestDiagnostic("req-1", assembled, preset, model.id, "openai", session);
  assert.equal(diagnostic.sessionId, session.id);
  assert.deepEqual(diagnostic.messages, assembled.messages.map(m => ({ role: m.role, content: m.content })));
  assert.deepEqual(diagnostic.warnings, ["测试 warning"]);
  // 修改原装配结果不会污染已保存快照
  assembled.messages[0].content = "MUTATED";
  assert.notEqual(diagnostic.messages?.[0]?.content, "MUTATED");
});
