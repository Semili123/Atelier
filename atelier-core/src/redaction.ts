/** 涂黑解封标记解析（纯函数）：存档与上下文始终保留原文，仅显示层渲染黑条/乱码。 */

export interface RedactSegmentText {
  type: "text";
  text: string;
}

export interface RedactSegmentCover {
  type: "redact";
  /** 当前消息内的稳定序号（r0、r1…）。 */
  id: string;
  text: string;
  kind: "bar" | "glitch";
}

export type RedactToken = RedactSegmentText | RedactSegmentCover;

// 支持 <redact kind="glitch">词</redact>、<redact>词</redact>、[redact]词[/redact]、[[涂黑:词]]、[[redact:词]]
const REDACT_RE = /<redact(?:\s+kind\s*=\s*["']?(bar|glitch)["']?)?\s*>([\s\S]*?)<\/redact>|\[redact\]([\s\S]*?)\[\/redact\]|\[\[(?:涂黑|redact)[：:]([^\]\n]{1,80})\]\]/gi;

export function tokenizeRedactions(text: string, defaultKind: "bar" | "glitch" = "bar"): RedactToken[] {
  const tokens: RedactToken[] = [];
  let last = 0;
  let counter = 0;
  REDACT_RE.lastIndex = 0;
  for (const m of text.matchAll(REDACT_RE)) {
    const index = m.index ?? 0;
    const inner = (m[2] ?? m[3] ?? m[4] ?? "").trim();
    // 避免包含换行的大段包裹或空白，最多匹配 200 处。
    if (!inner || inner.length > 120 || inner.includes("\n\n") || counter >= 200) continue;
    if (index > last) tokens.push({ type: "text", text: text.slice(last, index) });
    const kind = m[1] === "glitch" ? "glitch" : m[1] === "bar" ? "bar" : defaultKind;
    tokens.push({ type: "redact", id: `r${counter++}`, text: inner, kind });
    last = index + m[0].length;
  }
  if (last < text.length) tokens.push({ type: "text", text: text.slice(last) });
  return tokens;
}

/** 私有区占位符（避开 format.ts 使用的 E000–E003），在 Markdown 渲染之后替换回安全按钮。 */
export function redactionPlaceholder(index: number): string {
  return `\uE100RED${index}\uE101`;
}

export function toPlaceholderText(tokens: RedactToken[]): string {
  let coverIndex = 0;
  return tokens.map(t => t.type === "text" ? t.text : redactionPlaceholder(coverIndex++)).join("");
}

export function stripRedactTags(text: string): string {
  return tokenizeRedactions(text).map(t => t.text).join("");
}
