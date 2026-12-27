/** 基于 CJK bigram BM25 的跨轮回召，带分支隔离与内容哈希冷却（Pull 式补充摘要细节）。 */
import type { ChatMessage } from "./types.ts";
import { isRecallCoolingDown, rankBm25, textFingerprint, type RecallCooldown } from "./bm25.ts";

export interface HistoryRecallItem {
  messageId: string;
  role: string;
  turn: number;
  excerpt: string;
  full: boolean;
}

export interface HistoryRecallResult {
  items: HistoryRecallItem[];
  text: string;
  /** 生成后需要持久化的冷却记录（只有实际发送、非预览时才写回会话）。 */
  nextCooldowns: Record<string, RecallCooldown>;
}

function cleanProse(text: string): string {
  return text.replace(/\s+/g, " ").trim();
}

function aroundHit(content: string, query: string, radius = 70, maxLength = 360): string {
  const plain = cleanProse(content);
  if (plain.length <= maxLength) return plain;
  const lower = plain.toLowerCase();
  const words = query.toLowerCase().split(/\s+/).filter(w => w.length >= 2).slice(0, 5);
  let pos = -1;
  for (const word of words) {
    const idx = lower.indexOf(word);
    if (idx >= 0 && (pos < 0 || idx < pos)) pos = idx;
  }
  if (pos < 0) return `${plain.slice(0, maxLength)}…`;
  const start = Math.max(0, pos - radius);
  const end = Math.min(plain.length, pos + radius * 2);
  return `${start > 0 ? "…" : ""}${plain.slice(start, end)}${end < plain.length ? "…" : ""}`;
}

export function recallHistoryTurns(
  messages: ChatMessage[],
  query: string,
  options: {
    branchId: string;
    cooldowns?: Record<string, RecallCooldown>;
    limit?: number;
    /** 跳过最近多少条消息（这些本来就在近期上下文里，不需要重复召回）。 */
    skipRecent?: number;
  },
): HistoryRecallResult {
  const limit = Math.max(1, Math.min(8, options.limit ?? 3));
  const q = query.trim();
  const skipRecent = options.skipRecent ?? 8;
  if (!q || !options.branchId) return { items: [], text: "", nextCooldowns: {} };
  const candidates = messages
    .map((message, index) => ({ message, turn: index + 1 }))
    .filter(({ message, turn }) => message.role !== "system" && !message.excludeFromContext &&
      cleanProse(message.content).length > 0 && turn <= messages.length - skipRecent);
  if (!candidates.length) return { items: [], text: "", nextCooldowns: {} };

  const ranked = rankBm25(candidates, q, c => c.message.content).slice(0, limit * 2);
  const items: HistoryRecallItem[] = [];
  const nextCooldowns: Record<string, RecallCooldown> = {};
  for (const { item } of ranked) {
    if (items.length >= limit) break;
    const fullText = item.message.content;
    const hash = textFingerprint(fullText);
    const prev = options.cooldowns?.[item.message.id];
    const cooling = isRecallCoolingDown(prev, options.branchId, candidates.length, hash);
    const excerpt = aroundHit(fullText, q, 70, cooling ? 140 : 360);
    items.push({ messageId: item.message.id, role: item.message.role, turn: item.turn, excerpt, full: !cooling });
    if (!cooling) {
      nextCooldowns[item.message.id] = { branchId: options.branchId, turn: candidates.length, hash, at: Date.now() };
    }
  }
  const text = items.length
    ? `<history_recall>\n以下是当前剧情分支中已经发生过的历史片段（仅供回忆细节，禁止重演旧台词或把旧事件当成新发生）：\n${
        items.map(item => `- [第 ${item.turn} 条 · ${item.role === "user" ? "玩家" : "角色"}${item.full ? "" : "（已读摘要复查）"}] ${item.excerpt}`).join("\n")
      }\n</history_recall>`
    : "";
  return { items, text, nextCooldowns };
}
