import test from "node:test";
import assert from "node:assert/strict";
import { defaultState, normalizeState } from "../src/state.ts";
import { modelPromptText, normalizeModelPrompts } from "../src/model-prompts.ts";
import { contrastRatio, renderDialogueAppearance } from "../src/dialogue-appearance.ts";
import { applyConversationStyle } from "../src/conversation-settings.ts";

test("model prompts remain scoped to a provider and model after state migration", () => {
  const state = defaultState();
  state.providers[0].modelPrompts = {
    alpha: [
      { id: "a", name: "说明", content: "使用简洁语言。", enabled: true },
      { id: "b", name: "备用", content: "备用内容", enabled: false },
    ],
  };
  const restored = normalizeState(state);
  assert.equal(modelPromptText(restored.providers[0].modelPrompts, "alpha"), "使用简洁语言。");
  assert.equal(modelPromptText(restored.providers[0].modelPrompts, "beta"), "");
  assert.equal(modelPromptText(restored.providers[1].modelPrompts, "alpha"), "");
  assert.equal(modelPromptText(normalizeModelPrompts({}), "constructor"), "");
});

test("styles change sampler values without changing context or other sampler controls", () => {
  const settings = defaultState().settings;
  settings.contextLength = 10240;
  settings.sampler = { maxTokens: 4096, topP: .9 };
  applyConversationStyle(settings, "creative");
  assert.equal(settings.contextLength, 10240);
  assert.equal(settings.sampler.maxTokens, 4096);
  assert.equal(settings.sampler.frequencyPenalty, .2);
});

test("custom dialogue colors expose picker, hex and preview", () => {
  const settings = defaultState().settings;
  settings.dialogueStyle = "custom";
  const html = renderDialogueAppearance(settings);
  assert.match(html, /dialogue-hex/);
  assert.match(html, /dialogue-preview/);
  assert.equal(contrastRatio("#000000", "#ffffff"), 21);
  assert.equal(contrastRatio("#ffffff", "#ffffff"), 1);
});
