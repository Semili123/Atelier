import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { readWorldEntries, exportCharacterCard } from "../src/character-card.ts";
import { resolveWorldInfo } from "../../atelier-core/src/world-info.ts";
import { assemblePrompt } from "../../atelier-core/src/prompt.ts";
import { defaultCharacters, defaultPresets, defaultState, normalizeState } from "../src/state.ts";
import { StateSaver, type StorageWriter } from "../src/storage.ts";

// 1. 概率随机种子
test("bug1：同一条消息下连续 regenerate 会重新掷概率骰，而不是永远同一结果", () => {
  const card = { id: "c", name: "林", description: "", scenario: "", personality: "", tags: [] };
  const entry = { id: "w1", keys: ["雨"], content: "雨", order: 1, enabled: true, probability: 50 };
  const msgs = [{ id: "m-1", role: "user", content: "下雨", createdAt: "" }];
  const outcomes = new Set<boolean>();
  for (let attempt = 0; attempt < 20; attempt++) {
    const r = resolveWorldInfo([entry], card, msgs, "", 4000, "gpt-4o-mini", undefined, {
      generationType: "regenerate",
      attempt,
    });
    outcomes.add(r.selected.length > 0);
  }
  assert.ok(outcomes.size > 1, `50% 概率在 20 次 regenerate 中应当出现命中与不命中两种结果，实际只有 ${[...outcomes].join(",")}`);
});

test("bug1b：assemblePrompt 在 regenerate 时传入 attempt 后概率会重掷", () => {
  const card = { ...defaultCharacters()[0], promptConfig: undefined };
  const preset = {
    ...defaultPresets()[0], items: [],
    worldInfo: [{ id: "p1", keys: ["雨"], content: "雨提示", order: 1, enabled: true, probability: 50 }],
  };
  const msgs = [{ id: "m1", role: "user", content: "下雨", createdAt: "" }];
  const seen = new Set<boolean>();
  for (let attempt = 0; attempt < 20; attempt++) {
    const out = assemblePrompt({ card, preset, model: { id: "gpt-4o-mini", contextWindow: 16384 }, messages: msgs, generationType: "regenerate", attempt });
    seen.add(out.messages.some(m => m.content.includes("雨提示")));
  }
  assert.ok(seen.size > 1);
});

test("bug1c：导入世界书条目生成稳定 id（同样 ST uid 重复导入不会每次换新 UUID）", () => {
  const raw = JSON.parse(readFileSync(new URL("./st-samples/complex-card-v3.json", import.meta.url), "utf8"));
  const first = readWorldEntries(raw.data.character_book);
  const second = readWorldEntries(raw.data.character_book);
  assert.deepEqual(first.map(e => e.id), second.map(e => e.id), "相同世界书内容导入后条目 id 应稳定");
});

// 2 & 3. 世界书字段容错
test("bug2：世界书 key 为单个字符串时按一个关键词处理", () => {
  const entries = readWorldEntries({ entries: [{ key: "镇纸", content: "c" }] });
  assert.deepEqual(entries[0].keys, ["镇纸"]);
});

test("bug3：世界书字符串形式的数字字段被正确解析", () => {
  const entries = readWorldEntries({
    entries: [{
      key: ["雨"], content: "c", insertion_order: "42", probability: "30",
      sticky: "3", cooldown: "2", delay: "1", scan_depth: "5",
      extensions: { group_weight: "180", depth: "3" },
    }],
  });
  const e = entries[0];
  assert.equal(e.order, 42);
  assert.equal(e.probability, 30);
  assert.equal(e.sticky, 3);
  assert.equal(e.cooldown, 2);
  assert.equal(e.delay, 1);
  assert.equal(e.scanDepth, 5);
  assert.equal(e.groupWeight, 180);
  assert.equal(e.depth, 3);
});

// 4. 角色卡提示词条目与顺序往返
test("bug4：角色卡导出与导入保留 promptConfig.items 与 promptOrder", async () => {
  const { importCharacterCard } = await import("../src/character-card.ts");
  const card = {
    ...defaultCharacters()[0],
    promptConfig: {
      systemPrompt: "自定义系统词",
      worldInfo: [],
      items: [{ id: "main", identifier: "main", name: "主提示", content: "自定义", enabled: true, order: 1 }],
      promptOrder: { [defaultCharacters()[0].id]: [{ identifier: "main", enabled: true }] },
    },
  };
  const exported = exportCharacterCard(card, defaultPresets()[0]);
  const reimported = await importCharacterCard(new File([JSON.stringify(exported)], "card.json"), defaultPresets()[0]);
  assert.deepEqual(reimported.promptConfig?.items, card.promptConfig.items);
  assert.deepEqual(reimported.promptConfig?.promptOrder, card.promptConfig.promptOrder);
});

// 5. 并发保存不丢新数据
test("bug5：并发两次 save，旧写入后完成也不会覆盖新数据，且 StateSaver 记忆与磁盘一致", async () => {
  const disk = new Map<string, string>();
  let pending = 0;
  const writer: StorageWriter = {
    writeShard: async (path, json) => {
      pending++;
      await new Promise(r => setTimeout(r, pending === 1 ? 60 : 5));
      disk.set(path, json);
      pending--;
      return true;
    },
    deleteShard: async (path) => { disk.delete(path); },
    writeMedia: async () => {},
  };
  const saver = new StateSaver(writer);
  await saver.save(defaultState());

  const s1 = structuredClone(defaultState());
  s1.settings.temperature = 0.11;
  const s2 = structuredClone(defaultState());
  s2.settings.temperature = 0.22;

  await Promise.all([saver.save(s1), saver.save(s2)]);
  assert.equal(JSON.parse(disk.get("meta")!).settings.temperature, 0.22, "最后一次发起的保存必须最终生效");

  // 回到 s1 时（变化了），也必须真正写盘
  await saver.save(s1);
  assert.equal(JSON.parse(disk.get("meta")!).settings.temperature, 0.11);
});

// 6. 脏数据不崩溃
test("bug6：normalizeState 遇到缺 firstMessage 的脏角色数据不会抛异常", () => {
  assert.doesNotThrow(() => normalizeState({
    characters: [{ id: "c1", name: "残缺卡" }],
  }));
  const state = normalizeState({ characters: [{ id: "c1", name: "残缺卡" }] });
  assert.ok(state.sessions.c1);
});

test("bug7：导入比当前数据更少的备份后，被移除角色的分片也必须从磁盘删除，重启不会复活", async () => {
  const files = new Map<string, string>();
  const writer: StorageWriter = {
    writeShard: async (path, json) => { files.set(path, json); return true; },
    deleteShard: async (path) => { files.delete(path); },
    writeMedia: async () => {},
  };
  const saver = new StateSaver(writer);
  const original = defaultState();
  await saver.save(original);

  // 模拟 importStateBackup：导入只有 1 个角色的状态
  const smaller = structuredClone(original);
  const removedId = smaller.characters[1].id;
  smaller.characters = [smaller.characters[0]];
  smaller.sessions = { [smaller.characters[0].id]: smaller.sessions[smaller.characters[0].id] };
  smaller.chatArchives = { [smaller.characters[0].id]: [] };

  await saver.save(smaller); // 不调用 reset() 时的正确行为
  const remaining = [...files.keys()];
  assert.ok(!remaining.some(p => p.includes("characters") && !p.endsWith("index.json") && p !== "characters/index.json" && files.get(p)?.includes(removedId)),
    "被移除角色的卡片分片应已从磁盘删除");
});

test("bug7b：显式 reset() 后保存仍不应遗留上次写过的废弃分片", async () => {
  const files = new Map<string, string>();
  const writer: StorageWriter = {
    writeShard: async (path, json) => { files.set(path, json); return true; },
    deleteShard: async (path) => { files.delete(path); },
    writeMedia: async () => {},
  };
  const saver = new StateSaver(writer);
  const original = defaultState();
  await saver.save(original);

  const smaller = structuredClone(original);
  const removedId = smaller.characters[1].id;
  smaller.characters = [smaller.characters[0]];
  smaller.sessions = { [smaller.characters[0].id]: smaller.sessions[smaller.characters[0].id] };
  smaller.chatArchives = { [smaller.characters[0].id]: [] };

  saver.reset();
  await saver.save(smaller);
  assert.ok(![...files.entries()].some(([, json]) => json.includes(`"id":"${removedId}"`)),
    "reset() 不得让旧分片失去清理依据");
});

test("bug8：导入 ST 预设时 openai_max_tokens 映射为预设 maxTokens", async () => {
  const { importPresetData } = await import("../src/prompt-manager.ts");
  const raw = JSON.parse(readFileSync(new URL("./st-samples/st-preset-openai.json", import.meta.url), "utf8"));
  const { preset } = importPresetData(raw, "ST测试预设.json", "preset-imported");
  assert.equal(preset.maxContextTokens, 32768);
  assert.equal(preset.maxTokens, 1200, "openai_max_tokens 是单次回复最大 token 数，应映射到 maxTokens");
  assert.equal(preset.usePresetSampling, true);
});
