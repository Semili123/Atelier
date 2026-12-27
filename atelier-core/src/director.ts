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
      });
    }
  }
  const chat = Array.isArray(raw?.chat)
    ? raw.chat.filter(t => t && (t.role === "user" || t.role === "assistant") && typeof t.content === "string")
        .slice(-40).map(t => ({ id: t.id || `dt-${Math.random()}`, role: t.role, content: t.content.slice(0, 4000), createdAt: t.createdAt || new Date().toISOString() }))
    : [];
  return { guideQueue, chat, autoAdvance: raw?.autoAdvance !== false };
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

/** 一轮正文完成后推进当前 Guide；返回新队列状态与刚完成的条目。 */
export function advanceGuideAfterTurn(director: SessionDirectorState): { next: SessionDirectorState; completed?: GuideItem } {
  if (!director.autoAdvance) return { next: director };
  const target = currentGuideItem(director);
  if (!target) return { next: director };
  const elapsed = (target.elapsed || 0) + 1;
  const done = elapsed >= (target.turns || 1);
  const nextQueue = director.guideQueue.map(g => g.id === target.id
    ? { ...g, status: done ? "done" as const : "active" as const, elapsed }
    : g);
  return {
    next: { ...director, guideQueue: nextQueue },
    ...(done ? { completed: nextQueue.find(g => g.id === target.id)! } : {}),
  };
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
