import { extractCharxPackage } from "../../atelier-core/src/charx.ts";
import type { CharacterCard, Preset, WorldInfoEntry } from "@core/types.ts";
import { newId, nowIso } from "./state.ts";

type JsonObject = Record<string, unknown>;
const object = (value: unknown): JsonObject =>
  value !== null && typeof value === "object" && !Array.isArray(value) ? value as JsonObject : {};
const text = (value: unknown): string => typeof value === "string" ? value : "";
const strings = (value: unknown): string[] => {
  if (Array.isArray(value)) return value.filter((v): v is string => typeof v === "string");
  if (typeof value === "string" && value.trim()) return [value];
  return [];
};
const encoder = new TextEncoder();
const decoder = new TextDecoder();
const pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];

function base64Encode(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(binary);
}

function base64Decode(value: string): Uint8Array {
  const binary = atob(value.trim());
  return Uint8Array.from(binary, (c) => c.charCodeAt(0));
}

function pngChunks(bytes: Uint8Array): Array<{ type: string; data: Uint8Array; raw: Uint8Array }> {
  if (!pngSignature.every((byte, i) => bytes[i] === byte)) throw new Error("不是有效的 PNG 文件");
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const chunks = [];
  for (let offset = 8; offset + 12 <= bytes.length;) {
    const length = view.getUint32(offset);
    const end = offset + 12 + length;
    if (end > bytes.length) throw new Error("PNG 文件不完整");
    const type = decoder.decode(bytes.subarray(offset + 4, offset + 8));
    chunks.push({ type, data: bytes.subarray(offset + 8, end - 4), raw: bytes.subarray(offset, end) });
    offset = end;
    if (type === "IEND") break;
  }
  return chunks;
}

function pngCardJson(bytes: Uint8Array): unknown {
  let fallback = "";
  let v3 = "";
  for (const chunk of pngChunks(bytes)) {
    if (chunk.type !== "tEXt" && chunk.type !== "iTXt") continue;
    const separator = chunk.data.indexOf(0);
    if (separator < 0) continue;
    const key = decoder.decode(chunk.data.subarray(0, separator));
    if (key !== "chara" && key !== "ccv3") continue;
    let start = separator + 1;
    if (chunk.type === "iTXt") {
      // Only uncompressed international text is supported.
      if (chunk.data[start] !== 0) continue;
      start += 2;
      for (let i = 0; i < 2; i++) {
        const zero = chunk.data.indexOf(0, start);
        if (zero < 0) { start = chunk.data.length; break; }
        start = zero + 1;
      }
    }
    const value = decoder.decode(chunk.data.subarray(start));
    if (key === "ccv3") v3 = value;
    else fallback = value;
  }
  if (!v3 && !fallback) throw new Error("PNG 中没有角色卡数据");
  return JSON.parse(decoder.decode(base64Decode(v3 || fallback)));
}

const LOGIC = ["any", "notAll", "notAny", "all"] as const;
export const WORLD_POSITIONS =["beforeCharacter", "afterCharacter", "authorNoteTop", "authorNoteBottom", "depth", "beforeExamples", "afterExamples", "outlet"] as const;

/** 优先使用源文件 uid 生成确定性 id；无 uid 时按内容哈希生成，避免同一本书重复导入得到不同概率种子。 */
function stableWorldId(item: JsonObject, index: number): string {
  if (typeof item.uid === "number" && Number.isFinite(item.uid)) return `wi-uid-${item.uid}`;
  if (typeof item.uid === "string" && item.uid.trim()) return `wi-uid-${item.uid.trim()}`;
  const hashInput = JSON.stringify([item.comment ?? item.name ?? "", item.key ?? item.keys ?? "", item.content ?? "", index]);
  let hash = 2166136261;
  for (let i = 0; i < hashInput.length; i++) {
    hash ^= hashInput.charCodeAt(i);
    hash = Math.imul(hash, 16777619);
  }
  return `wi-${(hash >>> 0).toString(16)}`;
}
const scanFields = {
  persona: "match_persona_description", description: "match_character_description",
  personality: "match_character_personality", scenario: "match_scenario",
  depthPrompt: "match_character_depth_prompt", creatorNotes: "match_creator_notes",
} as const;

function readCharacterFilter(value: unknown): NonNullable<WorldInfoEntry["characterFilter"]> {
  if (!Array.isArray(value)) {
    const old = object(value), state = old.isExclude ? "excluded" as const : "oneOf" as const;
    const names = strings(old.names), tags = strings(old.tags);
    return [
      ...names.map(name => ({ type: "character" as const, name, state })),
      ...tags.map(name => ({ type: "tag" as const, name, state: !old.isExclude && names.length ? "required" as const : state })),
    ];
  }
  return value.flatMap(raw => {
    const item = object(raw);
    if (item.type !== "character" && item.type !== "tag" && item.type !== "persona" || !text(item.name)) return [];
    const state = item.state === "required" || item.state === "excluded" || item.state === "oneOf"
      ? item.state : item.exclude ? "excluded" : "oneOf";
    return [{ type: item.type, name: text(item.name), state }];
  });
}

export function readWorldEntries(book: JsonObject): WorldInfoEntry[] {
  const source = Array.isArray(book.entries) ? book.entries : Object.values(object(book.entries));
  return source.map((raw, index): WorldInfoEntry => {
    const item = object(raw), ext = object(item.extensions), own = object(ext.atelier);
    const numeric = (v: unknown): number | undefined => {
      if (typeof v === "number" && Number.isFinite(v)) return v;
      if (typeof v === "string" && v.trim() !== "" && Number.isFinite(Number(v))) return Number(v);
      return undefined;
    };
    const logic = item.selectiveLogic ?? ext.selectiveLogic;
    const position = ext.position ?? item.position;
    const secondary = strings(item.secondary_keys ?? item.keysecondary);
    const positionName = WORLD_POSITIONS[typeof position === "number" ? position : -1];
    const delayLevel = ext.delay_until_recursion;
    return {
      id: stableWorldId(item, index), sourceWorld: structuredClone(item), title: text(item.comment ?? item.name),
      keys: strings(item.keys ?? item.key), secondaryKeys: secondary, selective: typeof item.selective === "boolean" ? item.selective : Boolean(secondary.length),
      content: text(item.content), order: numeric(item.insertion_order) ?? numeric(item.order) ?? index,
      enabled: item.enabled !== false && item.disable !== true, constant: item.constant === true,
      maxTokens: numeric(own.maxTokens),
      scanDepth: numeric(own.scanDepth) ?? numeric(ext.scan_depth) ?? numeric(item.scanDepth) ?? numeric(item.scan_depth),
      caseSensitive: Boolean(own.caseSensitive ?? item.caseSensitive ?? item.case_sensitive ?? ext.case_sensitive ?? false),
      wholeWord: Boolean(own.wholeWord ?? item.matchWholeWords ?? ext.match_whole_words ?? false),
      recursive: Boolean(own.recursive ?? true),
      excludeRecursion: Boolean(ext.exclude_recursion ?? item.excludeRecursion ?? false),
      preventRecursion: Boolean(ext.prevent_recursion ?? item.preventRecursion ?? false),
      delayUntilRecursion: delayLevel === true ? 1 : numeric(delayLevel) ?? numeric(item.delayUntilRecursion) ?? 0,
      groupOverride: Boolean(ext.group_override ?? item.groupOverride ?? false),
      useGroupScoring: Boolean(ext.use_group_scoring ?? item.useGroupScoring ?? false),
      ignoreBudget: Boolean(ext.ignore_budget ?? item.ignoreBudget ?? false),
      sticky: numeric(ext.sticky) ?? numeric(item.sticky), cooldown: numeric(ext.cooldown) ?? numeric(item.cooldown),
      delay: numeric(ext.delay) ?? numeric(item.delay),
      generationTypes: strings(ext.triggers ?? item.triggers),
      vectorized: Boolean(ext.vectorized ?? item.vectorized ?? false),
      characterFilter: readCharacterFilter(ext.character_filter ?? item.characterFilter ?? item.character_filter),
      scanSources: (Object.keys(scanFields) as Array<keyof typeof scanFields>).filter(key => ext[scanFields[key]] === true),
      probability: item.useProbability === false || ext.useProbability === false ? undefined :
        numeric(item.probability) ?? numeric(ext.probability),
      group: text(item.group ?? ext.group), groupWeight: numeric(item.groupWeight) ?? numeric(ext.group_weight),
      selectiveLogic: typeof logic === "number" ? LOGIC[logic] : LOGIC.includes(own.selectiveLogic as typeof LOGIC[number])
        ? own.selectiveLogic as typeof LOGIC[number] : undefined,
      position: (WORLD_POSITIONS as readonly string[]).includes(text(own.position))
        ? own.position as WorldInfoEntry["position"] : positionName ?? (position === "before_char" ? "beforeCharacter" : "afterCharacter"),
      outletName: text(ext.outlet_name ?? item.outletName),
      depth: numeric(own.depth) ?? numeric(ext.depth) ?? numeric(item.depth),
      role: (["system", "user", "assistant"] as const)[numeric(ext.role) ?? numeric(item.role) ?? -1] ??
        (ext.role === "user" || ext.role === "assistant" || ext.role === "system" ? ext.role : undefined),
    };
  }).filter(entry => entry.content.trim());
}

/**
 * 用角色卡源数据 character_book 补全旧分片里缺失的世界书元数据（position/depth/role/scanDepth 等）。
 * 已有字段（用户改过的 content/title/enabled/order/keys 等）保持优先，不新增/删除条目。
 */
export function backfillWorldEntries(entries: WorldInfoEntry[], book: unknown): WorldInfoEntry[] {
  if (!entries.length) return entries;
  const source = readWorldEntries(object(book));
  if (!source.length) return entries;
  const pool = [...source];
  return entries.map((entry) => {
    const take = (predicate: (candidate: WorldInfoEntry) => boolean): WorldInfoEntry | undefined => {
      const index = pool.findIndex(predicate);
      return index < 0 ? undefined : pool.splice(index, 1)[0];
    };
    const match = take(item => item.content === entry.content && item.order === entry.order) ??
      take(item => item.content === entry.content) ??
      take(item => (item.title ?? "") === (entry.title ?? "") && item.order === entry.order);
    if (!match) return entry;
    const merged: Record<string, unknown> = { ...match };
    for (const [key, value] of Object.entries(entry)) if (value !== undefined) merged[key] = value;
    merged.id = entry.id || match.id;
    if (!entry.sourceWorld && match.sourceWorld) merged.sourceWorld = match.sourceWorld;
    return merged as unknown as WorldInfoEntry;
  });
}

/** 备选开场白编辑格式：每段以独立一行的 <START> 分隔，保留段内空行。 */
export function parseAlternateGreetings(raw: string): string[] {
  return raw.split(/^[ \t]*<START>[ \t]*$/gim).map(part => part.trim()).filter(Boolean);
}

export function formatAlternateGreetings(greetings: string[]): string {
  return greetings.join("\n<START>\n");
}

/** 检测角色卡中依赖 SillyTavern 前端运行时/远程脚本的功能，供导入与编辑器提示。 */
export function cardFrontendFeatures(card: CharacterCard): string[] {
  const features: string[] = [];
  const extensions = object(card.extensions);
  const regexScripts = Array.isArray(extensions.regex_scripts) ? extensions.regex_scripts : [];
  const scriptRegexes = regexScripts.map(object).filter(script => {
    if (script.disabled === true) return false;
    const combined = `${text(script.replaceString)}\n${text(script.findRegex)}`;
    return /<\s*script\b|\$\s*\(\s*['"]body['"]\s*\)\.load\s*\(|StatusPlaceHolderImpl/i.test(combined);
  });
  if (scriptRegexes.length) features.push(`前端显示正则（${scriptRegexes.map(script => text(script.scriptName)).filter(Boolean).slice(0, 3).join("、") || `${scriptRegexes.length} 条`}）`);
  const helper = extensions.tavern_helper;
  const helperScriptsValue = Array.isArray(helper) ? helper : object(helper).scripts;
  const helperScriptCount = Array.isArray(helperScriptsValue) ? helperScriptsValue.length
    : helperScriptsValue && typeof helperScriptsValue === "object" ? Object.keys(helperScriptsValue).length : 0;
  if (helperScriptCount) features.push(`Tavern Helper 脚本（${helperScriptCount} 个）`);
  const messages = [card.firstMessage, ...(card.alternateGreetings ?? [])].join("\n");
  if (/<\s*(StatusPlaceHolderImpl|UpdateVariable|status_current_variables)\b/i.test(messages)) {
    features.push("变量/状态栏占位标签");
  }
  return features;
}

export function writeWorldEntry(e: WorldInfoEntry, index: number): JsonObject {
  const original = e.sourceWorld ?? {}, ext = object(original.extensions);
  return {
    ...original, uid: index, id: index, comment: e.title ?? "", key: e.keys, keys: e.keys,
    keysecondary: e.secondaryKeys ?? [], secondary_keys: e.secondaryKeys ?? [],
    content: e.content, order: e.order, insertion_order: e.order, disable: !e.enabled,
    enabled: e.enabled, constant: e.constant ?? false, selective: e.selective ?? Boolean(e.secondaryKeys?.length),
    selectiveLogic: LOGIC.indexOf(e.selectiveLogic ?? "any"),
    position: Math.max(0, WORLD_POSITIONS.indexOf(e.position ?? "afterCharacter")),
    case_sensitive: e.caseSensitive ?? false, caseSensitive: e.caseSensitive ?? false,
    matchWholeWords: e.wholeWord ?? false, scanDepth: e.scanDepth, depth: e.depth, useProbability: true, probability: e.probability ?? 100,
    group: e.group ?? "", groupWeight: e.groupWeight ?? 100,
    extensions: { ...ext, probability: e.probability ?? 100, group: e.group ?? "",
      group_weight: e.groupWeight ?? 100, depth: e.depth, scan_depth: e.scanDepth,
      role: e.role ? ["system", "user", "assistant"].indexOf(e.role) : (ext.role ?? 0),
      outlet_name: e.outletName ?? "", exclude_recursion: e.excludeRecursion ?? false,
      prevent_recursion: e.preventRecursion ?? false, delay_until_recursion: e.delayUntilRecursion || false,
      group_override: e.groupOverride ?? false, use_group_scoring: e.useGroupScoring ?? false,
      ignore_budget: e.ignoreBudget ?? false, sticky: e.sticky ?? null, cooldown: e.cooldown ?? null,
      delay: e.delay ?? null, triggers: e.generationTypes ?? [], vectorized: e.vectorized ?? false,
      character_filter: e.characterFilter ?? [],
      ...Object.fromEntries(Object.entries(scanFields).map(([key, field]) => [field, e.scanSources?.includes(key as keyof typeof scanFields) ?? false])),
      case_sensitive: e.caseSensitive, match_whole_words: e.wholeWord, useProbability: true, selectiveLogic: LOGIC.indexOf(e.selectiveLogic ?? "any"), position: Math.max(0, WORLD_POSITIONS.indexOf(e.position ?? "afterCharacter")),
      atelier: { ...object(ext.atelier), maxTokens: e.maxTokens, scanDepth: e.scanDepth,
        caseSensitive: e.caseSensitive, wholeWord: e.wholeWord, recursive: e.recursive,
        selectiveLogic: e.selectiveLogic, position: e.position, depth: e.depth } },
  };
}

/** ST mes_example 语义：按 <START>（大小写不敏感）分块，块内保留完整对话行。 */
export function parseExampleBlocks(raw: string): string[] {
  const trimmed = raw.trim();
  if (!trimmed) return [];
  return trimmed.split(/<START>/i).map(part => part.trim()).filter(Boolean);
}

export async function importCharacterCard(file: File, base: Preset): Promise<CharacterCard> {
  if (file.size > 32 * 1024 * 1024) throw new Error("角色卡文件不能超过 32 MB");
  const png = file.name.toLowerCase().endsWith(".png") || file.type === "image/png";
  const charx = file.name.toLowerCase().endsWith(".charx") || file.type === "application/zip";
  let raw: unknown;
  let charxAssets: Array<{ path: string; name: string; mime: string; bytes: Uint8Array }> = [];
  try {
    if (charx) {
      const pkg = await extractCharxPackage(new Uint8Array(await file.arrayBuffer()));
      raw = pkg.cardJson;
      charxAssets = pkg.assets;
    } else {
      raw = png ? pngCardJson(new Uint8Array(await file.arrayBuffer())) : JSON.parse(await file.text());
    }
  } catch (error) {
    if (error instanceof Error && error.message.includes("PNG")) throw error;
    throw new Error("无法读取角色卡，请选择有效的 JSON 或 PNG 文件");
  }
  const root = object(raw);
  const data = Object.keys(object(root.data)).length ? object(root.data) : root;
  const name = text(data.name).trim();
  if (!name) throw new Error("角色卡缺少名称");
  const extensions = object(data.extensions);
  const atelier = object(extensions.atelier);
  const prompt = object(atelier.promptConfig);
  const note = object(prompt.authorNote);
  const postNote = text(data.post_history_instructions);
  // 卡片未写 system_prompt 时不塞默认预设词，避免覆盖用户所选预设的 main。
  const system = text(prompt.systemPrompt) || text(data.system_prompt);
  const sourceBook = object(data.character_book);
  const worldInfo = Array.isArray(prompt.worldInfo)
    ? backfillWorldEntries(prompt.worldInfo.map(entry => ({ ...(entry as unknown as WorldInfoEntry) })), sourceBook)
    : readWorldEntries(sourceBook);
  const depthRaw = object(extensions.depth_prompt);
  const depthRole: "system" | "user" | "assistant" = depthRaw.role === "user" || depthRaw.role === "assistant" || depthRaw.role === "system" ? depthRaw.role : "system";
  const depthPrompt = text(depthRaw.prompt).trim() ? {
    prompt: text(depthRaw.prompt),
    depth: typeof depthRaw.depth === "number" && Number.isFinite(depthRaw.depth) ? Math.max(0, Math.floor(depthRaw.depth)) : 4,
    role: depthRole,
  } : undefined;
  const ts = nowIso();
  const card: CharacterCard = {
    id: newId("char"), sourceName: file.name.replace(/\.(json|png)$/i, ""), name, description: text(data.description), personality: text(data.personality),
    scenario: text(data.scenario), firstMessage: text(data.first_mes),
    exampleDialogues: parseExampleBlocks(text(data.mes_example)),
    alternateGreetings: strings(data.alternate_greetings),
    tags: strings(data.tags), specVersion: root.spec === "chara_card_v3" || text(root.spec_version).startsWith("3") ? 3 : 2, extensions, visibility: "private",
    createdAt: ts, updatedAt: ts, sourceData: data,
    systemPromptOverride: text(data.system_prompt).trim() || undefined,
    postHistoryInstructions: postNote.trim() || undefined,
    depthPrompt,
    promptConfig: {
      systemPrompt: system, worldInfo,
      postHistoryInstructions: postNote.trim() || undefined,
      authorNote: text(note.content) ? { content: text(note.content), depth: typeof note.depth === "number" ? note.depth : 1 } : undefined,
      worldBudgetRatio: typeof prompt.worldBudgetRatio === "number" ? prompt.worldBudgetRatio : undefined,
      items: Array.isArray(prompt.items) ? structuredClone(prompt.items) : undefined,
      promptOrder: Object.keys(object(prompt.promptOrder)).length ? structuredClone(object(prompt.promptOrder)) as Preset["promptOrder"] : undefined,
    },
  };
  if (png) card.sourceImageUrl = `data:image/png;base64,${base64Encode(new Uint8Array(await file.arrayBuffer()))}`;
  if (charx && charxAssets.length) {
    const toDataUrl = (a: { mime: string; bytes: Uint8Array }) => `data:${a.mime};base64,${base64Encode(a.bytes)}`;
    const icon = charxAssets.find(a => /icon|avatar|portrait/i.test(a.name)) ?? charxAssets[0];
    if (icon && icon.bytes.length <= 8 * 1024 * 1024) card.avatarUrl = toDataUrl(icon);
    const bg = charxAssets.find(a => /bg|background|scene/i.test(a.name));
    if (bg && bg.bytes.length <= 8 * 1024 * 1024) card.portraitUrl = toDataUrl(bg);
    // 解析 embeded:// 资产引用（CHARX 内嵌资产标准 URI）
    const resolveRefs = (txt: string): string => txt.replace(/embeded:\/\/[^\s"')\]]+/g, (uri) => {
      const key = uri.slice("embeded://".length).toLowerCase();
      const hit = charxAssets.find(a => a.path.toLowerCase() === key || a.path.toLowerCase().endsWith("/" + key) || a.name.toLowerCase() === key);
      return hit && hit.bytes.length <= 4 * 1024 * 1024 ? toDataUrl(hit) : uri;
    });
    card.description = resolveRefs(card.description);
    card.scenario = resolveRefs(card.scenario);
    card.firstMessage = resolveRefs(card.firstMessage);
  }
  if (text(atelier.avatarUrl).startsWith("data:image/")) card.avatarUrl = text(atelier.avatarUrl);
  if (text(atelier.portraitUrl).startsWith("data:image/")) card.portraitUrl = text(atelier.portraitUrl);
  if (Array.isArray(atelier.scenes)) {
    card.scenes = atelier.scenes.map((rawScene) => {
      const scene = object(rawScene);
      return { id: newId("scene"), name: text(scene.name) || "场景", scenario: text(scene.scenario),
        backgroundUrl: text(scene.backgroundUrl).startsWith("data:image/") ? text(scene.backgroundUrl) : undefined };
    });
  }
  return card;
}

export function exportCharacterCard(card: CharacterCard, preset: Preset): JsonObject {
  const original = card.sourceData ?? {};
  const override = card.promptConfig;
  const systemPrompt = override?.systemPrompt || card.systemPromptOverride || text(original.system_prompt);
  const authorNote = override ? override.authorNote : preset.authorNote;
  const postHistory = override?.postHistoryInstructions ?? card.postHistoryInstructions ?? text(original.post_history_instructions);
  const bookEntries = override?.worldInfo;
  const originalBook = object(original.character_book);
  const originalBlocks = parseExampleBlocks(text(original.mes_example));
  const mesExample = JSON.stringify(card.exampleDialogues) === JSON.stringify(originalBlocks) && original.mes_example !== undefined
    ? text(original.mes_example)
    : card.exampleDialogues.map(block => `<START>\n${block.trim()}\n`).join("\n");
  const extensions = {
    ...object(card.extensions),
    ...(card.depthPrompt ? { depth_prompt: { prompt: card.depthPrompt.prompt, depth: card.depthPrompt.depth, role: card.depthPrompt.role } } : {}),
    atelier: {
      ...object(object(card.extensions).atelier),
      avatarUrl: card.avatarUrl, portraitUrl: card.portraitUrl, scenes: card.scenes,
      promptConfig: {
        systemPrompt, authorNote, postHistoryInstructions: postHistory,
        worldInfo: bookEntries ?? [], worldBudgetRatio: override?.worldBudgetRatio ?? preset.worldBudgetRatio,
        items: override?.items, promptOrder: override?.promptOrder,
      },
    },
  };
  return {
    spec: card.specVersion === 3 ? "chara_card_v3" : "chara_card_v2", spec_version: card.specVersion === 3 ? "3.0" : "2.0",
    data: {
      ...original, name: card.name, description: card.description, personality: card.personality,
      scenario: card.scenario, first_mes: card.firstMessage,
      mes_example: mesExample, alternate_greetings: card.alternateGreetings ?? [],
      tags: card.tags, creator: text(original.creator), creator_notes: text(original.creator_notes),
      character_version: text(original.character_version),
      system_prompt: systemPrompt, post_history_instructions: postHistory,
      extensions,
      character_book: {
        name: typeof originalBook.name === "string" ? originalBook.name : `${card.name}的世界书`,
        entries: bookEntries ? bookEntries.map(writeWorldEntry) : (Array.isArray(originalBook.entries) || originalBook.entries && typeof originalBook.entries === "object" ? originalBook.entries : []),
      },
    },
  };
}

/** 未修改角色封面时直接取原图 PNG 字节，避免 canvas 重编码损失画质。 */
export function baseImageBytes(card: CharacterCard): Uint8Array | null {
  for (const source of [card.sourceImageUrl, card.portraitUrl, card.avatarUrl]) {
    if (typeof source === "string" && source.startsWith("data:image/png;base64,")) {
      try { return base64Decode(source.slice("data:image/png;base64,".length)); } catch { /* 尝试下一候选 */ }
    }
  }
  return null;
}

function crc32(bytes: Uint8Array): number {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let i = 0; i < 8; i++) crc = (crc >>> 1) ^ (crc & 1 ? 0xedb88320 : 0);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

export function embedCharacterPng(image: Uint8Array, card: JsonObject): Uint8Array {
  const makeChunk = (keyword: string, value: JsonObject): Uint8Array => {
    const payload = encoder.encode(keyword + "\0" + base64Encode(encoder.encode(JSON.stringify(value))));
    const chunk = new Uint8Array(payload.length + 12);
    const view = new DataView(chunk.buffer);
    view.setUint32(0, payload.length);
    chunk.set(encoder.encode("tEXt"), 4);
    chunk.set(payload, 8);
    view.setUint32(chunk.length - 4, crc32(chunk.subarray(4, chunk.length - 4)));
    return chunk;
  };
  const flatV2 = card.data && typeof card.data === "object" && !Array.isArray(card.data)
    ? { ...(card.data as Record<string, unknown>), spec: "chara_card_v2", spec_version: "2.0" }
    : { ...card, spec: "chara_card_v2", spec_version: "2.0" };
  const chunks = card.spec === "chara_card_v3"
    ? [makeChunk("chara", flatV2), makeChunk("ccv3", card)]
    : [makeChunk("chara", card)];
  const parts: Uint8Array[] = [Uint8Array.from(pngSignature)];
  for (const item of pngChunks(image)) {
    if (item.type === "IEND") parts.push(...chunks);
    if ((item.type === "tEXt" || item.type === "iTXt") &&
      /^(chara|ccv3)\0/.test(decoder.decode(item.data.subarray(0, 8)))) continue;
    parts.push(item.raw);
  }
  const result = new Uint8Array(parts.reduce((sum, part) => sum + part.length, 0));
  let offset = 0;
  for (const part of parts) { result.set(part, offset); offset += part.length; }
  return result;
}

export async function characterPng(card: CharacterCard, json: JsonObject): Promise<Uint8Array> {
  const directBytes = baseImageBytes(card);
  if (directBytes) return embedCharacterPng(directBytes, json);
  const canvas = document.createElement("canvas");
  const source = card.portraitUrl || card.avatarUrl;
  if (source) {
    const image = await new Promise<HTMLImageElement>((resolve, reject) => {
      const img = new Image();
      img.onload = () => resolve(img);
      img.onerror = () => reject(new Error("角色图片读取失败"));
      img.src = source;
    });
    const scale = Math.min(1, 1600 / Math.max(image.naturalWidth, image.naturalHeight));
    canvas.width = Math.max(1, Math.round(image.naturalWidth * scale));
    canvas.height = Math.max(1, Math.round(image.naturalHeight * scale));
    canvas.getContext("2d")?.drawImage(image, 0, 0, canvas.width, canvas.height);
  } else {
    canvas.width = 512;
    canvas.height = 768;
    const ctx = canvas.getContext("2d");
    if (!ctx) throw new Error("无法创建角色图片");
    const gradient = ctx.createLinearGradient(0, 0, 512, 768);
    gradient.addColorStop(0, "#6948b8");
    gradient.addColorStop(1, "#e85b85");
    ctx.fillStyle = gradient;
    ctx.fillRect(0, 0, 512, 768);
    ctx.fillStyle = "#ffffff";
    ctx.font = "bold 100px -apple-system, sans-serif";
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillText(card.name.slice(0, 1), 256, 384);
  }
  const blob = await new Promise<Blob>((resolve, reject) => canvas.toBlob(
    (value) => value ? resolve(value) : reject(new Error("PNG 生成失败")), "image/png",
  ));
  return embedCharacterPng(new Uint8Array(await blob.arrayBuffer()), json);
}
