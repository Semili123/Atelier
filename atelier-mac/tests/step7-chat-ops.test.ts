import assert from "node:assert/strict";
import { test } from "node:test";
import { parseStChatFile, exportStChatFile } from "../src/chat-st.ts";
import { defaultCharacters, defaultPresets, defaultState, normalizeState } from "../src/state.ts";
import { moveSessionToCharacter, searchMessagesAcrossChats, jumpTargetForSession } from "../src/session-ops.ts";

const sampleChat = [
  { user_name: "阿宁", character_name: "林岚", create_date: "2026-12-27 10:00:00", chat_metadata: { note_prompt: "慢节奏", note_depth: 4, custom_meta: "keep" } },
  { name: "林岚", is_user: false, send_date: "2026-12-27 10:00:10", mes: "第一条回复", swipes: ["第一条回复", "另一个开场"], swipe_id: 0, swipe_info: [{ send_date: "t1" }, { send_date: "t2" }], extra: { token_count: 15 } },
  { name: "阿宁", is_user: true, send_date: "2026-12-27 10:01:00", mes: "你好呀", extra: {} },
  { name: "林岚", is_user: false, send_date: "2026-12-27 10:01:20", mes: "当前显示第二版", swipes: ["第一版旧回复", "当前显示第二版"], swipe_id: 1, extra: { custom_extra: 42 } },
  { name: "系统提示", is_user: false, is_system: true, send_date: "2026-12-27 10:02:00", mes: "戏外系统旁白", extra: { note: "system-flag" } },
];

test("parseStChatFile 支持 JSON 数组与 JSONL 两种格式，swipe_id 映射到 alternativeIndex 且 content 与当前候选一致", () => {
  const fromJson = parseStChatFile(JSON.stringify(sampleChat));
  assert.equal(fromJson.userName, "阿宁");
  assert.equal(fromJson.characterName, "林岚");
  assert.equal(fromJson.messages.length, 4);
  assert.equal(fromJson.chatMetadata?.custom_meta, "keep");

  const m0 = fromJson.messages[0];
  assert.equal(m0.role, "assistant");
  assert.deepEqual(m0.alternatives, ["第一条回复", "另一个开场"]);
  assert.equal(m0.alternativeIndex, 0);

  const m2 = fromJson.messages[2];
  assert.deepEqual(m2.alternatives, ["第一版旧回复", "当前显示第二版"]);
  assert.equal(m2.alternativeIndex, 1);
  assert.equal(m2.content, "当前显示第二版");

  const sys = fromJson.messages[3];
  assert.equal(sys.excludeFromContext, true, "is_system 消息不进模型上下文");

  const jsonl = [JSON.stringify(sampleChat[0]), ...sampleChat.slice(1).map(x => JSON.stringify(x))].join("\n");
  const fromJsonl = parseStChatFile(jsonl);
  assert.deepEqual(fromJsonl.messages.map(m => m.content), fromJson.messages.map(m => m.content));
});

test("exportStChatFile 往返导出保留 swipes、swipe_id、extra、swipe_info 与 chat_metadata 未知字段", () => {
  const parsed = parseStChatFile(JSON.stringify(sampleChat));
  const session = {
    id: "s1", ownerId: "local", characterId: "c1", presetId: "p1", modelId: "m", persona: "",
    messages: parsed.messages, createdAt: parsed.createdAt, updatedAt: parsed.createdAt,
    chatMetadata: parsed.chatMetadata, sourceChatHeader: parsed.header,
  };
  const exportedJson = JSON.parse(exportStChatFile(session as any, "json", "林岚", "阿宁"));
  assert.ok(Array.isArray(exportedJson));
  assert.equal(exportedJson[0].chat_metadata.custom_meta, "keep");
  assert.equal(exportedJson[3].swipes[1], "当前显示第二版");
  assert.equal(exportedJson[3].swipe_id, 1);
  assert.equal(exportedJson[3].extra.custom_extra, 42);
  assert.equal(exportedJson[4].is_system, true);
  assert.deepEqual(exportedJson[1].swipe_info, sampleChat[1].swipe_info);

  // 用户切换 swipe 后导出应反映新的 swipe_id 与 mes
  session.messages[0].alternativeIndex = 1;
  session.messages[0].content = "另一个开场";
  const exported2 = JSON.parse(exportStChatFile(session as any, "json", "林岚", "阿宁"));
  assert.equal(exported2[1].swipe_id, 1);
  assert.equal(exported2[1].mes, "另一个开场");

  // JSONL 导出可再次被解析（无损回路）
  const jsonlOut = exportStChatFile(session as any, "jsonl", "林岚", "阿宁");
  const reParsed = parseStChatFile(jsonlOut);
  assert.equal(reParsed.messages[0].alternativeIndex, 1);
  assert.deepEqual(reParsed.chatMetadata, parsed.chatMetadata);
});

test("moveSessionToCharacter 把当前会话移动到目标角色并保留消息与 swipes", () => {
  const state = defaultState();
  const src = state.characters[0], dst = state.characters[1];
  const cur = state.sessions[src.id];
  cur.messages.push({ id: "u1", role: "user", content: "搬过去的内容", createdAt: "" });
  const targetArchiveBefore = (state.chatArchives?.[dst.id] ?? []).length;

  const result = moveSessionToCharacter(state, cur.id, dst.id);
  assert.equal(result, true);
  assert.equal(state.sessions[dst.id].id, cur.id, "目标角色当前会话变为被移动会话");
  assert.ok(state.sessions[dst.id].messages.some(m => m.content === "搬过去的内容"));
  assert.equal((state.chatArchives?.[dst.id] ?? []).length, targetArchiveBefore + 1, "目标角色原有当前会话转入归档");
  assert.notEqual(state.sessions[src.id]?.id, cur.id, "源角色获得新会话，不残留原引用");
  assert.equal(state.activeCharacterId, dst.id, "切换选中到目标角色");
});

test("searchMessagesAcrossChats 跨角色与归档会话检索消息并返回跳转目标", () => {
  const state = defaultState();
  const c0 = state.characters[0], c1 = state.characters[1];
  const archiveSession = { ...structuredClone(state.sessions[c1.id]), id: "arch-1", title: "旧对话", messages: [{ id: "msg-arch", role: "user" as const, content: "密室里有一把银钥匙", createdAt: "2026-12-20T10:00:00Z" }] };
  (state.chatArchives[c1.id] ??= []).push(archiveSession);

  const hits = searchMessagesAcrossChats(state, "银钥匙");
  assert.ok(hits.length >= 1);
  const hit = hits.find(h => h.messageId === "msg-arch")!;
  assert.ok(hit, "归档会话中的消息也能被搜到");
  assert.equal(hit.characterId, c1.id);
  assert.equal(hit.sessionId, "arch-1");
  assert.ok(hit.snippet.includes("银钥匙"));

  const target = jumpTargetForSession(state, hit.sessionId, c1.id);
  assert.equal(target.found, true);
});

test("activateSessionById 可从归档会话切回为当前会话（原当前会话进归档，保留搜索跳转目标）", async () => {
  const { activateSessionById } = await import("../src/session-ops.ts");
  const state = defaultState();
  const c = state.characters[0];
  const origCurrent = state.sessions[c.id];
  const archived = { ...structuredClone(origCurrent), id: "arch-target", messages: [...origCurrent.messages, { id: "target-m", role: "assistant" as const, content: "目标消息", createdAt: "" }] };
  state.chatArchives[c.id] = [archived];
  assert.equal(activateSessionById(state, "arch-target"), true);
  assert.equal(state.sessions[c.id].id, "arch-target");
  assert.ok(state.chatArchives[c.id].some(s => s.id === origCurrent.id), "原当前会话进入归档");
});
