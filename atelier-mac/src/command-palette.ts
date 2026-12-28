import { state } from "./app-state.ts";
import { render } from "./app-render.ts";
import { isTauri } from "./bridge.ts";
import { setInspector } from "./inspector-view.ts";
import { INSPECTOR_TAB_DEFS } from "./inspector-tabs-model.ts";
import { escapeHtml } from "./format.ts";
import { triggerAppMenuAction, importCardNativeOrFallback } from "./native-bridge.ts";
import { dispatchDomAction } from "./dispatch-action.ts";
import {
  buildPaletteItems,
  filterPaletteItems,
  movePaletteIndex,
  renderPaletteResultsHtml,
  type PaletteItem,
} from "./command-palette-model.ts";

let paletteOpen = false;
let paletteQuery = "";
let paletteIndex = 0;
let currentFiltered: PaletteItem[] = [];
let initialized = false;
let previousFocusId = "composer-input";

export function isCommandPaletteOpen(): boolean {
  return paletteOpen;
}

function buildAllItems(): PaletteItem[] {
  const sessions: Array<{ id: string; title: string; subtitle: string; ts: number }> = [];
  const seen = new Set<string>();
  const pushSession = (s: { id?: string; title?: string; createdAt?: number | string; updatedAt?: number | string; messages?: Array<{ content: string }> }) => {
    if (!s?.id || seen.has(s.id)) return;
    seen.add(s.id);
    const ts = s.updatedAt ? new Date(s.updatedAt).getTime() || 0 : s.createdAt ? new Date(s.createdAt).getTime() || 0 : 0;
    const last = s.messages?.at(-1)?.content ?? "";
    sessions.push({
      id: s.id,
      title: s.title || (s.createdAt ? `${new Date(s.createdAt).toLocaleDateString("zh-CN")} 开局` : "未命名会话"),
      subtitle: last.replace(/\s+/g, " ").trim().slice(0, 64) || "空对话",
      ts,
    });
  };
  for (const s of Object.values(state.sessions ?? {})) pushSession(s);
  for (const list of Object.values(state.chatArchives ?? {})) {
    if (Array.isArray(list)) for (const s of list) pushSession(s);
  }
  sessions.sort((a, b) => b.ts - a.ts);

  return buildPaletteItems({
    characters: state.characters.map(c => ({ id: c.id, name: c.name, description: c.description })),
    sessions: sessions.map(({ id, title, subtitle }) => ({ id, title, subtitle })),
    tabs: INSPECTOR_TAB_DEFS.map(t => ({ id: t.id, label: t.label, short: t.short })),
  });
}

function refreshPaletteDom(): void {
  if (!paletteOpen) return;
  const all = buildAllItems();
  currentFiltered = filterPaletteItems(paletteQuery, all, 40);
  if (paletteIndex >= currentFiltered.length) paletteIndex = Math.max(0, currentFiltered.length - 1);
  const results = document.querySelector<HTMLElement>(".palette-results");
  if (results) results.innerHTML = renderPaletteResultsHtml(currentFiltered, paletteIndex);
  const input = document.getElementById("palette-input") as HTMLInputElement | null;
  input?.setAttribute("aria-activedescendant", currentFiltered.length ? `palette-opt-${paletteIndex}` : "");
  const selectedEl = results?.querySelector<HTMLElement>(`[data-palette-idx="${paletteIndex}"]`);
  selectedEl?.scrollIntoView({ block: "nearest" });
}

export function openCommandPalette(initialQuery = ""): void {
  if (!paletteOpen) {
    const active = document.activeElement as HTMLElement | null;
    if (active?.id) previousFocusId = active.id;
  }
  paletteOpen = true;
  paletteQuery = initialQuery;
  paletteIndex = 0;
  render();
  const input = document.getElementById("palette-input") as HTMLInputElement | null;
  if (input) {
    input.focus({ preventScroll: true });
    input.select();
  }
  refreshPaletteDom();
}

export function closeCommandPalette(restoreFocus = true): void {
  if (!paletteOpen) return;
  paletteOpen = false;
  paletteQuery = "";
  paletteIndex = 0;
  currentFiltered = [];
  render();
  if (restoreFocus) {
    const target = document.getElementById(previousFocusId) ?? document.getElementById("composer-input");
    target?.focus({ preventScroll: true });
  }
}

export function toggleCommandPalette(): void {
  if (paletteOpen) closeCommandPalette();
  else openCommandPalette();
}

export function executePaletteItem(item: PaletteItem): void {
  closeCommandPalette(false);
  if (item.kind === "action" && item.menuCommand) {
    if (item.menuCommand === "app:import-card") {
      importCardNativeOrFallback();
    } else {
      triggerAppMenuAction(item.menuCommand);
    }
    return;
  }
  if (item.kind === "tab" && item.tabId) {
    setInspector(true, item.tabId as Parameters<typeof setInspector>[1]);
    return;
  }
  if (item.kind === "character") {
    const id = item.id.slice("character:".length);
    dispatchDomAction("select-character", { id });
    return;
  }
  if (item.kind === "session") {
    const sid = item.id.slice("session:".length);
    dispatchDomAction("search-jump", { sid });
  }
}

export function renderCommandPaletteOverlay(): string {
  if (!paletteOpen) return "";
  const all = buildAllItems();
  currentFiltered = filterPaletteItems(paletteQuery, all, 40);
  if (paletteIndex >= currentFiltered.length) paletteIndex = Math.max(0, currentFiltered.length - 1);
  return `<div class="palette-backdrop" data-palette-backdrop>
    <section class="cmd-palette" role="dialog" aria-modal="true" aria-label="命令面板">
      <div class="palette-input-row">
        <svg class="ui-icon palette-magnifier" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.5"/><path d="m15.5 15.5 4.5 4.5"/></svg>
        <input id="palette-input" type="text" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false"
          placeholder="搜索命令、右栏面板、人物卡或历史会话…" value="${escapeHtml(paletteQuery)}"
          role="combobox" aria-expanded="true" aria-controls="palette-results" aria-autocomplete="list">
        <kbd class="palette-esc">esc</kbd>
      </div>
      <div class="palette-results" id="palette-results" role="listbox" aria-label="命令结果">${renderPaletteResultsHtml(currentFiltered, paletteIndex)}</div>
      <div class="palette-footer">
        <span><kbd>↑</kbd><kbd>↓</kbd> 选择</span>
        <span><kbd>↵</kbd> 执行</span>
        <span class="palette-footer-right">支持中英文与关键词模糊搜索</span>
      </div>
    </section>
  </div>`;
}

export function initCommandPalette(): void {
  if (initialized || typeof document === "undefined") return;
  initialized = true;

  // 键盘监听挂在 window 捕获阶段：优先于 events.ts 的 document 冒泡处理（Esc 只关面板、不误关下层弹窗）
  window.addEventListener("keydown", (event) => {
    if (!paletteOpen) {
      // 非 Tauri 浏览器开发模式下提供 ⌘K 兜底；Tauri 中由原生 NSMenu 加速键触发
      if (!isTauri() && (event.metaKey || event.ctrlKey) && !event.altKey && !event.shiftKey && event.key.toLowerCase() === "k") {
        event.preventDefault();
        event.stopPropagation();
        openCommandPalette();
      }
      return;
    }
    if (event.isComposing || event.keyCode === 229) return; // 中文输入法候选窗期间不拦截 Enter/Esc/方向键
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      event.stopPropagation();
      paletteIndex = movePaletteIndex(paletteIndex, event.key === "ArrowDown" ? 1 : -1, currentFiltered.length);
      refreshPaletteDom();
    } else if (event.key === "Enter") {
      event.preventDefault();
      event.stopPropagation();
      const selected = currentFiltered[paletteIndex];
      if (selected) executePaletteItem(selected);
    } else if (event.key === "Escape") {
      event.preventDefault();
      event.stopPropagation();
      closeCommandPalette(true);
    } else if (event.key === "Tab") {
      // 模态焦点圈定在输入框内
      event.preventDefault();
      event.stopPropagation();
      document.getElementById("palette-input")?.focus({ preventScroll: true });
    }
  }, true);

  // 输入事件仅更新结果列表 innerHTML，绝不重建 <input>，保证中文拼音 IME 组词连续与光标位置稳定
  document.addEventListener("input", (event) => {
    if (!paletteOpen) return;
    const input = event.target as HTMLInputElement | null;
    if (input?.id !== "palette-input") return;
    paletteQuery = input.value;
    paletteIndex = 0;
    refreshPaletteDom();
  }, true);

  document.addEventListener("click", (event) => {
    if (!paletteOpen) return;
    const target = event.target as HTMLElement | null;
    if (!target) return;
    const row = target.closest<HTMLElement>("[data-palette-idx]");
    if (row) {
      event.preventDefault();
      event.stopPropagation();
      const idx = Number(row.dataset.paletteIdx);
      const item = Number.isInteger(idx) ? currentFiltered[idx] : undefined;
      if (item) executePaletteItem(item);
      return;
    }
    if (target.closest("[data-palette-backdrop]") && !target.closest(".cmd-palette")) {
      event.preventDefault();
      event.stopPropagation();
      closeCommandPalette(true);
    }
  }, true);
}
