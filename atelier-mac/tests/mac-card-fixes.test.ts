import assert from "node:assert/strict";
import { test } from "node:test";
import { renderRichText } from "../src/format.ts";
import {
  backfillWorldEntries, cardFrontendFeatures, formatAlternateGreetings,
  importCharacterCard, parseAlternateGreetings,
} from "../src/character-card.ts";
import {
  applySessionGreeting, characterGreetings, createSession,
  defaultCharacters, defaultPresets, defaultState, normalizeState,
} from "../src/state.ts";
import { assemblePrompt, DEFAULT_WORLD_BUDGET_RATIO, worldBudgetTokens } from "../../atelier-core/src/prompt.ts";
import { countTokens } from "../../atelier-core/src/tokenizer.ts";

test("角色卡前端脚本代码块降级为占位提示，不展示原始 JS 也不执行", () => {
  const block = "```html\n<body>\n  <script>$('body').load('https://testingcf.jsdelivr.net/gh/emo-lsp/SillyTavern/Conquering_Mother/开场页.html')</script>\n</body>\n```";
  const html = renderRichText(`【开场】\n\n${block}`);
  assert.ok(html.includes("md-card-script"), "渲染为占位提示容器");
  assert.ok(html.includes("角色卡前端脚本未执行"));
  assert.ok(html.includes("testingcf.jsdelivr.net"), "提示涉及的远程主机");
  assert.ok(!html.includes("md-code"), "不再渲染为代码块");
  assert.ok(!html.includes("<script"), "不出现未转义脚本标签");
  assert.ok(!html.includes("$('body')"), "不展示原始 JS 代码");
});

test("普通含 <script> 的代码块仍按代码块转义展示，不被误判为角色卡脚本", () => {
  const html = renderRichText("```html\n<body><script>alert(1)</script></body>\n```");
  assert.ok(html.includes("md-code"));
  assert.ok(html.includes("&lt;script&gt;"));
});

test("角色卡前端能力检测：前端正则 / Tavern Helper / 变量占位标签", async () => {
  const raw = {
    spec: "chara_card_v3",
    data: {
      name: "脚本测试卡",
      first_mes: "【开场】<StatusPlaceHolderImpl/>",
      alternate_greetings: ["备选"],
      extensions: {
        regex_scripts: [{
          scriptName: "开场页",
          findRegex: "/【开场】/g",
          replaceString: "```html\n<script>$('body').load('https://example.com/open.html')</script>\n```",
          markdownOnly: true,
          disabled: false,
        }],
        tavern_helper: [{ name: "a" }, { name: "b" }],
      },
    },
  };
  const card = await importCharacterCard(new File([JSON.stringify(raw)], "card.json", { type: "application/json" }), defaultPresets()[0]);
  const features = cardFrontendFeatures(card);
  assert.ok(features.some(item => item.includes("前端显示正则") && item.includes("开场页")));
  assert.ok(features.some(item => item.includes("Tavern Helper 脚本（2 个）")));
  assert.ok(features.some(item => item.includes("变量/状态栏占位标签")));
});

test("旧分片世界书元数据迁移：从 character_book 补全 position/depth/role，保留用户编辑字段", () => {
  const base = defaultCharacters()[0];
  const book = {
    entries: [
      {
        keys: ["雨"], content: "雨天的设定", insertion_order: 5, position: 0,
        extensions: { depth: 3, role: 2, scan_depth: 7 },
        comment: "雨天",
      },
      { keys: ["旧"], content: "不应被重新加入的条目", insertion_order: 1, position: 3 },
    ],
  };
  const raw = {
    characters: [{
      ...base,
      sourceData: { character_book: book },
      promptConfig: {
        systemPrompt: "系统",
        worldInfo: [{ id: "wi-old", keys: ["雨"], content: "雨天的设定", order: 5, enabled: false, constant: true }],
      },
    }],
    sessions: {},
  };
  const state = normalizeState(raw);
  const entries = state.characters[0].promptConfig?.worldInfo ?? [];
  assert.equal(entries.length, 1, "不新增用户已删除的条目");
  const entry = entries[0];
  assert.equal(entry.id, "wi-old");
  assert.equal(entry.content, "雨天的设定");
  assert.equal(entry.enabled, false, "保留用户停用状态");
  assert.equal(entry.constant, true, "保留用户常驻设置");
  assert.equal(entry.order, 5);
  assert.equal(entry.position, "beforeCharacter");
  assert.equal(entry.depth, 3);
  assert.equal(entry.role, "assistant");
  assert.equal(entry.scanDepth, 7);
});

test("旧分片世界书迁移：编辑过的内容按标题+顺序匹配并保留编辑内容", () => {
  const book = {
    entries: [{ comment: "地点", keys: ["城"], content: "源内容", insertion_order: 9, position: 4, extensions: { depth: 2 } }],
  };
  const migrated = backfillWorldEntries([
    { id: "mine", title: "地点", keys: ["城"], content: "用户改写的内容", order: 9, enabled: true },
  ], book);
  assert.equal(migrated[0].content, "用户改写的内容");
  assert.equal(migrated[0].position, "depth");
  assert.equal(migrated[0].depth, 2);
});

test("导入带 atelier.worldInfo 的旧卡时也从 character_book 补全缺失字段", async () => {
  const raw = {
    spec: "chara_card_v3",
    data: {
      name: "旧版导出卡",
      description: "d",
      first_mes: "你好",
      character_book: {
        entries: [{
          keys: ["书房"], content: "书房设定", insertion_order: 3, position: 4,
          extensions: { depth: 2, role: 1, scan_depth: 6 },
        }],
      },
      extensions: {
        atelier: {
          promptConfig: {
            systemPrompt: "s",
            worldInfo: [{ id: "keep-id", keys: ["书房"], content: "书房设定", order: 3, enabled: true, constant: false }],
          },
        },
      },
    },
  };
  const card = await importCharacterCard(new File([JSON.stringify(raw)], "card.json", { type: "application/json" }), defaultPresets()[0]);
  const entry = card.promptConfig?.worldInfo[0];
  assert.equal(entry?.id, "keep-id");
  assert.equal(entry?.position, "depth");
  assert.equal(entry?.depth, 2);
  assert.equal(entry?.role, "user");
  assert.equal(entry?.scanDepth, 6);
});

test("备选开场白：新会话可指定开场白，首条消息可切换", () => {
  const card = { ...defaultCharacters()[0], firstMessage: "主开场\n\n内部空行", alternateGreetings: ["备选一\n\n同样空行", "备选二"] };
  assert.deepEqual(characterGreetings(card), ["主开场\n\n内部空行", "备选一\n\n同样空行", "备选二"]);

  const primary = createSession(card, "p", "m");
  assert.equal(primary.messages.length, 1);
  assert.equal(primary.messages[0].content, "主开场\n\n内部空行");
  assert.equal(primary.greetingIndex, undefined);

  const alternate = createSession(card, "p", "m", 1);
  assert.equal(alternate.messages[0].content, "备选一\n\n同样空行");
  assert.equal(alternate.greetingIndex, 1);

  assert.equal(applySessionGreeting(alternate, card, 2), true);
  assert.equal(alternate.messages.length, 1, "只替换开场消息，不新增消息");
  assert.equal(alternate.messages[0].content, "备选二");
  assert.equal(alternate.greetingIndex, 2);

  assert.equal(applySessionGreeting(alternate, card, 0), true);
  assert.equal(alternate.messages[0].content, "主开场\n\n内部空行");
  assert.equal(alternate.greetingIndex, undefined);
});

test("编辑器备选开场白使用 <START> 分隔并保留段内空行", () => {
  const greetings = ["第一段\n\n仍然属于同一个开场白", "第二段\n\n也保留空行"];
  assert.deepEqual(parseAlternateGreetings(formatAlternateGreetings(greetings)), greetings);
  assert.deepEqual(parseAlternateGreetings(" A \n<START>\n B \n\n"), ["A", "B"]);
});

test("世界书默认预算占比提升到 60%，并输出常驻/启用诊断", () => {
  assert.equal(DEFAULT_WORLD_BUDGET_RATIO, 0.6);
  assert.equal(worldBudgetTokens({ contextWindow: 10000 }, { contextBudgetRatio: 0.5 }), 3000);

  let filler = " lore";
  while (countTokens(filler, "gpt-4o-mini") < 4500) filler += " lore";
  const entry = { id: "big", keys: [], content: filler, order: 1, enabled: true, constant: true };
  const model = { id: "gpt-4o-mini", contextWindow: 20000 };
  const basePreset = {
    ...defaultPresets()[0], items: [], maxContextTokens: 10000, contextBudgetRatio: 0.5, worldInfo: [entry],
  };
  const oldRatio = assemblePrompt({ card: defaultCharacters()[0], preset: { ...basePreset, worldBudgetRatio: 0.4 }, model, messages: [] });
  assert.equal(oldRatio.worldDiagnostics?.find(d => d.id === "big")?.reason, "预算不足");
  assert.equal(oldRatio.worldDiagnostics?.find(d => d.id === "big")?.constant, true);

  const newRatio = assemblePrompt({ card: defaultCharacters()[0], preset: { ...basePreset, worldBudgetRatio: undefined }, model, messages: [] });
  assert.equal(newRatio.worldDiagnostics?.find(d => d.id === "big")?.reason, "已注入");
  assert.equal(newRatio.worldDiagnostics?.find(d => d.id === "big")?.enabled, true);
  assert.ok(newRatio.messages.some(m => m.content.includes(filler.trim())));
});

test("默认状态保持可序列化且世界书诊断字段不破坏状态结构", () => {
  const state = defaultState();
  assert.ok(state.characters.length > 0);
  assert.doesNotThrow(() => normalizeState(JSON.parse(JSON.stringify(state))));
});
