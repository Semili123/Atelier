import assert from "node:assert/strict";
import { test } from "node:test";
import { importCharacterCard, exportCharacterCard } from "../src/character-card.ts";
import { assemblePrompt } from "../../atelier-core/src/prompt.ts";
import { computeDisplayText } from "../src/regex-rules.ts";
import { applyRegexChain } from "../src/regex-engine.ts";
import { promptScripts } from "../src/regex-rules.ts";
import { defaultPresets } from "../src/state.ts";

const SAMPLE_CARD = {
  spec: "chara_card_v3",
  spec_version: "3.0",
  data: {
    name: "测试角色",
    description: "住在书店的少女。",
    personality: "温柔",
    scenario: "午后书店",
    first_mes: "欢迎光临。<StatusPlaceHolderImpl/>",
    post_history_instructions: "回复保持简洁。",
    mes_example: "<START>\n{{user}}：有新书吗？\n{{char}}：这边请。",
    extensions: {
      depth_prompt: { prompt: "【{{char}}深层规则】保持书店背景一致。", depth: 3, role: "system" },
      regex_scripts: [
        { scriptName: "对AI隐藏占位", findRegex: "<StatusPlaceHolderImpl/>", replaceString: "", placement: [2], promptOnly: true, markdownOnly: false, disabled: false },
        { scriptName: "去除变量更新", findRegex: "/<UpdateVariable>[\\s\\S]*?<\\/UpdateVariable>/g", replaceString: "", placement: [2], promptOnly: false, markdownOnly: true, disabled: false },
      ],
      world: "测试共享世界书",
    },
  },
};

test("端到端：导入复杂 V3 卡后 PHI、depth_prompt 生效，正则分别作用于模型输入与显示输出", async () => {
  const card = await importCharacterCard(new File([JSON.stringify(SAMPLE_CARD)], "card.json"), defaultPresets()[0]);
  const preset = { ...defaultPresets()[0], worldInfo: card.promptConfig?.worldInfo ?? [] };

  // 1. 组装消息（对历史消息应用角色/预设 prompt 正则）
  const rawHistory = [
    { id: "m1", role: "assistant", content: card.firstMessage, createdAt: "" },
    { id: "m2", role: "user", content: "推荐一本书", createdAt: "" },
    { id: "m3", role: "assistant", content: "这本不错<UpdateVariable>{\"hp\":1}</UpdateVariable><StatusPlaceHolderImpl/>", createdAt: "" },
  ];
  const scripts = promptScripts([], { cardExtensions: card.extensions as Record<string, unknown> });
  const filteredHistory = rawHistory.map((m, i) => ({
    ...m,
    content: applyRegexChain(scripts, m.content, {
      placement: m.role === "user" ? 1 : 2, isPrompt: true, isMarkdown: false, depth: rawHistory.length - 1 - i,
      expandMacro: s => s,
    }).text,
  }));
  const out = assemblePrompt({
    card, preset,
    model: { id: "gpt-4o-mini", contextWindow: 16384 },
    messages: filteredHistory,
  });
  const promptText = out.messages.map(m => m.content).join("\n");

  assert.ok(promptText.includes("保持书店背景一致"), "depth_prompt 已注入");
  assert.ok(promptText.includes("回复保持简洁。"), "PHI 已注入");
  assert.ok(!promptText.includes("<StatusPlaceHolderImpl/>"), "promptOnly 正则在模型输入中隐藏了状态栏占位符");
  assert.ok(promptText.includes("【测试角色深层规则】"), "depth_prompt 宏已展开角色名");

  // 2. 显示端正则（markdownOnly）清理显示文本中的 <UpdateVariable>，但保留 promptOnly 不影响的部分
  const shown = computeDisplayText(rawHistory[2], rawHistory, {
    cardExtensions: card.extensions as Record<string, unknown>,
    globalRules: [], characterName: card.name, userName: "用户",
  });
  assert.ok(!shown.includes("<UpdateVariable>"), "显示端正则已删除 <UpdateVariable> 块");
  assert.ok(shown.includes("这本不错"), "剧情正文完整保留");

  // 3. 再导出角色卡：正则脚本、depth_prompt、PHI、mes_example 结构全部无损
  const exported = exportCharacterCard(card, preset) as any;
  assert.equal(exported.data.extensions.regex_scripts.length, 2);
  assert.equal(exported.data.extensions.depth_prompt.prompt, "【{{char}}深层规则】保持书店背景一致。");
  assert.equal(exported.data.post_history_instructions, "回复保持简洁。");
  assert.equal(exported.data.mes_example, SAMPLE_CARD.data.mes_example);
  assert.equal(exported.data.extensions.world, "测试共享世界书");
});
