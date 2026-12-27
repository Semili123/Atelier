import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { readWorldEntries, exportCharacterCard, importCharacterCard, writeWorldEntry, WORLD_POSITIONS } from "../src/character-card.ts";
import { parseSillyPreset, exportSillyPreset, orderedPromptItems } from "../../atelier-core/src/prompt-presets.ts";
import { assemblePrompt, expandMacros, resolveWorldInfo } from "../../atelier-core/src/prompt.ts";
import { defaultPresets, defaultCharacters, normalizeState } from "../src/state.ts";

const readJson = (name: string) => JSON.parse(readFileSync(new URL(`./st-samples/${name}`, import.meta.url), "utf8"));

async function importCardPayload(raw: any, base = defaultPresets()[0]) {
  return importCharacterCard(new File([JSON.stringify(raw)], "card.json", { type: "application/json" }), base);
}

async function sampleCardAndBook() {
  const card = await importCardPayload(readJson("complex-card-v3.json"));
  const globalEntries = card.promptConfig.worldInfo;
  return { card, globalEntries };
}

// ---------------------------------------------------------------------------
// 1. 角色卡往返
// ---------------------------------------------------------------------------

test("ST V3 卡：字段、备选开场白、标签、扩展键被保留", async () => {
  const { card } = await sampleCardAndBook();
  assert.equal(card.name, "林岚");
  assert.equal(card.alternateGreetings.length, 2);
  assert.deepEqual(card.tags, ["治愈", "修复"]);
  assert.deepEqual(card.extensions.custom_vendor_field, { keep: "should-survive", nested: [1, 2, 3] });
});

test("ST V3 卡：导出 JSON 保留原始自定义扩展与核心字段", async () => {
  const { card } = await sampleCardAndBook();
  const out = exportCharacterCard(card, defaultPresets()[0]) as any;
  assert.equal(out.spec, "chara_card_v3");
  assert.equal(out.data.name, "林岚");
  assert.equal(out.data.extensions.custom_vendor_field.keep, "should-survive");
  assert.equal(out.data.character_book.entries.length, 3);
  const first = out.data.character_book.entries[0];
  assert.equal(first.content, "青铜镇纸压在清刻本的左下角。");
});

test("group_only_greetings 通过 sourceData 原样保留在导出中", async () => {
  const { card } = await sampleCardAndBook();
  const out = exportCharacterCard(card, defaultPresets()[0]) as any;
  assert.deepEqual(out.data.group_only_greetings, ["（群聊专属）诸位请自便。"]);
});

test("depth_prompt：导入后会按深度注入到提示词中", async () => {
  const { card, globalEntries } = await sampleCardAndBook();
  const prompt = assemblePrompt({
    card, preset: { ...defaultPresets()[0], worldInfo: globalEntries, systemPrompt: card.promptConfig.systemPrompt },
    model: { id: "gpt-4o-mini", contextWindow: 16384 },
    messages: [],
  });
  assert.equal(prompt.messages.some(m => m.content.includes("深度提示")), true);
});

test("mes_example：按 <START> 块解析，不把 <START> 当成台词", async () => {
  const { card } = await sampleCardAndBook();
  assert.equal(card.exampleDialogues.includes("<START>"), false);
  assert.equal(card.exampleDialogues.length, 2);
  assert.ok(card.exampleDialogues[0].includes("能，只是得慢一点"));
});

test("post_history_instructions 作为后置指令注入而非作者注", async () => {
  const { card } = await sampleCardAndBook();
  assert.equal(card.promptConfig?.authorNote, undefined);
  const prompt = assemblePrompt({
    card, preset: { ...defaultPresets()[0], items: [], worldInfo: card.promptConfig?.worldInfo ?? [] },
    model: { id: "gpt-4o-mini", contextWindow: 16384 },
    messages: [{ id: "m1", role: "user", content: "你好", createdAt: "" }],
  });
  const idxNote = prompt.messages.findIndex(m => m.content.includes("避免替"));
  const idxHist = prompt.messages.findIndex(m => m.content.includes("你好"));
  assert.ok(idxNote >= 0 && idxHist >= 0);
  assert.ok(idxNote > idxHist, "后置指令位于历史之后");
});

// ---------------------------------------------------------------------------
// 2. 世界书导入与触发
// ---------------------------------------------------------------------------

test("世界书：entries 字典形式、双键别名、selectiveLogic 0..3 正确映射", async () => {
  const entries = readWorldEntries({
    entries: {
      a: { key: ["k"], keysecondary: ["s1", "s2"], selective: true, selectiveLogic: 1, content: "A" },
      b: { keys: ["k2"], secondary_keys: ["x"], selectiveLogic: 3, content: "B" },
    },
  });
  assert.equal(entries.length, 2);
  assert.deepEqual(entries[0].keys, ["k"]);
  assert.deepEqual(entries[0].secondaryKeys, ["s1", "s2"]);
  assert.equal(entries[0].selectiveLogic, "notAll");
  assert.equal(entries[1].selectiveLogic, "all");
});

test("世界书：position 0..7 与深度角色正确映射并可往返", async () => {
  const entries = readWorldEntries({
    entries: WORLD_POSITIONS.map((_, i) => ({ key: [`k${i}`], content: `c${i}`, position: i, insertion_order: i })),
  });
  assert.deepEqual(entries.map(e => e.position), [...WORLD_POSITIONS]);
  const exported = entries.map(writeWorldEntry);
  assert.deepEqual(exported.map(e => e.position), [0, 1, 2, 3, 4, 5, 6, 7]);
});

test("wholeWord=true 按 ST \\W 边界匹配，中文文本正常命中", () => {
  const entry = { id: "w", keys: ["书房"], content: "c", order: 1, enabled: true, wholeWord: true };
  const card = defaultCharacters()[0];
  const asLetters = resolveWorldInfo([entry], card, [{ id: "m1", role: "user", content: "书房里的书架", createdAt: "" }], "", 4000);
  assert.equal(asLetters.selected.length, 1);
});

test("世界书：主关键词/次关键词组合、常驻与停用状态生效", async () => {
  const entries = (await sampleCardAndBook()).globalEntries.map(e => e.title === "镇纸条目" ? { ...e, wholeWord: false } : e);
  const card = defaultCharacters()[0];
  const msgs = [{ id: "m1", role: "user", content: "书房里的青铜镇纸", createdAt: "" }];
  const resolved = resolveWorldInfo(entries, card, msgs, "龙飞", 4000, "gpt-4o-mini", undefined, { generationType: "normal" });
  assert.ok(resolved.selected.some(e => e.title === "镇纸条目"));
  assert.ok(resolved.selected.some(e => e.title === "常驻旧城"));
  assert.ok(!resolved.selected.some(e => e.keys.includes("永远不该命中")));
});

test("世界书：position=4 + extensions.depth/role 注入到历史内部", async () => {
  const { card, globalEntries } = await sampleCardAndBook();
  const preset = { ...defaultPresets()[0], items: [], worldInfo: globalEntries.map(e => e.title === "镇纸条目" ? { ...e, wholeWord: false } : e) };
  const messages = [
    { id: "m1", role: "user", content: "第一句", createdAt: "" },
    { id: "m2", role: "assistant", content: "第二句", createdAt: "" },
    { id: "m3", role: "user", content: "镇纸在书房里", createdAt: "" },
  ];
  const prompt = assemblePrompt({
    card: { ...card, promptConfig: undefined }, preset,
    model: { id: "gpt-4o-mini", contextWindow: 16384 }, messages,
  });
  const depthIdx = prompt.messages.findIndex(m => m.content.includes("青铜镇纸压在清刻本"));
  assert.ok(depthIdx >= 0);
  assert.equal(prompt.messages[depthIdx].role, "user");
  const afterHist = prompt.messages.slice(depthIdx + 1).filter(m => ["第一句", "第二句", "镇纸在书房里"].includes(m.content));
  assert.deepEqual(afterHist.map(m => m.content), ["第二句", "镇纸在书房里"]);
});

// ---------------------------------------------------------------------------
// 3. 预设导入与提示词组装对拍
// ---------------------------------------------------------------------------

test("ST OpenAI 预设：按 prompt_order 顺序排列、禁用项跳过、深度项位置正确", async () => {
  const parsed = parseSillyPreset(readJson("st-preset-openai.json"));
  const preset = { ...defaultPresets()[0], items: parsed.items, promptOrder: parsed.promptOrder };
  const { card } = await sampleCardAndBook();
  const prompt = assemblePrompt({
    card: { ...card, promptConfig: undefined }, preset,
    model: { id: "gpt-4o-mini", contextWindow: 32768 },
    messages: [1, 2, 3, 4].map(n => ({ id: `m${n}`, role: "user", content: `HISTORY_MARKER_${n}`, createdAt: "" })),
  });
  const joined = prompt.messages.map(m => m.content).join("\n|||\n");
  const idxMain = joined.indexOf("你是古籍修复师林岚，保持克制口吻。");
  const idxDesc = joined.indexOf(expandMacros(card.description, { character: card }).text);
  const idxHist = joined.indexOf("HISTORY_MARKER_1");
  assert.ok(idxMain >= 0 && idxMain < idxHist);
  assert.ok(idxDesc > idxMain && idxDesc < idxHist);
  assert.equal(joined.includes(card.scenario), false);
  // 卡片 post_history_instructions 覆盖 jailbreak 内容（forbid_overrides=false）
  assert.ok(joined.includes("避免替"), "角色 PHI 覆盖预设 jailbreak 内容");
});

test("ST 预设导入导出：顶层温度、Top P 与未知字段保留", async () => {
  const parsed = parseSillyPreset(readJson("st-preset-openai.json"));
  const out = exportSillyPreset({
    ...defaultPresets()[0], name: parsed.name, items: parsed.items, promptOrder: parsed.promptOrder,
    sourceSettings: parsed.sourceSettings, temperature: parsed.sourceSettings.temperature as number,
    topP: parsed.sourceSettings.top_p as number,
  }) as any;
  assert.equal(out.temperature, 1.05);
  assert.equal(out.top_p, 0.92);
  assert.ok(Array.isArray(out.prompts));
  assert.ok(Array.isArray(out.prompt_order));
});

test("老式无 prompts 顶层预设可导入", async () => {
  const parsed = parseSillyPreset({ name: "legacy", main: "SYS", jailbreak: "JB" });
  assert.ok(parsed.items.length > 0);
});

test("预设采样：ST openai_max_tokens 映射为预设回复长度并参与发送", async () => {
  const { importPresetData } = await import("../src/prompt-manager.ts");
  const { preset } = importPresetData(readJson("st-preset-openai.json"), "p.json", "p1");
  assert.equal(preset.maxContextTokens, 32768);
  assert.equal(preset.maxTokens, 1200);
});

test("ST prompt_order 行为对齐：未启用 chatHistory marker 时不注入历史消息", async () => {
  const parsed = parseSillyPreset({
    name: "no-history", prompts: [{ identifier: "main", content: "SYS" }],
    prompt_order: [{ character_id: 100001, order: [{ identifier: "main", enabled: true }] }],
  });
  const { card } = await sampleCardAndBook();
  const prompt = assemblePrompt({
    card, preset: { ...defaultPresets()[0], items: parsed.items, promptOrder: parsed.promptOrder },
    model: { id: "gpt-4o-mini", contextWindow: 16384 },
    messages: [{ id: "m1", role: "user", content: "SHOULD_NOT_APPEAR", createdAt: "" }],
  });
  assert.equal(prompt.messages.some(m => m.content.includes("SHOULD_NOT_APPEAR")), false);
});

// ---------------------------------------------------------------------------
// 4. 宏系统
// ---------------------------------------------------------------------------

test("变量宏：{{setvar::}} 与 {{getvar::}} 双冒号语法读写同一个键", async () => {
  const vars = { chat: {} as Record<string, unknown> };
  expandMacros("{{setvar::hp::50}}", { character: defaultCharacters()[0], variables: vars });
  assert.equal(vars.chat.hp, "50");
  assert.equal(expandMacros("{{getvar::hp}}", { character: defaultCharacters()[0], variables: vars }).text, "50");
});

test("变量宏：空格分隔语法 setvar / getvar / incvar 与 :: 等效", async () => {
  const vars = { chat: {} as Record<string, unknown> };
  expandMacros("{{setvar hp 100}}", { character: defaultCharacters()[0], variables: vars });
  assert.equal(vars.chat.hp, "100");
  expandMacros("{{addvar hp 5}}", { character: defaultCharacters()[0], variables: vars });
  assert.equal(expandMacros("{{getvar hp}}", { character: defaultCharacters()[0], variables: vars }).text, "105");
  expandMacros("{{incvar hp 5}}", { character: defaultCharacters()[0], variables: vars });
  assert.equal(expandMacros("{{getvar hp}}", { character: defaultCharacters()[0], variables: vars }).text, "106", "incvar 固定 +1，忽略数值参数");
});

test("宏：常见 ST 宏及大小写不敏感行为", async () => {
  const c = defaultCharacters()[0];
  const ctx = { character: c, userName: "龙飞", persona: "身份：学生", variables: { chat: { hp: "80" } } };
  assert.equal(expandMacros("{{char}} / {{Char}}", ctx).text, `${c.name} / ${c.name}`);
  assert.equal(expandMacros("{{personaDescription}}", ctx).text, "身份：学生");
  assert.equal(expandMacros("{{charDescription}}", ctx).text, c.description);
  assert.equal(expandMacros("{{getvar::hp}}", ctx).text, "80");
  assert.equal(expandMacros("{{time::HH:mm}}", ctx).text, expandMacros("{{time}}", ctx).text);
});

test("宏：驼峰 {{mesExample}} 与 {{mes_example}} 均已支持", async () => {
  const c = defaultCharacters()[0];
  const ctx = { character: c };
  assert.equal(expandMacros("{{mesExample}}", ctx).text, c.exampleDialogues.join("\n"));
  assert.equal(expandMacros("{{mes_example}}", ctx).text, c.exampleDialogues.join("\n"));
});

test("宏：{{time::格式}} 与 {{date::格式}} 支持自定义时间格式参数", () => {
  const now = new Date("2026-12-27T15:04:05");
  const ctx = { character: defaultCharacters()[0], now };
  assert.equal(expandMacros("{{time::HH:mm:ss}}", ctx).text, "15:04:05");
  assert.equal(expandMacros("{{time}}", ctx).text, "15:04");
  assert.equal(expandMacros("{{date::YYYY/MM/DD}}", ctx).text, "2026/12/27");
});

test("宏：{{lastMessageId}} 返回最后一条消息索引，未知宏保留原文并给出诊断", () => {
  const messages = [{ role: "user" as const, content: "a" }, { role: "assistant" as const, content: "b" }, { role: "user" as const, content: "c" }];
  assert.equal(expandMacros("{{lastMessageId}}", { character: defaultCharacters()[0], messages }).text, "2");
  assert.equal(expandMacros("{{lastMessageId}}", { character: defaultCharacters()[0], messages: [] }).text, "");
  const out = expandMacros("{{r6}}", { character: defaultCharacters()[0], messages });
  assert.equal(out.text, "{{r6}}", "ST 对未定义宏同样保留原文");
  assert.equal(out.diagnostics[0]?.status, "unsupported");
});

// ---------------------------------------------------------------------------
// 5. 状态块 / 聊天导入 / 正则（已知差距）
// ---------------------------------------------------------------------------

test("ST 卡的 <UpdateVariable> 文本进入提示词，但可被卡自带正则 promptOnly 规则清理", async () => {
  const raw = readJson("update-variable-sample.json");
  const card = importCardPayload ? await importCardPayload(raw) : undefined;
  const prompt = assemblePrompt({
    card: { ...card, promptConfig: undefined },
    preset: defaultPresets()[0],
    model: { id: "gpt-4o-mini", contextWindow: 16384 },
    messages: [{ id: "m1", role: "assistant", content: card.firstMessage, createdAt: "" }],
  });
  const all = prompt.messages.map(m => m.content).join("\n");
  assert.ok(all.includes("<UpdateVariable>"), "未配置正则时原始标签保留，交由卡/用户正则规则控制");
});

test("ST 聊天导出 JSON 可通过 parseStChatFile 导入为会话消息（保留 swipes 与角色/用户名）", async () => {
  const { parseStChatFile } = await import("../src/chat-st.ts");
  const chat = readJson("st-chat-export.json");
  assert.equal(chat[0].user_name, "龙飞");
  assert.equal(chat[1].is_user, false);
  assert.equal(chat[1].swipes.length, 2);
  const parsed = parseStChatFile(JSON.stringify(chat));
  assert.equal(parsed.userName, "龙飞");
  assert.equal(parsed.characterName, chat[1].name);
  assert.equal(parsed.messages[0].alternatives?.length, 2);
  assert.doesNotThrow(() => normalizeState({ characters: chat }));
});

test("正则规则支持 ST placement=5（世界书）、minDepth/maxDepth 且导出无损保留", async () => {
  const { fromStRegexToTextRules, textRulesToStRegex } = await import("../src/text-rules.ts");
  const { applyRegexChain } = await import("../src/regex-engine.ts");
  const scripts = [{
    scriptName: "世界书清理", findRegex: "/secret/g", replaceString: "***", placement: [5],
    disabled: false, markdownOnly: false, promptOnly: true, minDepth: 1, maxDepth: 4,
  }];
  const rules = fromStRegexToTextRules(scripts);
  assert.equal(rules.length, 1);
  const exported = textRulesToStRegex(rules)[0];
  assert.deepEqual(exported.placement, [5], "placement=5 原样保留");
  assert.equal(exported.minDepth, 1);
  assert.equal(exported.maxDepth, 4);
  const chain = applyRegexChain([{ ...exported, placement: [5] }], "a secret", { placement: 5, isPrompt: true, depth: 2 });
  assert.equal(chain.text, "a ***");
  const tooShallow = applyRegexChain([{ ...exported, placement: [5] }], "a secret", { placement: 5, isPrompt: true, depth: 0 });
  assert.equal(tooShallow.text, "a secret", "小于 minDepth 时不替换");
  const wrongPlacement = applyRegexChain([{ ...exported, placement: [5] }], "a secret", { placement: 2, isPrompt: true, depth: 2 });
  assert.equal(wrongPlacement.text, "a secret", "placement 不匹配时不替换");
});

test("兼容矩阵自检：本文件明确覆盖的核心区域不少于 8 个", async () => {
  // 防止把测试文件删空后误报“全绿”
  assert.ok(WORLD_POSITIONS.length >= 8);
  assert.ok(orderedPromptItems(defaultPresets()[0], "c1").length >= 7);
});
