import assert from "node:assert/strict";
import { test } from "node:test";
import { promptScripts, collectScopedScripts, computeDisplayText } from "../src/regex-rules.ts";

const cardRegex = {
  id: "c1", scriptName: "卡片规则", findRegex: "/<Status>(.*?)<\\/Status>/gs", replaceString: "", trimStrings: [],
  placement: [2], disabled: false, markdownOnly: false, promptOnly: true, runOnEdit: true, substituteRegex: 0, minDepth: null, maxDepth: null,
};
const presetRegex = {
  id: "p1", scriptName: "预设规则", findRegex: "/\\{\\{hidden\\}\\}/g", replaceString: "OK", trimStrings: [],
  placement: [1, 2], disabled: false, markdownOnly: false, promptOnly: false, runOnEdit: true, substituteRegex: 0, minDepth: null, maxDepth: null,
};

test("collectScopedScripts 按角色卡 → 预设正则顺序收集并解析 ST 字段", () => {
  const scripts = collectScopedScripts({ cardExtensions: { regex_scripts: [cardRegex] }, presetExtensions: { regex_scripts: [presetRegex] } });
  assert.equal(scripts.length, 2);
  assert.equal(scripts[0].scriptName, "卡片规则");
  assert.equal(scripts[1].scriptName, "预设规则");
});

test("角色卡自带 promptOnly 正则：从提示词隐藏状态块但保留在显示端（由显示规则处理）", () => {
  const globalRules = [
    { id: "g1", name: "全局显示规则", pattern: "\\{\\{hidden\\}\\}", flags: "g", replacement: "DISPLAY_OK", enabled: true, scope: "assistant" as const, runOnDisplay: true },
  ];
  const scripts = promptScripts(globalRules, { cardExtensions: { regex_scripts: [cardRegex] }, presetExtensions: { regex_scripts: [presetRegex] } });
  // 全局非 promptOnly 规则不进提示词脚本；角色 promptOnly 与预设规则进入
  assert.equal(scripts.length, 2);
  const message = { id: "m1", role: "assistant", content: "正文{{hidden}}<Status>隐藏数据</Status>" };
  const display = computeDisplayText(message, [message], {
    cardExtensions: { regex_scripts: [cardRegex] },
    presetExtensions: { regex_scripts: [presetRegex] },
    globalRules, characterName: "林", userName: "阿宁",
  });
  assert.ok(display.includes("DISPLAY_OK"), "全局显示规则替换占位符");
  assert.ok(display.includes("<Status>隐藏数据</Status>"), "promptOnly 卡片正则不在显示端执行");
});
