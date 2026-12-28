/**
 * 原生增强桥接层（方案 A 主体内选择性吸收方案 B 真原生组件的统一适配口）。
 * - 原生 NSMenu 菜单栏与右键上下文菜单（失败时回退既有 DOM 行为）
 * - 原生 NSOpenPanel 角色卡导入 / 原生消息面板
 * - 原生 NSVisualEffectView 窗口材质
 * 后续若把某个面板或工具栏替换为 SwiftUI/AppKit 原生视图，可继续扩展此层的 Native Slot 接口，而不改动 atelier-core。
 */
import { state, set, settingsTab, scheduleSave, draft } from "./app-state.ts";
import { render, showToast } from "./app-render.ts";
import { invokeCommand, isTauri, createBackup } from "./bridge.ts";
import { openCharacterEditor, importCardFile } from "./character-editor.ts";
import { setInspector, applyTheme } from "./inspector-view.ts";
import {
  buildCharacterContextMenu,
  buildMessageContextMenu,
  buildSessionContextMenu,
  parseContextMenuId,
  predefinedEditMenu,
  type MenuItemSpec,
} from "./context-menu-model.ts";

let initialized = false;
let nativeAvailable = false;

export function nativeContextMenusActive(): boolean {
  return nativeAvailable;
}

async function popupNativeMenu(items: MenuItemSpec[], x: number, y: number): Promise<boolean> {
  if (!isTauri()) return false;
  try {
    await invokeCommand("show_native_menu", { items, x, y });
    return true;
  } catch (error) {
    console.warn("[native] popup menu failed", error);
    return false;
  }
}

export async function setNativeWindowMaterial(material: string | null): Promise<void> {
  if (!isTauri()) return;
  try {
    await invokeCommand("set_window_vibrancy", { material });
  } catch (error) {
    console.warn("[native] set vibrancy failed", error);
  }
}

/** 原生 NSOpenPanel 导入角色卡：返回 "handled" 表示已接管（含用户取消），"unsupported" 时调用方回退 <input type=file>。 */
export async function importCardViaNativeDialog(): Promise<"handled" | "unsupported"> {
  if (!isTauri()) return "unsupported";
  try {
    const { open } = await import("@tauri-apps/plugin-dialog");
    const selected = await open({
      title: "导入角色卡",
      multiple: false,
      directory: false,
      filters: [
        { name: "角色卡文件", extensions: ["json", "png", "charx"] },
        { name: "JSON 角色卡", extensions: ["json"] },
        { name: "SillyTavern PNG 角色卡", extensions: ["png"] },
        { name: "CharX 角色包", extensions: ["charx"] },
      ],
    });
    if (!selected || typeof selected !== "string") return "handled";
    const raw = await invokeCommand<Uint8Array | ArrayBuffer>("read_import_file", { path: selected });
    const bytes = raw instanceof Uint8Array ? raw : new Uint8Array(raw as ArrayBuffer);
    const fileName = selected.split("/").pop() || "character.json";
    const lower = fileName.toLowerCase();
    const mime = lower.endsWith(".png") ? "image/png" : lower.endsWith(".charx") ? "application/zip" : "application/json";
    const file = new File([bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer], fileName, { type: mime });
    await importCardFile(file);
    return "handled";
  } catch (error) {
    showToast(error instanceof Error ? `导入失败：${error.message}` : "导入失败");
    return "handled";
  }
}

export function importCardNativeOrFallback(): void {
  void importCardViaNativeDialog().then(result => {
    if (result === "unsupported") {
      document.getElementById("character-import-file")?.click();
    }
  });
}

/** 点击界面中真实存在的动作按钮，完整复用 events.ts 已验证的事件分发逻辑。 */
function clickDataAction(action: string, id?: string): boolean {
  if (typeof document === "undefined") return false;
  const buttons = Array.from(document.querySelectorAll<HTMLElement>(`[data-action="${action}"]`));
  const target = buttons.find(el => (id === undefined || el.dataset.id === id) && !(el as HTMLButtonElement).disabled);
  if (!target) return false;
  target.click();
  return true;
}

function exportActiveCharacter(): void {
  const charId = state.activeCharacterId;
  if (!charId) {
    showToast("请先选择一张角色卡再导出");
    return;
  }
  // 通过编辑器导出链路最稳妥（含世界书合并与 PNG 内嵌）：打开编辑器再导出 PNG
  openCharacterEditor(charId, "card");
  showToast("已在角色卡编辑器中打开该卡，可点击「导出」选择 PNG / JSON 格式");
}

function triggerAppMenuAction(id: string): void {
  switch (id) {
    case "app:open-settings":
      setInspector(true, "api");
      break;
    case "app:new-chat":
      if (!state.activeCharacterId) {
        setInspector(true, "library");
        showToast("先选择一张人物卡开始游玩");
      } else {
        clickDataAction("sidebar-view");
        const sidebarViewBtn = Array.from(document.querySelectorAll<HTMLElement>('[data-action="sidebar-view"]')).find(b => b.dataset.view === "pick");
        sidebarViewBtn?.click();
        setInspector(false);
      }
      break;
    case "app:import-card":
      importCardNativeOrFallback();
      break;
    case "app:export-card":
      exportActiveCharacter();
      break;
    case "app:backup-data":
      void createBackup()
        .then(name => showToast(`备份完成：${name}`))
        .catch(error => showToast(`备份失败：${error instanceof Error ? error.message : String(error)}`));
      break;
    case "app:reveal-data":
      void invokeCommand("reveal_data_dir").catch(error => showToast(String(error)));
      break;
    case "app:toggle-left":
      clickDataAction("toggle-left");
      break;
    case "app:toggle-right":
      clickDataAction("toggle-right");
      break;
    case "app:toggle-focus":
      clickDataAction("focus-mode");
      break;
    case "app:toggle-theme": {
      const currentTheme = document.documentElement.dataset.theme || "light";
      state.settings.themeMode = currentTheme === "dark" ? "light" : "dark";
      applyTheme();
      render();
      scheduleSave();
      break;
    }
    case "app:generate":
      clickDataAction("send");
      break;
    case "app:gen-candidates":
      if (!clickDataAction("generate-candidates")) setInspector(true, "play");
      break;
    case "app:regenerate":
      clickDataAction("regenerate");
      break;
    case "app:continue":
      clickDataAction("continue-response");
      break;
    case "app:impersonate":
      clickDataAction("impersonate-response");
      break;
    case "app:open-dice":
      if (!clickDataAction("open-dice-workshop")) setInspector(true, "play");
      break;
    case "app:open-compass":
      if (!clickDataAction("open-compass")) setInspector(true, "story");
      break;
    default:
      break;
  }
}

export function handleNativeMenuId(id: string): void {
  if (id.startsWith("app:")) {
    triggerAppMenuAction(id);
    return;
  }
  const parsed = parseContextMenuId(id);
  if (!parsed) return;
  const { kind, targetId } = parsed;
  switch (kind) {
    case "msg-copy":
      clickDataAction("copy-message", targetId);
      break;
    case "msg-edit":
      clickDataAction("edit-message", targetId);
      break;
    case "msg-tts":
      clickDataAction("play2-speak-message", targetId);
      break;
    case "msg-illustrate":
      clickDataAction("play2-illustrate-message", targetId);
      break;
    case "msg-regenerate":
      clickDataAction("regenerate", targetId);
      break;
    case "msg-fork":
      clickDataAction("fork-chat", targetId);
      break;
    case "msg-delete":
      clickDataAction("ask-delete-message", targetId);
      break;
    case "char-open":
      clickDataAction("select-character", targetId);
      break;
    case "char-edit":
      openCharacterEditor(targetId, "card");
      break;
    case "char-avatar":
      clickDataAction("pick-avatar", targetId);
      break;
    case "char-delete":
      clickDataAction("ask-delete-character", targetId);
      break;
    case "group-open":
      clickDataAction("select-group", targetId);
      break;
    case "group-settings":
      setInspector(true, "play");
      break;
    case "session-jump": {
      const entry = Array.from(document.querySelectorAll<HTMLElement>("[data-sid]")).find(el => el.dataset.sid === targetId);
      entry?.click();
      break;
    }
    case "session-status":
      setInspector(true, "status");
      break;
    default:
      break;
  }
}

async function onContextMenu(event: MouseEvent): Promise<void> {
  if (!isTauri()) return;
  const target = event.target as HTMLElement | null;
  if (!target) return;

  // 输入框优先给系统原生编辑菜单（原生拷贝/粘贴/撤销）
  const field = target.closest<HTMLElement>("textarea, input:not([type=checkbox]):not([type=radio]):not([type=range]):not([type=color]), [contenteditable='true']");
  if (field) {
    event.preventDefault();
    event.stopPropagation();
    await popupNativeMenu(predefinedEditMenu(), event.clientX, event.clientY);
    return;
  }

  const msgEl = target.closest<HTMLElement>(".msg[data-msg-id]");
  if (msgEl?.dataset.msgId && !msgEl.id.startsWith("stream")) {
    event.preventDefault();
    event.stopPropagation();
    const has = (action: string) => Boolean(Array.from(msgEl.querySelectorAll<HTMLButtonElement>(`button[data-action="${action}"]`)).find(b => !b.disabled));
    const specs = buildMessageContextMenu({
      messageId: msgEl.dataset.msgId,
      canRegenerate: has("regenerate"),
      canSpeak: has("play2-speak-message"),
      canIllustrate: has("play2-illustrate-message"),
    });
    await popupNativeMenu(specs, event.clientX, event.clientY);
    return;
  }

  const sessionEl = target.closest<HTMLElement>(".history-entry[data-sid]");
  if (sessionEl?.dataset.sid) {
    event.preventDefault();
    event.stopPropagation();
    await popupNativeMenu(buildSessionContextMenu(sessionEl.dataset.sid), event.clientX, event.clientY);
    return;
  }

  const convEl = target.closest<HTMLElement>(".conv-item[data-id]");
  if (convEl?.dataset.id && !convEl.classList.contains("search-hit")) {
    event.preventDefault();
    event.stopPropagation();
    const isGroup = convEl.classList.contains("group-item");
    await popupNativeMenu(buildCharacterContextMenu({ id: convEl.dataset.id, isGroup }), event.clientX, event.clientY);
    return;
  }
}

/** 初始化原生菜单监听、右键菜单与窗口材质（幂等）。 */
export function initNativeIntegration(): void {
  if (initialized || typeof document === "undefined" || !isTauri()) return;
  initialized = true;
  nativeAvailable = true;

  void setNativeWindowMaterial("sidebar");
  void import("@tauri-apps/api/event")
    .then(({ listen }) =>
      listen<string>("native-menu", event => {
        handleNativeMenuId(String(event.payload));
      })
    )
    .then(unlisten => {
      window.addEventListener("pagehide", () => unlisten(), { once: true });
    })
    .catch(error => console.warn("[native] listen native-menu failed", error));

  // 捕获阶段拦截并阻止旧的网页右键弹窗；若原生菜单接口失败仍可通过快捷键/按钮触达所有功能。
  document.addEventListener("contextmenu", event => { void onContextMenu(event); }, true);

  // 拦截原生导入按钮（侧栏与命令面板通用）
  document.addEventListener("click", event => {
    const btn = (event.target as HTMLElement | null)?.closest<HTMLElement>('[data-action="native-import-card"]');
    if (!btn) return;
    event.preventDefault();
    importCardNativeOrFallback();
  });
}
