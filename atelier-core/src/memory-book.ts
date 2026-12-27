/** 记忆簿：按轮事实条目、相关度召回、去重合并与模型提取结果解析（纯函数）。 */
import type { MemoryBookEntry, MemoryFactCategory } from "./types.ts";

const CATEGORIES: MemoryFactCategory[] = ["fact", "relationship", "item", "location", "event", "promise"];

export const MEMORY_CATEGORY_LABEL: Record<MemoryFactCategory, string> = {
  fact: "事实", relationship: "关系", item: "物品", location: "地点", event: "事件", promise: "约定",
};

export function normalizeMemoryBookEntries(raw: unknown): MemoryBookEntry[] {
  if (!Array.isArray(raw)) return [];
  const out: MemoryBookEntry[] = [];
  for (const item of raw.slice(0, 400)) {
    if (!item || typeof item !== "object") continue;
    const o = item as Partial<MemoryBookEntry>;
    if (typeof o.content !== "string" || !o.content.trim()) continue;
    const now = new Date().toISOString();
    out.push({
      id: typeof o.id === "string" && o.id ? o.id : `mem-${out.length}-${now.slice(-4)}`,
      content: o.content.replace(/\s+/g, " ").trim().slice(0, 500),
      category: CATEGORIES.includes(o.category as MemoryFactCategory) ? o.category as MemoryFactCategory : "fact",
      pinned: Boolean(o.pinned),
      enabled: o.enabled !== false,
      ...(typeof o.turnIndex === "number" ? { turnIndex: o.turnIndex } : {}),
      ...(typeof o.sourceMessageId === "string" ? { sourceMessageId: o.sourceMessageId } : {}),
      createdAt: typeof o.createdAt === "string" ? o.createdAt : now,
      updatedAt: typeof o.updatedAt === "string" ? o.updatedAt : now,
    });
  }
  return out;
}

/** 抽取中英文检索词：拉丁词 + 中文连续段与二字词（bigram）。 */
export function tokenizeMemoryQuery(text: string): Set<string> {
  const terms = new Set<string>();
  const lower = text.toLowerCase();
  for (const m of lower.matchAll(/[a-z0-9]{2,}/g)) terms.add(m[0]);
  for (const m of lower.matchAll(/[一-鿿]+/g)) {
    const run = m[0];
    for (let i = 0; i < run.length; i++) {
      if (i + 2 <= run.length) terms.add(run.slice(i, i + 2));
      if (run.length <= 6) terms.add(run);
    }
  }
  return terms;
}

/** 固定条目始终召回，其余按与当前上下文的相关度打分召回前 limit 条；输出按剧情创建顺序排列便于阅读。 */
export function recallMemoryBookEntries(entries: MemoryBookEntry[], queryText: string, limit = 10): MemoryBookEntry[] {
  const terms = tokenizeMemoryQuery(queryText);
  const enabled = entries.filter(e => e.enabled && e.content.trim());
  const scored = enabled.map((e, idx) => {
    let score = e.pinned ? 100 : 0;
    if (terms.size) {
      for (const t of terms) {
        if (e.content.toLowerCase().includes(t)) score += Math.min(6, t.length);
      }
    }
    // 新近条目有轻微加成，避免旧无关事实压过当下线索
    score += Math.min(2, idx * 0.005);
    return { entry: e, score, idx };
  });
  const picked = scored.filter(s => s.score >= 6 || s.entry.pinned)
    .sort((a, b) => b.score - a.score || a.idx - b.idx)
    .slice(0, Math.max(1, Math.min(30, limit)));
  return picked.sort((a, b) => a.idx - b.idx).map(s => s.entry);
}

export function formatMemoryBookPrompt(entries: MemoryBookEntry[]): string {
  if (!entries.length) return "";
  const lines = entries.map(e => `- [${MEMORY_CATEGORY_LABEL[e.category]}]${e.pinned ? "📌" : ""} ${e.content}`);
  return `<memory_book>\n以下是从剧情中沉淀的已确认事实（固定与相关条目，叙事不得与之矛盾，也不要向玩家复述这份清单）：\n${lines.join("\n")}\n</memory_book>`;
}

function normalizeFactKey(text: string): string {
  return text.toLowerCase().replace(/[\s\p{P}\p{S}]/gu, "");
}

/** 中文友好的二元 Dice 相似度，用于去重。 */
export function factSimilarity(a: string, b: string): number {
  const ka = normalizeFactKey(a);
  const kb = normalizeFactKey(b);
  if (!ka || !kb) return 0;
  if (ka === kb) return 1;
  if (ka.length >= 6 && kb.includes(ka)) return 0.92;
  if (kb.length >= 6 && ka.includes(kb)) return 0.92;
  const grams = (s: string) => {
    const set = new Set<string>();
    for (let i = 0; i < s.length - 1; i++) set.add(s.slice(i, i + 2));
    if (!set.size) set.add(s);
    return set;
  };
  const ga = grams(ka);
  const gb = grams(kb);
  let inter = 0;
  for (const g of ga) if (gb.has(g)) inter++;
  return (2 * inter) / (ga.size + gb.size);
}

export function isDuplicateMemoryFact(existing: MemoryBookEntry[], content: string): boolean {
  return existing.some(e => factSimilarity(e.content, content) >= 0.78);
}

/** 从后台模型回复解析事实条目（兼容 {facts:[...]}、纯数组、JSON 代码块或 Markdown 项目符号）。 */
export function parseMemoryBookFacts(raw: string): Array<{ content: string; category: MemoryFactCategory }> {
  const out: Array<{ content: string; category: MemoryFactCategory }> = [];
  const cleaned = raw.replace(/<think>[\s\S]*?<\/think>/gi, "").replace(/```(?:json)?/gi, "");
  const tryJson = (str: string): boolean => {
    try {
      const parsed = JSON.parse(str) as unknown;
      const arr = Array.isArray(parsed) ? parsed
        : Array.isArray((parsed as { facts?: unknown[] })?.facts) ? (parsed as { facts: unknown[] }).facts
          : Array.isArray((parsed as { entries?: unknown[] })?.entries) ? (parsed as { entries: unknown[] }).entries
            : null;
      if (!arr) return false;
      for (const item of arr) {
        const obj = item && typeof item === "object" ? item as Record<string, unknown> : undefined;
        const content = (obj ? obj.content ?? obj.fact ?? obj.text : item);
        if (typeof content !== "string") continue;
        const c = content.replace(/\s+/g, " ").trim().replace(/^[-*•]\s*/, "").slice(0, 400);
        if (c.length < 3) continue;
        const cat = obj && CATEGORIES.includes(obj.category as MemoryFactCategory) ? obj.category as MemoryFactCategory : "fact";
        if (!out.some(o => o.content === c)) out.push({ content: c, category: cat });
        if (out.length >= 30) break;
      }
      return out.length > 0;
    } catch { return false; }
  };
  const sObj = cleaned.indexOf("{");
  if (sObj >= 0 && cleaned.lastIndexOf("}") > sObj) tryJson(cleaned.slice(sObj, cleaned.lastIndexOf("}") + 1));
  if (!out.length) {
    const sArr = cleaned.indexOf("[");
    if (sArr >= 0 && cleaned.lastIndexOf("]") > sArr) tryJson(cleaned.slice(sArr, cleaned.lastIndexOf("]") + 1));
  }
  if (!out.length) {
    for (const line of cleaned.split(/\n+/)) {
      const c = line.replace(/^\s*(?:[-*•]|\d+[.、)])\s*/, "").trim();
      if (c.length >= 4 && c.length <= 400 && !/没有|无新|无需|以上/.test(c.slice(0, 8))) {
        out.push({ content: c, category: "fact" });
      }
      if (out.length >= 20) break;
    }
  }
  return out;
}

export function buildMemoryBookExtractPrompt(input: {
  characterName: string;
  existing: MemoryBookEntry[];
  messages: Array<{ role: string; content: string }>;
}): Array<{ role: "system" | "user"; content: string }> {
  const existingList = input.existing.slice(-30).map(e => `- ${e.content}`).join("\n");
  const recent = input.messages.slice(-6).map(m => `${m.role === "user" ? "玩家" : input.characterName}：${m.content.slice(0, 1200)}`).join("\n");
  return [
    {
      role: "system",
      content: [
        "你是剧情事实记录员。从最近几轮对话里提炼已经发生、值得长期记住的具体事实（人物关系变化、获得/失去的物品、到达或离开的地点、关键事件、约定承诺、重要情报）。",
        "不要写主观情绪泛谈、不要复述临时动作细节、不要编造未发生的事。每条控制在 40 字内、主语明确。",
        "只输出 JSON：{\"facts\":[{\"content\":\"...\",\"category\":\"fact|relationship|item|location|event|promise\"}]}。若没有新事实，返回 {\"facts\":[]}。",
      ].join("\n"),
    },
    {
      role: "user",
      content: `角色：${input.characterName}\n\n已记录的事实（不要重复）：\n${existingList || "（暂无）"}\n\n最近剧情：\n${recent}`,
    },
  ];
}
