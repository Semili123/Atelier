/** 正文节拍核对控制器：每轮正文后由后台模型核对 Guide 是否真正达成 + 罗盘锁定路线推进情况。 */
import type { ChatSession } from "../../atelier-core/src/types.ts";
import {
  advanceGuideAfterTurn, advanceGuideWithAudit, buildBeatAuditPrompt,
  currentGuideItem, normalizeDirectorState, parseBeatAuditOutput,
} from "../../atelier-core/src/director.ts";
import { stripMvuBlocks } from "../../atelier-core/src/mvu.ts";
import { stripRedactTags } from "../../atelier-core/src/redaction.ts";
import { resolveBackgroundRoute } from "../../atelier-core/src/play-settings.ts";
import { completeWithModel, type CompleteRequestFn } from "./background-llm.ts";
import { state, scheduleSave } from "./app-state.ts";
import { render, showToast } from "./app-render.ts";

const auditTokens = new Map<string, symbol>();

export function isNarrativeAuditBusy(sessionId: string): boolean {
  return auditTokens.has(sessionId);
}

export function cancelNarrativeAudit(sessionId: string): void {
  auditTokens.delete(sessionId);
}

/** 按轮数直接推进 Guide（当核对开关关闭或外部手动调用时使用）。 */
function fallbackAdvance(session: ChatSession, silent = false): void {
  if (!session.director) return;
  const { next, completed } = advanceGuideAfterTurn(normalizeDirectorState(session.director));
  session.director = next;
  if (completed && !silent) showToast(`导演 Guide「${completed.text.slice(0, 24)}${completed.text.length > 24 ? "…" : ""}」已完成`);
}

export async function runPostTurnNarrativeAudit(
  session: ChatSession,
  storyText: string,
  opts: { request?: CompleteRequestFn; silent?: boolean } = {},
): Promise<boolean> {
  const director = session.director ? normalizeDirectorState(session.director) : undefined;
  const guide = director ? currentGuideItem(director) : undefined;
  const activeRoute = session.compass?.activeRouteId
    ? session.compass.routes.find(r => r.id === session.compass?.activeRouteId)
    : undefined;

  // 未开启正文核对或没有需要核对的目标：保持原有按轮推进行为
  if (session.play?.beatAudit === false || (!guide && !activeRoute)) {
    if (guide) fallbackAdvance(session, opts.silent);
    return false;
  }
  if (auditTokens.has(session.id)) return false;
  const token = Symbol("beat-audit");
  auditTokens.set(session.id, token);
  const msgCountAtStart = session.messages.length;
  const directorRefAtStart = session.director;

  const request = opts.request ?? completeWithModel;
  const route = resolveBackgroundRoute(state.providers, session, {
    activeProviderId: state.settings.activeProviderId,
    activeModel: state.settings.activeModel,
  });
  const card = state.characters.find(c => c.id === session.characterId) ?? state.characters[0];
  const lastUser = [...session.messages].reverse().find(m => m.role === "user" && !m.excludeFromContext)?.content;

  const commitAdvance = (guideVerdict?: { completed: boolean; note?: string }) => {
    if (!session.director || !guide) return;
    const base = normalizeDirectorState(session.director);
    if (guideVerdict) {
      const { next, completed } = advanceGuideWithAudit(base, guideVerdict);
      const prevExtended = currentGuideItem(director)?.extended;
      session.director = next;
      const cur = currentGuideItem(next);
      if (completed && !opts.silent) showToast(`Guide 已核对达成：${completed.text.slice(0, 22)}`);
      else if (cur?.extended && !prevExtended && !opts.silent) showToast("Guide 已达计划轮数，但正文尚未完成目标，已顺延继续推进");
    } else {
      fallbackAdvance(session, opts.silent);
    }
  };

  try {
    if (!route.providerId || !route.model.trim()) throw new Error("no background route");
    const messages = buildBeatAuditPrompt({
      characterName: card?.name ?? "角色",
      userName: session.personaName || "用户",
      ...(guide ? { guideText: guide.text, guideElapsed: guide.elapsed, guideTurns: guide.turns } : {}),
      ...(activeRoute ? { routeId: activeRoute.id, routeTitle: activeRoute.title, routeDirection: activeRoute.direction } : {}),
      ...(lastUser ? { userMessage: lastUser } : {}),
      storyText: stripRedactTags(stripMvuBlocks(storyText)),
    });
    const raw = await request({
      providerId: route.providerId, model: route.model, messages,
      temperature: 0.1, maxTokens: 320, timeoutMs: 20_000,
    });
    // 资格复核：核对期间若用户又发了新消息/回退剧情/开启新核对，丢弃过期结果
    if (auditTokens.get(session.id) !== token) return false;
    if (session.messages.length !== msgCountAtStart) return false;
    if (guide && session.director !== directorRefAtStart) return false;
    const parsed = parseBeatAuditOutput(raw);
    commitAdvance(parsed.guide);
    if (activeRoute && session.compass && parsed.route) {
      const note = parsed.route.note?.trim() || "";
      session.compass.routeNote = `${parsed.route.progressed ? "" : "（上轮未明显推进）"}${note}`.slice(0, 120);
    }
    scheduleSave();
    render();
    return true;
  } catch {
    if (auditTokens.get(session.id) !== token) return false;
    if (session.messages.length === msgCountAtStart) commitAdvance(undefined);
    return false;
  } finally {
    if (auditTokens.get(session.id) === token) auditTokens.delete(session.id);
  }
}
