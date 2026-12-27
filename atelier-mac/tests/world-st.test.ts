import assert from "node:assert/strict";
import { test } from "node:test";
import { worldInfoMatches } from "../../atelier-core/src/world-info.ts";
import { assemblePrompt } from "../../atelier-core/src/prompt.ts";
import { parseSillyPreset } from "../../atelier-core/src/prompt-presets.ts";
import { defaultCharacters, defaultPresets } from "../src/state.ts";

const card = defaultCharacters()[0];
const msgs = (text: string) => [{ id: "m1", role: "user", content: text, createdAt: "" }];

test("ST wholeWord：使用 (?:^|\\W) 边界，中文汉字算非词字符因此中文里可以命中", () => {
  const e = { id: "w", keys: ["书房"], content: "c", order: 1, enabled: true, wholeWord: true };
  assert.equal(worldInfoMatches(e, card, msgs("书房里的书架"), ""), true);
  assert.equal(worldInfoMatches(e, card, msgs("XX书房YY"), ""), false, "英文字母属于 \\w，紧邻英文时无边界");
  assert.equal(worldInfoMatches(e, card, msgs("（书房）"), ""), true, "标点属于 \\W，构成边界");
});

test("ST wholeWord：多词关键词退化为普通子串匹配；英文单词仍要求整词边界", () => {
  const multi = { id: "w", keys: ["my key"], content: "c", order: 1, enabled: true, wholeWord: true };
  assert.equal(worldInfoMatches(multi, card, msgs("this my keyx here"), ""), true, "多词关键词按子串匹配");
  const single = { id: "w2", keys: ["cat"], content: "c", order: 1, enabled: true, wholeWord: true };
  assert.equal(worldInfoMatches(single, card, msgs("concatenate"), ""), false);
  assert.equal(worldInfoMatches(single, card, msgs("a cat, here"), ""), true);
});

test("正则关键词不受 wholeWord 限制", () => {
  const e = { id: "w", keys: ["/cat/"], content: "c", order: 1, enabled: true, wholeWord: true };
  assert.equal(worldInfoMatches(e, card, msgs("concatenate"), ""), true);
});

test("深度注入：同 depth 同 injectionOrder 同 role 合并为一条，按 injectionOrder 从大到小排列", () => {
  const preset = {
    ...defaultPresets()[0],
    items: [
      { id: "main", identifier: "main", name: "main", content: "SYS", enabled: true, order: 1, kind: "static" as const },
      { id: "chatHistory", identifier: "chatHistory", name: "history", content: "", enabled: true, order: 2, kind: "history" as const, marker: true },
      { id: "i1", identifier: "i1", name: "I1", content: "A1", enabled: true, order: 3, role: "system" as const, position: "depth" as const, depth: 2, injectionOrder: 100 },
      { id: "i2", identifier: "i2", name: "I2", content: "A2", enabled: true, order: 4, role: "system" as const, position: "depth" as const, depth: 2, injectionOrder: 100 },
      { id: "i3", identifier: "i3", name: "I3", content: "B3", enabled: true, order: 5, role: "system" as const, position: "depth" as const, depth: 2, injectionOrder: 200 },
    ],
  };
  const out = assemblePrompt({
    card: { ...card, promptConfig: undefined }, preset,
    model: { id: "gpt-4o-mini", contextWindow: 16384 },
    messages: [1, 2, 3, 4].map(n => ({ id: `m${n}`, role: "user", content: `H${n}`, createdAt: "" })),
  });
  const texts = out.messages.map(m => m.content);
  // injectionOrder=200 的 B3 排在 100 组（合并后的 A1\nA2）之前，均在 depth=2 位置（H3、H4 之前）
  const bIdx = texts.findIndex(t => t.includes("B3"));
  const aIdx = texts.findIndex(t => t.includes("A1"));
  assert.ok(bIdx >= 0 && aIdx >= 0);
  assert.ok(bIdx < aIdx, `injectionOrder=200 应排在 100 之前：${JSON.stringify(texts)}`);
  assert.equal(texts[aIdx], "A1\nA2", "同 depth 同 injectionOrder 同 role 合并成一条消息");
  assert.equal(texts[bIdx + 1], "A1\nA2");
  assert.ok(texts.indexOf("H3") > aIdx, "depth=2 之后剩 H3、H4 两条历史");
});

test("老式顶层预设（无 prompts 数组，但有 main/jailbreak/nsfw 字段）可正常导入", () => {
  const parsed = parseSillyPreset({ name: "老式预设", main: "MAIN_TEXT", jailbreak: "JB_TEXT", nsfw: "NSFW_TEXT" });
  assert.ok(parsed.items.some(i => i.identifier === "main" && i.content === "MAIN_TEXT"));
  assert.ok(parsed.items.some(i => i.identifier === "jailbreak" && i.content === "JB_TEXT"));
  const { card: c } = { card };
  const out = assemblePrompt({
    card: c, preset: { ...defaultPresets()[0], items: parsed.items, promptOrder: parsed.promptOrder },
    model: { id: "gpt-4o-mini", contextWindow: 16384 },
    messages: [{ id: "m1", role: "user", content: "HI", createdAt: "" }],
  });
  const joined = out.messages.map(m => m.content).join("\n");
  assert.ok(joined.includes("MAIN_TEXT") && joined.includes("JB_TEXT"));
  assert.ok(joined.includes("HI"));
});

test("预设正则脚本随 sourceSettings 保留并可导出回 ST", () => {
  const scripts = [{ scriptName: "s", findRegex: "/x/g", replaceString: "y", placement: [2] }];
  const parsed = parseSillyPreset({ name: "p", prompts: [{ identifier: "main", content: "m" }], extensions: { regex_scripts: scripts } });
  assert.deepEqual((parsed.sourceSettings.extensions as any).regex_scripts, scripts);
});
