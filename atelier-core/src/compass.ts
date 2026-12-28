/** 剧情罗盘：多路线推演、防剧透盲盒解析与一键分叉会话构建（纯函数）。 */
import type { ChatSession, RouteHorizon, StoryCompassState, StoryRouteOption } from "./types.ts";

export function normalizeHorizon(raw: unknown): RouteHorizon {
  const s = String(raw ?? "").toLowerCase();
  if (s === "short" || s.includes("近期") || s.includes("短期") || s.includes("近")) return "short";
  if (s === "long" || s.includes("长期") || s.includes("远") || s.includes("长")) return "long";
  return "mid";
}

export const HORIZON_LABEL: Record<RouteHorizon, string> = { short: "近期路线", mid: "中期路线", long: "长期路线" };

function cleanStr(v: unknown, max: number): string {
  return typeof v === "string" ? v.replace(/\s+/g, " ").trim().slice(0, max) : "";
}

/** 解析后台模型返回的路线 JSON（兼容 ```json、{routes:[...]}、裸数组）。 */
export function parseCompassRoutes(raw: string): StoryRouteOption[] {
  const cleaned = raw.replace(/<think>[\s\S]*?<\/think>/gi, "").replace(/```(?:json)?/gi, "");
  const startObj = cleaned.indexOf("{");
  const startArr = cleaned.indexOf("[");
  let parsed: unknown;
  try {
    if (startObj >= 0 && (startArr < 0 || startObj < startArr)) {
      parsed = JSON.parse(cleaned.slice(startObj, cleaned.lastIndexOf("}") + 1));
    } else if (startArr >= 0) {
      parsed = JSON.parse(cleaned.slice(startArr, cleaned.lastIndexOf("]") + 1));
    } else {
      throw new Error("no json");
    }
  } catch {
    throw new Error("剧情罗盘路线 JSON 解析失败，请再试一次。");
  }
  const list = Array.isArray(parsed) ? parsed
    : Array.isArray((parsed as Record<string, unknown>)?.routes) ? (parsed as { routes: unknown[] }).routes
      : Array.isArray((parsed as Record<string, unknown>)?.compass) ? (parsed as { compass: unknown[] }).compass
        : [];
  const out: StoryRouteOption[] = [];
  for (const item of list) {
    if (!item || typeof item !== "object") continue;
    const o = item as Record<string, unknown>;
    const title = cleanStr(o.title ?? o.name, 48);
    const direction = cleanStr(o.direction ?? o.spoiler ?? o.summary ?? o.plan, 360);
    if (!title || !direction || out.some(r => r.title === title)) continue;
    const horizon = normalizeHorizon(o.horizon ?? o.scale ?? o.term);
    const tease = cleanStr(o.tease ?? o.hint ?? o.blindText, 120) || `一条${HORIZON_LABEL[horizon]}走向，具体转折将在试玩后揭晓。`;
    out.push({
      id: cleanStr(o.id, 40) || `route-${out.length + 1}-${title.length}`,
      horizon, title, direction, tease,
      ...(cleanStr(o.routeTag ?? o.tag, 24) ? { routeTag: cleanStr(o.routeTag ?? o.tag, 24) } : {}),
    });
    if (out.length >= 12) break;
  }
  if (!out.length) throw new Error("这次模型没有给出有效路线，可以重新推演。");
  return out;
}

export function buildCompassPrompt(input: {
  characterName: string;
  userName: string;
  history: Array<{ role: string; content: string }>;
  memorySummary?: string;
  mvuSummary?: string;
  extraHint?: string;
}): Array<{ role: "system" | "user"; content: string }> {
  const system = [
    "你是互动叙事的剧情罗盘推演器。根据当前剧情，为玩家推演近期（1-3轮内）、中期（5-10轮）、长期（10轮以后）三个时间尺度的剧情发展方向。",
    "每个尺度给 2 条差异化明显的路线（共 6 条），路线之间要有真正的冲突或取舍，不要同质化。",
    "只输出一个 JSON 对象，格式严格如下：",
    '{"routes":[{"horizon":"short|mid|long","title":"简短路线名","direction":"给正文模型看的具体剧情推进指引（120字内）","tease":"不含剧透的悬念一句话（40字内，绝不泄露反转、身份或真相）","routeTag":"2-6字风格标签，如 稳妥/冒险/阴谋/温情"}]}',
    "不要输出 markdown 代码围栏，不要解释。",
  ].join("\n");
  const lines = [
    `角色：${input.characterName}，玩家：${input.userName}`,
    input.memorySummary ? `长期摘要：${input.memorySummary.slice(0, 900)}` : "",
    input.mvuSummary ? `当前状态变量：\n${input.mvuSummary.slice(0, 1200)}` : "",
    input.extraHint?.trim() ? `玩家偏好的方向提示：${input.extraHint.trim()}` : "",
    "最近剧情：",
    ...input.history.slice(-10).map(m => `${m.role === "user" ? input.userName : input.characterName}：${m.content.slice(0, 900)}`),
    "请推演 6 条路线 JSON。",
  ].filter(Boolean).join("\n");
  return [{ role: "system", content: system }, { role: "user", content: lines }];
}

export function isRouteRevealed(compass: Pick<StoryCompassState, "blindBox" | "revealedIds"> | undefined, routeId: string): boolean {
  if (!compass?.blindBox) return true;
  return compass.revealedIds.includes(routeId);
}

/** 构建分叉会话：复制当前剧情历史、全新时间线 branchId、把路线方向写入 pendingGuidance。 */
export function buildRouteForkSession(
  current: ChatSession,
  route: StoryRouteOption,
  opts: { sessionId: string; branchId: string; now?: string },
): ChatSession {
  const now = opts.now || new Date().toISOString();
  const next = structuredClone(current);
  next.id = opts.sessionId;
  next.title = `${(current.title || "对话").replace(/\s*·\s*路线.*$/, "").slice(0, 28)} · 路线：${route.title}`.slice(0, 60);
  next.branchFrom = { sessionId: current.id, messageId: current.messages[current.messages.length - 1]?.id ?? "" };
  next.familyId = current.familyId ?? current.id;
  next.branchOp = "fork";
  next.timeline = { branchId: opts.branchId, revision: 0, lastStoryChangeRevision: 0, checkpoints: [] };
  next.recallCooldowns = {};
  next.pendingGuidance = `【剧情罗盘选定路线：${route.title}】接下来请沿此方向自然推进：${route.direction}（不要向玩家提及或照读这条路线说明）`;
  next.compass = current.compass ? { blindBox: current.compass.blindBox, revealedIds: [], routes: [] } : undefined;
  next.createdAt = now;
  next.updatedAt = now;
  return next;
}

/** 给候选生成器提供的路线参考条目：未揭晓盲盒只传 tease，绝不泄露真实 direction。 */
export function compassRouteRefsForCandidates(compass?: StoryCompassState | null): Array<{ id: string; label: string; hint: string }> {
  if (!compass || !compass.routes.length) return [];
  return compass.routes.slice(0, 6).map(r => {
    const revealed = isRouteRevealed(compass, r.id);
    const shortH = r.horizon === "short" ? "近期" : r.horizon === "long" ? "长期" : "中期";
    return {
      id: r.id,
      label: r.routeTag ? `${shortH}·${r.routeTag}` : `${shortH}·${r.title.slice(0, 8)}`,
      hint: revealed ? `${r.title}：${r.direction}` : `悬念方向（未揭晓）：${r.tease}`,
    };
  });
}

/** 本局锁定路线的提示块：玩家点击带路线角标的候选后持续注入正文，直到取消锁定。 */
export function activeRoutePromptBlock(compass?: StoryCompassState | null): string {
  if (!compass?.activeRouteId) return "";
  const route = compass.routes.find(r => r.id === compass.activeRouteId);
  if (!route) return "";
  return [
    "<active_route>",
    `【当前追踪路线：${route.title}】请让玩家本轮行动自然向这条路线靠拢并推进：${route.direction}`,
    "保持角色自主性与因果连贯，不要为了赶路生硬跳剧情；不用向玩家提及本路线说明。",
    "</active_route>",
  ].join("\n");
}

export function routeBadgeLabel(compass: StoryCompassState, routeId: string): string {
  const route = compass.routes.find(r => r.id === routeId);
  if (!route) return "";
  const shortH = route.horizon === "short" ? "近期" : route.horizon === "long" ? "长期" : "中期";
  return route.routeTag ? `${shortH}·${route.routeTag}` : `${shortH}·${route.title.slice(0, 8)}`;
}
