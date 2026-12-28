/** 故事导演：Guide 队列、按轮推进消耗、侧栏导演脑暴对话解析（纯函数）。 */
import type { GuideItem, SessionDirectorState } from "./types.ts";

function cleanText(v: unknown, max = 400): string {
  return typeof v === "string" ? v.replace(/\s+/g, " ").trim().slice(0, max) : "";
}

export function makeGuideItem(text: string, turns = 1, id?: string): GuideItem {
  const now = new Date().toISOString();
  return {
    id: id || `guide-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 6)}`,
    text: cleanText(text, 600),
    turns: Math.max(1, Math.min(20, Math.round(turns) || 1)),
    elapsed: 0,
    status: "pending",
    createdAt: now,
  };
}

export function normalizeDirectorState(raw?: Partial<SessionDirectorState> | null): SessionDirectorState {
  const guideQueue: GuideItem[] = [];
  if (Array.isArray(raw?.guideQueue)) {
    for (const g of raw.guideQueue.slice(0, 60)) {
      if (!g || typeof g.text !== "string" || !g.text.trim()) continue;
      const status = (["pending", "active", "done", "skipped"].includes(g.status) ? g.status : "pending") as GuideItem["status"];
      guideQueue.push({
        id: typeof g.id === "string" && g.id ? g.id : `guide-${guideQueue.length}`,
        text: cleanText(g.text, 600),
        turns: Math.max(1, Math.min(20, Number(g.turns) || 1)),
        elapsed: Math.max(0, Number(g.elapsed) || 0),
        status,
        createdAt: typeof g.createdAt === "string" ? g.createdAt : new Date().toISOString(),
        ...(g.extended ? { extended: true } : {}),
        ...(typeof g.note === "string" && g.note ? { note: cleanText(g.note, 120) } : {}),
      });
    }
  }
  const chat = Array.isArray(raw?.chat)
    ? raw.chat.filter(t => t && (t.role === "user" || t.role === "assistant") && typeof t.content === "string")
        .slice(-40).map(t => ({ id: t.id || `dt-${Math.random()}`, role: t.role, content: t.content.slice(0, 4000), createdAt: t.createdAt || new Date().toISOString() }))
    : [];
  return { guideQueue, chat, autoAdvance: raw?.autoAdvance !== false, ...(typeof raw?.lastAuditAt === "string" ? { lastAuditAt: raw.lastAuditAt } : {}) };
}

/** 当前应推进的 Guide 条目（第一个 active，其次第一个 pending）。 */
export function currentGuideItem(director?: Partial<SessionDirectorState> | null): GuideItem | undefined {
  if (!director || !Array.isArray(director.guideQueue)) return undefined;
  return director.guideQueue.find(g => g.status === "active") ?? director.guideQueue.find(g => g.status === "pending");
}

/** 注入正文的当前阶段 Guide 提示块（不修改队列状态）。 */
export function guidePromptBlock(director?: Partial<SessionDirectorState> | null): string {
  const item = currentGuideItem(director);
  if (!item || !item.text.trim()) return "";
  const progress = item.turns > 1 ? `（本条指导计划覆盖 ${item.turns} 轮，当前为第 ${Math.min(item.turns, item.elapsed + 1)} 轮）` : "";
  return `<director_guide>\n当前阶段剧情指导${progress}（请把这一走向自然融入叙事与场景推进，不要向玩家提及或复述本指导条目本身）：\n${item.text.trim()}\n</director_guide>`;
}

export interface BeatAuditGuideVerdict {
  completed: boolean;
  note?: string;
}

export interface BeatAuditResult {
  guide?: BeatAuditGuideVerdict;
  route?: { routeId?: string; progressed: boolean; note?: string };
}

/** 一轮正文完成后推进当前 Guide（未提供正文核对结论时按原轮数规则推进）。 */
export function advanceGuideAfterTurn(director: SessionDirectorState): { next: SessionDirectorState; completed?: GuideItem } {
  return advanceGuideWithAudit(director);
}

/** 带正文核对结论的 Guide 推进：核对达成可提前完成；到轮数但核对未达成会顺延而不是假装完成。 */
export function advanceGuideWithAudit(
  director: SessionDirectorState,
  audit?: BeatAuditGuideVerdict,
): { next: SessionDirectorState; completed?: GuideItem } {
  if (!director.autoAdvance) return { next: director };
  const target = currentGuideItem(director);
  if (!target) return { next: director };
  const elapsed = (target.elapsed || 0) + 1;
  const planned = target.turns || 1;
  const done = audit ? audit.completed : elapsed >= planned;
  const extended = Boolean(audit && !done && elapsed >= planned);
  const nextQueue = director.guideQueue.map(g => {
    if (g.id !== target.id) return g;
    const nextItem: GuideItem = { ...g, status: done ? "done" : "active", elapsed };
    if (extended) nextItem.extended = true; else delete nextItem.extended;
    if (audit?.note) nextItem.note = cleanText(audit.note, 120);
    return nextItem;
  });
  return {
    next: { ...director, guideQueue: nextQueue, ...(audit ? { lastAuditAt: new Date().toISOString() } : {}) },
    ...(done ? { completed: nextQueue.find(g => g.id === target.id)! } : {}),
  };
}

/** 构造「正文节拍核对」提示词：同一次后台调用同时核对当前 Guide 与罗盘锁定路线，省一次 API 调用。 */
export function buildBeatAuditPrompt(input: {
  characterName: string;
  userName: string;
  guideText?: string;
  guideElapsed?: number;
  guideTurns?: number;
  routeId?: string;
  routeTitle?: string;
  routeDirection?: string;
  userMessage?: string;
  storyText: string;
}): Array<{ role: "system" | "user"; content: string }> {
  if (!input.guideText?.trim() && !input.routeTitle?.trim()) return [];
  const system = [
    "你是剧情推进核对员。请判断刚写出的这一段故事正文，是否真正描写/达成了指定的剧情目标，而不是只让时间过去或原地兜圈。",
    "判断标准：目标中的关键事件、转折或角色行为是否已在正文中实际发生（提前高质量达成也算 completed=true；只是铺垫或提到计划但未发生，算 completed=false）。",
    "只输出 JSON（不要 markdown 围栏）：",
    '{"guide":{"completed":true,"note":"一句30字内依据"},"route":{"progressed":true,"note":"一句30字内依据"}}',
    "若请求里没有给 guide 或 route，对应字段省略不写。",
  ].join("\n");
  const user = [
    `故事角色：${input.characterName}，玩家：${input.userName}`,
    input.guideText ? `【待核对 Guide】${input.guideText}（计划 ${input.guideTurns ?? 1} 轮，已进行 ${input.guideElapsed ?? 0} 轮）` : "",
    input.routeTitle ? `【待核对罗盘路线 id=${input.routeId || "active"}】${input.routeTitle}：${input.routeDirection || ""}` : "",
    input.userMessage ? `玩家本轮输入：${input.userMessage.slice(0, 500)}` : "",
    `刚生成的正文段落：\n${input.storyText.slice(0, 2600)}`,
  ].filter(Boolean).join("\n\n");
  return [{ role: "system", content: system }, { role: "user", content: user }];
}

export function parseBeatAuditOutput(raw: string): BeatAuditResult {
  const cleaned = raw.replace(/<think(?:ing)?\b[^>]*>[\s\S]*?<\/think(?:ing)?>/gi, "").replace(/```(?:json)?/gi, "");
  const start = cleaned.indexOf("{");
  const end = cleaned.lastIndexOf("}");
  if (start < 0 || end <= start) throw new Error("节拍核对未返回 JSON");
  const obj = JSON.parse(cleaned.slice(start, end + 1)) as Record<string, unknown>;
  if (!obj || typeof obj !== "object") throw new Error("节拍核对 JSON 不是对象");
  const out: BeatAuditResult = {};
  if (obj.guide && typeof obj.guide === "object") {
    const g = obj.guide as Record<string, unknown>;
    out.guide = { completed: g.completed === true, ...(cleanText(g.note, 120) ? { note: cleanText(g.note, 120) } : {}) };
  }
  if (obj.route && typeof obj.route === "object") {
    const r = obj.route as Record<string, unknown>;
    out.route = { ...(cleanText(r.routeId, 40) ? { routeId: cleanText(r.routeId, 40) } : {}), progressed: r.progressed !== false, ...(cleanText(r.note, 120) ? { note: cleanText(r.note, 120) } : {}) };
  }
  return out;
}

/** 从导演脑暴回复里提取 <guide_plan>[...]</guide_plan> 建议队列，返回干净对话文本与建议条目。 */
export function parseDirectorBrainstormReply(raw: string): { reply: string; suggestedGuides: string[] } {
  const suggested: string[] = [];
  const pushList = (arr: unknown[]) => {
    for (const v of arr) {
      const text = typeof v === "string" ? v : (v && typeof v === "object" ? cleanText((v as Record<string, unknown>).text ?? (v as Record<string, unknown>).guide ?? (v as Record<string, unknown>).title, 400) : "");
      const clean = cleanText(text, 400);
      if (clean && !suggested.includes(clean)) suggested.push(clean);
      if (suggested.length >= 12) break;
    }
  };
  const match = raw.match(/<guide_plan>([\s\S]*?)<\/guide_plan>/i);
  let reply = raw;
  if (match) {
    const inner = match[1].replace(/```(?:json)?/gi, "").trim();
    try {
      const parsed = JSON.parse(inner);
      pushList(Array.isArray(parsed) ? parsed : Array.isArray((parsed as { guides?: unknown[] })?.guides) ? (parsed as { guides: unknown[] }).guides : []);
    } catch {
      pushList(inner.split(/\n+/).map(l => l.replace(/^\s*[-*\d.、）)]+\s*/, "")));
    }
    reply = (raw.slice(0, match.index) + raw.slice((match.index ?? 0) + match[0].length)).trim();
  }
  return { reply: reply || (suggested.length ? "已为你整理好下面的 Guide 队列建议：" : raw.trim()), suggestedGuides: suggested };
}

export function buildDirectorChatPrompt(input: {
  characterName: string;
  director: SessionDirectorState;
  storyDigest: Array<{ role: string; content: string }>;
  userMessage: string;
}): Array<{ role: "system" | "user" | "assistant"; content: string }> {
  const queueText = input.director.guideQueue.length
    ? input.director.guideQueue.map((g, i) => `${i + 1}. [${g.status}] ${g.text}`).join("\n")
    : "（当前 Guide 队列为空）";
  const system = [
    "你是互动小说的「故事导演」顾问，坐在编剧室里和玩家一起讨论后续剧情，而不是在扮演角色。",
    "你可以帮玩家梳理伏笔、设计冲突与转折、规划节奏、调整角色弧光。说话直接、具体、有建设性，中文回答。",
    "当你们讨论出一个分步推进方案（或玩家明确要求拆解大纲）时，除了正常对话回复，请把建议的 Guide 步骤放在 <guide_plan>[\"第1步...\", \"第2步...\"]</guide_plan> 标签里输出（3-6 步，每步一句可执行剧情指引，不要写剧透规则之外的东西）；纯闲聊不需要输出该标签。",
  ].join("\n");
  const contextBlock = [
    `故事角色：${input.characterName}`,
    `当前 Guide 队列：\n${queueText}`,
    `近期剧情：\n${input.storyDigest.slice(-8).map(m => `${m.role === "user" ? "玩家" : input.characterName}：${m.content.slice(0, 500)}`).join("\n")}`,
  ].join("\n\n");
  const msgs: Array<{ role: "system" | "user" | "assistant"; content: string }> = [{ role: "system", content: system }];
  const history = input.director.chat.slice(-10);
  for (const turn of history) msgs.push({ role: turn.role, content: turn.content.slice(0, 1500) });
  msgs.push({ role: "user", content: `${contextBlock}\n\n【玩家想讨论的方向】\n${input.userMessage.trim()}` });
  return msgs;
}
