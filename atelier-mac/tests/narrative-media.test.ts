import test from "node:test";
import assert from "node:assert/strict";

// showToast 的最小 DOM 桩（Node 测试无真实 DOM，render() 默认是空函数）
const g = globalThis as Record<string, unknown>;
if (typeof g.window === "undefined") {
  const makeEl = () => ({
    className: "", textContent: "", style: {},
    classList: { add() {}, remove() {} },
    setAttribute() {}, remove() {},
  });
  g.window = { setTimeout: globalThis.setTimeout.bind(globalThis), clearTimeout: globalThis.clearTimeout.bind(globalThis) };
  g.document = {
    querySelector: () => null,
    createElement: () => makeEl(),
    body: { appendChild() {} },
  };
}

import type { ChatSession, StoryRouteOption } from "../../atelier-core/src/types.ts";
import { rollDiceFormula, rollDiceCheck, DICE_OUTCOME_LABEL } from "../../atelier-core/src/dice.ts";
import { parseCompassRoutes, buildCompassPrompt, buildRouteForkSession } from "../../atelier-core/src/compass.ts";
import { makeGuideItem, advanceGuideAfterTurn, guidePromptBlock, parseDirectorBrainstormReply, currentGuideItem } from "../../atelier-core/src/director.ts";
import { recallMemoryBookEntries, isDuplicateMemoryFact, parseMemoryBookFacts } from "../../atelier-core/src/memory-book.ts";
import { auditCharacterCard, applyCardPatchOps } from "../../atelier-core/src/card-lab.ts";
import {
  extractSpeakableText, resolveTtsVoice, parseImagePlan, mergeImagePromptWithStyle, splitSpeechChunks, normalizeImageSize,
} from "../../atelier-core/src/media-api.ts";
import { defaultState, createSession } from "../src/state.ts";
import { set, state } from "../src/app-state.ts";
import { advanceStory, captureStoryCheckpoint, restoreStoryCheckpoint } from "../../atelier-core/src/timeline.ts";
import {
  generateCompassRoutes, forkSessionForRoute, commitDiceRollToSession, advanceSessionGuideAfterTurn,
  sendDirectorBrainstorm, getDirectorSuggestions, adoptDirectorSuggestions, extractMemoryBookFacts,
} from "../src/narrative-controllers.ts";
import { generateCardPatchPreview, getPendingCardPatch, applyPendingCardPatch } from "../src/card-lab-controller.ts";
import { speakTextForSession, getTtsPlaybackStatus } from "../src/tts-controller.ts";
import { generateImageForSession, collectGalleryImages } from "../src/image-controller.ts";
import { renderStoryWorkshopPanel, renderGalleryPanel, renderCardLabPanel, renderTtsSettingsSection } from "../src/play2-panels.ts";
import { assembleActivePrompt } from "../src/streaming.ts";
import { renderChat } from "../src/chat-view.ts";

function freshSession(charId?: string): ChatSession {
  const ds = defaultState();
  set.state(ds);
  const char = charId ? (ds.characters.find(c => c.id === charId) ?? ds.characters[0]) : ds.characters[0];
  charId = char.id;
  state.activeCharacterId = charId;
  state.activeGroupId = undefined;
  state.settings.activeProviderId = state.providers[0].id;
  state.settings.activeModel = "test-model";
  const session = createSession(char, state.activePresetId, "test-model");
  session.messages = [
    { id: "m1", role: "assistant", content: "窗外下着雨，她把怀表推过来。", createdAt: new Date().toISOString() },
    { id: "m2", role: "user", content: "这枚怀表是谁的？", createdAt: new Date().toISOString() },
  ];
  state.sessions[charId] = session;
  return session;
}

// ---------------- 骰子引擎 ----------------

test("骰子公式解析：kh/kl、括号、确定性 RNG 与非法公式拒绝", () => {
  const r1 = rollDiceFormula("2d6+3", () => 0.5);
  assert.equal(r1.total, 4 + 4 + 3);
  assert.deepEqual(r1.rolls, [4, 4]);
  const kh = rollDiceFormula("4d6kh3", (() => { const seq = [0.99, 0.1, 0.5, 0.4]; return () => seq.shift() ?? 0.5; })());
  assert.equal(kh.rolls.length, 4); // rolls 记录全部掷出的骰面，total 为保留之和
  assert.equal(kh.total, 6 + 4 + 3);
  const neg = rollDiceFormula("(2d4+2)*2", () => 0.24);
  assert.equal(neg.total, 8); // floor(0.24*4)+1 = 1 -> (1+1+2)*2 = 8
  assert.throws(() => rollDiceFormula("1d0"), /面数/);
  assert.throws(() => rollDiceFormula("100d6"), /骰子颗数|数量/);
  assert.throws(() => rollDiceFormula("process.exit()"), /非法|无法/);
});

test("属性检定：调整值、DC 判定与自然 20/1 大成功大失败", () => {
  // 属性 16 -> 调整值 +3；rng 0.99 自然 20
  const crit = rollDiceCheck({ attributeName: "力量", attributeValue: 16, dc: 15, rng: () => 0.999 });
  assert.equal(crit.outcome, "critical");
  const fumble = rollDiceCheck({ attributeName: "敏捷", attributeValue: 16, dc: 2, rng: () => 0.0001 });
  assert.equal(fumble.outcome, "fumble");
  const ok = rollDiceCheck({ attributeValue: 16, dc: 12, rng: () => 0.5 }); // d20=11, +3 => 14 >= 12
  assert.equal(ok.total, 14);
  assert.equal(ok.outcome, "success");
  const fail = rollDiceCheck({ attributeValue: 16, dc: 20, rng: () => 0.5 });
  assert.equal(fail.outcome, "failure");
  assert.ok(DICE_OUTCOME_LABEL.critical);
});

// ---------------- 剧情罗盘 ----------------

test("罗盘解析、提示词与分叉会话构建", () => {
  const routes = parseCompassRoutes(JSON.stringify({
    routes: [
      { horizon: "short", title: "坦白雨夜", direction: "她坦白怀表来历", tease: "她眼神闪躲", routeTag: "温情" },
      { horizon: "mid", title: "黑市追踪", direction: "前往黑市寻找原主", tease: "巷口有人盯着你们", routeTag: "悬疑" },
      { horizon: "long", title: "旧案重启", direction: "揭开十年前的家族旧案", tease: "怀表刻着徽章", routeTag: "史诗" },
    ],
  }));
  assert.equal(routes.length, 3);
  assert.throws(() => parseCompassRoutes("完全没有 JSON"), /解析|JSON|路线/);
  const prompt = buildCompassPrompt({ characterName: "林", userName: "玩家", history: [{ role: "user", content: "你好" }], extraHint: "多给一点悬疑" });
  assert.ok(prompt.some(m => m.content.includes("林") && m.content.includes("多给一点悬疑")));

  const s = freshSession();
  const baseOpt: StoryRouteOption = routes[0];
  s.compass = { routes: [baseOpt], blindBox: true, revealedIds: [] };
  const forked = buildRouteForkSession(s, baseOpt, { sessionId: "fork-1", branchId: "b-1" });
  assert.equal(forked.id, "fork-1");
  assert.equal(forked.timeline.branchId, "b-1");
  assert.notEqual(forked.timeline.branchId, s.timeline?.branchId);
  assert.equal(forked.branchOp, "fork");
  assert.ok(forked.pendingGuidance?.includes("她坦白怀表来历"));
  assert.equal(forked.compass?.routes.length, 0);
  assert.equal(s.compass.routes.length, 1, "原会话不被修改");
});

test("控制器：推演路线写入会话、迟到结果丢弃与分叉归档", async () => {
  const s = freshSession();
  const raw = JSON.stringify({ routes: [
    { horizon: "short", title: "A", direction: "DA", tease: "TA" },
    { horizon: "mid", title: "B", direction: "DB", tease: "TB" },
  ] });
  const ok = await generateCompassRoutes(s, { request: async () => raw });
  assert.equal(ok, true);
  assert.equal(s.compass?.routes.length, 2);
  assert.equal(s.compass?.blindBox, true);

  // 请求期间剧情推进（新增消息）-> 结果丢弃
  const res = await generateCompassRoutes(s, {
    request: async () => {
      s.messages.push({ id: "mid-flight", role: "user", content: "打断", createdAt: new Date().toISOString() });
      return raw;
    },
  });
  assert.equal(res, false);
  assert.equal(s.compass?.routes.length, 2, "迟到结果未覆盖旧路线");

  // 分叉写入 state.sessions 并把原会话放入归档
  const anchorId = s.messages[s.messages.length - 1].id;
  s.compass!.anchorMessageId = anchorId;
  const forkRes = forkSessionForRoute(s, s.compass!.routes[0].id);
  assert.equal(forkRes.ok, true);
  assert.notEqual(forkRes.session!.id, s.id);
  assert.ok(Object.values(state.sessions).some(x => x.id === forkRes.session!.id));
  assert.ok((state.chatArchives?.[s.characterId] ?? []).some(x => x.id === s.id), "原会话已归档");
});

// ---------------- 故事导演 Guide ----------------

test("Guide 队列推进、时间线快照恢复与脑暴建议采纳", async () => {
  const s = freshSession();
  s.director = { guideQueue: [makeGuideItem("让她解释怀表", 2), makeGuideItem("门铃响起", 1)], chat: [], autoAdvance: true };
  assert.equal(currentGuideItem(s.director)?.text, "让她解释怀表");
  assert.ok(guidePromptBlock(s.director).includes("让她解释怀表"));

  assert.equal(advanceSessionGuideAfterTurn(s), false); // 1/2
  assert.equal(s.director.guideQueue[0].elapsed, 1);
  assert.equal(s.director.guideQueue[0].status, "active");

  const snap = JSON.parse(JSON.stringify(s.director));
  assert.equal(advanceSessionGuideAfterTurn(s), true); // 2/2 -> done
  assert.equal(s.director.guideQueue[0].status, "done");
  assert.equal(currentGuideItem(s.director)?.text, "门铃响起");
  s.director = snap;
  assert.equal(s.director.guideQueue[0].status, "active");

  const ok = await sendDirectorBrainstorm(s, "帮我安排一个转折", {
    request: async () => `可以考虑让她先撒谎。<guide_plan>["第1轮撒谎", "第2轮拆穿"]</guide_plan>`,
  });
  assert.equal(ok, true);
  const lastChat = s.director.chat.at(-1)!;
  assert.equal(lastChat.role, "assistant");
  assert.ok(!lastChat.content.includes("<guide_plan>"), "回复里已剥离计划块");
  assert.deepEqual(getDirectorSuggestions(s.id), ["第1轮撒谎", "第2轮拆穿"]);
  assert.equal(adoptDirectorSuggestions(s), 2);
  assert.equal(s.director.guideQueue.length, 4);
});

// ---------------- 记忆簿 ----------------

test("记忆簿召回（固定必召回+相关度阈值）、去重与后台提取", async () => {
  const s = freshSession();
  s.memoryBook = [
    { id: "k1", content: "她左手小指有一枚银色尾戒", category: "fact", pinned: false, enabled: true, createdAt: "t", updatedAt: "t" },
    { id: "k2", content: "玩家的密码暗号是栀子花", category: "fact", pinned: true, enabled: true, createdAt: "t", updatedAt: "t" },
  ];
  const recalled = recallMemoryBookEntries(s.memoryBook, "今天天气很好我们聊聊晚饭", 10);
  assert.ok(recalled.some(e => e.id === "k2"), "固定条目必召回");
  assert.ok(!recalled.some(e => e.id === "k1"), "无关话题不召回未固定条目");
  assert.ok(recallMemoryBookEntries(s.memoryBook, "她左手戴着尾戒", 10).some(e => e.id === "k1"));
  assert.equal(isDuplicateMemoryFact(s.memoryBook, "她左手小指有一枚银色尾戒。"), true);

  const parsed = parseMemoryBookFacts('{"facts":[{"content":"她住在一楼","category":"location"},{"content":"","category":"fact"}]}');
  assert.equal(parsed.length, 1);
  assert.equal(parsed[0].category, "location");

  s.messages.push({ id: "m3", role: "assistant", content: "她把秘密藏进了怀表里。", createdAt: new Date().toISOString() });
  const n = await extractMemoryBookFacts(s, {
    request: async () => '{"facts":[{"content":"她把秘密藏进了怀表里","category":"item"},{"content":"她左手小指有一枚银色尾戒","category":"fact"}]}',
  });
  assert.equal(n, 1, "重复事实被跳过");
  assert.ok(s.memoryBook.some(e => e.content.includes("秘密藏进了怀表")));

  // 提示词里只注入记忆簿召回块，不把无关非固定项注入
  const prompt = assembleActivePrompt(s, undefined);
  const allText = prompt.messages.map(m => String(m.content)).join("\n");
  assert.ok(allText.includes("栀子花"));
  assert.ok(!allText.includes("银色尾戒"));
});

// ---------------- AI 改卡与体检 ----------------

test("角色卡体检、严格路径白名单 Patch 与版本快照回滚", async () => {
  const badCard = structuredClone(state.characters[0]);
  badCard.description = "";
  badCard.scenario = "场景里出现 {{user 未闭合宏和 <unclosed";
  badCard.exampleDialogues = [];
  const report = auditCharacterCard(badCard);
  assert.ok(report.score < 100);
  assert.ok(report.issues.length > 0);

  // 非白名单字段拒绝
  assert.equal(applyCardPatchOps(badCard, [{ op: "replace", path: "/id", value: "hacked" }]).ok, false);
  assert.equal(applyCardPatchOps(badCard, [{ op: "replace", path: "/extensions/regexScripts", value: [] }]).ok, false);
  assert.equal(applyCardPatchOps(badCard, [{ op: "replace", path: "/sourceData/spec", value: "evil" }]).ok, false);
  assert.equal(applyCardPatchOps(badCard, [{ op: "replace", path: "/__proto__/polluted", value: 1 }]).ok, false);

  const originalLen = badCard.description.length;
  const partialBad = applyCardPatchOps(badCard, [
    { op: "replace", path: "/description", value: "新简介" },
    { op: "replace", path: "/id", value: "bad" },
  ]);
  assert.equal(partialBad.ok, false);
  assert.equal(badCard.description.length, originalLen, "事务失败原卡不变");

  const target = state.characters[0];
  const origDesc = target.description;
  const okGen = await generateCardPatchPreview(target, "补充性格细节", "custom", {
    request: async () => '{"summary":"润色性格描述","operations":[{"op":"replace","path":"/personality","value":"克制、敏锐且口是心非"}]}',
  });
  assert.equal(okGen, true);
  assert.ok(getPendingCardPatch(target.id));
  assert.notEqual(target.personality, "克制、敏锐且口是心非", "预览阶段未写卡");

  const applied = applyPendingCardPatch(target.id);
  assert.equal(applied.ok, true);
  assert.equal(state.characters.find(c => c.id === target.id)?.personality, "克制、敏锐且口是心非");
  const versions = (state.cardVersions ?? {})[target.id] ?? [];
  assert.ok(versions.length >= 2, "改卡前后均生成版本快照");
  // 导出字段同步
  assert.equal(state.characters.find(c => c.id === target.id)?.sourceData?.personality, "克制、敏锐且口是心非");
  void origDesc;
});

// ---------------- TTS（API） ----------------

test("TTS 纯函数：清洗可朗读文本、角色音色路由与分段", () => {
  const clean = extractSpeakableText("你好。\n```json\n{}\n```\n继续说话。<options>1.走 2.留</options>");
  assert.ok(clean.includes("你好") && clean.includes("继续说话"));
  assert.ok(!clean.includes("options") && !clean.includes("```"));
  const settings = { voice: "alloy", characterVoices: { "林": "nova" }, enabled: true, autoRead: false, speed: 1, model: "tts-1", responseFormat: "mp3" } as const;
  assert.equal(resolveTtsVoice(settings as never, "林"), "nova");
  assert.equal(resolveTtsVoice(settings as never, "其他人"), "alloy");
  assert.ok(splitSpeechChunks("字".repeat(800), 300).length >= 3);
  assert.equal(normalizeImageSize("1024x1792"), "1024x1792");
  assert.equal(normalizeImageSize("weird"), "1024x1024");
});

test("TTS 控制器：注入合成接口分段合成且不写入会话消息", async () => {
  const s = freshSession();
  s.tts = { enabled: true, autoRead: false, model: "tts-1", voice: "alloy", speed: 1, responseFormat: "mp3", characterVoices: {} };
  const calls: string[] = [];
  // 超长文本触发分段（Node 下无 Audio，纯走合成链路）
  const longText = "这是一句很长的测试台词。".repeat(80);
  const beforeMsgs = s.messages.length;
  const ok = await speakTextForSession(s, longText, {
    ttsInvoke: async (req) => {
      calls.push(req.input);
      assert.equal(req.responseFormat, "mp3");
      return { audioBase64: Buffer.from("fake-mp3-bytes").toString("base64"), mimeType: "audio/mpeg" };
    },
  });
  assert.equal(ok, true);
  assert.ok(calls.length >= 1);
  assert.equal(s.messages.length, beforeMsgs, "朗读不污染会话消息");
  assert.equal(getTtsPlaybackStatus().status, "idle");
});

// ---------------- AI 配图与画廊 ----------------

test("AI 配图规划回退、内嵌图片入库、画廊聚合与迟到锚点丢弃", async () => {
  const pngB64 = Buffer.from([0x89, 0x50, 0x4e, 0x47, 1, 2, 3]).toString("base64");
  const s = freshSession();
  s.imageGen = { enabled: true, autoIllustrate: false, model: "dall-e-3", size: "1024x1024", stylePrompt: "电影感", characterVoices: {} } as never;

  const ok = await generateImageForSession(s, {
    request: async () => '{"prompt":"雨夜橱窗旁的少女","caption":"雨夜橱窗"}',
    imageInvoke: async (req) => {
      assert.equal(req.model, "dall-e-3");
      assert.ok(req.prompt.includes("雨夜橱窗旁") || req.prompt.length > 10);
      return { images: [{ dataBase64: pngB64, mimeType: "image/png" }] };
    },
  });
  assert.equal(ok, true);
  const gallery = collectGalleryImages(s);
  assert.equal(gallery.length, 1);
  assert.equal(gallery[0].caption, "雨夜橱窗");
  const imgMsg = s.messages.find(m => m.images?.length)!;
  assert.equal(imgMsg.excludeFromContext, true, "配图消息不进入模型上下文");

  // 组装提示词时不包含配图 base64 或 caption
  const prompt = assembleActivePrompt(s, undefined);
  assert.ok(!prompt.messages.some(m => String(m.content).includes(pngB64)));

  // 生成期间锚点消息被改写 -> 丢弃
  const before = collectGalleryImages(s).length;
  const stale = await generateImageForSession(s, {
    anchorMessageId: s.messages[0].id,
    request: async () => '{"prompt":"新图"}',
    imageInvoke: async () => {
      s.messages[0].content = "已经被玩家重写的剧情内容";
      return { images: [{ dataBase64: pngB64, mimeType: "image/png" }] };
    },
  });
  assert.equal(stale, false);
  assert.equal(collectGalleryImages(s).length, before);

  // 消息气泡渲染包含骰子卡、图片网格与按钮
  s.messages.push({
    id: "dm1", role: "user", content: "检定", dice: rollDiceCheck({ formula: "1d20+3", dc: 15, rng: () => 0.5 }), createdAt: new Date().toISOString(),
  });
  const chatHtml = renderChat();
  assert.ok(chatHtml.includes("dice-card"), "聊天气泡渲染骰子卡");
  assert.ok(chatHtml.includes("msg-images-block"), "聊天气泡渲染图片网格");
  assert.ok(chatHtml.includes("play2-speak-message"), "气泡带朗读按钮");
  assert.ok(chatHtml.includes("play2-illustrate-message"), "气泡带配图按钮");
});

// ---------------- 面板渲染与提示词链路 ----------------

test("面板渲染与提示词 Guide/记忆簿注入冒烟测试", () => {
  const s = freshSession();
  s.director = { guideQueue: [makeGuideItem("测试导演指引", 1)], chat: [], autoAdvance: true };
  s.memoryBook = [{ id: "mk", content: "银戒的秘密暗号", category: "fact", pinned: true, enabled: true, createdAt: "t", updatedAt: "t" }];
  const prompt = assembleActivePrompt(s, undefined);
  const text = prompt.messages.map(m => String(m.content)).join("\n");
  assert.ok(text.includes("<director_guide>") && text.includes("测试导演指引"));
  assert.ok(text.includes("<memory_book>") && text.includes("银戒的秘密暗号"));

  const storyHtml = renderStoryWorkshopPanel(s);
  assert.ok(storyHtml.includes("剧情罗盘") && storyHtml.includes("data-action=\"compass-generate\""));
  s.tts = { enabled: true, autoRead: false, model: "tts-1", voice: "alloy", speed: 1, responseFormat: "mp3", characterVoices: {} };
  const ttsHtml = renderTtsSettingsSection(s);
  assert.ok(ttsHtml.includes("data-tts-field=\"model\"") && ttsHtml.includes("试听"));
  const galleryHtml = renderGalleryPanel(s);
  assert.ok(galleryHtml.includes("data-img-field=\"stylePrompt\""));
  const cardLabHtml = renderCardLabPanel();
  assert.ok(cardLabHtml.includes("角色卡体检报告") && cardLabHtml.includes("AI 改卡工作台"));

  // 时间线快照恢复 Guide 队列
  const before = structuredClone(s);
  s.director.guideQueue = [];
  assert.deepEqual(before.director.guideQueue[0].text, "测试导演指引");
  advanceStory(s);
  assert.ok((s.timeline?.revision ?? 0) > 0);

  // 回归：无 guideQueue 的 checkpoint 恢复绝不能删除会话原有 MVU
  s.mvu = { statData: { 好感: 50 }, template: null } as never;
  const cpNoGuide = captureStoryCheckpoint(s, "无guide快照");
  delete cpNoGuide.guideQueue;
  restoreStoryCheckpoint(s, cpNoGuide);
  assert.ok(s.mvu && (s.mvu.statData as Record<string, unknown>).好感 === 50, "无 guideQueue 快照恢复时保留原有 MVU");

  // 回归：会话原本未初始化 director 时恢复带 guideQueue 的快照也能恢复
  const cpWithGuide = captureStoryCheckpoint(s, "有guide快照");
  cpWithGuide.guideQueue = [makeGuideItem("跨回滚恢复的指引", 1)];
  delete (s as Partial<ChatSession>).director;
  restoreStoryCheckpoint(s, cpWithGuide);
  assert.equal(s.director?.guideQueue[0]?.text, "跨回滚恢复的指引");
});
