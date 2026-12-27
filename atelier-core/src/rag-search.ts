import type { ChatMessage, RagDocument } from "./types.ts";
import { relevance, splitChunks } from "./memory-search.ts";

export interface RagHit {
  sourceType: "message" | "document";
  sourceId: string;
  title: string;
  content: string;
  score: number;
  chunkIndex: number;
  source?: string;
  message?: ChatMessage;
  document?: RagDocument;
}

/** Use the same effective text as the prompt; never search for the reply being replaced. */
export function ragContext(messages: ChatMessage[], replaceId?: string, currentId?: string) {
  const history = messages.filter(m => m.id !== replaceId && m.role !== "system" &&
    (!m.excludeFromContext || m.id === currentId)).map(m => ({ ...m, content: m.contextContent ?? m.content }));
  let index = history.length - 1;
  while (index >= 0 && history[index].role !== "user") index--;
  return { query: history[index]?.content ?? "", history: history.slice(0, Math.max(0, index)) };
}

function scoreChunk(chunk: string, query: string, age = 0, durable = false): number {
  const exact = chunk.toLocaleLowerCase().includes(query.toLocaleLowerCase()) ? 1.2 : 0;
  const lexical = relevance(chunk, query);
  if (!exact && !lexical) return 0;
  const recency = age >= 0 ? 0.12 / (1 + age / 20) : 0;
  return lexical + exact + recency + (durable ? 0.1 : 0);
}

export function retrieveRag(
  messages: ChatMessage[],
  documents: RagDocument[],
  query: string,
  limit = 6,
  characterId?: string,
): RagHit[] {
  const q = query.trim();
  if (!q) return [];
  const hits: RagHit[] = [];
  const now = messages.length - 1;
  for (let i = 0; i < messages.length; i++) {
    const message = messages[i];
    if (message.role === "system" || message.excludeFromContext || !message.content.trim()) continue;
    for (const [chunkIndex, chunk] of splitChunks(message.content).entries()) {
      const score = scoreChunk(chunk, q, now - i, /承诺|约定|身份|名字|关系|秘密|任务|计划|remember|promise|secret/i.test(chunk));
      if (score > 0.05) hits.push({ sourceType: "message", sourceId: message.id, title: message.role === "user" ? "用户消息" : "角色消息", content: chunk, score, chunkIndex, message });
    }
  }
  for (const document of documents) {
    if (!document.enabled || (document.characterId && document.characterId !== characterId)) continue;
    for (const [chunkIndex, chunk] of splitChunks(document.content).entries()) {
      const score = scoreChunk(chunk, q, -1, true);
      if (score > 0.05) hits.push({ sourceType: "document", sourceId: document.id, title: document.title, content: chunk, score, chunkIndex, source: document.source, document });
    }
  }
  const selected: RagHit[] = [];
  const seen = new Set<string>();
  const seenText = new Set<string>();
  for (const hit of hits.sort((a, b) => b.score - a.score)) {
    const key = `${hit.sourceType}:${hit.sourceId}`;
    if (seen.has(key) && !hit.content.toLocaleLowerCase().includes(q.toLocaleLowerCase())) continue;
    if (seenText.has(hit.content)) continue;
    seenText.add(hit.content);
    selected.push(hit);
    seen.add(key);
    if (selected.length >= Math.max(1, limit)) break;
  }
  return selected;
}
