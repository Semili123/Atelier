import type { Preset, PromptItem, PromptOrderEntry } from "./types.ts";

type Obj = Record<string, unknown>;
const obj = (x: unknown): Obj => x && typeof x === "object" && !Array.isArray(x) ? x as Obj : {};
const str = (x: unknown): string => typeof x === "string" ? x : "";
const num = (x: unknown, fallback: number): number => typeof x === "number" && Number.isFinite(x) ? x : fallback;

/** Explicitly enabled preset values take precedence over global sampling. */
export function resolvePresetSampling(
  preset: Preset,
  global: { temperature?: number; topP?: number; maxTokens?: number; omitTemperature?: boolean },
) {
  const usePreset = preset.usePresetSampling === true;
  return {
    temperature: global.omitTemperature ? undefined : usePreset ? preset.temperature ?? global.temperature : global.temperature,
    topP: usePreset ? preset.topP ?? global.topP : global.topP,
    ...((usePreset ? preset.maxTokens ?? global.maxTokens : global.maxTokens) !== undefined
      ? { maxTokens: usePreset ? preset.maxTokens ?? global.maxTokens : global.maxTokens } : {}),
  };
}

const knownIdentifiers: Record<string, string> = {
  main: "main", nsfw: "nsfw", jailbreak: "jailbreak", enhanceDefinitions: "enhanceDefinitions",
  worldInfoBefore: "worldInfoBefore", worldInfoAfter: "worldInfoAfter", charDescription: "charDescription",
  charPersonality: "charPersonality", scenario: "scenario", dialogueExamples: "dialogueExamples",
  chatHistory: "chatHistory", personaDescription: "personaDescription",
};

export function legacyPresetItems(preset: Preset): PromptItem[] {
  const result: PromptItem[] = [
    { id: "main", identifier: "main", name: "系统提示词", content: preset.systemPrompt, enabled: true, order: 100, kind: "static", role: "system" },
    { id: "charDescription", identifier: "charDescription", name: "角色设定", content: "", enabled: true, order: 200, kind: "character" },
    { id: "worldInfoBefore", identifier: "worldInfoBefore", name: "世界书（角色前）", content: "", enabled: true, order: 250, kind: "worldInfo" },
    { id: "worldInfoAfter", identifier: "worldInfoAfter", name: "世界书（角色后）", content: "", enabled: true, order: 300, kind: "worldInfo" },
    { id: "dialogueExamples", identifier: "dialogueExamples", name: "示例对话", content: "", enabled: true, order: 400, kind: "examples" },
    { id: "personaDescription", identifier: "personaDescription", name: "用户设定", content: "", enabled: true, order: 500, kind: "persona" },
    { id: "chatHistory", identifier: "chatHistory", name: "对话历史", content: "", enabled: true, order: 1000, kind: "history", marker: true },
  ];
  if (preset.authorNote?.content) result.push({ id: "authorNote", identifier: "authorNote", name: "作者注",
    content: preset.authorNote.content, enabled: true, order: 900, kind: "static", position: "depth", depth: preset.authorNote.depth, role: "system" });
  return result;
}

/** Stable identifiers survive import/export; generated ids are local-only. */
export function orderedPromptItems(preset: Preset, characterId = "default"): PromptItem[] {
  let items = structuredClone(preset.items ?? legacyPresetItems(preset));
  const order = preset.promptOrder?.[characterId] ?? preset.promptOrder?.default ?? preset.promptOrder?.["100001"];
  const knownOrder = order ? new Set(order.map(entry => entry.identifier)) : undefined;
  if (knownOrder) items = items.filter(item => knownOrder.has(item.identifier ?? item.id));
  if (!order) return items.map((item, index) => ({ item, index })).sort((a, b) => a.item.order - b.item.order || a.index - b.index).map(({ item }) => item);
  // An explicitly empty order is meaningful: no imported entry is enabled.
  if (!order.length) return items.map(item => ({ ...item, enabled: false }));
  const rank = new Map(order.map((entry, index) => [entry.identifier, index]));
  const enabled = new Map(order.map(entry => [entry.identifier, entry.enabled]));
  return items.map(item => ({ ...item, order: rank.get(item.identifier ?? item.id) ?? (100_000 + item.order),
    enabled: enabled.has(item.identifier ?? item.id) ? enabled.get(item.identifier ?? item.id)! : item.enabled }))
    .sort((a, b) => a.order - b.order);
}

export interface ParsedSillyPreset {
  name: string;
  items: PromptItem[];
  promptOrder: Record<string, PromptOrderEntry[]>;
  sourceSettings: Obj;
  warnings: string[];
}

/** Accept ST OpenAI presets, including the prompt-order-per-character format. */
export function parseSillyPreset(value: unknown, fallbackName = "导入预设"): ParsedSillyPreset {
  const root = obj(value);
  let prompts = Array.isArray(root.prompts) ? root.prompts : [];
  if (!prompts.length && !Array.isArray(root.prompt_order)) {
    const legacyFields = ["main", "nsfw", "jailbreak", "enhanceDefinitions"].filter(key => typeof root[key] === "string" && (root[key] as string).trim());
    if (!legacyFields.length) throw new Error("不是 SillyTavern 提示词预设：缺少 prompts 或 prompt_order。");
    const orderNames = ["main", "worldInfoBefore", "worldInfoAfter", "charDescription", "charPersonality", "scenario", "dialogueExamples", "chatHistory", "personaDescription", ...legacyFields.filter(k => k !== "main")];
    const orderedIds = [...new Set(orderNames)];
    prompts = orderedIds.map((identifier, i) => ({ identifier, name: identifier, marker: identifier !== "main" && legacyFields.includes(identifier) ? false : undefined, content: typeof root[identifier] === "string" ? root[identifier] : "", role: "system", injection_position: 0 }));
    root.prompt_order = [{ character_id: 100001, order: orderedIds.map(identifier => ({ identifier, enabled: true })) }];
  }
  const warnings: string[] = [];
  const items: PromptItem[] = [];
  const usedIds = new Set<string>();
  const markers = new Map<string, string>();
  for (const marker of ["main", "nsfw", "jailbreak", "enhanceDefinitions", "worldInfoBefore", "worldInfoAfter",
    "charDescription", "charPersonality", "scenario", "dialogueExamples", "personaDescription"]) {
    const text = str(root[marker]);
    if (text) markers.set(marker, text);
  }
  for (const [index, raw] of prompts.entries()) {
    const item = obj(raw);
    const identifier = str(item.identifier) || `imported-${index}`;
    const id = identifier.replace(/[^\w.-]/g, "-").slice(0, 100);
    if (usedIds.has(id)) { warnings.push(`重复标识 ${identifier} 已分别保留，请检查顺序。`); }
    usedIds.add(id);
    const marker = item.marker === true || Boolean(markers.has(identifier));
    const known = knownIdentifiers[identifier];
    const position = item.injection_position === 1 ? "depth" as const : undefined;
  const kind = (marker ? (identifier === "chatHistory" ? "history" :
    ["charDescription", "charPersonality", "scenario"].includes(identifier) ? "character" :
      identifier === "personaDescription" ? "persona" : identifier === "dialogueExamples" ? "examples" :
        identifier.startsWith("worldInfo") ? "worldInfo" : "static") : "static") as PromptItem["kind"];
    items.push({
      id: id || `imported-${index}`, identifier, name: str(item.name) || known || identifier,
      content: str(item.content) || markers.get(identifier) || "", enabled: item.enabled !== false,
      order: num(item.order ?? item.insertion_order, index), marker,
      kind,
      role: item.role === "user" || item.role === "assistant" ? item.role : "system",
      position, depth: num(item.injection_depth, 4), joins: Math.max(0, Math.min(2, Math.floor(num(item.joins, 0)))),
      forbidOverrides: item.forbid_overrides === true, injectionOrder: typeof item.injection_order === "number" ? item.injection_order : undefined,
    });
  }
  // Markers may only exist in prompt_order, not in prompts.
  for (const marker of ["chatHistory", "charDescription", "charPersonality", "scenario", "worldInfoBefore", "worldInfoAfter", "dialogueExamples", "personaDescription"]) {
    if (items.some(item => item.identifier === marker)) continue;
    items.push({ id: marker, identifier: marker, name: marker, content: markers.get(marker) ?? "", enabled: true, order: 10000,
      kind: marker === "chatHistory" ? "history" : marker === "dialogueExamples" ? "examples" : marker === "personaDescription" ? "persona" :
        marker.startsWith("worldInfo") ? "worldInfo" : "character", marker: true });
  }
  const promptOrder: Record<string, PromptOrderEntry[]> = {};
  for (const raw of Array.isArray(root.prompt_order) ? root.prompt_order : []) {
    const order = obj(raw);
    const entries = (Array.isArray(order.order) ? order.order : []).map(obj).flatMap(entry => {
      const identifier = str(entry.identifier);
      return identifier ? [{ identifier, enabled: entry.enabled !== false }] : [];
    });
    if (entries.length) promptOrder[str(order.character_id) || (typeof order.character_id === "number" ? String(order.character_id) : "default")] = entries;
  }
  if (!Object.keys(promptOrder).length) promptOrder.default = items.map(item => ({ identifier: item.identifier ?? item.id, enabled: item.enabled }));
  if (root.openai_max_context !== undefined || root.openai_max_tokens !== undefined || root.temperature !== undefined) {
    warnings.push("已保留预设参数；可在预设编辑中切换采样来源。");
  }
  return { name: str(root.name) || fallbackName, items, promptOrder, sourceSettings: structuredClone(root), warnings };
}

/** Export only interoperable ST fields, never local ids or provider credentials. */
export function exportSillyPreset(preset: Preset): Obj {
  const source = structuredClone(preset.sourceSettings ?? {});
  const items = [...(preset.items ?? legacyPresetItems(preset))].sort((a, b) => a.order - b.order);
  return {
    ...source,
    name: preset.name,
    prompts: items.filter(item => !item.marker).map(item => ({ identifier: item.identifier ?? item.id, name: item.name,
      system_prompt: item.content, content: item.content, role: item.role ?? "system", enabled: item.enabled,
      injection_position: item.position === "depth" ? 1 : 0, injection_depth: item.depth ?? 4, joins: item.joins ?? 0,
      forbid_overrides: item.forbidOverrides === true, injection_order: item.injectionOrder ?? 100 })),
    prompt_order: Object.entries(preset.promptOrder ?? { default: items.map(item => ({ identifier: item.identifier ?? item.id, enabled: item.enabled })) })
      .map(([character_id, order]) => ({ character_id, order: order.map(({ identifier, enabled }) => ({ identifier, enabled })) })),
    temperature: preset.temperature ?? source.temperature,
    top_p: preset.topP ?? source.top_p,
    openai_max_context: preset.maxContextTokens ?? source.openai_max_context,
    openai_max_tokens: preset.maxTokens ?? source.openai_max_tokens,
  };
}
