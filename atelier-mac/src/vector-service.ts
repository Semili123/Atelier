import type { WorldInfoEntry } from "@core/types.ts";
import type { AppSettings, ProviderConfig } from "./state.ts";
import { computeVectorScores, mergeVectorScores } from "./vector-world.ts";
import { cosineSimilarity, localEmbedText } from "./local-embed.ts";

interface CachedEntry { hash: number; vector: number[] }
const externalVectors = new Map<string, CachedEntry>();
let lastExternalQuery: { text: string; vector: number[] } | null = null;

function hashText(s: string): number {
  let h = 2166136261;
  for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619) >>> 0; }
  return h >>> 0;
}

export interface ResolvedVectorConfig {
  mode: "local" | "ollama" | "openai";
  baseUrl: string;
  apiKey: string;
  model: string;
}

export function resolveVectorConfig(settings: AppSettings, providers: ProviderConfig[]): ResolvedVectorConfig | null {
  const mode = settings.vectorMode ?? "local";
  if (mode === "local") return { mode: "local", baseUrl: "", apiKey: "", model: "local-feature-hash" };
  if (mode === "ollama") {
    const ollamaProvider = providers.find(p => p.protocol === "ollama");
    return { mode: "ollama", baseUrl: (settings.vectorBaseUrl || ollamaProvider?.baseUrl || "http://127.0.0.1:11434").trim(), apiKey: "", model: settings.vectorModel?.trim() || "nomic-embed-text" };
  }
  const active = providers.find(p => p.id === settings.activeProviderId) ?? providers[0];
  const baseUrl = (settings.vectorBaseUrl || active?.baseUrl || "").trim();
  if (!baseUrl) return null;
  return { mode: "openai", baseUrl, apiKey: "", model: settings.vectorModel?.trim() || "text-embedding-3-small" };
}

/** 获取向量得分：本地模式同步计算；外部模式使用已预热缓存（同步，保证提示词预览可用）。 */
export function getVectorScores(entries: WorldInfoEntry[], queryText: string, settings: AppSettings, apiKey = ""): Record<string, number> {
  if (settings.vectorSearchEnabled === false) return {};
  const localScores = computeVectorScores(entries, queryText);
  if ((settings.vectorMode ?? "local") === "local") return localScores;
  // 外部模式：同样融合本地基础分作为保底，已缓存的外部语义向量加权覆盖
  const extScores: Record<string, number> = {};
  if (lastExternalQuery && queryText.trim() && lastExternalQuery.text === queryText.trim()) {
    for (const e of entries) {
      if (!e.vectorized || !e.enabled) continue;
      const cached = externalVectors.get(e.id);
      if (cached && cached.hash === hashText(e.content)) {
        const s = cosineSimilarity(lastExternalQuery.vector, cached.vector);
        if (s >= 0.35) extScores[e.id] = Number(s.toFixed(4));
      }
    }
  }
  void apiKey;
  return mergeVectorScores(localScores, extScores);
}

/** 在生成前预热外部语义向量索引，并持久化到本地向量库。 */
export async function warmVectorIndex(entries: WorldInfoEntry[], queryText: string, config: ResolvedVectorConfig, apiKey = ""): Promise<void> {
  if (config.mode === "local" || !entries.length) return;
  const { invoke } = await import("./vector-bridge.ts");
  const pending = entries.filter(e => e.vectorized && e.enabled && externalVectors.get(e.id)?.hash !== hashText(e.content));
  if (pending.length) {
    const vectors = await invoke<number[][]>("embed_texts", {
      protocol: config.mode === "ollama" ? "ollama" : "openai",
      baseUrl: config.baseUrl, apiKey: apiKey || null, model: config.model, input: pending.map(e => e.content),
    });
    const items = pending.map((e, i) => ({ key: e.id, text: e.content, vector: vectors[i] })).filter(it => Array.isArray(it.vector) && it.vector.length > 0);
    pending.forEach((e, i) => { if (vectors[i]?.length) externalVectors.set(e.id, { hash: hashText(e.content), vector: vectors[i] }); });
    if (items.length) await invoke("vector_upsert", { namespace: "world", items }).catch(() => undefined);
  }
  if (queryText.trim() && lastExternalQuery?.text !== queryText.trim()) {
    const vectors = await invoke<number[][]>("embed_texts", {
      protocol: config.mode === "ollama" ? "ollama" : "openai",
      baseUrl: config.baseUrl, apiKey: apiKey || null, model: config.model, input: [queryText.trim()],
    });
    if (vectors[0]?.length) lastExternalQuery = { text: queryText.trim(), vector: vectors[0] };
  }
  void localEmbedText;
}
