import assert from "node:assert/strict";
import { test } from "node:test";
import { chooseNextSpeaker, buildGroupInstruction, mergeGroupWorldInfo, formatGroupHistoryMessage } from "../src/group-chat.ts";
import type { CharacterGroup } from "../src/state.ts";
import type { CharacterCard, ChatMessage } from "@core/types.ts";

const char = (id: string, name: string, wi: any[] = []): CharacterCard => ({
  id, name, description: `${name}的设定`, personality: "温柔", scenario: "大厅", firstMessage: "你好", exampleDialogues: [],
  tags: [], specVersion: 3, extensions: {}, visibility: "private", createdAt: "", updatedAt: "",
  promptConfig: wi.length ? { systemPrompt: "", worldInfo: wi } : undefined,
});

const a = char("c-a", "林岚", [{ id: "w1", keys: ["雨"], content: "雨设定", order: 1, enabled: true }]);
const b = char("c-b", "沈砚", [{ id: "w2", keys: ["书"], content: "书设定", order: 1, enabled: true }]);
const c = char("c-c", "白露");
const members = [a, b, c];
const group: CharacterGroup = { id: "g1", name: "三人行", memberIds: ["c-a", "c-b", "c-c"], strategy: "round_robin", createdAt: "" };

const msg = (role: "user" | "assistant", content: string, speakerId?: string): ChatMessage => ({
  id: Math.random().toString(36).slice(2), role, content, speakerId, createdAt: "",
});

test("轮询发言：按上次发言角色的下一位轮换，无人发言过则从第一位开始", () => {
  assert.equal(chooseNextSpeaker(group, [], members)?.id, "c-a");
  assert.equal(chooseNextSpeaker(group, [msg("user", "大家好"), msg("assistant", "你好", "c-a")], members)?.id, "c-b");
  assert.equal(chooseNextSpeaker(group, [msg("assistant", "1", "c-b"), msg("assistant", "2", "c-b"), msg("user", "嗯")], members)?.id, "c-c");
  assert.equal(chooseNextSpeaker(group, [msg("assistant", "3", "c-c")], members)?.id, "c-a");
});

test("手动指定发言者优先；memberIds 中的角色被删除时自动跳过", () => {
  assert.equal(chooseNextSpeaker(group, [msg("assistant", "1", "c-a")], members, "c-c")?.id, "c-c");
  const partial = members.filter(m => m.id !== "c-b");
  assert.equal(chooseNextSpeaker(group, [msg("assistant", "1", "c-a")], partial)?.id, "c-c");
});

test("点名策略：用户消息 @角色名 优先指定发言，无点名回退轮询", () => {
  const mentionGroup = { ...group, strategy: "mention" as const };
  assert.equal(chooseNextSpeaker(mentionGroup, [msg("assistant", "1", "c-a"), msg("user", "@白露 你觉得呢？")], members)?.id, "c-c");
  assert.equal(chooseNextSpeaker(mentionGroup, [msg("assistant", "1", "c-a"), msg("user", "随便聊聊")], members)?.id, "c-b");
});

test("群指令块包含当前发言角色与其他成员说明，禁止代写他人台词", () => {
  const text = buildGroupInstruction(group, a, members);
  assert.ok(text.includes("林岚"));
  assert.ok(text.includes("只扮演"));
  assert.ok(text.includes("沈砚") && text.includes("白露"));
});

test("群世界书合并去重；群历史消息加上发言者名字前缀", () => {
  const merged = mergeGroupWorldInfo([a, b, a]);
  assert.equal(merged.length, 2);
  const userLine = formatGroupHistoryMessage(msg("user", "早上好"), a, "阿宁");
  assert.ok(userLine.includes("阿宁") && userLine.includes("早上好"));
  const aiLine = formatGroupHistoryMessage(msg("assistant", "早", "c-b"), b, "阿宁");
  assert.ok(aiLine.startsWith("【沈砚】") || aiLine.startsWith("沈砚："), aiLine);
});
