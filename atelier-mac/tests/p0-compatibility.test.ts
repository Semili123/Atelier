import test from "node:test";
import assert from "node:assert/strict";
import { assemblePrompt } from "../../atelier-core/src/prompt.ts";
import { countTokens, tokenizerLabel } from "../../atelier-core/src/tokenizer.ts";
import { resolvePresetSampling, parseSillyPreset, orderedPromptItems } from "../../atelier-core/src/prompt-presets.ts";
import { expandMacros } from "../../atelier-core/src/macros.ts";
import { readWorldEntries, writeWorldEntry, exportCharacterCard, importCharacterCard, embedCharacterPng } from "../src/character-card.ts";
import { defaultState, normalizeState } from "../src/state.ts";
import type { CharacterCard, Preset } from "../../atelier-core/src/types.ts";

const card: CharacterCard = { id: "c", name: "林", description: "", personality: "", scenario: "",
  exampleDialogues: [], firstMessage: "", tags: [], specVersion: 3, extensions: {}, visibility: "private", createdAt: "", updatedAt: "" };
const preset: Preset = { id: "p", name: "p", systemPrompt: "故事", worldInfo: [], contextBudgetRatio: .25 };
const model = { id: "gpt-4o", label: "", family: "medium" as const, contextWindow: 131072 as const,
  pricePer1kInput: 0, pricePer1kOutput: 0, dailyFreeReplies: 0, supportsDeepThink: false };
const messages = [{ id: "u", role: "user" as const, content: "你好", createdAt: "" }];

test("world depth role survives interchange and reaches the prompt", () => {
  const entries = readWorldEntries({ entries: [{ content: "线索", constant: true, extensions: { position: 4, depth: 0, role: 2 } }] });
  assert.equal(entries[0].role, "assistant");
  assert.equal((writeWorldEntry(entries[0], 0).extensions as Record<string, unknown>).role, 2);
  const result = assemblePrompt({ card, preset: { ...preset, worldInfo: entries }, model, messages });
  assert.deepEqual(result.messages.at(-1), { role: "assistant", content: "线索" });
});

test("V2 and V3 cards round trip through JSON and PNG", async () => {
  const png = Uint8Array.from(Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aXioAAAAASUVORK5CYII=", "base64"));
  for (const specVersion of [2, 3] as const) {
    const json = exportCharacterCard({ ...card, specVersion }, preset);
    const imported = await importCharacterCard(new File([JSON.stringify(json)], "card.json"), preset);
    assert.equal(imported.specVersion, specVersion);
    const bytes = embedCharacterPng(png, json);
    const fromPng = await importCharacterCard(new File([bytes], "card.png", { type: "image/png" }), preset);
    assert.equal(fromPng.specVersion, specVersion);
    assert.equal(exportCharacterCard(fromPng, preset).spec, "chara_card_v" + specVersion);
  }
});

test("preset sampling precedence and numeric ST order", () => {
  const p = { ...preset, usePresetSampling: true, temperature: .2, topP: .8 };
  assert.deepEqual(resolvePresetSampling(p, { temperature: 1, topP: .9 }), { temperature: .2, topP: .8 });
  assert.deepEqual(resolvePresetSampling({ ...p, usePresetSampling: false }, { temperature: 1, topP: .9 }), { temperature: 1, topP: .9 });
  const parsed = parseSillyPreset({ prompts: [{ identifier: "main", content: "x" }], prompt_order: [{ character_id: 100001, order: [{ identifier: "main", enabled: false }] }] });
  assert.equal(orderedPromptItems({ ...p, items: parsed.items, promptOrder: parsed.promptOrder }, "c")[0].enabled, false);
});

test("migration repairs missing preset IDs and moves global variables out of sessions", () => {
  const old = defaultState();
  const raw = structuredClone(old) as unknown as Record<string, any>;
  delete raw.presets[0].id;
  raw.activePresetId = "";
  const session = Object.values(raw.sessions)[0] as Record<string, any>;
  session.presetId = "";
  session.macroVariables = { chat: { local: 1 }, global: { shared: "value" } };
  const migrated = normalizeState(raw);
  assert.ok(migrated.presets[0].id);
  assert.equal(migrated.activePresetId, migrated.presets[0].id);
  const restored = Object.values(migrated.sessions)[0];
  assert.equal(restored.presetId, migrated.presets[0].id);
  assert.equal(restored.macroVariables?.global, undefined);
  assert.equal(migrated.globalMacroVariables?.shared, "value");
  assert.equal(expandMacros("{{getglobalvar:shared}}", { character: card, variables: { global: migrated.globalMacroVariables } }).text, "value");
});

test("disabled history is excluded from budget and explicit tokenizer is used", () => {
  const p: Preset = { ...preset, tokenizer: "cl100k_base", items: [
    { id: "main", name: "main", content: "故事", enabled: true, order: 0, kind: "static" },
    { id: "chatHistory", name: "history", content: "", enabled: false, order: 1, kind: "history" },
  ] };
  const result = assemblePrompt({ card, preset: p, model, messages: [{ ...messages[0], content: "旧历史".repeat(30) }] });
  assert.equal(result.totalTokens, result.messages.reduce((n, m) => n + countTokens(m.content, model.id, "cl100k_base") + 4, 0));
  assert.equal(result.droppedHistoryCount, 0);
  assert.match(result.tokenizer ?? "", /cl100k_base/);
  assert.match(tokenizerLabel("deepseek-chat"), /近似估算/);
});
