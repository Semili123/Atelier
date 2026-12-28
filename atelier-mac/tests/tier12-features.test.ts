import assert from "node:assert/strict";
import { test } from "node:test";
import type { ChatSession } from "../../atelier-core/src/types.ts";
import { defaultCharacters, createSession, defaultState } from "../src/state.ts";
import { set } from "../src/app-state.ts";
import { parseDamperOutput, evaluateDamperVerdict, buildDamperPrompt, normalizeDamperMode } from "../../atelier-core/src/damper.ts";
import { runDamperPreflight } from "../src/damper-controller.ts";
import { parseInlineChecks, rollInlineChecks, buildAutoCheckContinuationGuidance, formatAutoCheckCardContent, AUTO_CHECK_PROMPT_BLOCK } from "../../atelier-core/src/auto-check.ts";
import { splitInlineThink, mergeReasoning } from "../../atelier-core/src/reasoning.ts";
import { makeGuideItem, advanceGuideWithAudit, advanceGuideAfterTurn, normalizeDirectorState, parseBeatAuditOutput, buildBeatAuditPrompt } from "../../atelier-core/src/director.ts";
import { runPostTurnNarrativeAudit } from "../src/narrative-audit.ts";
import { activeRoutePromptBlock, routeBadgeLabel, compassRouteRefsForCandidates } from "../../atelier-core/src/compass.ts";
import { parseStoryCandidates, matchCandidateRoute } from "../../atelier-core/src/candidates.ts";
import { extractStatusbarFromText } from "../../atelier-core/src/statusbar-html.ts";
import { runStScript, isStScriptInput, macroCharacterFromCard } from "../../atelier-core/src/stscript.ts";
import { extractCharxPackage, crc32 } from "../../atelier-core/src/charx.ts";
import { generateCandidatesForSession, clearSessionCandidates, getCandidateDock } from "../src/candidate-controller.ts";
import { executeStScriptOnSession } from "../src/stscript-controller.ts";
import { state } from "../src/app-state.ts";

function makeSession(): ChatSession {
  const card = defaultCharacters()[0];
  const s = createSession(card, "preset-default", "test-model");
  s.play = { ...(s.play ?? {}), damperEnabled: true, damperMode: "standard", autoCheck: false };
  s.messages.push({ id: "u1", role: "user", content: "我握住门把，准备推门进去。", createdAt: new Date().toISOString() });
  s.messages.push({ id: "a1", role: "assistant", content: "门后传来脚步声。", createdAt: new Date().toISOString() });
  return s;
}

function withMockProvider<T>(fn: () => Promise<T> | T): Promise<T> | T {
  const prevState = state;
  set.state(defaultState());
  const prevProviders = state.providers;
  const prevSettings = state.settings;
  const prevChars = state.characters;
  const prevSessions = state.sessions;
  state.providers = [{ id: "p-damper", name: "Mock", baseUrl: "http://127.0.0.1:9", models: ["bg-model"] } as never];
  state.settings = { ...state.settings, activeProviderId: "p-damper", activeModel: "bg-model" };
  return Promise.resolve(fn()).finally(() => {
    state.providers = prevProviders;
    state.settings = prevSettings;
    if (prevState) set.state(prevState); else set.state(defaultState());
    state.providers = prevProviders;
    state.settings = prevSettings;
    state.characters = prevChars;
    state.sessions = prevSessions;
  });
}

// ---------- 叙事阻尼器 ----------
test("叙事阻尼器：解析 JSON（容忍 think/围栏/别名）、不同严格度映射与注入块格式", () => {
  const raw = `<think>想一下</think>\`\`\`json\n{"action":"constrain","risk":55,"conflict":"重伤却冲刺","constraint":"让伤口撕裂限制冲刺距离"}\n\`\`\``;
  const v = parseDamperOutput(raw);
  assert.equal(v.verdict, "soften");
  assert.equal(v.severity, 55);
  assert.deepEqual(v.conflicts, ["重伤却冲刺"]);
  assert.equal(evaluateDamperVerdict(v, "loose").action, "pass", "宽松模式只拦 rewrite");
  const std = evaluateDamperVerdict(v, "standard");
  assert.equal(std.action, "apply");
  assert.ok(std.promptBlock?.includes("<narrative_damper>") && std.promptBlock.includes("让伤口撕裂限制冲刺距离"));
  assert.equal(evaluateDamperVerdict({ verdict: "pass", severity: 30, conflicts: [], guidance: "" }, "strict").action, "apply");
  assert.equal(evaluateDamperVerdict({ verdict: "pass", severity: 10, conflicts: [], guidance: "" }, "standard").action, "pass");
  assert.equal(normalizeDamperMode("unknown"), "standard");
  const msgs = buildDamperPrompt({ mode: "standard", userInput: "我瞬移进皇宫", characterName: "凛", userName: "旅人", recentStory: [{ role: "assistant", content: "凛挡在城门处" }] });
  assert.ok(msgs[0].content.includes("阻尼器") && msgs[1].content.includes("我瞬移进皇宫"));
});

test("阻尼器预审控制器：通过/命中注入约束；超时、非 JSON 或未配置后台模型时默认放行绝不阻塞", async () => {
  await withMockProvider(async () => {
    const session = makeSession();
    const rewriteRes = await runDamperPreflight(session, "我一拳打碎不沉之城的城门", {
      request: async () => JSON.stringify({ verdict: "rewrite", severity: 88, conflicts: ["凡人徒手碎圣城城门"], guidance: "拳头震痛发麻，城门纹丝不动，惊动守卫" }),
    });
    assert.equal(rewriteRes.action, "apply");
    assert.ok(rewriteRes.promptBlock?.includes("城门纹丝不动"));

    const timeoutRes = await runDamperPreflight(session, "轻轻敲门", { request: async () => { throw new Error("timeout 20000ms"); } });
    assert.equal(timeoutRes.action, "pass");

    const badJson = await runDamperPreflight(session, "轻轻敲门", { request: async () => "我没法判断" });
    assert.equal(badJson.action, "pass");

    let calledWithModel = "";
    await runDamperPreflight(session, "推门", { request: async (req) => { calledWithModel = req.model; return '{"verdict":"pass","severity":5}'; } });
    assert.equal(calledWithModel, "bg-model");

    // 未配置任何模型平台时直接放行且不发请求
    state.providers = [];
    state.settings = { ...state.settings, activeProviderId: undefined, activeModel: "" };
    let called = false;
    const noRoute = await runDamperPreflight(session, "推门", { request: async () => { called = true; return "{}"; } });
    assert.equal(noRoute.action, "pass");
    assert.equal(called, false);
  });
});

// ---------- 自动检定闭环 ----------
test("骰子自动检定：提取多种 <Check> 写法并剥离标签、最多 3 个、按 MVU 属性加值掷真骰并生成权威续写指引", () => {
  const text = `你深吸一口气，贴向门缝。\n<Check formula="1d20+3" dc="14" reason="潜行偷听"/>\n<Check dc="12">体质强忍</Check><Check skill="锁匠" advantage="adv"/><Check dc="5"/>`;
  const parsed = parseInlineChecks(text);
  assert.equal(parsed.requests.length, 3);
  assert.ok(!/<\/?check/i.test(parsed.cleanedText));
  assert.ok(parsed.cleanedText.includes("你深吸一口气"));
  assert.equal(parsed.requests[0].dc, 14);
  assert.equal(parsed.requests[0].reason, "潜行偷听");

  const rolls = rollInlineChecks({ 体质: { 值: 14, "属性调整": 2 } }, [
    { label: "体质检定", attributeName: "体质", dc: 15, advantage: "none", bonus: 0, reason: "体质强忍测试" },
  ] as never, { rng: () => 0.999999 });
  assert.equal(rolls.length, 1);
  const rec = rolls[0].record;
  assert.ok(rec.total >= rec.dc!, "天然 20 高掷应当点数充足");
  const guide = buildAutoCheckContinuationGuidance(rolls);
  assert.ok(guide.includes("严格根据以上真实检定") && guide.includes("不要再插入新的 <Check>"));
  assert.ok(formatAutoCheckCardContent(rec, rolls[0].reason).includes("检定缘由"));
  assert.ok(AUTO_CHECK_PROMPT_BLOCK.includes("<Check"));
});

// ---------- 思考过程 ----------
test("思考过程拆分：闭合多块、未闭合流式尾部与合并去空，正文与思考互不污染", () => {
  assert.deepEqual(splitInlineThink("<think>先想</think>第一句<think>再想</think>第二句"), { content: "第一句第二句", reasoning: "先想\n\n再想" });
  assert.deepEqual(splitInlineThink("正文前半<think>还没想完"), { content: "正文前半", reasoning: "还没想完" });
  assert.deepEqual(splitInlineThink("纯文本正文"), { content: "纯文本正文", reasoning: "" });
  assert.equal(mergeReasoning(undefined, "  "), undefined);
  assert.equal(mergeReasoning("A", "B"), "A\n\nB");
});

// ---------- 罗盘 / 导演正文核对 ----------
test("Guide 正文核对推进：提前达成提前完成、到轮数未达成顺延并保留 extended 标记", () => {
  const d = normalizeDirectorState({ autoAdvance: true, guideQueue: [makeGuideItem("女主在雨夜坦白离开真相", 2, "g1"), makeGuideItem("第二条", 1, "g2")] });
  d.guideQueue[0].status = "active";
  d.guideQueue[0].elapsed = 1;
  // 第 2 轮到轮数但正文没完成目标 -> 顺延
  const r1 = advanceGuideWithAudit(d, { completed: false, note: "只说了天气没提真相" });
  assert.equal(r1.completed, undefined);
  const g1 = r1.next.guideQueue[0];
  assert.equal(g1.elapsed, 2);
  assert.equal(g1.extended, true);
  assert.equal(g1.note, "只说了天气没提真相");
  assert.equal(r1.next.guideQueue[1].status, "pending");
  // 经 normalize 后 extended 仍在，下一轮核对达成 -> 完成并激活下一条
  const normalized = normalizeDirectorState(r1.next);
  assert.equal(normalized.guideQueue[0].extended, true);
  const r2 = advanceGuideWithAudit(normalized, { completed: true, note: "已在正文坦白真相" });
  assert.ok(r2.completed);
  assert.equal(r2.next.guideQueue[0].status, "done");
  // 提前达成（第 1 轮就完成）也可推进，不强制等满轮数
  const early = advanceGuideAfterTurn(normalizeDirectorState({ autoAdvance: true, guideQueue: [makeGuideItem("开场就相遇", 5, "g3")] }));
  assert.equal(early.next.guideQueue[0].elapsed, 1);

  const parsed = parseBeatAuditOutput('```json\n{"guide":{"completed":false,"note":"未坦白"},"route":{"progressed":true,"note":"方向靠拢"}}\n```');
  assert.equal(parsed.guide?.completed, false);
  assert.equal(parsed.route?.progressed, true);
  assert.equal(buildBeatAuditPrompt({ characterName: "凛", userName: "旅人", storyText: "正文" }).length, 0, "无 Guide 也无路线时不发核对请求");
});

test("叙事核对控制器：正文核对未达成时自动顺延 Guide，失败或超时回退按轮推进；罗盘锁线写回 routeNote", async () => {
  await withMockProvider(async () => {
    const session = makeSession();
    session.director = normalizeDirectorState({ autoAdvance: true, guideQueue: [{ ...makeGuideItem("坦白真相", 1, "ga"), status: "active" }] });
    session.compass = { blindBox: false, revealedIds: ["rt1"], activeRouteId: "rt1", routes: [{ id: "rt1", title: "调查失踪", direction: "追查旧港仓库的线索", tease: "旧港有消息", horizon: "short", createdAt: new Date().toISOString(), ...(routeTagSafe()) }] };
    await runPostTurnNarrativeAudit(session, "她只是望着窗外，没有开口。", {
      silent: true,
      request: async () => '{"guide":{"completed":false,"note":"正文未提真相"},"route":{"progressed":true,"note":"主角决定去旧港"}}',
    });
    assert.equal(session.director.guideQueue[0].status, "active", "轮数已到但正文未达成，不能假装完成");
    assert.equal(session.director.guideQueue[0].extended, true);
    assert.ok(session.compass.routeNote?.includes("主角决定去旧港"));
  });
});
function routeTagSafe() { return { routeTag: "追查" } as { routeTag?: string }; }

// ---------- 罗盘锁线与候选角标联动 ----------
test("罗盘锁线与候选路线角标：activeRoutePromptBlock 注入锁定路线；候选解析与 matchCandidateRoute 命中标签", async () => {
  await withMockProvider(async () => {
    const session = makeSession();
    session.compass = {
      blindBox: true, revealedIds: [], activeRouteId: "route-long-1",
      routes: [
        { id: "route-long-1", title: "旧港秘宝", routeTag: "秘宝", direction: "循着海图去旧港找秘宝", tease: "有人兜售神秘海图", horizon: "mid", createdAt: new Date().toISOString() },
        { id: "route-blind-2", title: "首领的秘密身世", routeTag: "身世", direction: "发现首领其实是前任城主之子", tease: "首领藏着一张旧画像", horizon: "long", createdAt: new Date().toISOString() },
      ],
    };
    const block = activeRoutePromptBlock(session.compass);
    assert.ok(block.includes("循着海图去旧港找秘宝") && block.includes("旧港秘宝"));
    assert.equal(routeBadgeLabel(session.compass, "route-long-1"), "中期·秘宝");
    const refs = compassRouteRefsForCandidates(session.compass);
    assert.ok(refs[1].hint.includes("悬念方向") && !refs[1].hint.includes("前任城主之子"), "盲盒未解封路线给候选生成器也只能传 tease");

    // 集成 generateCandidatesForSession：传路线提示词、过滤无效 routeId、回填真实路线角标标签
    state.sessions = { [session.id]: session };
    state.characters = defaultCharacters();
    const ok = await generateCandidatesForSession(session, {
      request: async (req) => {
        assert.ok(req.messages[0].content.includes("route-long-1"));
        assert.ok(!req.messages[0].content.includes("前任城主之子"));
        return JSON.stringify({
          actors: [{ name: "旅人", actions: ["按海图出发去旧港", "在码头打听消息"], routeIds: ["route-long-1", ""] }],
          featured: [{ text: "买下那张神秘海图，动身前往旧港", routeId: "route-long-1" }, { text: "无关动作", routeId: "ghost-route" }],
        });
      },
    });
    assert.equal(ok, true);
    const data = getCandidateDock(session.id)?.data;
    assert.ok(data);
    assert.equal(data!.featured[1].routeId, undefined, "不存在的罗盘 routeId 必须剔除");
    const tag = matchCandidateRoute(data!, "买下那张神秘海图，动身前往旧港");
    assert.ok(tag && tag.routeId === "route-long-1" && tag.label.includes("悬念路线"), "盲盒未解封路线角标应显示防剧透掩码而非真实标题");
    assert.equal(matchCandidateRoute({ ...data!, routes: [{ id: "route-long-1", label: "中期·秘宝" }] }, "买下那张神秘海图，动身前往旧港")?.label, "中期·秘宝");
    const tag2 = matchCandidateRoute(data!, "按海图出发去旧港");
    assert.ok(tag2 && tag2.routeId === "route-long-1");
    clearSessionCandidates(session.id);
  });
});

// ---------- 隔离状态栏 HTML 提取 ----------
test("隔离状态栏提取：识别 <StatusBar> 与正则替换的 HTML 面板，不误伤普通 div 文本且正文清理干净", () => {
  const a = extractStatusbarFromText("正文第一句\n<StatusBar><div class=\"panel\">HP:80</div></StatusBar>\n正文第二句");
  assert.ok(a.html?.includes("HP:80"));
  assert.ok(!a.cleanText.includes("<div") && a.cleanText.includes("正文第一句") && a.cleanText.includes("正文第二句"));
  const b = extractStatusbarFromText("前文<div class=\"hud-card\" style=\"color:red\"><div>HP 99</div></div>后文");
  assert.ok(b.html?.includes("hud-card") && b.html.includes("<div>HP 99</div>"), "嵌套 div 外层完整提取");
  assert.equal(b.cleanText, "前文后文");
  const c = extractStatusbarFromText("他只是举了个 <div>普通标签</div> 例子。");
  assert.equal(c.html, undefined, "无面板特征的普通 div 不提取");
  assert.equal(c.cleanText, "他只是举了个 <div>普通标签</div> 例子。");
});

// ---------- STScript 子集 ----------
test("STScript 本地子集：变量作用域、加减/自增、条件分支、宏展开（不被 {} 拆散）、管道与错误回滚保护", () => {
  const card = defaultCharacters()[0];
  const baseCtx = {
    character: macroCharacterFromCard(card),
    userName: "旅人",
    variables: { chat: {}, global: { worldCount: 3 } },
    messages: [{ role: "assistant", content: "门外下起了雨" } as never],
    random: () => 0.0,
  };
  const res = runStScript([
    "/setvar hp 80",
    "/addvar hp 15",
    "/incvar hp 5",
    "/setvar mood 紧张",
    "/if {{getvar::hp}} >= 100 { /echo 状态极佳 } /else { /echo 还差一点 }",
    '/echo "{{char}}视角: 心情={{getvar::mood}} HP={{getvar::hp}}"',
  ].join("\n"), baseCtx);
  assert.equal(res.ok, true, res.errors.join(";"));
  assert.ok(res.output.includes("状态极佳"), `HP=100 应命中 then 分支，实际输出=${res.output}`);
  const lowHp = runStScript("/setvar hp 50\n/if {{getvar::hp}} >= 100 { /echo 状态极佳 } /else { /echo 还差一点 }", baseCtx);
  assert.ok(lowHp.ok && lowHp.output === "还差一点", `HP=50 应命中 else 分支，实际=${lowHp.output}`);
  assert.ok(res.output.includes(`心情=紧张 HP=100`), `宏输出=${res.output}`);
  assert.equal(res.variables.chat?.hp, 100);
  assert.equal(baseCtx.variables.chat.hp, undefined, "原变量表不被原地篡改（由调用方原子落盘）");

  // 输入框分流白名单：只有认识的 STScript 命令才拦截，不误伤普通以 / 开头的备注文本
  assert.equal(isStScriptInput("/setvar x 1"), true);
  assert.equal(isStScriptInput(" /echo 测试"), true);
  assert.equal(isStScriptInput("我们今天去 /route/shop 买东西"), false);

  // 未知命令安全报错且输出已执行前段
  const bad = runStScript("/echo 第一步\n/eval alert(1)", baseCtx);
  assert.equal(bad.ok, false);
  assert.equal(bad.output, "第一步");
  assert.ok(bad.errors[0].includes("暂不支持"));

  // executeStScriptOnSession 落盘：写入 session.macroVariables，系统结果消息 excludeFromContext=true 不进模型上下文
  set.state(defaultState());
  const s = makeSession();
  const r = executeStScriptOnSession(s, "/setvar sword 铁剑\n/echo 拿到铁剑");
  assert.equal(r.ok, true);
  assert.equal(s.macroVariables?.chat?.sword, "铁剑");
  const lastMsg = s.messages.at(-1)!;
  assert.equal(lastMsg.isSystem, true);
  assert.equal(lastMsg.excludeFromContext, true);
  assert.ok(lastMsg.content.includes("拿到铁剑"));
});

// ---------- .charx 卡包导入 ----------
test(".charx 解包：读取 card.json 与内嵌图片资产（deflate 与 store 两种压缩方式 + CRC 校验）", async () => {
  const encoder = new TextEncoder();
  const cardObj = {
    spec: "chara_card_v3", spec_version: "3.0",
    data: {
      name: "卡包测试角色", description: "来自 charx 的设定", personality: "温柔", scenario: "茶会", first_mes: "欢迎来到茶会。",
      mes_example: "", character_book: { entries: [{ name: "茶会规则", key: ["茶会"], content: "喝茶要用双手" }] },
    },
  };
  const iconBytes = encoder.encode("PNG_FAKE_BYTES_FOR_TEST_1234");
  const zipBytes = await buildTestZip([
    { name: "card.json", data: encoder.encode(JSON.stringify(cardObj)), store: false },
    { name: "assets/icon.png", data: iconBytes, store: true },
  ]);
  const pkg = await extractCharxPackage(zipBytes);
  const inner = (pkg.cardJson.data ?? pkg.cardJson) as Record<string, unknown>;
  assert.equal(inner.name, "卡包测试角色");
  assert.equal(pkg.assets.length, 1);
  assert.equal(pkg.assets[0].name, "icon.png");
  assert.deepEqual(Array.from(pkg.assets[0].bytes), Array.from(iconBytes));
  assert.equal(pkg.assets[0].mime, "image/png");
});

/** 构造最小 ZIP（含本地文件头、中央目录、EOCD；支持 deflate-raw 与 store）。 */
async function buildTestZip(files: Array<{ name: string; data: Uint8Array; store: boolean }>): Promise<Uint8Array> {
  const enc = new TextEncoder();
  const chunks: Uint8Array[] = [];
  const central: Uint8Array[] = [];
  let offset = 0;
  const u16 = (n: number) => { const b = new Uint8Array(2); new DataView(b.buffer).setUint16(0, n, true); return b; };
  const u32 = (n: number) => { const b = new Uint8Array(4); new DataView(b.buffer).setUint32(0, n, true); return b; };
  for (const f of files) {
    const nameBytes = enc.encode(f.name);
    let compressed: Uint8Array;
    if (f.store) compressed = f.data;
    else {
      const cs = new CompressionStream("deflate-raw");
      const writer = cs.writable.getWriter();
      void writer.write(f.data); void writer.close();
      const ab = await new Response(cs.readable).arrayBuffer();
      compressed = new Uint8Array(ab);
    }
    const crc = crc32(f.data);
    const method = f.store ? 0 : 8;
    const local = concatBytes([
      u32(0x04034b50), u16(20), u16(0), u16(method), u16(0), u16(0), u32(crc), u32(compressed.length), u32(f.data.length),
      u16(nameBytes.length), u16(0), nameBytes, compressed,
    ]);
    chunks.push(local);
    central.push(concatBytes([
      u32(0x02014b50), u16(20), u16(20), u16(0), u16(method), u16(0), u16(0), u32(crc), u32(compressed.length), u32(f.data.length),
      u16(nameBytes.length), u16(0), u16(0), u16(0), u16(0), u32(0), u32(offset), nameBytes,
    ]));
    offset += local.length;
  }
  const centralBytes = concatBytes(central);
  const eocd = concatBytes([
    u32(0x06054b50), u16(0), u16(0), u16(files.length), u16(files.length), u32(centralBytes.length), u32(offset), u16(0),
  ]);
  return concatBytes([...chunks, centralBytes, eocd]);
}
function concatBytes(parts: Uint8Array[]): Uint8Array {
  const total = parts.reduce((n, p) => n + p.length, 0);
  const out = new Uint8Array(total);
  let pos = 0;
  for (const p of parts) { out.set(p, pos); pos += p.length; }
  return out;
}
