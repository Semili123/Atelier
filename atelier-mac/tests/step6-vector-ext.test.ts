import assert from "node:assert/strict";
import { test } from "node:test";
import { localEmbedText, cosineSimilarity } from "../src/local-embed.ts";
import { resolveWorldInfo } from "../../atelier-core/src/world-info.ts";
import { computeVectorScores, mergeVectorScores } from "../src/vector-world.ts";
import { fromStRegexToTextRules, textRulesToStRegex } from "../src/text-rules.ts";
import { sanitizeSandboxResult } from "../src/extension-sandbox.ts";
import { defaultCharacters } from "../src/state.ts";

const card = defaultCharacters()[0];

test("本地内置向量：确定性、归一化、相同文本余弦接近 1，不同主题余弦更低", () => {
  const a1 = localEmbedText("角色喜欢喝红茶，住在书店二楼");
  const a2 = localEmbedText("角色喜欢喝红茶，住在书店二楼");
  const b = localEmbedText("航空母舰的雷达系统与导弹发射装置");
  assert.deepEqual(a1, a2, "同文本向量完全确定");
  assert.ok(Math.abs(cosineSimilarity(a1, a2) - 1) < 1e-6, "同一文本余弦相似度为 1");
  const c = localEmbedText("她喜欢红茶和书店");
  assert.ok(cosineSimilarity(a1, c) > cosineSimilarity(a1, b), "相似文本余弦高于无关文本");
});

test("世界书 scanDepth 默认对齐 ST=2（未显式设置时只扫最近 2 条消息）", () => {
  const e = { id: "w1", keys: ["古堡"], content: "古堡在山顶", order: 1, enabled: true };
  const msgs = [
    { id: "m1", role: "user", content: "古堡很壮观", createdAt: "" },
    { id: "m2", role: "assistant", content: "是的", createdAt: "" },
    { id: "m3", role: "user", content: "今天吃什么", createdAt: "" },
    { id: "m4", role: "assistant", content: "吃鱼", createdAt: "" },
  ];
  assert.equal(resolveWorldInfo([e], card, msgs, "", 4000).selected.length, 0, "关键词在倒数第 4 条，超出默认扫描深度 2");
  assert.equal(resolveWorldInfo([{ ...e, scanDepth: 10 }], card, msgs, "", 4000).selected.length, 1, "显式指定 scanDepth=10 时可以扫到");
});

test("vectorized 条目：当向量分数超过阈值时即使没有关键词命中也召回", () => {
  const e = { id: "v1", keys: ["不相关关键词"], content: "她喜欢甜食和奶油蛋糕", order: 1, enabled: true, vectorized: true };
  const msgs = [{ id: "m1", role: "user", content: "给我讲讲她爱吃什么", createdAt: "" }];
  const low = resolveWorldInfo([e], card, msgs, "", 4000, "m", undefined, { vectorScores: { v1: 0.05 } });
  assert.equal(low.selected.length, 0, "向量分数低于阈值不召回");
  const high = resolveWorldInfo([e], card, msgs, "", 4000, "m", undefined, { vectorScores: { v1: 0.72 } });
  assert.equal(high.selected.length, 1, "向量分数高时触发 vectorized 条目");
});

test("computeVectorScores 计算 query 与向量世界书条目的余弦得分并返回高于阈值的映射", () => {
  const entries = [
    { id: "e1", keys: ["x"], content: "红茶 茶叶 茶具 泡茶", order: 1, enabled: true, vectorized: true },
    { id: "e2", keys: ["y"], content: "火箭推进燃料 发动机喷嘴", order: 2, enabled: true, vectorized: true },
    { id: "e3", keys: ["z"], content: "未开启向量", order: 3, enabled: true, vectorized: false },
  ];
  const scores = computeVectorScores(entries, "红茶泡茶的味道");
  assert.ok(scores["e1"] !== undefined && scores["e1"] > 0.1, "相关条目获得分数");
  assert.equal(scores["e3"], undefined, "未开启 vectorized 的条目不参与");
  assert.equal(scores["e2"], undefined, "无关条目低于阈值被过滤");
  const merged = mergeVectorScores({ v1: 0.5 }, { v2: 0.8 });
  assert.deepEqual(merged, { v1: 0.5, v2: 0.8 });
});

test("正则导入导出：ST regex_scripts JSON 转全局 TextRule 且可导出回 ST 字段", () => {
  const stScripts = [
    { scriptName: "隐藏思考", findRegex: "/<think>[\\s\\S]*?<\\/think>/g", replaceString: "", placement: [2], disabled: false, promptOnly: true, markdownOnly: false },
    { scriptName: "用户称呼替换", findRegex: "亲爱的", replaceString: "主人", placement: [1], disabled: true },
  ];
  const rules = fromStRegexToTextRules(stScripts);
  assert.equal(rules.length, 2);
  assert.equal(rules[0].scope, "assistant");
  assert.equal(rules[0].promptOnly, true);
  assert.equal(rules[0].runOnDisplay, false, "promptOnly 且非 markdownOnly 的规则不作用于显示");
  assert.equal(rules[0].enabled, true);
  assert.equal(rules[1].enabled, false);
  assert.equal(rules[1].scope, "user");
  assert.equal(rules[1].flags, "", "裸字符串不带 g 时保持非全局");

  const round = textRulesToStRegex(rules);
  assert.equal(round.length, 2);
  assert.equal(round[0].scriptName, rules[0].name);
  assert.equal(round[0].findRegex, "/<think>[\\s\\S]*?<\\/think>/g");
  assert.deepEqual(round[0].placement, [2]);
});

test("扩展 API 权限过滤：未授予 messages/world 权限时返回的改写被拦截", () => {
  const rawResult = {
    text: "修改后的文本",
    messages: [{ role: "assistant", content: "被脚本替换的回复" }],
    worldEntries: [{ id: "w1", content: "被篡改的世界书", order: 999, enabled: true }],
  };
  const noPerm = sanitizeSandboxResult(rawResult, ["text"], "原文");
  assert.equal(noPerm.text, "修改后的文本");
  assert.equal(noPerm.messages, undefined, "无 messages 权限不采纳消息改写");
  assert.equal(noPerm.worldEntries, undefined, "无 world 权限不采纳世界书改写");

  const full = sanitizeSandboxResult(rawResult, ["text", "messages", "world"], "原文");
  assert.equal(full.messages?.length, 1);
  assert.equal(full.worldEntries?.length, 1);

  const errorResult = sanitizeSandboxResult(undefined, ["text"], "原文");
  assert.equal(errorResult.text, "原文");
});
