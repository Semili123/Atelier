import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  PALETTE_ACTION_DEFS,
  buildPaletteItems,
  filterPaletteItems,
  movePaletteIndex,
  renderPaletteResultsHtml,
} from "../src/command-palette-model.ts";
import { INSPECTOR_TAB_DEFS } from "../src/inspector-tabs-model.ts";

const sampleItems = buildPaletteItems({
  characters: [
    { id: "c1", name: "郑怡云", description: "温柔的邻家导师" },
    { id: "c2", name: "<img src=x onerror=alert(1)>", description: "恶意标题测试" },
  ],
  sessions: [
    { id: "s1", title: "客厅初遇", subtitle: "晚上，家中客厅" },
  ],
  tabs: INSPECTOR_TAB_DEFS.map(t => ({ id: t.id, label: t.label, short: t.short })),
});

const rustMenuSource = readFileSync(new URL("../src-tauri/src/native_mac.rs", import.meta.url), "utf8");

test("命令面板所有菜单命令在 Rust 原生菜单中真实存在，无死命令", () => {
  assert.ok(PALETTE_ACTION_DEFS.length >= 16);
  for (const def of PALETTE_ACTION_DEFS) {
    assert.ok(def.menuCommand.startsWith("app:"), `${def.menuCommand} 必须是 app: 前缀`);
    assert.ok(rustMenuSource.includes(`"${def.menuCommand}"`), `${def.menuCommand} 未在 native_mac.rs 定义`);
  }
  for (const cmd of ["app:command-palette", "app:toggle-left", "app:open-dice", "app:open-compass"]) {
    assert.ok(rustMenuSource.includes(`"${cmd}"`), `缺少菜单命令 ${cmd}`);
  }
});

test("空查询保持默认优先级顺序并支持条数限制", () => {
  const result = filterPaletteItems("", sampleItems, 5);
  assert.equal(result.length, 5);
  assert.equal(result[0].menuCommand, "app:new-chat");
  assert.ok(result.every(i => i.kind === "action"));
});

test("中文子串搜索直达右栏页签、命令与角色", () => {
  const gallery = filterPaletteItems("画廊", sampleItems);
  assert.ok(gallery.some(i => i.kind === "tab" && i.tabId === "gallery"));
  const cmd = filterPaletteItems("导入", sampleItems);
  assert.equal(cmd[0].menuCommand, "app:import-card");
  const char = filterPaletteItems("郑怡云", sampleItems);
  assert.ok(char.some(i => i.id === "character:c1"));
});

test("多词查询与英文关键词检索（AND 语义）", () => {
  const multi = filterPaletteItems("生成 候选", sampleItems);
  assert.equal(multi[0].menuCommand, "app:gen-candidates");
  const dark = filterPaletteItems("dark", sampleItems);
  assert.ok(dark.some(i => i.menuCommand === "app:toggle-theme"));
  const none = filterPaletteItems("完全不存在的词xyz123 导入", sampleItems);
  assert.equal(none.length, 0);
});

test("上下键选择循环回绕边界", () => {
  assert.equal(movePaletteIndex(0, -1, 10), 9);
  assert.equal(movePaletteIndex(9, 1, 10), 0);
  assert.equal(movePaletteIndex(3, 1, 0), 0);
});

test("结果 HTML 对标题做转义且仅选中项 aria-selected=true", () => {
  const evil = sampleItems.filter(i => i.title.includes("img"));
  const html = renderPaletteResultsHtml(evil, 0);
  assert.ok(!html.includes("<img src=x"));
  assert.ok(html.includes("&lt;img src=x"));
  const oneSelected = renderPaletteResultsHtml(sampleItems.slice(0, 4), 1);
  assert.equal((oneSelected.match(/aria-selected="true"/g) ?? []).length, 1);
  assert.equal((oneSelected.match(/class="palette-item selected"/g) ?? []).length, 1);
  assert.ok(renderPaletteResultsHtml([], 0).includes("未找到匹配"));
});

test("命令面板键盘与输入契约：IME 组词保护、捕获阶段拦截 Esc、仅局部刷新结果", () => {
  const src = readFileSync(new URL("../src/command-palette.ts", import.meta.url), "utf8");
  assert.ok(src.includes("event.isComposing || event.keyCode === 229"));
  assert.ok(src.includes('window.addEventListener("keydown"'));
  assert.ok(src.includes("closeCommandPalette(true);"));
  assert.ok(src.includes('results.innerHTML = renderPaletteResultsHtml('));
  assert.ok(!src.includes("input.value = paletteQuery"), "输入时不得回写 input.value 打断中文 IME");
  const mainSrc = readFileSync(new URL("../src/main.ts", import.meta.url), "utf8");
  assert.ok(mainSrc.includes("${renderCommandPaletteOverlay()}"));
  assert.ok(mainSrc.includes("initCommandPalette();"));
});

test("原生 NSAlert 删除确认与画廊下载原生保存已接入桥接层", () => {
  const bridgeSrc = readFileSync(new URL("../src/native-bridge.ts", import.meta.url), "utf8");
  assert.ok(bridgeSrc.includes('import("@tauri-apps/plugin-dialog")'));
  assert.ok(bridgeSrc.includes('cancelLabel: "取消"'));
  assert.ok(bridgeSrc.includes(`case "msg-delete":\n      void runNativeConfirmedMessageDelete(targetId);`));
  assert.ok(bridgeSrc.includes('dispatchDomAction("confirm-chat-delete");'));
  assert.ok(bridgeSrc.includes(`case "char-delete":\n      void runNativeConfirmedCharacterDelete(targetId);`));
  assert.ok(bridgeSrc.includes('closest<HTMLAnchorElement>("a[download]")'));
  assert.ok(bridgeSrc.includes('"app:command-palette"'));
});
