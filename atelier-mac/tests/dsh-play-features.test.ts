import test from "node:test";
import assert from "node:assert/strict";
import type { ChatMessage, ChatSession, Preset, StoryCheckpoint } from "../../atelier-core/src/types.ts";
import {
  PLAIN_STORY_SYSTEM_PROMPT,
  applySessionPresetMode,
  buildPlayPromptExtras,
  encodeModelRouteToken,
  normalizeSessionPlay,
  resolveBackgroundRoute,
  resolveForegroundRoute,
  resolveModelToken,
} from "../../atelier-core/src/play-settings.ts";
import {
  redactionPlaceholder,
  stripRedactTags,
  toPlaceholderText,
  tokenizeRedactions,
} from "../../atelier-core/src/redaction.ts";
import {
  buildCandidatePrompt,
  candidateItemsForTab,
  candidateTabs,
  parseStoryCandidates,
} from "../../atelier-core/src/candidates.ts";
import {
  applyMvuPatches,
  buildMvuContextPrompt,
  buildMvuStatusViewModel,
  computeManualMvuChanges,
  normalizeMvuPointer,
  parseMvuInitFromText,
  parseMvuModelOutput,
  stripMvuBlocks,
} from "../../atelier-core/src/mvu.ts";
import { captureStoryCheckpoint, restoreStoryCheckpoint } from "../../atelier-core/src/timeline.ts";
import { createSession, defaultCharacters, defaultPresets, defaultState } from "../src/state.ts";
import { set, state } from "../src/app-state.ts";
import { renderRedactionAwareHtml, renderMvuStatusPanel, renderPlaySettingsPanel } from "../src/play-panels.ts";
import { renderMessageBodyHtml } from "../src/chat-view.ts";
import {
  clearSessionCandidates,
  generateCandidatesForSession,
  getCandidateDock,
  resetAllCandidateControllers,
} from "../src/candidate-controller.ts";
import {
  initSessionMvu,
  resetMvuControllerState,
  runMvuSettlement,
  saveSessionMvuJson,
  setSessionMvuEnabled,
} from "../src/mvu-controller.ts";
import { completeWithModel } from "../src/background-llm.ts";

function msg(id: string, role: "user" | "assistant", content: string): ChatMessage {
  return { id, role, content, createdAt: "2026-01-01T00:00:00.000Z" };
}

function freshSession(overrides: Partial<ChatSession> = {}): ChatSession {
  const card = defaultCharacters()[0];
  const session = createSession(card, "preset-story", "model-default", 0);
  session.messages = [msg("m1", "assistant", card.firstMessage || "雨还在下。")];
  return Object.assign(session, overrides);
}

set.state(defaultState());

function registerLiveSession(session: ChatSession): void {
  const base = defaultState();
  state.sessions = { ...(base.sessions ?? {}), [session.id]: session };
  state.characters = base.characters;
  state.presets = base.presets;
  if (!state.providers.length) state.providers = base.providers;
}

// ---------- 第一批 #3 前后台模型分离 ----------

test("前后台模型路由：后台空值跟随前台，前台空值跟随全局默认，支持 provider::model 与裸模型名", () => {
  const providers = [
    { id: "p-a", models: ["alpha", "shared"] },
    { id: "p-b", models: ["beta", "shared"] },
  ];
  const global = { activeProviderId: "p-a", activeModel: "alpha" };

  assert.deepEqual(resolveForegroundRoute(providers, { play: {} }, global), { providerId: "p-a", model: "alpha" });
  assert.deepEqual(
    resolveForegroundRoute(providers, { play: { foregroundModelId: encodeModelRouteToken("p-b", "beta") } }, global),
    { providerId: "p-b", model: "beta" },
  );
  // 后台未配置 → 跟随已配置的前台模型
  assert.deepEqual(
    resolveBackgroundRoute(providers, { play: { foregroundModelId: "p-b::beta" } }, global),
    { providerId: "p-b", model: "beta", explicit: false },
  );
  // 后台独立配置 → 与前台分离
  assert.deepEqual(
    resolveBackgroundRoute(providers, { play: { foregroundModelId: "p-b::beta", backgroundModelId: "p-a::alpha" } }, global),
    { providerId: "p-a", model: "alpha", explicit: true },
  );
  // 裸模型名归属解析与未知平台回退
  assert.deepEqual(resolveModelToken("shared", providers, { providerId: "p-a", model: "alpha" }), {
    providerId: "p-a", model: "shared", explicit: true,
  });
  const unknownPid = resolveModelToken("gone::beta", providers, { providerId: "p-a", model: "alpha" });
  assert.equal(unknownPid.model, "beta");
});

test("normalizeSessionPlay 丢弃非法枚举与空白字符串，保留合法开关", () => {
  const play = normalizeSessionPlay({
    foregroundModelId: "  p1::m1  ", backgroundModelId: "   ", presetMode: "weird",
    candidateCount: "lots", redactKind: "glitch", mvuEnabled: true, mvuAutoSettle: false, candidateAction: "send",
  });
  assert.equal(play.foregroundModelId, "p1::m1");
  assert.equal(play.backgroundModelId, undefined);
  assert.equal(play.presetMode, undefined);
  assert.equal(play.candidateCount, undefined);
  assert.equal(play.redactKind, "glitch");
  assert.equal(play.mvuEnabled, true);
  assert.equal(play.mvuAutoSettle, false);
  assert.equal(play.candidateAction, "send");
});

// ---------- 第一批 #6 本局设置（预设覆盖）与提示词隔离 ----------

test("本局不使用酒馆预设：剥离预设提示与预设正则，保留世界书并切换纯净叙事系统提示", () => {
  const preset: Preset = {
    ...defaultPresets()[0],
    items: [{ id: "custom-1", name: "附加破限", content: "PRESET_JAILBREAK_MARKER", role: "system", enabled: true }],
    promptOrder: [{ identifier: "custom-1", enabled: true }],
    sourceSettings: { extensions: { regex_scripts: [{ scriptName: "x" }] }, regex_scripts: [{ scriptName: "x" }] },
  } as unknown as Preset;

  const nonePreset = applySessionPresetMode(preset, { presetMode: "none" });
  assert.equal(nonePreset.systemPrompt, PLAIN_STORY_SYSTEM_PROMPT);
  assert.equal((nonePreset as { items?: unknown }).items, undefined);
  assert.equal((nonePreset as { promptOrder?: unknown }).promptOrder, undefined);
  assert.deepEqual(nonePreset.worldInfo, preset.worldInfo);
  assert.equal((nonePreset.sourceSettings as Record<string, unknown> | undefined)?.regex_scripts, undefined);
  // 原预设对象不被修改，切回 inherit 原样返回
  assert.equal((preset as unknown as { items: unknown[] }).items.length, 1);
  assert.equal(applySessionPresetMode(preset, { presetMode: "inherit" }), preset);

  // 组装链路集成：预设 systemPrompt 不进入最终消息，世界书仍激活
  const session = freshSession();
  session.play = { presetMode: "inherit" };
  registerLiveSession(session);
  const activePreset = state.presets.find(p => p.id === "preset-story")!;
  const inheritPrompt = JSON.stringify(assemblePromptSafe(session));
  assert.ok(inheritPrompt.includes(activePreset.systemPrompt.slice(0, 12)));
  session.play = { presetMode: "none" };
  const plainPrompt = JSON.stringify(assemblePromptSafe(session));
  assert.ok(plainPrompt.includes(PLAIN_STORY_SYSTEM_PROMPT.slice(0, 12)), "本局无预设时使用纯净系统提示");
  assert.ok(!plainPrompt.includes(activePreset.systemPrompt), "本局无预设时不再发送酒馆预设主提示");
});

import { assembleActivePrompt } from "../src/streaming.ts";
function assemblePromptSafe(session: ChatSession): unknown {
  try {
    return assembleActivePrompt(session);
  } catch (err) {
    throw new Error(`assembleActivePrompt 执行失败: ${err instanceof Error ? err.stack : String(err)}`);
  }
}

test("提示词附加块：涂黑提示与 MVU 隔离规则按开关注入", () => {
  assert.deepEqual(buildPlayPromptExtras({}, false), []);
  const on = buildPlayPromptExtras({ redactionPrompt: true }, true).join("\n");
  assert.ok(on.includes("<redact kind="));
  assert.ok(on.includes("绝对不要在回复中输出 <UpdateVariable>"));
});

// ---------- 第一批 #15 涂黑解封 ----------

test("涂黑解析支持五种标记语法，剥离标签后保留原文", () => {
  const raw = "代号 <redact>夜莺</redact> 与 [redact]信标[/redact]、[[涂黑:旧港]]、[[redact:零号]]、<redact kind=\"glitch\">Ω-7</redact>";
  const tokens = tokenizeRedactions(raw, "bar");
  const reds = tokens.filter(t => t.type === "redact");
  assert.deepEqual(reds.map(r => r.text), ["夜莺", "信标", "旧港", "零号", "Ω-7"]);
  assert.equal(reds[4].kind, "glitch");
  const placeholder = toPlaceholderText(tokens);
  assert.ok(placeholder.includes(redactionPlaceholder(0)));
  assert.equal(stripRedactTags(raw), "代号 夜莺 与 信标、旧港、零号、Ω-7");
});

test("涂黑渲染：黑条点击 3 次揭开、第 4 次盖回，HTML 转义且不改原文与 Markdown 渲染", () => {
  const msgKey = `test:${Date.now()}:msg-redact`;
  assert.equal(renderRedactionAwareHtml("普通正文", t => `<p>${t}</p>`, msgKey), null);

  const source = "目标人物：<redact><b>林</b></redact>，坐标 <redact kind=\"glitch\">东经118</redact>";
  const html0 = renderRedactionAwareHtml(source, t => `<p>${t}</p>`, msgKey)!;
  assert.ok(html0.includes('class="redact-cover bar"'), "默认渲染黑条按钮");
  assert.ok(html0.includes('class="redact-cover glitch"'), "glitch 样式类生效");
  assert.ok(!html0.includes("<b>林</b>"), "原文标签被转义，不注入 HTML");
  assert.ok(html0.includes("&lt;b&gt;林&lt;/b&gt;"));

  // 取出第一个按钮的 data-redact-key 模拟点击
  const keyMatch = html0.match(/data-redact-key="([^"]+)"/);
  assert.ok(keyMatch);
  const clickKey = keyMatch![1];
  const { tapRedaction } = awaitImportPlayPanelsTap();
  tapRedaction(clickKey);
  assert.ok(renderRedactionAwareHtml(source, t => `<p>${t}</p>`, msgKey)!.includes("peek-1"));
  tapRedaction(clickKey);
  assert.ok(renderRedactionAwareHtml(source, t => `<p>${t}</p>`, msgKey)!.includes("peek-2"));
  tapRedaction(clickKey);
  const html3 = renderRedactionAwareHtml(source, t => `<p>${t}</p>`, msgKey)!;
  assert.ok(html3.includes("redact-cover bar revealed"), "点击 3 次揭开");

  // renderMessageBodyHtml 与 stripMvuBlocks 协同，存档原文不变
  const s = freshSession({ play: { redactKind: "bar" } });
  const m = msg("mr1", "assistant", `<UpdateVariable><JSONPatch>[]</JSONPatch></UpdateVariable>${source}`);
  const bodyHtml = renderMessageBodyHtml(m.content, false, s, `${s.id}:${m.id}`);
  assert.ok(!bodyHtml.includes("UpdateVariable"));
  assert.ok(bodyHtml.includes("redact-cover"));
  assert.ok(m.content.includes("<redact><b>林</b></redact>"), "消息存档原文保留涂黑标记");

  tapRedaction(clickKey); // 第 4 次点击盖回
  assert.ok(renderRedactionAwareHtml(source, t => `<p>${t}</p>`, msgKey)!.includes('class="redact-cover bar"'));
});

import * as playPanelsModule from "../src/play-panels.ts";
function awaitImportPlayPanelsTap() {
  return { tapRedaction: playPanelsModule.tapRedaction };
}

// ---------- 第一批 #8 结构化生成候选项 ----------

const SAMPLE_CANDIDATES = JSON.stringify({
  actors: [
    { name: "林澈", actions: ["撑伞走向巷口", "把湿透的信封塞进怀里", "低声问你要不要一起躲雨", "转身去关门"] },
    { name: "苏晚", actions: ["点亮柜台台灯", "递来干毛巾"] },
  ],
  event: "门外的风铃突然响了",
  scene: "雨势渐小，屋檐滴水声清晰",
  featured: [
    { text: "我接过毛巾，问他信里写了什么", actors: ["林澈"] },
    { text: "去查看门口的风铃", actors: ["林澈"], event: true },
  ],
});

test("结构化候选项解析、档位数量上限、标签页切换与提示词契约", () => {
  const few = parseStoryCandidates("```json\n" + SAMPLE_CANDIDATES + "\n```", "few");
  assert.equal(few.actors.length, 2);
  assert.equal(few.actors[0].actions.length, 3, "少量档位每演员动作截断为 3 条");
  assert.equal(few.featured.length, 2);

  const rich = parseStoryCandidates(SAMPLE_CANDIDATES, "many");
  assert.equal(rich.actors[0].actions.length, 3);
  const fiveActors = JSON.stringify({ actors: Array.from({ length: 5 }, (_, i) => ({ name: `角色${i}`, actions: ["行动"] })) });
  assert.equal(parseStoryCandidates(fiveActors, "few").actors.length, 2);
  assert.equal(parseStoryCandidates(fiveActors, "many").actors.length, 4);
  assert.ok(candidateTabs(rich).some(t => t.id === "actor:林澈"));
  assert.ok(candidateItemsForTab(rich, "featured").length >= 2);
  assert.ok(candidateItemsForTab(rich, "actor:林澈").includes("撑伞走向巷口"));
  assert.deepEqual(candidateItemsForTab(rich, "event"), ["门外的风铃突然响了"]);

  // 模型漏给 featured 时用演员动作容错补齐
  const fallbackSet = parseStoryCandidates(JSON.stringify({ actors: [{ name: "甲", actions: ["向前走"] }] }), "medium");
  assert.ok(fallbackSet.featured.length > 0);

  const prompt = JSON.stringify(buildCandidatePrompt({
    characterName: "林澈", userName: "玩家", countMode: "medium",
    history: [{ role: "assistant", content: "雨夜相逢" }],
  }));
  assert.ok(prompt.includes("林澈") && prompt.includes("JSON"));
});

test("候选项控制器：后台请求成功写入 dock，生成期间剧情推进则丢弃过期候选，失败显示错误", async () => {
  resetAllCandidateControllers();
  const session = freshSession();
  registerLiveSession(session);
  session.play = { candidateCount: "medium", backgroundModelId: "custom-bg-model" };

  const seen: string[] = [];
  const ok = await generateCandidatesForSession(session, {
    request: async (req) => { seen.push(req.model); return SAMPLE_CANDIDATES; },
  });
  assert.equal(ok, true);
  assert.equal(seen[0], "custom-bg-model", "候选项使用本局配置的后台模型");
  assert.equal(getCandidateDock(session.id)?.status, "ready");
  assert.ok(renderCandidateDockHtml(session).includes("生成候选项"));

  // 生成中途新增消息 -> 丢弃结果
  let release!: (v: string) => void;
  const pending = new Promise<string>(r => { release = r; });
  const slow = generateCandidatesForSession(session, { request: () => pending });
  session.messages = [...session.messages, msg("m-late", "user", "等不及我先走了")];
  release(SAMPLE_CANDIDATES);
  assert.equal(await slow, false);
  assert.notEqual(getCandidateDock(session.id)?.status, "ready");

  // 错误进入红条状态
  session.messages = session.messages.filter(m => m.id !== "m-late");
  const fail = await generateCandidatesForSession(session, { request: async () => { throw new Error("后台模型超时"); } });
  assert.equal(fail, false);
  assert.equal(getCandidateDock(session.id)?.status, "error");
  assert.ok(renderCandidateDockHtml(session).includes("后台模型超时"));

  clearSessionCandidates(session.id);
});

import { renderCandidateDock } from "../src/play-panels.ts";
function renderCandidateDockHtml(session: ChatSession): string {
  return renderCandidateDock(session);
}

// ---------- 第二批 #1 MVU 后台变量结算 ----------

test("MVU JSON Patch：replace/add/remove/delta、自动补 /stat_data 前缀与路径转义", () => {
  const init = { 环境: { 天气: "雨" }, 好感度: 10, 背包: { 物品: ["伞"] } };
  const result = applyMvuPatches(init, [
    { op: "delta", path: "/好感度", value: 5 },
    { op: "replace", path: "/stat_data/环境/天气", value: "晴" },
    { op: "add", path: "/新道具", value: { 名称: "车票", 数量: 1 } },
    { op: "add", path: "/背包/物品/-", value: "手电" },
  ]);
  assert.equal(result.ok, true);
  if (!result.ok) return;
  assert.equal(result.next.好感度, 15);
  assert.deepEqual((result.next.环境 as Record<string, unknown>).天气, "晴");
  assert.deepEqual(result.next.新道具, { 名称: "车票", 数量: 1 });
  assert.deepEqual((result.next.背包 as Record<string, unknown>).物品, ["伞", "手电"]);
  assert.ok(result.changes.length >= 3);
  assert.equal(normalizeMvuPointer("/a~1b~0c").pointer, "/stat_data/a~1b~0c");
});

test("MVU 事务安全：单步失败整批回滚、拦截原型污染键、限制超大变量与操作数", () => {
  const before = { 好感度: 10 };
  const bad = applyMvuPatches(before, [
    { op: "delta", path: "/好感度", value: 50 },
    { op: "unknown-op", path: "/好感度", value: 1 },
  ]);
  assert.equal(bad.ok, false);
  assert.deepEqual(before, { 好感度: 10 }, "失败批次不修改原对象");

  const polluted = applyMvuPatches({}, [{ op: "add", path: "/__proto__/polluted", value: true }]);
  const proto = ({} as Record<string, unknown>).polluted;
  assert.equal(proto, undefined, "原型链未被污染");
  assert.ok(!polluted.ok || !(polluted.next as Record<string, unknown>).polluted);

  const tooBig = applyMvuPatches({}, [{ op: "add", path: "/大文本", value: "x".repeat(500) }], 64);
  assert.equal(tooBig.ok, false);
  const tooMany = applyMvuPatches({}, Array.from({ length: 101 }, () => ({ op: "delta", path: "/x", value: 1 })));
  assert.equal(tooMany.ok, false);
});

test("解析 <UpdateVariable> 输出与 initvar 初始变量，清理正文机器块", () => {
  const raw = `正文之前\n<UpdateVariable>\n<analysis>好感度上升，雨停了</analysis>\n<JSONPatch>\n[{"op":"delta","path":"/stat_data/好感度","value":3}]\n</JSONPatch>\n</UpdateVariable>\n正文之后`;
  const parsed = parseMvuModelOutput(raw);
  assert.equal(parsed.analysis, "好感度上升，雨停了");
  assert.equal(parsed.operations.length, 1);
  assert.ok(!stripMvuBlocks(raw).includes("JSONPatch"));

  const fromFence = parseMvuModelOutput("```json\n{\"operations\":[{\"op\":\"replace\",\"path\":\"/天气\",\"value\":\"雪\"}]}\n```");
  assert.equal(fromFence.operations[0].path, "/天气");

  const init = parseMvuInitFromText('开场白\n<initvar>\n{"stat_data":{"好感度":25,"地点":"车站"}}\n</initvar>');
  assert.deepEqual(init, { 好感度: 25, 地点: "车站" });

  const ctx = buildMvuContextPrompt({ 好感度: 25, 长串: "字".repeat(3000) });
  assert.ok(ctx.length < 2200, "上下文变量快照有长度上限");
});

test("手动 diff 与酒馆状态 ViewModel：时间、标签、分组卡片、回执变动徽标", () => {
  const stat = { 当前时间: "傍晚", 标签: ["雨夜", "重逢"], 林澈: { 好感度: 15, 心情: "放松", 随身: ["伞", "钥匙"] } };
  const diffs = computeManualMvuChanges(stat, { ...stat, 林澈: { ...stat.林澈, 好感度: 20 } });
  assert.equal(diffs.length, 1);
  assert.equal(diffs[0].after, 20);

  const vm = buildMvuStatusViewModel(stat, [{
    id: "r1", at: "2026-01-01T00:00:00.000Z", model: "m", changes: diffs,
  }]);
  assert.equal(vm.timeSummary, "傍晚");
  assert.deepEqual(vm.tags, ["雨夜", "重逢"]);
  assert.ok(vm.groups.some(g => g.title === "林澈"));
  assert.equal(vm.changedCount, 1);

  const html = renderMvuStatusPanel(freshSession({ mvu: { statData: stat, receipts: [], initializedAt: "2026-01-01T00:00:00Z", updatedAt: "2026-01-01T00:00:00Z" }, play: { mvuEnabled: true } }));
  assert.ok(html.includes("酒馆状态") || html.includes("傍晚") || html.includes("林澈"), "状态面板正常渲染");
  const playHtml = renderPlaySettingsPanel(freshSession());
  assert.ok(playHtml.includes("本局") && playHtml.includes('data-play-field="mvuEnabled"'));
});

test("MVU 时间线联动：StoryCheckpoint 捕获并恢复变量树", () => {
  const session = freshSession();
  setSessionMvuEnabled(session, true);
  session.mvu = { statData: { 好感度: 10 }, receipts: [], initializedAt: "2026-01-01T00:00:00Z", updatedAt: "2026-01-01T00:00:00Z" };
  const cp: StoryCheckpoint = captureStoryCheckpoint(session, "分歧前", "cp-mvu");
  session.mvu.statData = { 好感度: 99, 已离开: true };
  restoreStoryCheckpoint(session, cp);
  assert.deepEqual(session.mvu.statData, { 好感度: 10 });
});

test("MVU 后台结算控制器：应用到活跃会话、写回执、同步 swipe 快照，回滚重写丢弃结果，手动 JSON 保存启用开关", async () => {
  resetMvuControllerState();
  const session = freshSession({ messages: [msg("m1", "assistant", "开场"), msg("m2", "user", "我递出热茶"), msg("m3", "assistant", "林澈接过茶，眉眼舒展开来。")] });
  session.mvu = { statData: { 好感度: 10 }, receipts: [], initializedAt: "2026-01-01T00:00:00Z", updatedAt: "2026-01-01T00:00:00Z" };
  session.play = { mvuEnabled: true };
  registerLiveSession(session);

  const output = '<UpdateVariable>\n<analysis>被热茶打动</analysis>\n<JSONPatch>[{"op":"delta","path":"/stat_data/好感度","value":8}]</JSONPatch>\n</UpdateVariable>';
  const ok = await runMvuSettlement(session, { request: async () => output });
  assert.equal(ok, true);
  assert.equal(session.mvu!.statData.好感度, 18);
  assert.equal(session.mvu!.receipts.length, 1);
  assert.equal(session.mvu!.receipts[0].messageId, "m3");

  // 请求期间剧情被回滚（锚点消息消失）→ 丢弃旧结果
  let release!: (s: string) => void;
  const slowPromise = new Promise<string>(r => { release = r; });
  const inflight = runMvuSettlement(session, { request: () => slowPromise });
  session.messages = [msg("m1", "assistant", "开场")];
  release('<JSONPatch>[{"op":"delta","path":"/好感度","value":100}]</JSONPatch>');
  assert.equal(await inflight, false);
  assert.equal(session.mvu!.statData.好感度, 18, "回滚后迟到结算不生效");

  // 手动 JSON 保存自动打开 MVU 开关
  const badSave = saveSessionMvuJson(session, "{bad json");
  assert.equal(badSave.ok, false);
  const goodSave = saveSessionMvuJson(session, JSON.stringify({ 好感度: 50, 地点: "茶室" }));
  assert.equal(goodSave.ok, true);
  assert.equal(session.play?.mvuEnabled, true);
  assert.equal(session.mvu!.statData.好感度, 50);

  // 关闭 MVU 后非手动结算跳过
  setSessionMvuEnabled(session, false);
  assert.equal(await runMvuSettlement(session, { request: async () => output }), false);
  // initSessionMvu 从文本 initvar 初始化
  const s2 = freshSession({ messages: [msg("x1", "assistant", '<initvar>{"地点":"码头","体力":80}</initvar>开场')] });
  registerLiveSession(s2);
  const st = initSessionMvu(s2);
  assert.equal(st.statData.地点, "码头");
});

test("真实后台通道函数已导出（不在单元测试中发起网络请求）", () => {
  assert.equal(typeof completeWithModel, "function");
});
