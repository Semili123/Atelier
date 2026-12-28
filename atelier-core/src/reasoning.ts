/** 思考过程文本处理：把模型正文里的 <think>/<thinking> 块拆分为独立 reasoning，绝不注入后续对话上下文（纯函数）。 */

const THINK_BLOCK = /<think(?:ing)?\b[^>]*>([\s\S]*?)<\/think(?:ing)?>/gi;
const THINK_OPEN = /<think(?:ing)?\b[^>]*>/i;

export function splitInlineThink(text: string): { content: string; reasoning: string } {
  if (!text || !/<(?:think|thinking)\b/i.test(text)) return { content: text, reasoning: "" };
  const reasoningParts: string[] = [];
  let content = text.replace(THINK_BLOCK, (_m, inner: string) => {
    if (inner && inner.trim()) reasoningParts.push(inner.trim());
    return "";
  });
  // 未闭合的 <think>：通常是思考过长截断或仍在流式中，尾部整段归入思考过程，避免混进正文。
  const tailMatch = THINK_OPEN.exec(content);
  if (tailMatch && tailMatch.index !== undefined) {
    const rest = content.slice(tailMatch.index + tailMatch[0].length).trim();
    if (rest) reasoningParts.push(rest);
    content = content.slice(0, tailMatch.index);
  }
  return { content: content.trim(), reasoning: reasoningParts.join("\n\n").trim() };
}

export function mergeReasoning(primary: string | undefined, extra: string | undefined): string | undefined {
  const merged = [primary?.trim(), extra?.trim()].filter(Boolean).join("\n\n").trim();
  return merged || undefined;
}
