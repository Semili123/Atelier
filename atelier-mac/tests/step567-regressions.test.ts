import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { defaultState, normalizeState } from "../src/state.ts";
import { moveSessionToCharacter, activateSessionById } from "../src/session-ops.ts";
import { splitIntoShards, shardFiles } from "../src/storage.ts";
import { applyRegexChain, fromLegacyTextRule, type StRegexScript } from "../src/regex-engine.ts";
import { promptScripts, displayScripts, computeDisplayText } from "../src/regex-rules.ts";
import { fromStRegexToTextRules, textRulesToStRegex, renderTextRules, type TextRule } from "../src/text-rules.ts";
import { chooseNextSpeaker } from "../src/group-chat.ts";

/** 与 src-tauri/src/storage.rs 的 load_state_at 相同的方式把分片 JSON 合并回 state。 */
function assembleFromShardFiles(files: Record<string, string>): Record<string, unknown> {
  const state: Record<string, unknown> = {};
  for (const key of ["meta", "library"]) Object.assign(state, JSON.parse(files[key]));
  const order: string[] = JSON.parse(files["characters/index"]).order;
  state.characters = order.map(id => JSON.parse(files[`characters/${Array.from(new TextEncoder().encode(id), b => b.toString(16).padStart(2, "0")).join("")}`]));
  const sessions: Record<string, unknown> = {};
  const chatArchives: Record<string, unknown> = {};
  for (const [path, json] of Object.entries(files)) {
    if (!path.startsWith("sessions/")) continue;
    const shard = JSON.parse(json) as { characterId: string; current: unknown; archived: unknown };
    if (shard.current) sessions[shard.characterId] = shard.current;
    chatArchives[shard.characterId] = shard.archived ?? [];
  }
  state.sessions = sessions;
  state.chatArchives = chatArchives;
  return state;
}

function extractBalancedBlock(source: string, startMarker: string): string {
  const start = source.indexOf(startMarker);
  assert.ok(start >= 0, `未找到代码块标记：${startMarker}`);
  const openBrace = source.indexOf("{", start);
  let depth = 0;
  for (let i = openBrace; i < source.length; i++) {
    if (source[i] === "{") depth++;
    else if (source[i] === "}") {
      depth--;
      if (depth === 0) return source.slice(openBrace, i + 1);
    }
  }
  throw new Error("花括号未闭合");
}

test("回归：群聊/跨角色移动/全局搜索跳转/ST 聊天导出事件不得嵌套在正则弹窗条件块内", () => {
  const src = readFileSync(new URL("../src/events.ts", import.meta.url), "utf8");
  const rulesBlock = extractBalancedBlock(src, 'if (rulesOpen && (action?.includes("rule")))');
  for (const forbidden of [
    "open-group-create", "create-group-confirm", "select-group", "group-next-speaker", "group-open-members",
    "group-add-member", "group-remove-member", "group-save-meta", "search-jump", "move-chat", "export-st-chat",
  ]) {
    assert.ok(!rulesBlock.includes(forbidden), `${forbidden} 不应出现在 rulesOpen 条件块内`);
    assert.ok(src.includes(`action === "${forbidden}"`) || src.includes(`action === "${forbidden}" &&`), `缺少 ${forbidden} 顶层事件处理`);
  }
  assert.ok(rulesBlock.includes('"export-st-rules"'), "导出 ST 正则保留在规则块内");
  assert.equal(src.split('el?.id === "group-speaker-select"').length - 1, 1, "group-speaker-select 只注册一次 change 监听");
  assert.ok(src.includes("ruleInput.dataset.ruleToggle") && src.includes("dataset?.ruleCheck"), "规则开关与阶段复选框均有监听");
});

test("回归：群聊定义、activeGroupId、群会话与群归档经分片保存重载后完整恢复", () => {
  const state = defaultState();
  const [a, b, c] = state.characters;
  const group = { id: "group-persist", name: "持久化测试群", memberIds: [a.id, b.id], strategy: "round_robin" as const, createdAt: new Date().toISOString() };
  state.groups = [group];
  state.activeGroupId = group.id;
  state.activeCharacterId = a.id;
  state.sessions[`group:${group.id}`] = {
    id: "gs-cur", ownerId: "local", characterId: a.id, groupId: group.id, presetId: state.activePresetId, modelId: "m", persona: "",
    messages: [{ id: "gm1", role: "assistant" as const, content: "群里的消息", speakerId: b.id, speakerName: b.name, createdAt: "" }],
    createdAt: "", updatedAt: "",
  };
  state.chatArchives[`group:${group.id}`] = [{
    id: "gs-arch", ownerId: "local", characterId: a.id, groupId: group.id, presetId: state.activePresetId, modelId: "m", persona: "",
    messages: [{ id: "ga1", role: "user" as const, content: "归档群消息", createdAt: "" }], createdAt: "", updatedAt: "",
  }];

  const { shards } = splitIntoShards(state);
  const files = shardFiles(shards);
  assert.ok(Object.keys(files).some(p => p.startsWith("sessions/")));

  const restored = normalizeState(assembleFromShardFiles(files));
  assert.equal(restored.groups?.length, 1);
  assert.equal(restored.groups?.[0].name, "持久化测试群");
  assert.equal(restored.activeGroupId, group.id);
  assert.equal(restored.sessions[`group:${group.id}`]?.messages[0].speakerName, b.name);
  assert.equal(restored.chatArchives?.[`group:${group.id}`]?.length, 1);

  const ownerKey = restored.activeGroupId ? `group:${restored.activeGroupId}` : restored.activeCharacterId;
  assert.equal(ownerKey, `group:${group.id}`, "恢复后仍停留在群聊会话");

  restored.chatArchives!["group:deleted-group"] = state.chatArchives[`group:${group.id}`];
  const cleaned = normalizeState(restored);
  assert.equal(cleaned.chatArchives?.["group:deleted-group"], undefined, "已不存在群组的归档被清理");
});

test("回归：moveSessionToCharacter 同步 characterId、清除 groupId、拒绝原地移动并支持群归档激活", () => {
  const state = defaultState();
  const [a, b, c] = state.characters;
  const cur = state.sessions[a.id];
  assert.equal(moveSessionToCharacter(state, cur.id, a.id), false, "移动到当前所属角色且非归档会话时拒绝且无副作用");
  assert.equal(state.sessions[a.id].id, cur.id);

  cur.groupId = "group-x";
  assert.equal(moveSessionToCharacter(state, cur.id, b.id), true);
  assert.equal(state.sessions[b.id].characterId, b.id, "移动后 characterId 指向新角色");
  assert.equal(state.sessions[b.id].groupId, undefined, "移入私聊后清除 groupId");
  assert.equal(state.sessions[a.id].groupId, undefined, "源角色补的新会话不带群标记");

  const group = { id: "group-act", name: "激活测试", memberIds: [a.id, c.id], strategy: "mention" as const, createdAt: "" };
  state.groups = [group];
  const curG = { id: "gcur", ownerId: "l", characterId: a.id, groupId: group.id, presetId: state.activePresetId, modelId: "m", persona: "", messages: [], createdAt: "", updatedAt: "" };
  const archG = { ...structuredClone(curG), id: "garch", messages: [{ id: "am", role: "user" as const, content: "群内历史", createdAt: "" }] };
  state.sessions[`group:${group.id}`] = curG;
  state.chatArchives[`group:${group.id}`] = [archG];
  assert.equal(activateSessionById(state, "garch"), true);
  assert.equal(state.activeGroupId, group.id);
  assert.equal(state.sessions[`group:${group.id}`].id, "garch");
  assert.ok(state.chatArchives[`group:${group.id}`].some(s => s.id === "gcur"));
});

test("回归：chooseNextSpeaker 在点名模式下优先被 @ 成员，无效偏好发言者不报错", () => {
  const state = defaultState();
  const [a, b] = state.characters;
  const members = [a, b];
  const group = { id: "g1", name: "测试", memberIds: [a.id, b.id], strategy: "mention" as const, createdAt: "" };
  const msgs = [{ id: "u1", role: "user" as const, content: `你好 @${b.name}`, createdAt: "" }];
  assert.equal(chooseNextSpeaker(group, msgs, members)?.id, b.id);
  assert.equal(chooseNextSpeaker(group, msgs, members, "not-in-group")?.id, b.id, "无效偏好忽略后仍按点名选择");
});

test("回归：ST 正则四种阶段组合与无损往返均严格对齐 ST 语义", () => {
  const variants: Array<{ label: string; markdownOnly: boolean; promptOnly: boolean; inPrompt: boolean; inDisplay: boolean }> = [
    { label: "普通规则（提示词+显示）", markdownOnly: false, promptOnly: false, inPrompt: true, inDisplay: true },
    { label: "仅显示 markdownOnly", markdownOnly: true, promptOnly: false, inPrompt: false, inDisplay: true },
    { label: "仅提示词 promptOnly", markdownOnly: false, promptOnly: true, inPrompt: true, inDisplay: false },
    { label: "提示词+显示双勾选", markdownOnly: false, promptOnly: false, inPrompt: true, inDisplay: true },
  ];
  for (const v of variants) {
    const raw: StRegexScript = {
      scriptName: v.label, findRegex: "/苹果/g", replaceString: "橘子", placement: [2], disabled: false,
      markdownOnly: v.markdownOnly, promptOnly: v.promptOnly,
    };
    const rules = fromStRegexToTextRules([raw]);
    assert.equal(rules.length, 1);
    const p = promptScripts(rules, {});
    const d = displayScripts(rules, {});
    assert.equal(p.length === 1, v.inPrompt, `${v.label} 提示词端匹配`);
    assert.equal(d.length === 1, v.inDisplay, `${v.label} 显示端匹配`);
    if (v.inPrompt) {
      assert.equal(applyRegexChain(p, "一个苹果", { placement: 2, isPrompt: true }).text, "一个橘子");
    }
    if (v.inDisplay) {
      const msg = { id: "m", role: "assistant", content: "一个苹果" };
      assert.equal(computeDisplayText(msg, [msg], { globalRules: rules, characterName: "卡", userName: "我" }), "一个橘子");
    }
    const out = textRulesToStRegex(rules)[0];
    assert.equal(out.markdownOnly, v.markdownOnly, `${v.label} 导出 markdownOnly 不变`);
    assert.equal(out.promptOnly, v.promptOnly, `${v.label} 导出 promptOnly 不变`);
  }

  // 用户手动把纯显示规则勾上「作用于提示词」：即使 promptOnly=false 也应在显示端生效
  const bothRule: TextRule = { id: "b", name: "b", pattern: "a", flags: "g", replacement: "b", enabled: true, scope: "assistant", promptOnly: true, runOnPrompt: true, runOnDisplay: true };
  assert.equal(promptScripts([bothRule], {}).length, 1);
  assert.equal(displayScripts([bothRule], {}).length, 1);
});

test("回归：非全局正则 flags 留空不被强制加 g；修改 scope 同步更新 placement", () => {
  const raw = [{ scriptName: "只换一次", findRegex: "/猫/", replaceString: "狗", placement: [1], disabled: false, markdownOnly: false, promptOnly: false }];
  const rules = fromStRegexToTextRules(raw);
  assert.equal(rules[0].flags, "");
  assert.equal(textRulesToStRegex(rules)[0].findRegex, "/猫/", "未修改表达式时原样保留 ST findRegex");

  const legacy = fromLegacyTextRule(rules[0]);
  assert.equal(applyRegexChain([legacy], "猫猫猫", { placement: 1, isPrompt: true }).text, "狗猫猫", "非全局只替换第一处");

  rules[0].scope = "assistant";
  assert.deepEqual(textRulesToStRegex(rules)[0].placement, [2], "scope 改为 assistant 后 placement 更新为 [2]");
});

test("规则编辑弹窗渲染提示词/显示勾选框与 ST 导入导出按钮，提示文案与实际行为一致", () => {
  const rules: TextRule[] = [{ id: "r1", name: "测试规则", pattern: "foo", flags: "g", replacement: "bar", enabled: true, scope: "both", runOnPrompt: true, runOnDisplay: true }];
  const html = renderTextRules(rules, "r1", "foo", "bar", (s) => s);
  assert.ok(html.includes('data-rule-check="runOnPrompt" checked'));
  assert.ok(html.includes('data-rule-check="runOnDisplay" checked'));
  assert.ok(html.includes('data-action="export-st-rules"') && html.includes('id="st-regex-import"'));
  assert.ok(html.includes("不会修改存储的消息原文"));
});
