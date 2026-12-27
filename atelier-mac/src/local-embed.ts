/** 纯本地、确定性的特征向量编码器（384 维，L2 归一化），无需外部模型即可做向量相似度检索。 */
const DIMENSIONS = 384;

function hash32(str: string, seed = 2166136261): number {
  let h = seed >>> 0;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 16777619) >>> 0;
  }
  return h >>> 0;
}

function addFeature(vec: Float64Array, key: string, weight: number): void {
  const h1 = hash32(key);
  const idx = h1 % DIMENSIONS;
  const sign = hash32(key, 0x9e3779b9) & 1 ? 1 : -1;
  vec[idx] += weight * sign;
  // 第二投影降低碰撞
  const idx2 = hash32(key, 0x85ebca6b) % DIMENSIONS;
  vec[idx2] += weight * 0.5;
}

export function localEmbedText(text: string): number[] {
  const vec = new Float64Array(DIMENSIONS);
  const clean = (text || "").toLowerCase().normalize("NFKC");
  const words = clean.match(/[a-z0-9_]+/g) ?? [];
  for (const w of words) {
    addFeature(vec, `w:${w}`, 2.2);
    if (w.length > 4 && w.endsWith("s")) addFeature(vec, `w:${w.slice(0, -1)}`, 1.0);
  }
  const han = clean.match(/[㐀-鿿]/g) ?? [];
  for (let i = 0; i < han.length; i++) {
    addFeature(vec, `c1:${han[i]}`, 1.0);
    if (i + 1 < han.length) addFeature(vec, `c2:${han[i]}${han[i + 1]}`, 2.0);
    if (i + 2 < han.length) addFeature(vec, `c3:${han[i]}${han[i + 1]}${han[i + 2]}`, 1.4);
  }
  // 字符邻接三元组（捕捉非汉字混合片段）
  const compact = clean.replace(/\s+/g, "");
  for (let i = 0; i + 3 <= compact.length; i++) addFeature(vec, `t:${compact.slice(i, i + 3)}`, 0.6);
  let norm = 0;
  for (let i = 0; i < DIMENSIONS; i++) norm += vec[i] * vec[i];
  norm = Math.sqrt(norm) || 1;
  return Array.from(vec, v => Number((v / norm).toFixed(6)));
}

export function cosineSimilarity(a: number[], b: number[]): number {
  if (!a.length || a.length !== b.length) return 0;
  let dot = 0, na = 0, nb = 0;
  for (let i = 0; i < a.length; i++) { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i]; }
  return na && nb ? dot / (Math.sqrt(na) * Math.sqrt(nb)) : 0;
}
