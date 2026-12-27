import test from "node:test";
import assert from "node:assert/strict";
import { selectHistory } from "../../atelier-core/src/history-memory.ts";
import { estimateTokens, assemblePrompt } from "../../atelier-core/src/prompt.ts";
import { applyConversationStyle, renderConversationStyles } from "../src/conversation-settings.ts";
import { defaultSettings } from "../src/state.ts";
import type { ChatMessage } from "../../atelier-core/src/types.ts";

function history(n: number): ChatMessage[] {
  return Array.from({ length: n }, (_, i) => [
    { id: 'u' + i, role: 'user' as const, content: '对话' + i, createdAt: '' },
    { id: 'a' + i, role: 'assistant' as const, content: i === 40 ? '他们约定明天见面。' : '日常聊天。', createdAt: '' },
  ]).flat();
}

test("disabled memory keeps at most 25 turns", () => {
  const result = selectHistory(history(80), 10000, false, estimateTokens);
  assert.equal(result.messages.length, 50);
  assert.equal(result.messages[0].id, 'u55');
});

test("enhancement preserves important older facts within budget without mutating history", () => {
  const source = history(100);
  const copy = structuredClone(source);
  const result = selectHistory(source, 650, true, estimateTokens);
  assert.ok(result.messages.some(m => m.id === 'a40'));
  assert.equal(result.messages.at(-1)?.id, 'a99');
  assert.deepEqual(source, copy);
  assert.ok(result.messages.reduce((n, m) => n + estimateTokens(m.content) + 4, 0) <= 650);
  const indices = result.messages.map(m => source.findIndex(s => s.id === m.id));
  assert.deepEqual(indices, [...indices].sort((a, b) => a - b));
});

test("enhancement leaves the prompt budget unchanged and limits history to 200 turns", () => {
  const source = history(220);
  const result = selectHistory(source, 100000, true, estimateTokens);
  assert.ok(result.messages.every(m => Number(m.id.slice(1)) >= 20));
  const input = { card: { name: "角色", description: "", personality: "", scenario: "", exampleDialogues: [] },
    preset: { systemPrompt: "故事", worldInfo: [], contextBudgetRatio: 0.25, maxContextTokens: 10240 },
    model: { contextWindow: 131072 }, messages: source };
  assert.equal(assemblePrompt(input).budgetTokens, assemblePrompt({ ...input, memoryEnhancement: true }).budgetTokens);
});

test("styles change sampling and context without changing capability switches", () => {
  const settings = { ...defaultSettings(), memoryEnhancement: true, deepThinking: true };
  settings.contextLength = 10240;
  applyConversationStyle(settings, "creative");
  assert.equal(settings.contextLength, 10240);
  assert.equal(settings.temperature, 1.15);
  assert.equal(settings.memoryEnhancement, true);
  assert.equal(settings.deepThinking, true);
  assert.match(renderConversationStyles(settings), /selected/);
});
