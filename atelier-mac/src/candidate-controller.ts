/** 结构化生成候选项的控制器（与主对话流互不占位，按会话隔离）。 */
import type { ChatSession } from "../../atelier-core/src/types.ts";
import { buildCandidatePrompt, candidateTabs, parseStoryCandidates, type CandidateCountMode, type StoryCandidateSet } from "../../atelier-core/src/candidates.ts";
import { stripRedactTags } from "../../atelier-core/src/redaction.ts";
import { stripMvuBlocks } from "../../atelier-core/src/mvu.ts";
import { compassRouteRefsForCandidates, isRouteRevealed, routeBadgeLabel } from "../../atelier-core/src/compass.ts";
import { resolveBackgroundRoute } from "../../atelier-core/src/play-settings.ts";
import { completeWithModel, type CompleteRequestFn } from "./background-llm.ts";
import { state } from "./app-state.ts";
import { render } from "./app-render.ts";
import { showToast } from "./app-render.ts";

export interface CandidateDockRuntime {
  status: "idle" | "loading" | "ready" | "error";
  data?: StoryCandidateSet;
  error?: string;
  activeTab: string;
  sourceMsgId?: string;
}

const docks = new Map<string, CandidateDockRuntime>();
const activeTokens = new Map<string, symbol>();

export function getCandidateDock(sessionId: string): CandidateDockRuntime | undefined {
  return docks.get(sessionId);
}

export function clearSessionCandidates(sessionId: string): void {
  activeTokens.delete(sessionId);
  docks.delete(sessionId);
}

export function resetAllCandidateControllers(): void {
  docks.clear();
  activeTokens.clear();
}

export function setCandidateTab(sessionId: string, tabId: string): void {
  const dock = docks.get(sessionId);
  if (!dock || !dock.data) return;
  const tabs = candidateTabs(dock.data);
  if (tabs.some(t => t.id === tabId)) {
    dock.activeTab = tabId;
    render();
  }
}

export async function generateCandidatesForSession(session: ChatSession, opts: { request?: CompleteRequestFn } = {}): Promise<boolean> {
  if (!session || !state.sessions) return false;
  const live = Object.values(state.sessions).find(s => s.id === session.id) ?? session;
  const last = [...live.messages].reverse().find(m => m.role === "assistant" || m.role === "user");
  if (!last) {
    showToast("还没有剧情内容，先开始一段对话再生成候选项。");
    return false;
  }
  const request = opts.request ?? completeWithModel;
  const token = Symbol("candidate");
  activeTokens.set(live.id, token);
  const prevData = docks.get(live.id)?.data;
  docks.set(live.id, { status: "loading", data: prevData, activeTab: docks.get(live.id)?.activeTab ?? "featured", sourceMsgId: last.id });
  render();

  const card = state.characters.find(c => c.id === live.characterId) ?? state.characters[0];
  const characterName = card?.name ?? "角色";
  const userName = live.personaName || "用户";
  const countMode: CandidateCountMode = live.play?.candidateCount ?? "few";
  const route = resolveBackgroundRoute(state.providers, live, {
    activeProviderId: state.settings.activeProviderId,
    activeModel: state.settings.activeModel,
  });
  const history = live.messages
    .filter(m => !m.excludeFromContext && !m.isSystem)
    .slice(-10)
    .map(m => ({ role: m.role, content: stripRedactTags(stripMvuBlocks(m.contextContent ?? m.content)).slice(0, 1500) }));
  const compassRoutes = compassRouteRefsForCandidates(live.compass);
  const messages = buildCandidatePrompt({
    characterName,
    userName,
    countMode,
    history,
    memorySummary: live.memorySummary,
    scenario: card?.scenario,
    ...(compassRoutes.length ? { compassRoutes } : {}),
  });

  try {
    const raw = await request({
      providerId: route.providerId,
      model: route.model,
      messages,
      temperature: 0.85,
      maxTokens: 1600,
      timeoutMs: 90_000,
    });
    if (activeTokens.get(live.id) !== token) return false;
    // 若生成期间剧情已新增/删除消息，丢弃过期候选避免误导玩家。
    const latestMsg = live.messages[live.messages.length - 1];
    if (latestMsg?.id !== last.id) {
      docks.set(live.id, { status: "idle", activeTab: "featured" });
      render();
      return false;
    }
    const data = parseStoryCandidates(raw, countMode);
    const compass = live.compass;
    if (compass && compass.routes.length) {
      const validIds = new Set(compass.routes.map(r => r.id));
      const labels: Array<{ id: string; label: string }> = [];
      for (const f of data.featured) {
        if (f.routeId && !validIds.has(f.routeId)) delete f.routeId;
        if (f.routeId && !labels.some(l => l.id === f.routeId)) {
          const r = compass.routes.find(x => x.id === f.routeId)!;
          const openLabel = compass.blindBox === false || isRouteRevealed(compass, r.id);
          labels.push({ id: r.id, label: openLabel ? routeBadgeLabel(compass, r.id) : "罗盘·悬念路线" });
        }
      }
      for (const a of data.actors) {
        if (!a.routeIds) continue;
        a.routeIds = a.routeIds.map(id => {
          if (!id || !validIds.has(id)) return "";
          if (!labels.some(l => l.id === id)) {
            const r = compass.routes.find(x => x.id === id)!;
            const openLabel = compass.blindBox === false || isRouteRevealed(compass, r.id);
            labels.push({ id: r.id, label: openLabel ? routeBadgeLabel(compass, r.id) : "罗盘·悬念路线" });
          }
          return id;
        });
      }
      if (labels.length) data.routes = labels;
    }
    const tabs = candidateTabs(data);
    const previousTab = docks.get(live.id)?.activeTab ?? "featured";
    const activeTab = tabs.some(t => t.id === previousTab) ? previousTab : "featured";
    docks.set(live.id, { status: "ready", data, activeTab, sourceMsgId: last.id });
    render();
    return true;
  } catch (error) {
    if (activeTokens.get(live.id) !== token) return false;
    const message = error instanceof Error ? error.message : String(error);
    docks.set(live.id, { status: "error", error: message, activeTab: docks.get(live.id)?.activeTab ?? "featured", sourceMsgId: last.id });
    render();
    return false;
  }
}

