import { relevance } from "./memory-search.ts";
import type { ChatMessage } from "./types.ts";

type Counter = (text: string) => number;
type Turn = { messages: ChatMessage[]; index: number; cost: number; score: number };
const cues = /承诺|约定|答应|决定|身份|名字|姓名|关系|秘密|线索|发现|记住|记得|约会|结婚|离开|失去|死亡|任务|计划|约好|誓言|真相|设定|promise|secret|decided|remember|identity|relationship/gi;

function cost(message: ChatMessage, count: Counter): number {
  return count(message.content) + 4 + (message.promptInstruction ? count(message.promptInstruction) + 4 : 0);
}

function clip(text: string, budget: number, count: Counter): string {
  let low = 0, high = text.length;
  while (low < high) {
    const mid = Math.ceil((low + high) / 2);
    if (count(text.slice(0, mid)) <= budget) low = mid;
    else high = mid - 1;
  }
  if (low && /[\uD800-\uDBFF]/.test(text[low - 1])) low--;
  return text.slice(0, low).trim();
}

function importance(text: string, anchors: string[]): number {
  const hits = text.match(cues)?.length ?? 0;
  const lower = text.toLowerCase();
  return Math.min(hits, 6) * 3 + anchors.reduce((sum, a) => sum + (lower.includes(a) ? 2 : 0), 0);
}

/** Select a bounded, chronological projection. Stored messages are never modified. */
export function selectHistory(
  messages: ChatMessage[], budget: number, enhanced: boolean, count: Counter, anchorText = "",
): { messages: ChatMessage[]; droppedHistoryCount: number } {
  const turns: Turn[] = [];
  for (const message of messages) {
    if (!turns.length || message.role === "user") {
      turns.push({ messages: [], index: turns.length, cost: 0, score: 0 });
    }
    const turn = turns[turns.length - 1];
    turn.messages.push(message);

  }
  let left = Math.max(0, budget);
  const selected = new Map<number, ChatMessage[]>();
  const candidates: Turn[] = [];
  let scanned = 0;
  const limit = enhanced ? 200 : 25;
  for (let i = turns.length - 1; i >= Math.max(0, turns.length - limit); i--) {
    const turn = turns[i];
    turn.cost = turn.messages.reduce((sum, message) => sum + cost(message, count), 0);
    if (enhanced && scanned + turn.cost > 200000) break;
    scanned += turn.cost;
    const age = turns.length - 1 - i;
    if (!enhanced || (age < 12 && (turn.cost <= left * 0.5 || age < 6))) {
      if (turn.cost <= left) {
        selected.set(i, turn.messages);
        left -= turn.cost;
        continue;
      }
    }
    if (enhanced) candidates.push(turn);
  }
  if (enhanced && left > 0) {
    const anchors = anchorText.toLowerCase().split(/[\s，。；、：,.;:]+/u)
      .filter((s) => s.length >= 2 && s.length <= 24).slice(0, 16);
    for (const turn of candidates) {
      const age = turns.length - 1 - turn.index;
      const text = turn.messages.map((m) => m.content).join("\n");
      turn.score = importance(text, anchors) + 18 * relevance(text, anchorText) + 8 / (1 + age / 15);
    }
    candidates.sort((a, b) => b.score - a.score || b.index - a.index);
    for (const turn of candidates) {
      if (left < 12) break;
      const age = turns.length - 1 - turn.index;
      const allowance = Math.min(left, age < 25 ? 384 : age < 75 ? 256 : 160);
      let available = allowance;
      const compact: ChatMessage[] = [];
      for (const message of turn.messages) {
        if (available < 8) break;
        // Old transient instructions should not be replayed as current instructions.
        const plain = { ...message, promptInstruction: undefined };
        const sentenceBudget = Math.max(0, Math.floor(available / (turn.messages.length - compact.length)) - 4);
        const sentences = message.content.match(/[^。！？.!?\n]+[。！？.!?]?/gu) ?? [];
        const ranked = sentences.map((s, i) => ({ s, i, score: importance(s, anchors) }))
          .sort((a, b) => b.score - a.score || a.i - b.i);
        const picked: typeof ranked = [];
        let room = sentenceBudget;
        for (const sentence of ranked) {
          const size = count(sentence.s);
          if (size <= room) { picked.push(sentence); room -= size; }
          else if (!picked.length && room > 0) {
            picked.push({ ...sentence, s: clip(sentence.s, room, count) });
            room = 0;
          }
          if (!room) break;
        }
        const content = picked.sort((a, b) => a.i - b.i).map((s) => s.s.trim()).filter(Boolean).join("\n");
        if (!content) continue;
        const projected = { ...plain, content };
        const size = cost(projected, count);
        if (size <= available) { compact.push(projected); available -= size; }
      }
      if (compact.length) {
        selected.set(turn.index, compact);
        left -= allowance - available;
      }
    }
  }
  const kept = [...selected.entries()].sort(([a], [b]) => a - b).flatMap(([, ms]) => ms);
  return { messages: kept, droppedHistoryCount: messages.length - kept.length };
}
