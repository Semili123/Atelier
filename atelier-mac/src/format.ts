/** 纯展示辅助：HTML 转义、日期与头像样式、富文本渲染。无应用状态依赖。 */
import type { CharacterCard } from "@core/types.ts";

export function escapeHtml(text: string): string {
  return text
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

export const pad2 = (n: number) => String(n).padStart(2, "0");

export function parseDate(iso: string): Date | null {
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? null : d;
}

export function fmtStart(iso: string): string {
  const d = parseDate(iso);
  if (!d) return "—";
  return `${d.getMonth() + 1}月${d.getDate()}日 ${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
}

export function fmtDay(iso: string): string {
  const d = parseDate(iso);
  if (!d) return "";
  return `${d.getMonth() + 1}月${d.getDate()}日`;
}

export function hexToRgb(hex: string): [number, number, number] {
  const v = hex.replace("#", "");
  return [parseInt(v.slice(0, 2), 16), parseInt(v.slice(2, 4), 16), parseInt(v.slice(4, 6), 16)];
}

export function contrastOn(r: number, g: number, b: number): string {
  const lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255;
  return lum > 0.68 ? "#1d1d1f" : "#ffffff";
}

export const AVATAR_PALETTES = [
  ["#f43f6b", "#ff8fa6"],
  ["#ff8a3d", "#ffc069"],
  ["#12a594", "#66d9c9"],
  ["#2f7cf6", "#7cc0ff"],
  ["#7c5cf7", "#b79cff"],
  ["#e05fa8", "#ffa3d6"],
];

export function avatarStyle(name: string): string {
  let hash = 0;
  for (const ch of name) hash = (hash * 31 + ch.codePointAt(0)!) >>> 0;
  const [a, b] = AVATAR_PALETTES[hash % AVATAR_PALETTES.length];
  return `background: linear-gradient(140deg, ${a}, ${b})`;
}

export function avatarInner(char: CharacterCard): string {
  if (char.avatarUrl) {
    return `<img class="avatar-img" src="${escapeHtml(char.avatarUrl)}" alt="" draggable="false" />`;
  }
  return escapeHtml(char.name.slice(0, 1));
}

export function colorDialogue(escaped: string): string {
  return escaped.replace(/“[^”\n]*”|「[^」\n]*」|『[^』\n]*』|&quot;(?:(?!&quot;)[^\n])*&quot;/g,
    (quote) => `<span class="dialogue">${quote}</span>`);
}


const SAFE_HTML_TAGS = new Set([
  "b", "strong", "i", "em", "u", "s", "strike", "del", "ins", "mark", "small", "sub", "sup",
  "p", "br", "hr", "div", "span", "section", "details", "summary", "blockquote", "pre", "code",
  "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "table", "thead", "tbody", "tfoot",
  "tr", "th", "td", "font", "center", "a",
]);
const DROP_CONTENT_TAGS = new Set(["script", "style", "iframe", "object", "embed", "applet", "form", "textarea", "select", "link", "meta", "base", "noscript"]);
const VOID_TAGS = new Set(["br", "hr"]);
const SAFE_ATTRS = new Set(["class", "title", "align", "colspan", "rowspan", "open"]);
const SAFE_CSS = new Set(["color", "background-color", "font-weight", "font-style", "text-align", "text-decoration", "font-size", "font-family"]);

function safeStyle(raw: string): string {
  const out: string[] = [];
  for (const part of raw.split(";")) {
    const idx = part.indexOf(":");
    if (idx < 0) continue;
    const prop = part.slice(0, idx).trim().toLowerCase();
    const value = part.slice(idx + 1).trim();
    if (!SAFE_CSS.has(prop) || !value) continue;
    if (/url\s*\(|expression\s*\(|@import|javascript:|[<>]/i.test(value)) continue;
    if (prop === "font-family" && /[()]/.test(value)) continue;
    out.push(`${prop}:${value.replace(/\s+/g, " ")}`);
  }
  return out.join(";");
}

function safeAttrs(tag: string, attrText: string): string {
  const attrs: string[] = [];
  const re = /([a-zA-Z-]+)(?:\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+)))?/g;
  for (const m of attrText.matchAll(re)) {
    const name = m[1].toLowerCase();
    const rawValue = m[3] ?? m[4] ?? m[5] ?? "";
    if (name.startsWith("on")) continue;
    if (name === "style") {
      const css = safeStyle(rawValue);
      if (css) attrs.push(`style="${escapeHtml(css)}"`);
      continue;
    }
    if (name === "href" && tag === "a") {
      const clean = rawValue.trim().replace(/[\u0000-\u0020]+/g, "");
      if (/^https?:\/\//i.test(clean)) attrs.push(`href="${escapeHtml(clean)}"`, 'target="_blank"', 'rel="noopener noreferrer"');
      continue;
    }
    if (SAFE_ATTRS.has(name)) {
      if (rawValue) attrs.push(`${name}="${escapeHtml(rawValue)}"`);
      else if (name === "open") attrs.push("open");
    }
  }
  return attrs.length ? " " + attrs.join(" ") : "";
}

/** 白名单 HTML 净化：普通文本转义，危险标签连同内容移除，未知标签转义显示，自动闭合栈内标签。 */
export function sanitizeHtml(input: string): string {
  if (!input) return "";
  let out = "";
  const stack: string[] = [];
  let i = 0;
  while (i < input.length) {
    const lt = input.indexOf("<", i);
    if (lt < 0) { out += escapeHtml(input.slice(i)); break; }
    if (lt > i) out += escapeHtml(input.slice(i, lt));
    if (input.startsWith("<!--", lt)) {
      const end = input.indexOf("-->", lt + 4);
      i = end < 0 ? input.length : end + 3;
      continue;
    }
    if (!/^<\/?[a-zA-Z]/.test(input.slice(lt, lt + 3))) {
      out += "&lt;";
      i = lt + 1;
      continue;
    }
    // 找到闭合 >（跳过引号内部）
    let p = lt + 1, quote = "";
    while (p < input.length) {
      const ch = input[p];
      if (quote) { if (ch === quote) quote = ""; }
      else if (ch === '"' || ch === "'") quote = ch;
      else if (ch === ">") break;
      p++;
    }
    if (p >= input.length) { out += escapeHtml(input.slice(lt)); break; }
    const rawTag = input.slice(lt, p + 1);
    const inner = rawTag.slice(1, -1).trim();
    const closing = inner.startsWith("/");
    const body = closing ? inner.slice(1).trim() : inner;
    const nameMatch = body.match(/^([a-zA-Z0-9-]+)/);
    const tag = nameMatch ? nameMatch[1].toLowerCase() : "";
    i = p + 1;
    if (DROP_CONTENT_TAGS.has(tag)) {
      if (!closing) {
        const rest = input.slice(i);
        const closeRe = new RegExp(`<\\s*/\\s*${tag}\\s*>`, "i");
        const cm = closeRe.exec(rest);
        i = cm ? i + cm.index + cm[0].length : input.length;
      }
      continue;
    }
    if (!SAFE_HTML_TAGS.has(tag)) {
      out += escapeHtml(rawTag);
      continue;
    }
    if (closing) {
      const pos = stack.lastIndexOf(tag);
      if (pos >= 0) {
        while (stack.length > pos) out += `</${stack.pop()}>`;
      }
      continue;
    }
    const selfClose = inner.endsWith("/") || VOID_TAGS.has(tag);
    const attrs = safeAttrs(tag, body.slice(tag.length).replace(/\/\s*$/, ""));
    out += `<${tag}${attrs}>`;
    if (!selfClose) stack.push(tag);
  }
  while (stack.length) out += `</${stack.pop()}>`;
  return out;
}

export function renderRichText(rawText: string): string {
  if (!rawText.trim()) return "";
  const safeTags: string[] = [];
  const blocks: string[] = [];
  const inlineCodes: string[] = [];
  const keepCode = (code: string, cls = "") => {
    inlineCodes.push(cls ? `<code class="${cls}">${code}</code>` : `<code>${code}</code>`);
    return `\uE001${inlineCodes.length - 1}\uE002`;
  };
  const keepBlock = (code: string) => {
    blocks.push(`<pre class="md-code"><code>${code}</code></pre>`);
    return `\n\uE000${blocks.length - 1}\uE003\n`;
  };
  const keepCardScriptBlock = (body: string) => {
    const hosts = [...new Set([...body.matchAll(/https?:\/\/([^/\s'"<>)]+)/g)].map(m => m[1]).filter(Boolean))].slice(0, 2);
    blocks.push(`<div class="md-card-script" role="note"><strong>角色卡前端脚本未执行</strong><span>此区块依赖 SillyTavern 前端脚本${hosts.length ? `（${escapeHtml(hosts.join("、"))}）` : ""}渲染。Atelier 不会直接执行远程脚本，因此在这里以占位提示替代原始代码。</span></div>`);
    return `\n\uE000${blocks.length - 1}\uE003\n`;
  };
  const isCardScriptBlock = (lang: string, body: string) => {
    const normalized = lang.trim().toLowerCase();
    const htmlLike = !normalized || ["html", "htm", "xml", "svg", "js", "javascript"].includes(normalized);
    if (!htmlLike) return false;
    return /\$\s*\(\s*['"]body['"]\s*\)\.load\s*\(/i.test(body) ||
      /<script[^>]+\bsrc\s*=\s*['"]https?:\/\//i.test(body) ||
      /StatusPlaceHolderImpl/i.test(body);
  };

  // 1. 先转义全文（所有后续拼接内容均已转义）
  // 1. 先抽取围栏代码块并转义内容（代码块内的 <script> 原样展示，不当正文清理）
  // 角色卡常见的前端脚本区块（开场页/状态栏/变量更新）不执行，降级为可读占位提示而不是展示原始 JS 代码块。
  const codeStaged = rawText.replace(/```([^\n`]*)\n([\s\S]*?)(?:```|$)/g, (_m, lang, body) => {
    const raw = String(body).replace(/\n$/, "");
    return isCardScriptBlock(String(lang), raw) ? keepCardScriptBlock(raw) : keepBlock(escapeHtml(raw));
  });
  // 2. 再对其余文本做白名单 HTML 净化（内部已对普通文本转义）
  const text = sanitizeHtml(codeStaged);
  // 3. 安全 HTML 标签抽成占位符避免被 Markdown 处理
  const tagProtected = text.replace(/<\/?[a-zA-Z][^>]*>/g, (tagStr) => {
    safeTags.push(tagStr);
    return `\uE004${safeTags.length - 1}\uE005`;
  });
  const escaped = tagProtected;
  // 2. 行内代码保护
  const inlineProtected = escaped.replace(/`([^`\n]+)`/g, (_m, code) => keepCode(String(code)));

  const inline = (input: string, withDialogue = true): string => {
    let out = input
      .replace(/\[([^\]\n]+)\]\((https?:\/\/[^\s)]+)\)/gi, '<a href="$2" target="_blank" rel="noopener noreferrer">$1</a>')
      .replace(/\*\*([^*\n]+)\*\*/g, "<strong>$1</strong>")
      .replace(/~~([^~\n]+)~~/g, "<del>$1</del>")
      .replace(/(^|[^*\w])\*([^*\n]+)\*(?![\w*])/g, "$1<em>$2</em>");
    if (withDialogue) out = colorDialogue(out);
    return out;
  };
  const restore = (html: string): string => html
    .replace(/\uE001(\d+)\uE002/g, (_m, n) => inlineCodes[Number(n)] ?? "")
    .replace(/\uE000(\d+)\uE003/g, (_m, n) => blocks[Number(n)] ?? "")
    .replace(/\uE004(\d+)\uE005/g, (_m, n) => safeTags[Number(n)] ?? "");

  const lines = inlineProtected.split("\n");
  const out: string[] = [];
  let i = 0;
  while (i < lines.length) {
    const line = lines[i];
    if (!line.trim()) { i++; continue; }
    if (/^\uE000\d+\uE003$/.test(line.trim())) { out.push(line.trim()); i++; continue; }
    const heading = line.match(/^(#{1,4})\s+(.+)$/);
    if (heading) { out.push(`<h${heading[1].length + 2}>${inline(heading[2])}</h${heading[1].length + 2}>`); i++; continue; }
    if (/^>\s?/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^>\s?/.test(lines[i])) items.push(lines[i++].replace(/^>\s?/, ""));
      out.push(`<blockquote>${items.map(l => inline(l)).join("<br/>")}</blockquote>`);
      continue;
    }
    if (/^\s*[-*]\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*[-*]\s+/.test(lines[i])) items.push(lines[i++].replace(/^\s*[-*]\s+/, ""));
      out.push(`<ul>${items.map(l => `<li>${inline(l)}</li>`).join("")}</ul>`);
      continue;
    }
    if (/^\s*\d+\.\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*\d+\.\s+/.test(lines[i])) items.push(lines[i++].replace(/^\s*\d+\.\s+/, ""));
      out.push(`<ol>${items.map(l => `<li>${inline(l)}</li>`).join("")}</ol>`);
      continue;
    }
    if (line.includes("|") && i + 1 < lines.length && /^\s*\|?[\s:-]+\|/.test(lines[i + 1]) && lines[i + 1].includes("-")) {
      const cells = (row: string) => row.trim().replace(/^\||\|$/g, "").split("|").map(c => c.trim());
      const head = cells(line);
      i += 2;
      const rows: string[][] = [];
      while (i < lines.length && lines[i].includes("|") && lines[i].trim()) rows.push(cells(lines[i++]));
      out.push(`<table class="md-table"><thead><tr>${head.map(c => `<th>${inline(c)}</th>`).join("")}</tr></thead><tbody>${rows.map(r => `<tr>${r.map(c => `<td>${inline(c)}</td>`).join("")}</tr>`).join("")}</tbody></table>`);
      continue;
    }
    const para: string[] = [];
    while (i < lines.length && lines[i].trim() && !/^\s*([-*]\s+|>\s?|#{1,4}\s|\d+\.\s)/.test(lines[i]) && !/^\uE000\d+\uE003$/.test(lines[i].trim())) {
      if (para.length && lines[i].includes("|") && i + 1 < lines.length && /^\s*\|?[\s:-]+\|/.test(lines[i + 1])) break;
      para.push(lines[i++]);
    }
    if (!para.length) { out.push(`<p>${inline(lines[i])}</p>`); i++; continue; }
    out.push(`<p>${para.map(l => inline(l)).join("<br/>")}</p>`);
  }
  return restore(out.join(""));
}

export const AVATAR_PLACEHOLDER_SVG = `<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="9" r="3.4"/><path d="M5.2 19.2c1.3-3 3.8-4.4 6.8-4.4s5.5 1.4 6.8 4.4"/></svg>`;
