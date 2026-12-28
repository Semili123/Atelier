import { escapeHtml } from "./format.ts";
import { uiIcon } from "./ui.ts";

export type PaletteItemKind = "action" | "tab" | "character" | "session";

export interface PaletteItem {
  id: string;
  kind: PaletteItemKind;
  title: string;
  subtitle: string;
  keywords: string[];
  shortcut?: string;
  /** kind === "action" 时对应的原生菜单 app: 命令 ID（与 native_mac.rs 完全一致） */
  menuCommand?: string;
  /** kind === "tab" 时对应的右栏页签 ID */
  tabId?: string;
}

export const PALETTE_ACTION_DEFS: ReadonlyArray<{
  menuCommand: string;
  title: string;
  subtitle: string;
  shortcut: string;
  keywords: string[];
}> = [
  { menuCommand: "app:new-chat", title: "新建对话 / 选择人物卡", subtitle: "文件 · 开始新的游玩", shortcut: "⌘N", keywords: ["new", "chat", "新建", "开局", "开始"] },
  { menuCommand: "app:import-card", title: "导入角色卡（JSON / PNG / .charx）", subtitle: "文件 · 打开原生导入面板", shortcut: "⌘O", keywords: ["import", "card", "导入", "角色卡", "png"] },
  { menuCommand: "app:command-palette", title: "命令面板", subtitle: "显示 · 快速搜索与直达", shortcut: "⌘K", keywords: ["command", "palette", "search", "搜索", "命令"] },
  { menuCommand: "app:toggle-left", title: "显示 / 隐藏左侧边栏", subtitle: "显示 · 调整三栏布局", shortcut: "⌘B", keywords: ["sidebar", "left", "侧栏", "隐藏", "显示"] },
  { menuCommand: "app:toggle-right", title: "显示 / 隐藏酒馆状态栏", subtitle: "显示 · 右栏显隐", shortcut: "⌥⌘V", keywords: ["right", "inspector", "状态栏", "右栏"] },
  { menuCommand: "app:toggle-focus", title: "专注阅读模式", subtitle: "显示 · 沉浸阅读正文", shortcut: "⌘J", keywords: ["focus", "zen", "专注", "沉浸"] },
  { menuCommand: "app:toggle-theme", title: "切换浅色 / 深色外观", subtitle: "显示 · 外观主题", shortcut: "⇧⌘L", keywords: ["theme", "dark", "light", "深色", "浅色", "夜间", "主题"] },
  { menuCommand: "app:export-card", title: "导出当前人物卡…", subtitle: "文件 · 编辑器导出", shortcut: "⇧⌘E", keywords: ["export", "导出", "保存卡片"] },
  { menuCommand: "app:backup-data", title: "立即创建数据备份", subtitle: "文件 · 备份", shortcut: "⌥⌘B", keywords: ["backup", "备份", "数据"] },
  { menuCommand: "app:reveal-data", title: "在访达中打开数据目录", subtitle: "文件 · Finder 数据位置", shortcut: "", keywords: ["finder", "folder", "目录", "数据目录", "访达"] },
  { menuCommand: "app:generate", title: "生成回复", subtitle: "酒馆 · 让角色回应", shortcut: "⌘↵", keywords: ["send", "generate", "发送", "生成", "回复"] },
  { menuCommand: "app:gen-candidates", title: "生成候选路线", subtitle: "酒馆 · 多分支候选", shortcut: "⇧⌘↵", keywords: ["candidates", "swipe", "候选", "分支"] },
  { menuCommand: "app:regenerate", title: "重新生成最后一条回复", subtitle: "酒馆 · 重写正文", shortcut: "⌥⌘R", keywords: ["regenerate", "retry", "重生成", "重写"] },
  { menuCommand: "app:continue", title: "无缝续写正文", subtitle: "酒馆 · Continue", shortcut: "⌥⌘C", keywords: ["continue", "续写", "接着写"] },
  { menuCommand: "app:impersonate", title: "代写我的台词", subtitle: "酒馆 · Impersonate", shortcut: "⇧⌘I", keywords: ["impersonate", "代写", "玩家台词"] },
  { menuCommand: "app:open-dice", title: "骰子与命运检定", subtitle: "酒馆 · 掷骰与检定", shortcut: "⌘D", keywords: ["dice", "roll", "骰子", "检定", "掷骰"] },
  { menuCommand: "app:open-compass", title: "剧情罗盘核对", subtitle: "酒馆 · 剧情推进核对", shortcut: "⇧⌘J", keywords: ["compass", "罗盘", "剧情核对", "方向"] },
  { menuCommand: "app:open-settings", title: "打开模型与 API 设置", subtitle: "右栏 · API 配置", shortcut: "⌘,", keywords: ["api", "model", "模型", "密钥", "设置"] },
];

const KIND_ORDER: Record<PaletteItemKind, number> = { action: 0, tab: 1, character: 2, session: 3 };
const KIND_BADGE: Record<PaletteItemKind, string> = { action: "命令", tab: "面板", character: "角色", session: "会话" };

export function buildPaletteItems(input: {
  characters: ReadonlyArray<{ id: string; name: string; description?: string }>;
  sessions: ReadonlyArray<{ id: string; title: string; subtitle: string }>;
  tabs: ReadonlyArray<{ id: string; label: string; short: string }>;
}): PaletteItem[] {
  const items: PaletteItem[] = PALETTE_ACTION_DEFS.filter(def => def.menuCommand !== "app:command-palette").map(def => ({
    id: `action:${def.menuCommand}`,
    kind: "action",
    title: def.title,
    subtitle: def.subtitle,
    keywords: def.keywords,
    shortcut: def.shortcut,
    menuCommand: def.menuCommand,
  }));
  for (const t of input.tabs) {
    items.push({
      id: `tab:${t.id}`,
      kind: "tab",
      title: t.label,
      subtitle: `右栏面板 · ${t.short}`,
      keywords: ["panel", "tab", "设置", "面板", t.id],
      tabId: t.id,
    });
  }
  for (const c of input.characters) {
    items.push({
      id: `character:${c.id}`,
      kind: "character",
      title: `切换到角色：${c.name}`,
      subtitle: (c.description ?? "").replace(/\s+/g, " ").slice(0, 56) || "人物卡 · 进入对话",
      keywords: ["character", "角色", "切换", c.name.toLowerCase()],
    });
  }
  for (const s of input.sessions) {
    items.push({
      id: `session:${s.id}`,
      kind: "session",
      title: `跳转会话：${s.title}`,
      subtitle: s.subtitle || "历史会话",
      keywords: ["session", "chat", "会话", "历史", "对话"],
    });
  }
  return items;
}

function scoreText(haystack: string, needle: string, weight: number): number {
  const h = haystack.toLowerCase();
  const n = needle.toLowerCase();
  if (!h || !n) return 0;
  if (h.startsWith(n)) return weight + 30;
  const idx = h.indexOf(n);
  if (idx >= 0) return weight + Math.max(0, 12 - idx);
  // 子序列模糊匹配（适合英文缩写，如 tgl、api）
  let pos = 0;
  for (const ch of n) {
    pos = h.indexOf(ch, pos);
    if (pos < 0) return 0;
    pos += 1;
  }
  return Math.round(weight * 0.45);
}

export function scorePaletteItem(item: PaletteItem, query: string): number {
  const tokens = query.toLowerCase().trim().split(/\s+/).filter(Boolean);
  if (!tokens.length) return 1;
  let total = 0;
  for (const token of tokens) {
    const best = Math.max(
      scoreText(item.title, token, 100),
      scoreText(item.keywords.join(" "), token, 55),
      scoreText(item.subtitle, token, 25),
    );
    if (best <= 0) return 0;
    total += best;
  }
  return total;
}

export function filterPaletteItems(query: string, items: readonly PaletteItem[], limit = 40): PaletteItem[] {
  const q = query.trim();
  if (!q) return items.slice(0, limit);
  return items
    .map((item, index) => ({ item, index, score: scorePaletteItem(item, q) }))
    .filter(entry => entry.score > 0)
    .sort((a, b) => (b.score - a.score) || (KIND_ORDER[a.item.kind] - KIND_ORDER[b.item.kind]) || (a.index - b.index))
    .slice(0, limit)
    .map(entry => entry.item);
}

export function movePaletteIndex(current: number, delta: number, total: number): number {
  if (total <= 0) return 0;
  return ((current + delta) % total + total) % total;
}

function paletteItemIcon(item: PaletteItem): string {
  if (item.kind === "character") return uiIcon("person");
  if (item.kind === "session") return uiIcon("story");
  if (item.kind === "tab") return uiIcon("settings");
  return '<svg class="ui-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m8 6 6 6-6 6M15 18h3"/></svg>';
}

export function renderPaletteResultsHtml(items: readonly PaletteItem[], selectedIndex: number): string {
  if (!items.length) {
    return '<div class="palette-empty">未找到匹配的命令、角色或会话</div>';
  }
  return items.map((item, index) => {
    const selected = index === selectedIndex;
    return `<button type="button" class="palette-item${selected ? " selected" : ""}" id="palette-opt-${index}" data-palette-idx="${index}" role="option" aria-selected="${selected ? "true" : "false"}">
      <span class="palette-item-icon">${paletteItemIcon(item)}</span>
      <span class="palette-item-text">
        <strong>${escapeHtml(item.title)}</strong>
        <small>${escapeHtml(item.subtitle)}</small>
      </span>
      <span class="palette-item-meta">
        <span class="palette-kind">${KIND_BADGE[item.kind]}</span>
        ${item.shortcut ? `<kbd>${escapeHtml(item.shortcut)}</kbd>` : ""}
      </span>
    </button>`;
  }).join("");
}
