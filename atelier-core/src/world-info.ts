import { relevance } from "./memory-search.ts";
import type { CharacterCard, ChatMessage, WorldEffect, WorldInfoEntry } from "./types.ts";
import { countTokens, truncateTokens, type TokenizerEncoding } from "./tokenizer.ts";

export interface WorldScanOptions {
  effects?: Record<string, WorldEffect>;
  generationType?: string;
  attempt?: number;
  vectorScores?: Record<string, number>;
  personaName?: string;
  personaId?: string;
}
const bounded = (n: number | undefined, fallback = 0) => Math.max(0, Math.min(10000, Math.floor(n ?? fallback)));

function random(seed: string): number {
  let hash = 2166136261;
  for (const char of seed) hash = Math.imul(hash ^ (char.codePointAt(0) ?? 0), 16777619);
  return (hash >>> 0) / 4294967296;
}

/** ST accepts /pattern/flags as individual keys. Invalid patterns remain literal keys. */
export function parseWorldDecorators(content: string): { mode?: "activate" | "skip"; content: string } {
  if (!content.startsWith("@@")) return { content };
  const lines = content.split("\n");
  let mode: "activate" | "skip" | undefined, index = 0;
  while (index < lines.length && lines[index].startsWith("@@")) {
    if (lines[index].startsWith("@@dont_activate")) mode = "skip";
    else if (lines[index].startsWith("@@activate") && mode !== "skip") mode = "activate";
    index++;
  }
  return { mode, content: lines.slice(index).join("\n") };
}

function matchesFilter(entry: WorldInfoEntry, card: CharacterCard, options: WorldScanOptions): boolean {
  const filter = entry.characterFilter ?? [];
  const matches = (item: (typeof filter)[number]) => item.type === "character"
    ? [card.sourceName, card.name].includes(item.name)
    : item.type === "tag" ? card.tags?.includes(item.name) : Boolean(options.personaId && options.personaId === item.name);
  return !filter.some(item => item.state === "excluded" && matches(item)) &&
    filter.filter(item => item.state === "required").every(matches) &&
    (!filter.some(item => item.state === "oneOf") || filter.some(item => item.state === "oneOf" && matches(item)));
}

function keyMatcher(raw: string, sensitive: boolean, whole: boolean): ((source: string) => boolean) | undefined {
  const key = raw.trim();
  if (!key) return undefined;
  const regex = key.match(/^\/([\s\S]+)\/([dgimsuvy]*)$/);
  if (regex) {
    try {
      const expression = new RegExp(regex[1], regex[2]);
      return source => { expression.lastIndex = 0; return expression.test(source); };
    } catch { /* Treat malformed expressions as literal text. */ }
  }
  const needle = sensitive ? key : key.toLowerCase();
  // ST matchWholeWords：多词关键词退化为子串匹配；单词用 (?:^|\W)(key)(?:$|\W) 边界（汉字属于 \W）。
  if (whole && !/\s/.test(needle)) {
    const escaped = needle.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    const re = new RegExp(`(?:^|\\W)(${escaped})(?:$|\\W)`);
    return source => re.test(sensitive ? source : source.toLowerCase());
  }
  return source => (sensitive ? source : source.toLowerCase()).includes(needle);
}

export function worldInfoMatches(entry: WorldInfoEntry, card: CharacterCard, messages: ChatMessage[],
  persona = "", recursiveText = "", options: WorldScanOptions = {}): boolean {
  if (!entry.enabled || !matchesFilter(entry, card, options)) return false;
  const decorator = parseWorldDecorators(entry.content);
  if (decorator.mode === "skip") return false;
  if (entry.generationTypes?.length && !entry.generationTypes.includes(options.generationType ?? "normal")) return false;
  if (entry.constant || decorator.mode === "activate") return true;
  const depth = Math.max(0, Math.min(1000, Math.floor(entry.scanDepth ?? 2)));
  const recent = depth ? messages.slice(-depth) : [];
  const sources = entry.scanSources;
  const extras = sources === undefined
    ? [card.name, card.scenario, persona]
    : sources.map(source => ({
        persona, description: card.description, personality: card.personality, scenario: card.scenario,
        depthPrompt: String((card.extensions?.depth_prompt as { prompt?: unknown } | undefined)?.prompt ?? ""),
        creatorNotes: typeof card.sourceData?.creator_notes === "string" ? card.sourceData.creator_notes : "",
      })[source]);
  const plain = [...recent.map(m => m.content), ...extras, ...(entry.recursive ? [recursiveText] : [])].join("\n");
  const named = recent.map(m => "\x01" + (m.role === "user" ? options.personaName ?? "User" : card.name) + ":" + m.content)
    .concat(extras, entry.recursive ? [recursiveText] : []).join("\n");
  const matches = (raw: string) => {
    const matcher = keyMatcher(raw, entry.caseSensitive ?? false, entry.wholeWord ?? false);
    return Boolean(matcher?.(raw.trim().startsWith("/") ? named : plain));
  };
  if (!entry.keys.some(matches)) {
    if (!entry.vectorized) return false;
    const vScore = options.vectorScores?.[entry.id];
    if (vScore !== undefined) {
      if (vScore < 0.2) return false;
    } else {
      const query = recent.map(m => m.content).join("\n");
      if (!query || relevance(entry.content, query) < 0.35) return false;
    }
  }
  const secondary = (entry.selective === false ? [] : entry.secondaryKeys ?? []).filter(k => k.trim());
  if (!secondary.length) return true;
  const hits = secondary.map(matches);
  switch (entry.selectiveLogic ?? "any") {
    case "all": return hits.every(Boolean);
    case "notAny": return !hits.some(Boolean);
    case "notAll": return !hits.every(Boolean);
    default: return hits.some(Boolean);
  }
}

export function resolveWorldInfo(entries: WorldInfoEntry[], card: CharacterCard, messages: ChatMessage[],
  persona: string, budget: number, model = "", encoding?: TokenizerEncoding, options: WorldScanOptions = {},
): { selected: WorldInfoEntry[]; reasons: Map<string, string>; effects: Record<string, WorldEffect> } {
  const sorted = [...entries].sort((a, b) => b.order - a.order);
  const selected: WorldInfoEntry[] = [], reasons = new Map<string, string>(), groups = new Set<string>();
  const effects = { ...(options.effects ?? {}) };
  const turn = messages.length;
  const baseSeed = messages.at(-1)?.id ?? "empty";
  // 预览时同一条消息结果稳定；regenerate 传入递增 attempt 以重新掷骰（对齐 ST 每次重roll重算概率）。
  const seed = options.attempt ? `${baseSeed}#${options.attempt}` : baseSeed;
  let used = 0, recursiveText = "";
  const maxLevel = Math.max(1, ...entries.map(e => bounded(e.delayUntilRecursion)));
  for (let pass = 0; pass < Math.min(1001, Math.max(5, maxLevel + 2)); pass++) {
    const candidates = sorted.filter(entry => {
      if (reasons.get(entry.id) === "已注入") return false;
      if (!entry.enabled) { reasons.set(entry.id, "已停用"); return false; }
      if (turn < bounded(entry.delay)) { reasons.set(entry.id, "尚未到启用轮次"); return false; }
      const effect = effects[entry.id];
      const sticky = Boolean(effect && turn > effect.activatedAt && turn <= effect.stickyUntil);
      if (!sticky && effect && turn > effect.activatedAt && turn <= effect.cooldownUntil) {
        reasons.set(entry.id, "冷却中"); return false;
      }
      if (entry.generationTypes?.length && !entry.generationTypes.includes(options.generationType ?? "normal")) {
        reasons.set(entry.id, "生成类型不匹配"); return false;
      }
      if (!sticky) {
        const level = bounded(entry.delayUntilRecursion);
        if (level && pass < level) { reasons.set(entry.id, "等待递归"); return false; }
        const direct = worldInfoMatches({ ...entry, recursive: false }, card, messages, persona, "", options);
        const recursive = pass > 0 && entry.recursive === true && !entry.excludeRecursion && Boolean(recursiveText) &&
          worldInfoMatches({ ...entry, recursive: true }, card, messages, persona, recursiveText, options);
        if ((level && !recursive) || (!direct && !recursive)) { reasons.set(entry.id, "未命中"); return false; }
        if (random(seed + ":" + entry.id) * 100 >= (entry.probability ?? 100)) {
          reasons.set(entry.id, "概率跳过"); return false;
        }
      }
      return true;
    });
    const groupNames = (e: WorldInfoEntry) => (e.group ?? "").split(",").map(s => s.trim().toLowerCase()).filter(Boolean);
    // Choose one candidate per group, respecting priority, scoring and sticky effects.
    const scores = (e: WorldInfoEntry) => e.keys.filter(k =>
      worldInfoMatches({ ...e, keys: [k], secondaryKeys: [], constant: false }, card, messages, persona, recursiveText, options)).length;
    const ranked = candidates.map(e => ({
      e, sticky: Boolean(effects[e.id] && turn > effects[e.id].activatedAt && turn <= effects[e.id].stickyUntil),
      score: e.useGroupScoring ? scores(e) : 0,
      roll: -Math.log(Math.max(1e-12, random(seed + ":group:" + e.id))) / Math.max(1, e.groupWeight ?? 100),
    })).sort((a, b) => Number(b.sticky) - Number(a.sticky) || Number(Boolean(b.e.groupOverride)) - Number(Boolean(a.e.groupOverride)) ||
      b.score - a.score || (a.e.groupOverride && b.e.groupOverride ? b.e.order - a.e.order : a.roll - b.roll));
    const winners = new Set<string>(), claimed = new Set(groups);
    for (const { e } of ranked) {
      const names = groupNames(e);
      if (names.some(name => claimed.has(name))) continue;
      winners.add(e.id);
      names.forEach(name => claimed.add(name));
    }
    let added = false;
    for (const entry of candidates) {
      if (!winners.has(entry.id)) { reasons.set(entry.id, "分组跳过"); continue; }
      let content = parseWorldDecorators(entry.content).content.trim();
      if (entry.maxTokens && entry.maxTokens > 0) content = truncateTokens(content, entry.maxTokens, model, encoding);
      const cost = countTokens(content, model, encoding);
      if (!content || (!entry.ignoreBudget && used + cost > budget)) { reasons.set(entry.id, "预算不足"); continue; }
      selected.push({ ...entry, content });
      reasons.set(entry.id, "已注入");
      groupNames(entry).forEach(name => groups.add(name));
      if (!entry.ignoreBudget) used += cost;
      const old = effects[entry.id];
      if (!old || turn > old.cooldownUntil) {
        const stickyUntil = turn + bounded(entry.sticky);
        effects[entry.id] = { activatedAt: turn, stickyUntil, cooldownUntil: stickyUntil + bounded(entry.cooldown) };
      }
      if (!entry.preventRecursion) recursiveText += "\n" + content;
      added = true;
    }
    if (!added && pass >= maxLevel) break;
  }
  return { selected: selected.sort((a, b) => a.order - b.order), reasons, effects };
}
