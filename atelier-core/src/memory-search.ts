import type { ChatMessage } from "./types.ts";

/** Local lexical index for mixed Chinese and Latin text. */
function terms(text: string): Set<string> {
  const result = new Set<string>();
  for (const word of text.toLowerCase().match(/[a-z0-9_]+|[\u3400-\u9fff]+/g) ?? []) {
    if (/^[a-z0-9_]+$/.test(word)) {
      if (word.length > 1) result.add(word);
      continue;
    }
    if (word.length === 1) result.add(word);
    for (let i = 0; i + 1 < word.length; i++) result.add(word.slice(i, i + 2));
  }
  return result;
}

export function relevance(text: string, query: string): number {
  const a = terms(text), b = terms(query);
  if (!a.size || !b.size) return 0;
  let hits = 0;
  for (const term of b) if (a.has(term)) hits++;
  return hits / Math.sqrt(b.size * Math.max(a.size, 1));
}

export interface MemoryHit {
  message: ChatMessage;
  score: number;
  chunk: string;
  chunkIndex: number;
}

/** Preserve paragraphs and split even unpunctuated text without breaking surrogate pairs. */
export function splitChunks(content: string): string[] {
  const chunks: string[] = [];
  let chunk = "";
  for (const sentence of content.match(/[^。！？.!?\n]+[。！？.!?\n]?|[。！？.!?\n]/gu) ?? []) {
    if (chunk && chunk.length + sentence.length > 700) {
      if (chunk.trim()) chunks.push(chunk.trim());
      chunk = "";
    }
    if (sentence.length <= 700) { chunk += sentence; continue; }
    for (const char of sentence) {
      if (chunk.length + char.length > 700) {
        if (chunk.trim()) chunks.push(chunk.trim());
        chunk = "";
      }
      chunk += char;
    }
  }
  if (chunk.trim()) chunks.push(chunk.trim());
  return chunks;
}

/** Hybrid retrieval with chunking, exact phrase boosts, durable-fact boosts and recency. */
export function retrieveMemory(messages: ChatMessage[], query: string, limit = 6): MemoryHit[] {
  const q = query.trim();
  if (!q) return [];
  const now = messages.length - 1;
  const hits: MemoryHit[] = [];
  for (let i = 0; i < messages.length; i++) {
    const message = messages[i];
    if (message.role === "system" || message.excludeFromContext || !message.content.trim()) continue;
    const chunks = splitChunks(message.content);
    for (let chunkIndex = 0; chunkIndex < chunks.length; chunkIndex++) {
      const chunk = chunks[chunkIndex];
      const lexical = relevance(chunk, q);
      const exact = chunk.toLowerCase().includes(q.toLowerCase()) ? 1.2 : 0;
      if (!lexical && !exact) continue;
      const age = now - i;
      const recency = 0.18 / (1 + age / 20);
      const durable = /承诺|约定|答应|身份|名字|关系|秘密|线索|任务|计划|remember|promise|secret/i.test(chunk) ? 0.12 : 0;
      const score = lexical + exact + recency + durable;
      if (score > 0.05) hits.push({ message, score, chunk, chunkIndex });
    }
  }
  const selected: MemoryHit[] = [];
  const seenMessages = new Set<string>();
  for (const hit of hits.sort((a, b) => b.score - a.score)) {
    // Prefer diverse messages, while allowing a second chunk when it is an exact hit.
    if (seenMessages.has(hit.message.id) && !hit.chunk.toLowerCase().includes(q.toLowerCase())) continue;
    selected.push(hit);
    seenMessages.add(hit.message.id);
    if (selected.length >= Math.max(1, limit)) break;
  }
  return selected;
}

export function searchMemory(messages: ChatMessage[], query: string, limit = 12) {
  return retrieveMemory(messages, query, limit).map(({ message, score }) => ({ message, score }));
}
