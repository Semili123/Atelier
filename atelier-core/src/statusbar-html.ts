/** 状态栏 HTML 提取（纯函数）：从显示层文本中识别 <StatusBar> 块或正则替换生成的块级 HTML 面板，交给隔离 iframe，不直接注入主窗口 DOM。 */

function isStatusLikeBlock(html: string): boolean {
  if (html.length < 24) return false;
  return /<style\b|<script\b|\bclass\s*=|\bid\s*=|\bstyle\s*=|stat_data|StatusBar/i.test(html);
}

/** 扫描 <div>/<section> 配对，返回最外层 HTML 块区间（自动跳过嵌套子块）。 */
function outerHtmlSpans(text: string): Array<{ start: number; end: number }> {
  const re = /<(\/?)(div|section)\b[^>]*>/gi;
  const spans: Array<{ start: number; end: number }> = [];
  let depth = 0;
  let outerStart = -1;
  let m: RegExpExecArray | null;
  while ((m = re.exec(text)) !== null) {
    const closing = m[1] === "/";
    // 自闭合标签不入栈
    if (!closing && m[0].endsWith("/>")) continue;
    if (!closing) {
      if (depth === 0) outerStart = m.index;
      depth++;
    } else if (depth > 0) {
      depth--;
      if (depth === 0 && outerStart >= 0) {
        spans.push({ start: outerStart, end: m.index + m[0].length });
      }
    }
  }
  return spans;
}

export function extractStatusbarFromText(text: string, enabled = true): { cleanText: string; html?: string } {
  if (!text) return { cleanText: text };
  const htmlParts: string[] = [];
  let clean = text;
  // 1) 显式 <StatusBar> / <status_bar> 标签（即使内容很少也认为是状态栏）
  const explicitRe = /<(statusbar|status_bar)\b[^>]*>([\s\S]*?)<\/\1\s*>/gi;
  clean = clean.replace(explicitRe, (_full, _tag: string, inner: string) => {
    const body = inner.trim();
    if (body && htmlParts.join("").length + body.length <= 400 * 1024) htmlParts.push(body);
    return "";
  });

  // 2) 显示正则（markdownOnly）替换出来的 HTML 面板（含 class/id/style 等特征才提取，避免误伤普通 <div> 文本）
  if (enabled && htmlParts.length === 0 && /<(?:div|section)\b/i.test(clean)) {
    const spans = outerHtmlSpans(clean);
    let cursor = 0;
    let rebuilt = "";
    for (const sp of spans) {
      const block = clean.slice(sp.start, sp.end);
      if (isStatusLikeBlock(block) && htmlParts.join("").length + block.length <= 400 * 1024) {
        rebuilt += clean.slice(cursor, sp.start);
        cursor = sp.end;
        htmlParts.push(block);
      }
    }
    rebuilt += clean.slice(cursor);
    clean = rebuilt;
  }

  const cleanText = clean.replace(/\n{3,}/g, "\n\n").trim();
  const html = htmlParts.join("\n");
  return { cleanText, ...(html ? { html } : {}) };
}

/** 生成供状态栏脚本或调用方稳定识别的轻量哈希（FNV-1a 32 位十六进制）。 */
export function statusbarHash(text: string): string {
  let h = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 0x01000193);
  }
  return (h >>> 0).toString(16).padStart(8, "0");
}
