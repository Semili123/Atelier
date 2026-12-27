import test from "node:test";
import assert from "node:assert/strict";
import type { ChatMessage, ChatSession, WorldInfoEntry } from "../../atelier-core/src/types.ts";
import {
  advanceStory, beginStoryTurn, captureStoryCheckpoint, ensureTimeline,
  rollbackToCheckpoint, storyAnchorOf, storyAnchorStillCurrent, undoLastRollback,
} from "../../atelier-core/src/timeline.ts";
import { classifyGenerationError, redactErrorText, shouldAutoRetry } from "../../atelier-core/src/error-contract.ts";
import { computeRequestCacheDiff } from "../../atelier-core/src/request-cache-diff.ts";
import { rankBm25, tokenizeForBm25 } from "../../atelier-core/src/bm25.ts";
import { recallHistoryTurns } from "../../atelier-core/src/history-recall.ts";
import {
  addManualCheckpoint, applyDeleteMessage, applyInPlaceMessageEdit,
  createEditedBranch, rollbackSessionToCheckpoint, undoSessionRollback,
} from "../src/story-ops.ts";
import { createSession, defaultState, normalizeState } from "../src/state.ts";
import { set, streaming } from "../src/app-state.ts";
import { ensureAlternativeStates, finishStream, switchMessageAlternative } from "../src/streaming.ts";

function msg(id: string, role: "user" | "assistant", content: string): ChatMessage {
  return { id, role, content, createdAt: "2026-01-01T00:00:00.000Z" };
}

test("剧情时间线：branchId 切换、revision 单调递增（防 ABA）、旧分支锚点失效", () => {
  const session = createSession({ id: "c", name: "A", description: "", personality: "", scenario: "", firstMessage: "你好", exampleDialogues: [] } as never, "p", "m");
  const initial = ensureTimeline(session);
  assert.equal(initial.revision, 0);
  assert.ok(initial.branchId);

  // 模拟开始生成前建立锚点（beginStoryTurn 会推进 revision 与 branchId）
  session.messages = [msg("m1", "assistant", "开场")];
  beginStoryTurn(session, "回复生成前", "cp-start");
  const inFlight = storyAnchorOf(session);
  assert.equal(storyAnchorStillCurrent(session, inFlight), true, "生成中锚点本身有效");

  // 用户在生成期间回退 / 修改剧情：revision 前进、lastStoryChangeRevision 前进、branchId 改变
  const beforeBranch = session.timeline!.branchId;
  session.messages.push(msg("m2", "assistant", "旧回复"));
  rollbackToCheckpoint(session, "cp-start");
  const after = session.timeline!;
  assert.equal(after.branchId === beforeBranch || after.branchId === inFlight.branchId, false, "回退必须产生全新 branchId");
  assert.ok(after.revision > inFlight.revision, "回退后 revision 必须严格大于旧 revision，绝不回退数字");
  assert.equal(storyAnchorStillCurrent(session, inFlight), false, "旧分支的迟到异步结果必须被判为 stale");
  assert.deepEqual(session.messages.map(m => m.id), ["m1"], "回退恢复了 checkpoint 里的消息");

  // undo 恢复回退前现场，同样换新 branch 且 revision 继续递增
  const rAfterRollback = after.revision;
  const undone = undoLastRollback(session);
  assert.equal(undone.ok, true);
  assert.equal(session.messages.some(m => m.id === "m2"), true);
  assert.ok(session.timeline!.revision > rAfterRollback);
  assert.equal(session.timeline!.undo, undefined, "撤销资格是一次性的");
});

test("剧情时间线：检查点恢复变量、世界书效果与记忆摘要，但不覆盖模型和界面设置", () => {
  const session = createSession({ id: "c", name: "A", description: "", personality: "", scenario: "", firstMessage: "开场", exampleDialogues: [] } as never, "preset-1", "model-1");
  session.macroVariables = { chat: { mood: 1 } };
  session.worldEffects = { w1: { activatedAt: 1, stickyUntil: 5, cooldownUntil: 8 } };
  session.memorySummary = "旧摘要";
  addManualCheckpoint(session, "关键分歧点");

  session.macroVariables = { chat: { mood: 99 } };
  session.worldEffects = {};
  session.memorySummary = "后改摘要";
  session.modelId = "model-2";
  session.presetId = "preset-2";
  session.messages.push(msg("u9", "user", "往后的输入"));

  const timeline = ensureTimeline(session);
  assert.ok(timeline.checkpoints.some(c => c.label === "关键分歧点"));
  const target = timeline.checkpoints.find(c => c.label === "关键分歧点")!;
  const rolled = rollbackToCheckpoint(session, target.id);
  assert.equal(rolled.ok, true);
  assert.deepEqual(session.macroVariables, { chat: { mood: 1 } });
  assert.deepEqual(session.worldEffects, { w1: { activatedAt: 1, stickyUntil: 5, cooldownUntil: 8 } });
  assert.equal(session.memorySummary, "旧摘要");
  assert.equal(session.messages.length, 1);
  assert.equal(session.modelId, "model-2", "回退保留模型选择");
  assert.equal(session.presetId, "preset-2", "回退保留预设设置");

  // 新剧情推进后 undo 失效
  advanceStory(session);
  assert.equal(session.timeline!.undo, undefined);
});

test("normalizeState 容错恢复脏 timeline，丢弃残缺 checkpoint", () => {
  const state = defaultState();
  const key = Object.keys(state.sessions)[0];
  state.sessions[key].timeline = {
    branchId: "br-keep", revision: 7, lastStoryChangeRevision: 5,
    checkpoints: [null as never, { id: "", messages: [] } as never, {
      id: "cp-ok", at: "t", label: "L", branchId: "br-keep", revision: 2,
      messages: [msg("m", "user", "hi")],
    }],
  };
  (state.sessions[key] as Record<string, unknown>).recallCooldowns = { m1: { branchId: "br-keep", turn: 1, hash: "h", at: 1 } };
  const restored = normalizeState(structuredClone(state));
  assert.equal(restored.sessions[key].timeline?.branchId, "br-keep");
  assert.equal(restored.sessions[key].timeline?.revision, 7);
  assert.equal(restored.sessions[key].timeline?.checkpoints.length, 1);
});

test("非破坏编辑分支：原会话完整进入归档，新分支截断应用修改并保留绑定", () => {
  const state = defaultState();
  const card = state.characters[0];
  const current = createSession(card, state.activePresetId, "m");
  current.messages = [msg("g", "assistant", "开场"), msg("u1", "user", "原输入"), msg("a1", "assistant", "原回复"), msg("u2", "user", "后续")];
  current.contextBinding = { embeddedWorldbook: false, worldBookIds: ["wb1"], personaMode: "none" };
  const sessionIdBefore = current.id;
  state.sessions[card.id] = current;

  const next = createEditedBranch(state, current, "u1", "改写后的输入", "edit-user")!;
  assert.ok(next);
  assert.notEqual(next.id, sessionIdBefore);
  assert.equal(next.branchOp, "edit-user");
  assert.equal(next.branchFrom?.messageId, "u1");
  assert.equal(next.messages.length, 2);
  assert.equal(next.messages[1].content, "改写后的输入");
  assert.equal(next.timeline?.branchId !== current.timeline?.branchId, true);
  assert.deepEqual(next.contextBinding, current.contextBinding, "分支继承资料绑定");

  const archived = state.chatArchives[card.id] ?? [];
  assert.equal(archived[0].id, sessionIdBefore);
  assert.equal(archived[0].messages[1].content, "原输入", "归档原会话未被修改");
  assert.equal(state.sessions[card.id], next);

  // 原地编辑与删除会推进 revision
  const rev = next.timeline!.revision;
  assert.equal(applyInPlaceMessageEdit(next, "u1", "再改一次"), true);
  assert.equal(next.timeline!.revision, rev + 1);
  applyDeleteMessage(next, "g");
  assert.equal(next.timeline!.revision, rev + 2);
  assert.ok(!next.messages.some(m => m.id === "g"));

  // 回退/撤销清理召回冷却
  next.recallCooldowns = { u1: { branchId: "br-x", turn: 1, hash: "h", at: 0 } };
  const cpId = addManualCheckpoint(next, "手动点") ?? next.timeline!.checkpoints.at(-1)!.id;
  next.recallCooldowns = { u1: { branchId: "br-x", turn: 1, hash: "h", at: 0 } };
  assert.equal(rollbackSessionToCheckpoint(next, cpId).ok, true);
  assert.deepEqual(next.recallCooldowns, {});
  assert.equal(undoSessionRollback(next).ok, true);
});

test("Swipe 版本族：切换候选时同步恢复该版本的宏变量与世界书效果快照", () => {
  const session = createSession({ id: "c", name: "A", description: "", personality: "", scenario: "", firstMessage: "开场", exampleDialogues: [] } as never, "p", "m");
  session.messages = [msg("a1", "assistant", "第一版正文")];
  session.macroVariables = { chat: { trust: 10 } };
  session.worldEffects = { w: { activatedAt: 1, stickyUntil: 1, cooldownUntil: 1 } };
  session.memorySummary = "v1 记忆";

  const m = session.messages[0];
  m.alternatives = ["第一版正文"];
  m.alternativeIndex = 0;
  ensureAlternativeStates(m, session); // 与生成流程一致：先为第 0 版建立状态快照
  m.alternatives.push("第二版正文");
  m.alternativeIndex = 1;
  session.macroVariables = { chat: { trust: 50 } };
  session.memorySummary = "v2 记忆";

  assert.equal(switchMessageAlternative(session, "a1", 0), true);
  assert.equal(m.content, "第一版正文");
  assert.deepEqual(session.macroVariables, { chat: { trust: 10 } }, "切回第 0 版恢复了当时的 trust=10");
  assert.equal(session.memorySummary, "v1 记忆");

  // 切回第 1 版时也应拿到刚才在第 1 版下最新保存的状态
  assert.equal(switchMessageAlternative(session, "a1", 1), true);
  assert.equal(m.content, "第二版正文");
  assert.deepEqual(session.macroVariables, { chat: { trust: 50 } });
  assert.equal(session.memorySummary, "v2 记忆");
});

test("finishStream 过期守卫：生成锚点失效时丢弃结果，正常完成时推进 revision", async () => {
  const state = defaultState();
  set.state(state);
  const card = state.characters[0];
  const session = state.sessions[card.id];
  session.messages = [msg("u1", "user", "问题")];
  state.extensions = [];
  session.memory = undefined;

  // 1. 正常完成：写入回复并推进 revision
  beginStoryTurn(session, "回复生成前", "cp-a");
  const anchorOk = storyAnchorOf(session);
  set.streaming({
    streamId: "st-ok", charId: card.id, sessionId: session.id, session, model: "m", text: "正常回复", storyAnchor: anchorOk,
  });
  const revBefore = session.timeline!.revision;
  await finishStream("st-ok", "done");
  assert.equal(session.messages.at(-1)?.content, "正常回复");
  assert.ok(session.timeline!.revision > revBefore);

  // 2. 生成期间发生回退/编辑（lastStoryChangeRevision 超越 anchor.revision）：结果不得写入
  beginStoryTurn(session, "回复生成前", "cp-b");
  const anchorStale = storyAnchorOf(session);
  set.streaming({
    streamId: "st-stale", charId: card.id, sessionId: session.id, session, model: "m", text: "迟到的不该出现的正文", storyAnchor: anchorStale,
  });
  // 模拟在扩展执行或用户操作期间剧情发生了变更
  advanceStory(session);
  await finishStream("st-stale", "done");
  assert.ok(!session.messages.some(m => m.content === "迟到的不该出现的正文"), "过期流结果不会污染会话");
  assert.equal(streaming, null, "流占位正常释放");

  // 3. 重生成遇上游报错但已流出部分正文：保留部分内容并追加到候选，不整轮丢弃
  const last = session.messages.at(-1)!;
  session.messages = [msg("g", "assistant", "开场"), msg("u", "user", "再来"), { ...last, id: "a-regen", content: "旧回复" }];
  beginStoryTurn(session, "重生成前", "cp-regen");
  const anchorPartial = storyAnchorOf(session);
  set.streaming({
    streamId: "st-partial", charId: card.id, sessionId: session.id, session, model: "m",
    text: "已经流出的半句正文", replaceMessageId: "a-regen", storyAnchor: anchorPartial,
  });
  await finishStream("st-partial", "error", "network: socket hang up");
  const regenMsg = session.messages.find(m => m.id === "a-regen")!;
  assert.equal(regenMsg.content, "已经流出的半句正文");
  assert.equal(regenMsg.alternativeIndex, 1);
  assert.deepEqual(regenMsg.alternatives, ["旧回复", "已经流出的半句正文"]);
  assert.equal(regenMsg.aborted, true);
});

test("统一错误合同：8+ 分类、脱敏、retryable 与 mayHaveCharged 语义", () => {
  const ctx = classifyGenerationError("400 max context length exceeded", { httpStatus: 400 });
  assert.equal(ctx.category, "context-overflow");
  assert.equal(ctx.suggestCompaction, true);
  assert.equal(ctx.retryable, false);
  assert.equal(shouldAutoRetry(ctx, 0), false, "上下文溢出绝不盲目重试，应走压缩");

  const auth = classifyGenerationError("401 Unauthorized: invalid api key sk-abcdef123456789", { httpStatus: 401 });
  assert.equal(auth.category, "auth");
  assert.equal(auth.retryable, false);

  const rate = classifyGenerationError("429 rate limit exceeded", { httpStatus: 429 });
  assert.equal(rate.retryable, true);
  assert.equal(shouldAutoRetry(rate, 0, 1), true);
  assert.equal(shouldAutoRetry(rate, 1, 1), false);

  const partialNet = classifyGenerationError("fetch failed ECONNRESET", { partialText: "已经生成的部分文字" });
  assert.equal(partialNet.category, "network");
  assert.equal(partialNet.mayHaveCharged, true);
  assert.equal(shouldAutoRetry(partialNet, 0), false, "已流出部分正文（可能扣费）不自动重发");

  const filter = classifyGenerationError("content_filter triggered", { finishReason: "content_filter" });
  assert.equal(filter.category, "content-filter");

  const redacted = redactErrorText("GET https://api.example.com/v1/chat?api_key=sk-1234567890 Authorization: Bearer sk-liveABCDEFG token=secret123456");
  assert.ok(!redacted.includes("sk-1234567890"));
  assert.ok(!redacted.includes("ABCDEFG"));
  assert.ok(!redacted.includes("secret123456"));
  assert.ok(!redacted.includes("api_key="), "URL 查询参数已去除");
});

test("前缀缓存差异分析：识别一致前缀、首处差异、级联与追加", () => {
  const prev = [{ role: "system", content: "系统设定" }, { role: "user", content: "你好" }, { role: "assistant", content: "你好呀" }];
  const noPrev = computeRequestCacheDiff(prev, undefined);
  assert.equal(noPrev.status, "no-previous");
  assert.ok(noPrev.messageStatus.every(s => s === "appended"));

  const appended = computeRequestCacheDiff([...prev, { role: "user", content: "再说一句" }], prev);
  assert.deepEqual(appended.messageStatus, ["hit", "hit", "hit", "appended"]);
  assert.ok(appended.totals.prefixHitRate! > 0.6);
  assert.equal(appended.breakIndex, null);

  const broken = computeRequestCacheDiff([
    { role: "system", content: "系统设定（世界书多了一条）" }, prev[1], prev[2], { role: "user", content: "新输入" },
  ], prev);
  assert.equal(broken.breakIndex, 0);
  assert.deepEqual(broken.messageStatus, ["break", "cascade", "cascade", "cascade"]);
  assert.ok(broken.totals.hitTokens === 0);
  assert.ok(broken.diffPreview?.before[0].includes("系统设定"));

  const modelBreak = computeRequestCacheDiff(prev, prev, { model: "model-b", previousModel: "model-a" });
  assert.equal(modelBreak.modelChanged, true);
  assert.equal(modelBreak.messageStatus[0], "cascade");

  const identical = computeRequestCacheDiff(prev, prev, { model: "model-a", previousModel: "model-a" });
  assert.equal(identical.status, "identical");
  assert.equal(identical.totals.prefixHitRate, 1);
});

test("BM25 中文单字+双字与历史召回：分支隔离冷却与编辑失效", () => {
  const tokens = tokenizeForBm25("雨夜 dragon42");
  assert.ok(tokens.includes("雨") && tokens.includes("雨夜") && tokens.includes("夜"));
  assert.ok(tokens.includes("dragon42"));

  const docs = ["龙在深渊沉睡", "雨夜的长安城里灯火通明", "龙虾是一种海鲜"];
  const hits = rankBm25(docs, "雨夜", d => d);
  assert.equal(hits[0].item, docs[1], "「雨夜」应优先命中雨夜长安全文而非单字「龙」");

  const history = [
    msg("m1", "user", "我把青铜古剑藏在城西的土地庙里了"),
    msg("m2", "assistant", "好的，我记住了土地庙。"),
    ...Array.from({ length: 15 }, (_, i) => msg(`f${i}`, i % 2 ? "assistant" : "user", `日常闲聊第 ${i} 句`)),
  ];
  const branchA = "br-A";
  const first = recallHistoryTurns(history, "古剑藏在哪", { branchId: branchA, skipRecent: 10 });
  assert.ok(first.items.length >= 1);
  assert.equal(first.items[0].full, true, "首次召回返回完整原文窗口");
  assert.ok(first.text.includes("history_recall"));

  const second = recallHistoryTurns(history, "古剑藏在哪", {
    branchId: branchA, skipRecent: 10, cooldowns: first.nextCooldowns,
  });
  assert.equal(second.items[0].full, false, "10 轮内同分支重复召回只给短摘要冷却");

  // 切到别的分支：冷却失效，可以重新召回完整原文
  const otherBranch = recallHistoryTurns(history, "古剑藏在哪", {
    branchId: "br-B", skipRecent: 10, cooldowns: first.nextCooldowns,
  });
  assert.equal(otherBranch.items[0].full, true);
});
