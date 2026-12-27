/** 轻量确定性 BM25（中文单字 + 双字滑窗，英文/数字整词）与按分支隔离的历史召回冷却。 */

export function tokenizeForBm25(text: string): string[] {
  const tokens: string[] = [];
  const normalized = text.toLowerCase();
  // CJK 统一表意文字、平/片假名、谚文逐字 + 相邻双字；拉丁字母数字按词
  const segments = normalized.match(/[a-z0-9]+(?:['._-][a-z0-9]+)*|[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af]+/gu) ?? [];
  for (const segment of segments) {
    if (/^[a-z0-9]/i.test(segment)) {
      tokens.push(segment);
      continue;
    }
    const chars = Array.from(segment);
    for (let i = 0; i < chars.length; i++) {
      tokens.push(chars[i]);
      if (i + 1 < chars.length) tokens.push(chars[i] + chars[i + 1]);
    }
  }
  return tokens;
}

export interface Bm25Hit<T> {
  item: T;
  score: number;
}

export function rankBm25<T>(items: T[], query: string, textOf: (item: T) => string, k1 = 1.5, b = 0.75): Bm25Hit<T>[] {
  const queryTokens = [...new Set(tokenizeForBm25(query))];
  if (!items.length || !queryTokens.length) return [];
  const docs = items.map(item => {
    const tf = new Map<string, number>();
    const terms = tokenizeForBm25(textOf(item));
    for (const term of terms) tf.set(term, (tf.get(term) ?? 0) + 1);
    return { tf, len: Math.max(1, terms.length) };
  });
  const avgdl = docs.reduce((sum, doc) => sum + doc.len, 0) / docs.length || 1;
  const df = new Map<string, number>();
  for (const q of queryTokens) {
    let count = 0;
    for (const doc of docs) if (doc.tf.has(q)) count++;
    df.set(q, count);
  }
  const hits: Bm25Hit<T>[] = [];
  docs.forEach((doc, index) => {
    let score = 0;
    for (const q of queryTokens) {
      const freq = doc.tf.get(q) ?? 0;
      if (!freq) continue;
      const n = df.get(q) ?? 0;
      const idf = Math.log(1 + (docs.length - n + 0.5) / (n + 0.5));
      score += idf * ((freq * (k1 + 1)) / (freq + k1 * (1 - b + (b * doc.len) / avgdl)));
    }
    if (score > 0) hits.push({ item: items[index], score });
  });
  return hits.sort((a, b) => b.score - a.score);
}

export interface RecallCooldown {
  branchId: string;
  turn: number;
  hash: string;
  at: number;
}

/** 全文字读取后的冷却检查：同 branch、同内容 hash、10 个剧情轮内只返回摘要。 */
export function isRecallCoolingDown(record: RecallCooldown | undefined, branchId: string, turn: number, contentHash: string): boolean {
  if (!record || record.branchId !== branchId) return false;
  if (record.hash !== contentHash) return false;
  return turn - record.turn < 10;
}

/** 简易非安全哈希（同步、跨平台一致，用于检测原文是否被编辑过）。 */
export function textFingerprint(text: string): string {
  let h1 = 0x811c9dc5, h2 = 0x01000193;
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    h1 = Math.imul(h1 ^ c, 16777619);
    h2 = Math.imul(h2 ^ (c + i), 2246822519);
  }
  return `${(h1 >>> 0).toString(36)}${(h2 >>> 0).toString(36)}`;
}
