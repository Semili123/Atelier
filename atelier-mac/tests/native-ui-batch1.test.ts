import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { defaultState } from "../src/state.ts";
import { set, state } from "../src/app-state.ts";
import { renderChat, renderSidebar } from "../src/chat-view.ts";
import { renderInspector } from "../src/inspector-view.ts";
import {
  buildCharacterContextMenu,
  buildMessageContextMenu,
  buildSessionContextMenu,
  parseContextMenuId,
  predefinedEditMenu,
  type MenuItemSpec,
} from "../src/context-menu-model.ts";
import {
  INSPECTOR_TAB_DEFS,
  closeInspectorTabModel,
  openInspectorTabModel,
  visibleInspectorTabs,
} from "../src/inspector-tabs-model.ts";
import { RegionHtmlCache, createFrameCoalescer } from "../src/ui-scheduler.ts";

function resetState() {
  set.state(defaultState());
  set.settingsTab("status");
}

function allCustomIds(specs: MenuItemSpec[]): string[] {
  const ids: string[] = [];
  for (const item of specs) {
    if (item.id) ids.push(item.id);
    if (item.items) ids.push(...allCustomIds(item.items));
  }
  return ids;
}

test("原生编辑右键菜单使用系统 Predefined 项（自带系统本地化与原生剪切粘贴）", () => {
  const menu = predefinedEditMenu();
  const kinds = menu.map(i => i.predefined ?? (i.separator ? "sep" : "other"));
  assert.ok(kinds.includes("copy"));
  assert.ok(kinds.includes("paste"));
  assert.ok(kinds.includes("select-all"));
  assert.ok(menu.every(i => !i.id), "预定义项不得指定自定义 id，避免被前端二次处理");
});

test("消息右键菜单按真实可用能力裁剪，且 id 支持带冒号的消息键", () => {
  const limited = buildMessageContextMenu({ messageId: "msg:1", canRegenerate: false, canSpeak: false, canIllustrate: false });
  const limitedIds = allCustomIds(limited);
  assert.ok(!limitedIds.some(id => id.startsWith("ctx:msg-regenerate:")));
  assert.ok(!limitedIds.some(id => id.startsWith("ctx:msg-tts:")));

  const full = buildMessageContextMenu({ messageId: "msg:abc:def", canRegenerate: true, canSpeak: true, canIllustrate: true });
  const ids = allCustomIds(full);
  assert.equal(new Set(ids).size, ids.length, "菜单 id 不得重复");
  for (const id of ids) assert.ok(id.startsWith("ctx:"));
  const regenerate = parseContextMenuId("ctx:msg-regenerate:msg:abc:def");
  assert.deepEqual(regenerate, { kind: "msg-regenerate", targetId: "msg:abc:def" });
});

test("角色与会话右键菜单区分群聊，非法菜单 id 安全拒绝解析", () => {
  const groupIds = allCustomIds(buildCharacterContextMenu({ id: "g1", isGroup: true }));
  assert.ok(groupIds.every(id => id.startsWith("ctx:group-")));
  const charIds = allCustomIds(buildCharacterContextMenu({ id: "c1" }));
  assert.ok(charIds.some(id => id === "ctx:char-edit:c1"));
  assert.ok(allCustomIds(buildSessionContextMenu("s1")).some(id => id === "ctx:session-jump:s1"));
  for (const bad of ["app:x", "ctx:", "ctx:nocolon", "ctx::target", "random"]) {
    assert.equal(parseContextMenuId(bad), null, `应拒绝非法 id: ${bad}`);
  }
});

test("右栏标签模型：激活页签始终可见、去重打开、关闭回退规则正确", () => {
  assert.deepEqual(visibleInspectorTabs(["status", "library"], "api"), ["status", "library", "api"]);
  assert.deepEqual(openInspectorTabModel(["status", "api"], "status"), ["status", "api"]);
  assert.deepEqual(openInspectorTabModel(["status", "api"], "memory"), ["status", "api", "memory"]);

  const closeActive = closeInspectorTabModel(["status", "api", "story"], "api", "api");
  assert.deepEqual(closeActive.openTabs, ["status", "story"]);
  assert.equal(closeActive.activeTab, "status");

  const closeStatus = closeInspectorTabModel(["status", "story"], "status", "status");
  assert.equal(closeStatus.activeTab, "story");

  const closeInactive = closeInspectorTabModel(["status", "library"], "library", "status");
  assert.deepEqual(closeInactive, { openTabs: ["status"], activeTab: "status" });
  assert.equal(INSPECTOR_TAB_DEFS.length, 14);
});

test("右栏标签栏统一替代药丸网格与双分支导航，面板正文与入口 data-action 保留", () => {
  resetState();
  const html = renderInspector();
  assert.match(html, /class="inspector-tabbar"/);
  assert.match(html, /class="inspector-more"/);
  assert.match(html, /data-action="settings-tab" data-tab="status"/);
  assert.match(html, /data-action="close-inspector-tab" data-tab="status"/);
  assert.doesNotMatch(html, /settings-tabs|reference-tabs/);

  set.settingsTab("play");
  const playHtml = renderInspector();
  assert.match(playHtml, /data-tab="play"/);
  assert.match(playHtml, /inspector-open-tabs/);

  set.settingsTab("appearance");
  assert.match(renderInspector(), /warm-night/);
});

test("输入框按钮统一单色 SVG 图标，不再混用彩色 emoji", () => {
  resetState();
  const html = renderChat();
  for (const emoji of ["⏩", "✍", "🎲", "🧭"]) {
    assert.ok(!html.includes(emoji), `composer 仍含 emoji: ${emoji}`);
  }
  assert.match(html, /data-action="continue-response"[^>]*><svg class="ui-icon"/);
  assert.match(html, /data-action="open-compass"[^>]*><svg class="ui-icon"/);
  assert.match(renderSidebar(), /atelier-brand compact/);
  assert.match(renderSidebar(), /data-action="native-import-card"/);
});

test("流式合帧器：高频 token 合并执行，finish 前 flush 保证终态不丢且只执行一次", () => {
  const queue: Array<{ id: number; run: () => void }> = [];
  const cancelled: number[] = [];
  let seq = 0;
  let calls = 0;
  const coalescer = createFrameCoalescer(
    () => { calls += 1; },
    cb => {
      seq += 1;
      queue.push({ id: seq, run: cb });
      return seq;
    },
    handle => { cancelled.push(handle as number); },
  );

  for (let i = 0; i < 50; i += 1) coalescer.schedule();
  assert.equal(queue.length, 1, "50 个 token 到达只应排队 1 个帧任务");
  assert.equal(calls, 0);
  queue.shift()!.run();
  assert.equal(calls, 1);
  assert.equal(coalescer.pending(), false);

  coalescer.schedule();
  coalescer.schedule();
  coalescer.flush();
  assert.equal(calls, 2, "flush 应立即执行未完成的刷新");
  assert.deepEqual(cancelled, [2], "flush 会取消挂起的旧定时任务");
  coalescer.flush();
  assert.equal(calls, 2, "无待执行任务时重复 flush 是空操作");

  coalescer.schedule();
  coalescer.cancel();
  assert.equal(coalescer.pending(), false);
});

test("分区渲染缓存：仅右栏变化时不触碰中栏消息与左栏 DOM", () => {
  const cache = new RegionHtmlCache();
  const base = { left: "<aside>l</aside>", main: "<main>长对话</main>", right: "<aside>status</aside>", overlays: "", bodyClass: "body" };
  const first = cache.diff(base);
  assert.deepEqual(first, { left: true, main: true, right: true, overlays: true, bodyClass: true });
  assert.deepEqual(cache.diff(base), { left: false, main: false, right: false, overlays: false, bodyClass: false });

  const onlyRight = cache.diff({ ...base, right: "<aside>api 设置表单</aside>" });
  assert.deepEqual(onlyRight, { left: false, main: false, right: true, overlays: false, bodyClass: false });
});

test("架构回归护栏：main.ts 仅在首屏/登录时整体写 innerHTML，下拉增强覆盖输入框模型选择", () => {
  const mainSrc = readFileSync(new URL("../src/main.ts", import.meta.url), "utf8");
  const innerHtmlWrites = mainSrc.match(/root\.innerHTML\s*=/g) ?? [];
  assert.equal(innerHtmlWrites.length, 2, "main.ts 只允许登录态与首次挂载两处整体 innerHTML 写入");

  const uiSrc = readFileSync(new URL("../src/ui.ts", import.meta.url), "utf8");
  assert.ok(uiSrc.includes(".composer select.reader-model"), "enhanceSelects 必须覆盖输入框前台模型选择框");

  const bridgeSrc = readFileSync(new URL("../src/bridge.ts", import.meta.url), "utf8");
  assert.ok(bridgeSrc.includes('from "@tauri-apps/api/core"'), "IPC 必须走官方 @tauri-apps/api/core");
  assert.ok(!bridgeSrc.includes("__TAURI_INTERNALS__.invoke"), "不得再直接调用 __TAURI_INTERNALS__.invoke");
});
