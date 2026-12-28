import test from "node:test";
import assert from "node:assert/strict";
import { defaultState } from "../src/state.ts";
import { set, state } from "../src/app-state.ts";
import { renderChat, renderSidebar } from "../src/chat-view.ts";
import { renderInspector } from "../src/inspector-view.ts";
import { workspace } from "../src/workspace.ts";

function reset() {
  set.state(defaultState());
  set.convQuery("");
  set.settingsTab("status");
  workspace.sidebar = "history";
  workspace.gallery = false;
  workspace.expanded.clear();
  return state.sessions[state.activeCharacterId];
}

test("游玩历史：可折叠的归档、搜索摘要和正文不会混在一起", () => {
  const session = reset();
  const id = state.activeCharacterId;
  const archived = structuredClone(session);
  archived.id = 'archive-1';
  archived.title = '旧档 <雨夜>';
  archived.messages[0].content = '来信 <redact>不公开的署名</redact>';
  state.chatArchives = { [id]: [archived] };
  const html = renderSidebar();
  assert.match(html, /旧档 &lt;雨夜&gt;/);
  assert.match(html, /来信 ▰▰▰/);
  assert.doesNotMatch(html, /不公开的署名/);
  workspace.expanded.set(id, false);
  assert.doesNotMatch(renderSidebar(), /archive-1/);
  set.convQuery('来信');
  assert.match(renderSidebar(), /search-hit/);
  assert.doesNotMatch(renderSidebar(), /不公开的署名/);
});

test("画廊保留同一份对话与草稿，隐藏的输入框不可交互", () => {
  const session = reset();
  set.draft("等一下 <草稿>");
  workspace.gallery = true;
  const html = renderChat();
  assert.ok(html.includes(`data-session="${session.id}"`));
  assert.match(html, /class="reader-dialogue" inert/);
  assert.match(html, /class="reader-gallery"/);
  workspace.gallery = false;
  assert.match(renderChat(), /等一下 &lt;草稿&gt;/);
  assert.doesNotMatch(renderChat(), /class="reader-gallery"/);
});

test("状态栏以真实档案开局，独立于卡库和外观设置", () => {
  const session = reset();
  assert.match(renderInspector(), /剧情状态 · 未初始化/);
  assert.doesNotMatch(renderInspector(), /settings-tabs|mvu-time-head/);
  session.play = { mvuEnabled: true };
  session.mvu = { statData: { 时间: '午后', 场景: { 地点: '修复室' } }, receipts: [], initializedAt: session.createdAt, updatedAt: session.createdAt };
  assert.match(renderInspector(), /修复室/);
  assert.match(renderInspector(), /TIME<\/small> 午后/);
  assert.doesNotMatch(renderInspector(), /状态概览/);
  set.settingsTab('library');
  assert.match(renderInspector(), /library-edit/);
  set.settingsTab('appearance');
  assert.match(renderInspector(), /warm-night/);
});
