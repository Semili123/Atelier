import test from "node:test";
import assert from "node:assert/strict";
import { renderConversationSettings } from "../src/conversation-settings.ts";
import { defaultSettings, normalizeState, defaultState } from "../src/state.ts";
import { assemblePrompt } from "../../atelier-core/src/prompt.ts";

test("settings expose selected context and reasoning mode", () => {
  const settings = { ...defaultSettings(), contextLength: 32768, deepThinking: true, thinkingMode: "effort" as const };
  const html = renderConversationSettings(settings, "openai");
  assert.match(html, /data-length="32768" aria-pressed="true"/);
  assert.match(html, /data-thinking-mode/);
  assert.doesNotMatch(renderConversationSettings(settings, "anthropic"), /data-thinking-mode/);
});

test("older state gets safe defaults", () => {
  const old = defaultState();
  delete old.settings.contextLength;
  delete old.settings.deepThinking;
  const restored = normalizeState(old);
  assert.equal(restored.settings.contextLength, 16384);
  assert.equal(restored.settings.deepThinking, false);
});

test("explicit context cap and memory budget are applied", () => {
  const input = {
    card: { name: "角色", description: "", personality: "", scenario: "", exampleDialogues: [] },
    preset: { systemPrompt: "故事", worldInfo: [], contextBudgetRatio: 0.25, maxContextTokens: 10240 },
    model: { contextWindow: 131072 }, messages: [], memorySummary: "记".repeat(5000),
  };
  const normal = assemblePrompt(input);
  const enhanced = assemblePrompt({ ...input, memoryBudgetRatio: 0.35 });
  assert.equal(normal.budgetTokens, 10240);
  assert.ok(enhanced.totalTokens > normal.totalTokens);
});
