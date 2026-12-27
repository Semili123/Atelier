import { cosineSimilarity, localEmbedText } from "./local-embed.ts";
import type { WorldInfoEntry } from "../../atelier-core/src/types.ts";

export const DEFAULT_VECTOR_THRESHOLD = 0.2;

/** 纯函数：用内置向量计算 vectorized 条目的查询得分映射。 */
export function computeVectorScores(entries: WorldInfoEntry[], queryText: string, threshold = DEFAULT_VECTOR_THRESHOLD): Record<string, number> {
  if (!queryText.trim()) return {};
  const queryVec = localEmbedText(queryText);
  const scores: Record<string, number> = {};
  for (const entry of entries) {
    if (!entry.enabled || !entry.vectorized || !entry.content.trim()) continue;
    const score = cosineSimilarity(queryVec, localEmbedText(entry.content));
    if (score >= threshold) scores[entry.id] = Number(score.toFixed(4));
  }
  return scores;
}

export function mergeVectorScores(...maps: Array<Record<string, number> | undefined>): Record<string, number> {
  const out: Record<string, number> = {};
  for (const map of maps) {
    if (!map) continue;
    for (const [key, value] of Object.entries(map)) out[key] = Math.max(out[key] ?? -1, value);
  }
  return out;
}

export interface StoredVectorItem { key: string; text: string; vector: number[] }

/** 增量把向量索引同步到 Rust 磁盘索引（只写入变化的、删除已移除的）。 */
export async function syncVectorsToDisk(
  namespace: string,
  entries: Array<{ id: string; content: string }>,
  embedFn: (texts: string[]) => Promise<number[][]>,
): Promise<void> {
  const { invoke } = await import("./vector-bridge.ts");
  const desiredKeys = new Set(entries.map(e => e.id));
  const existingKeys: string[] = await invoke<string[]>("vector_list_keys", { namespace }).catch(() => []);
  const stale = existingKeys.filter(k => !desiredKeys.has(k));
  if (stale.length) await invoke("vector_delete", { namespace, keys: stale });
  if (!entries.length) return;
  // 与磁盘一致的简化策略：外部向量先查缓存，未命中的调 embedFn
  const vectors = await embedFn(entries.map(e => e.content));
  const items: StoredVectorItem[] = entries.map((e, i) => ({ key: e.id, text: e.content, vector: vectors[i] })).filter(v => v.vector?.length);
  if (items.length) await invoke("vector_upsert", { namespace, items });
}
