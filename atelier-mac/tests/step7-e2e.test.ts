import assert from "node:assert/strict";
import { test } from "node:test";
import { readFileSync } from "node:fs";
import { parseStChatFile, exportStChatFile } from "../src/chat-st.ts";
import { defaultState, normalizeState } from "../src/state.ts";
import { chooseNextSpeaker, mergeGroupWorldInfo } from "../src/group-chat.ts";
import { StateSaver, shardFiles, splitIntoShards, type StorageWriter } from "../src/storage.ts";

test("验收：ST 聊天记录导入后可继续对话，再导出仍保留原有 swipes、swipe_info、extra 和分支信息", () => {
  const sampleText = readFileSync(new URL("./st-samples/st-chat-export.json", import.meta.url), "utf8");
  const parsed = parseStChatFile(sampleText);
  const session = {
    id: "sess-st", ownerId: "local-user", characterId: "char-lin", presetId: "preset-story", modelId: "gpt-4o-mini", persona: "",
    messages: parsed.messages, createdAt: parsed.createdAt, updatedAt: parsed.createdAt,
    chatMetadata: parsed.chatMetadata, sourceChatHeader: parsed.header,
    branchFrom: { sessionId: "parent-session", messageId: "parent-msg" },
  };

  const originalCount = parsed.messages.length;
  // 模拟用户在导入后继续聊了 2 轮并切换了 swipe
  session.messages[0].alternativeIndex = 1;
  session.messages[0].content = session.messages[0].alternatives![1];
  session.messages.push(
    { id: "new-u", role: "user", content: "后来呢？", createdAt: new Date().toISOString() },
    { id: "new-a", role: "assistant", content: "后来雨停了。", alternatives: ["后来雨停了。", "雨停了你还没走。"], alternativeIndex: 1, content: "雨停了你还没走。", createdAt: new Date().toISOString() } as any,
  );

  const out = exportStChatFile(session as any, "jsonl", "林岚", "阿宁");
  const reimported = parseStChatFile(out);

  assert.equal(reimported.messages.length, originalCount + 2, "新增对话保留");
  assert.equal(reimported.messages[0].alternativeIndex, 1);
  assert.equal(reimported.messages[0].content, "门没锁，进来吧。");
  assert.deepEqual(reimported.messages[0].alternatives, ["雨下得久了，纸边会起毛。你来得正好。", "门没锁，进来吧。"]);
  assert.equal(reimported.messages.at(-1)?.alternativeIndex, 1);
  assert.equal(reimported.chatMetadata.note_prompt, "保持氛围");
  assert.deepEqual(reimported.chatMetadata.branch_from, { sessionId: "parent-session", messageId: "parent-msg" });
});

test("群聊会话使用 group: 归属键可在分片存储中独立保存并恢复", async () => {
  const state = defaultState();
  const group = { id: "group-abc", name: "夜谈小组", memberIds: [state.characters[0].id, state.characters[1].id], strategy: "round_robin" as const, createdAt: new Date().toISOString() };
  state.groups = [group];
  const gs = {
    id: "gs-1", ownerId: "local", characterId: group.memberIds[0], groupId: group.id,
    presetId: state.activePresetId, modelId: state.settings.activeModel, persona: "",
    messages: [
      { id: "m0", role: "assistant" as const, content: "大家好", speakerId: group.memberIds[0], speakerName: state.characters[0].name, createdAt: "" },
      { id: "u1", role: "user" as const, content: "都在吗", createdAt: "" },
    ],
    createdAt: "", updatedAt: "",
  };
  state.sessions[`group:${group.id}`] = gs;

  // 内存分片结构检查
  const { shards } = splitIntoShards(state);
  assert.ok(shards.sessions[`group:${group.id}`]);
  const files = shardFiles(shards);
  assert.ok(Object.keys(files).some(k => k.startsWith("sessions/")));

  // 用 normalizeState 模拟重载（从 state.sessions 携带 group: 键的输入恢复）
  const restored = normalizeState({ ...state, version: 2 });
  assert.equal(restored.groups?.length, 1);
  assert.equal(restored.sessions[`group:${group.id}`]?.id, "gs-1", "群会话在重启恢复后仍在");
  assert.equal(restored.sessions[`group:${group.id}`]?.messages[0].speakerName, state.characters[0].name);

  // 发言轮转：上一位是 members[0]，下一位应为 members[1]
  const members = group.memberIds.map(id => state.characters.find(c => c.id === id)!);
  assert.equal(chooseNextSpeaker(group, gs.messages, members)?.id, group.memberIds[1]);
  assert.ok(mergeGroupWorldInfo(members).length >= 0);
});

test("JSON 数组格式导出同样可被解析且保留 swipe_id", () => {
  const sampleText = readFileSync(new URL("./st-samples/st-chat-export.json", import.meta.url), "utf8");
  const p = parseStChatFile(sampleText);
  const s = { id: "s", ownerId: "", characterId: "c", presetId: "p", modelId: "m", persona: "", messages: p.messages, createdAt: p.createdAt, updatedAt: p.createdAt, chatMetadata: p.chatMetadata, sourceChatHeader: p.header };
  const out = exportStChatFile(s as any, "json", "林岚", "龙飞");
  const parsedJson = JSON.parse(out);
  assert.ok(Array.isArray(parsedJson));
  assert.equal(parsedJson[0].character_name, "林岚");
  assert.equal(parsedJson[1].swipes.length, 2);
});
