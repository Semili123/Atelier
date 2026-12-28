import type { SettingsTab } from "./app-state.ts";

export const INSPECTOR_TAB_DEFS: ReadonlyArray<{ id: SettingsTab; label: string; short: string; icon: string }> = [
  { id: "status", label: "酒馆状态", short: "酒馆状态", icon: "status" },
  { id: "library", label: "人物卡库", short: "人物卡库", icon: "person" },
  { id: "play", label: "本局设置", short: "本局设置", icon: "play" },
  { id: "story", label: "剧情工坊", short: "剧情", icon: "story" },
  { id: "gallery", label: "画廊与配图", short: "画廊", icon: "gallery" },
  { id: "cardlab", label: "改卡与体检", short: "改卡", icon: "cardlab" },
  { id: "api", label: "模型与 API", short: "模型 API", icon: "api" },
  { id: "generation", label: "生成参数", short: "生成", icon: "generation" },
  { id: "prompts", label: "提示词预设", short: "提示词", icon: "prompts" },
  { id: "memory", label: "记忆与世界书", short: "记忆", icon: "memory" },
  { id: "extensions", label: "扩展脚本", short: "扩展", icon: "extensions" },
  { id: "diagnostics", label: "请求诊断", short: "诊断", icon: "diagnostics" },
  { id: "appearance", label: "外观主题", short: "外观", icon: "appearance" },
  { id: "data", label: "数据备份", short: "数据", icon: "data" },
];

export const DEFAULT_OPEN_INSPECTOR_TABS: SettingsTab[] = ["status", "library"];

export function isSettingsTab(value: string): value is SettingsTab {
  return INSPECTOR_TAB_DEFS.some(t => t.id === value);
}

export function inspectorTabDef(tab: SettingsTab) {
  return INSPECTOR_TAB_DEFS.find(t => t.id === tab) ?? INSPECTOR_TAB_DEFS[0];
}

/** 当前标签栏可见的已打开页签：保持打开顺序，并确保当前激活页签一定在其中。 */
export function visibleInspectorTabs(openTabs: readonly SettingsTab[], activeTab: SettingsTab): SettingsTab[] {
  const result: SettingsTab[] = [];
  for (const t of openTabs) {
    if (isSettingsTab(t) && !result.includes(t)) result.push(t);
  }
  if (!result.includes(activeTab)) result.push(activeTab);
  return result;
}

export function openInspectorTabModel(openTabs: readonly SettingsTab[], tab: SettingsTab): SettingsTab[] {
  return visibleInspectorTabs(openTabs, tab);
}

/** 关闭指定标签；若关闭的是当前激活标签，优先切到酒馆状态，否则切到最后一个已打开标签。 */
export function closeInspectorTabModel(
  openTabs: readonly SettingsTab[],
  closing: SettingsTab,
  activeTab: SettingsTab,
): { openTabs: SettingsTab[]; activeTab: SettingsTab } {
  const nextOpen = openTabs.filter(t => t !== closing);
  let nextActive = activeTab;
  if (closing === activeTab) {
    nextActive = nextOpen.includes("status") ? "status" : (nextOpen[nextOpen.length - 1] ?? "status");
  }
  return { openTabs: nextOpen, activeTab: nextActive };
}
