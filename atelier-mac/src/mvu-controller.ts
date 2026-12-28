/** MVU 后台结算控制器：事务提交、防并发覆盖、回滚/重写保护、回执记录。 */
import type { ChatSession, MvuReceipt, SessionMvuState } from "../../atelier-core/src/types.ts";
import {
  applyMvuPatches,
  buildMvuSettlementPrompt,
  computeManualMvuChanges,
  parseMvuInitFromText,
  parseMvuModelOutput,
} from "../../atelier-core/src/mvu.ts";
import { resolveBackgroundRoute } from "../../atelier-core/src/play-settings.ts";
import { completeWithModel, type CompleteRequestFn } from "./background-llm.ts";
import { newId } from "./state.ts";
import { scheduleSave, state } from "./app-state.ts";
import { render, showToast } from "./app-render.ts";

const mvuBusy = new Set<string>();
const mvuQueued = new Set<string>();

export function isMvuBusy(sessionId: string): boolean {
  return mvuBusy.has(sessionId);
}

export function resetMvuControllerState(): void {
  mvuBusy.clear();
  mvuQueued.clear();
}

function findLiveSession(sessionId: string): ChatSession | undefined {
  return Object.values(state.sessions ?? {}).find(s => s.id === sessionId);
}

function syncLastMessageMvuSnapshot(session: ChatSession): void {
  const msg = [...session.messages].reverse().find(m => m.role === "assistant");
  if (!msg || !session.mvu) return;
  if (!msg.alternatives || !msg.alternatives.length) return;
  const idx = msg.alternativeIndex ?? 0;
  const states = Array.isArray(msg.alternativeStates) ? [...msg.alternativeStates] : [];
  while (states.length < msg.alternatives.length) states.push({});
  states[idx] = { ...states[idx], mvu: structuredClone(session.mvu) };
  msg.alternativeStates = states;
}

function pushReceipt(session: ChatSession, receipt: MvuReceipt): void {
  if (!session.mvu) return;
  session.mvu.receipts = [...(session.mvu.receipts ?? []), receipt].slice(-30);
}

function cardMvuHints(session: ChatSession): string {
  const card = state.characters.find(c => c.id === session.characterId);
  const entries = card?.promptConfig?.worldInfo ?? [];
  const matched = entries
    .filter(e => e.enabled !== false && /mvu|变量更新|updatevariable|变量规则/i.test(`${e.title ?? ""} ${e.keys?.join(" ") ?? ""} ${e.content.slice(0, 200)}`))
    .slice(0, 2)
    .map(e => e.content.slice(0, 1400));
  return matched.join("\n\n").slice(0, 2600);
}

/** 启用 MVU 并创建初始变量：优先显式给定 JSON，否则尝试从开场白/备选开场白提取 initvar。 */
export function initSessionMvu(session: ChatSession, explicit?: Record<string, unknown>, sourceLabel?: string): SessionMvuState {
  const card = state.characters.find(c => c.id === session.characterId);
  let initial = explicit;
  let origin = sourceLabel ?? "手动创建";
  if (!initial) {
    const candidates = [
      session.messages[0]?.content ?? "",
      card?.firstMessage ?? "",
      ...(card?.alternateGreetings ?? []),
    ];
    for (const text of candidates) {
      const extracted = parseMvuInitFromText(text);
      if (extracted) { initial = extracted; origin = "从开场白自动提取"; break; }
    }
  }
  initial ??= {};
  const validated = applyMvuPatches({}, Object.entries(initial).map(([k, value]) => ({ op: "add", path: `/stat_data/${k.replace(/~/g, "~0").replace(/\//g, "~1")}`, value })));
  const statData = validated.ok ? validated.next : {};
  session.mvu = {
    statData,
    updatedAt: new Date().toISOString(),
    initializedFrom: origin,
    receipts: [],
  };
  session.play = { ...session.play, mvuEnabled: true, mvuAutoSettle: session.play?.mvuAutoSettle ?? true };
  scheduleSave();
  render();
  return session.mvu;
}

export function setSessionMvuEnabled(session: ChatSession, enabled: boolean): void {
  session.play = { ...session.play, mvuEnabled: enabled };
  if (enabled && !session.mvu) {
    initSessionMvu(session);
    return;
  }
  scheduleSave();
  render();
}

/** 保存用户在状态面板里手写的完整变量 JSON（或含 stat_data 的包装对象）。 */
export function saveSessionMvuJson(session: ChatSession, jsonText: string): { ok: boolean; error?: string; changed?: number } {
  let parsed: unknown;
  try {
    parsed = JSON.parse(jsonText);
  } catch (error) {
    return { ok: false, error: `JSON 格式错误：${error instanceof Error ? error.message : String(error)}` };
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    return { ok: false, error: "变量根节点必须是 JSON 对象（可直接粘贴 stat_data 内容，也可含 stat_data 包装）。" };
  }
  const obj = parsed as Record<string, unknown>;
  const statData = obj.stat_data && typeof obj.stat_data === "object" && !Array.isArray(obj.stat_data)
    ? obj.stat_data as Record<string, unknown>
    : obj;
  if (!session.mvu) initSessionMvu(session, {});
  const before = session.mvu!.statData;
  const ops = Object.entries(statData).map(([k, value]) => ({
    op: "add" as const,
    path: `/stat_data/${k.replace(/~/g, "~0").replace(/\//g, "~1")}`,
    value,
  }));
  // 先验证并替换整个 stat_data：与旧对象 diff，删除旧有但新 JSON 未保留的顶层字段。
  const validated = applyMvuPatches({}, ops);
  if (!validated.ok) return { ok: false, error: validated.error };
  const removedOps = Object.keys(before)
    .filter(k => !(k in validated.next))
    .map(k => ({ op: "remove" as const, path: `/stat_data/${k.replace(/~/g, "~0").replace(/\//g, "~1")}` }));
  const combined = applyMvuPatches(before, [
    ...Object.keys(validated.next).map(k => ({ op: "add" as const, path: `/stat_data/${k.replace(/~/g, "~0").replace(/\//g, "~1")}`, value: validated.next[k] })),
    ...removedOps,
  ]);
  if (!combined.ok) return { ok: false, error: combined.error };
  session.mvu!.statData = combined.next;
  session.play = { ...session.play, mvuEnabled: true };
  session.mvu!.updatedAt = new Date().toISOString();
  session.mvu!.lastError = undefined;
  const changes = computeManualMvuChanges(before, combined.next);
  if (changes.length) {
    pushReceipt(session, {
      id: newId("mvu"), at: new Date().toISOString(), manual: true, summary: "手动编辑变量",
      model: "手动", changes,
    });
  }
  scheduleSave();
  render();
  return { ok: true, changed: changes.length };
}

/** 后台结算：并发请求自动排队一次；若期间被回滚/重写则丢弃结果，正常推进下一轮则不丢结算。 */
export async function runMvuSettlement(
  session: ChatSession,
  opts: { manual?: boolean; request?: CompleteRequestFn } = {},
): Promise<boolean> {
  if (!session.mvu) {
    if (opts.manual) initSessionMvu(session);
    else return false;
  }
  if (!opts.manual && session.play?.mvuEnabled === false) return false;

  if (mvuBusy.has(session.id)) {
    if (!opts.manual) mvuQueued.add(session.id);
    return false;
  }
  const request = opts.request ?? completeWithModel;
  mvuBusy.add(session.id);
  const before = structuredClone(session.mvu!.statData);
  // 以最后一条有内容的剧情消息作为本次结算锚点（回滚/重写会改变 id 或内容，单纯追加下一轮不会）。
  const targetMsg = [...session.messages].reverse().find(m => (m.role === "assistant" || m.role === "user") && m.content.trim());
  const anchorMsgId = targetMsg?.id;
  const anchorContent = targetMsg?.content ?? "";

  if (session.mvu!.lastError) session.mvu!.lastError = undefined;
  render();

  const card = state.characters.find(c => c.id === session.characterId);
  const route = resolveBackgroundRoute(state.providers, session, {
    activeProviderId: state.settings.activeProviderId,
    activeModel: state.settings.activeModel,
  });
  const messages = buildMvuSettlementPrompt({
    statData: before,
    messages: session.messages,
    userName: session.personaName || "用户",
    characterName: card?.name || "角色",
    customRules: session.play?.mvuRules,
    worldHints: cardMvuHints(session),
  });

  let success = false;
  try {
    const raw = await request({
      providerId: route.providerId,
      model: route.model,
      messages,
      temperature: 0.2,
      maxTokens: 1800,
      timeoutMs: 120_000,
    });
    const parsed = parseMvuModelOutput(raw);
    const applied = applyMvuPatches(before, parsed.operations);
    if (!applied.ok) throw new Error(`本次变量结算未写入（已整批回滚）：${applied.error}`);

    const live = findLiveSession(session.id);
    if (!live?.mvu) return false;
    const idx = anchorMsgId ? live.messages.findIndex(m => m.id === anchorMsgId) : -1;
    const stillValid = anchorMsgId
      ? idx >= 0 && live.messages[idx].content === anchorContent
      : live.messages.length === session.messages.length;

    if (!stillValid) {
      live.mvu.lastError = undefined;
      scheduleSave();
      render();
      return false; // 剧情已被回滚或重写，旧时点结算直接作废
    }

    live.mvu.statData = applied.next;
    live.mvu.updatedAt = new Date().toISOString();
    live.mvu.lastError = undefined;
    if (opts.manual || applied.changes.length > 0 || parsed.analysis) {
      pushReceipt(live, {
        id: newId("mvu"),
        at: new Date().toISOString(),
        ...(anchorMsgId ? { messageId: anchorMsgId } : {}),
        model: route.model,
        ...(parsed.analysis ? { summary: parsed.analysis } : {}),
        ...(opts.manual ? { manual: true } : {}),
        changes: applied.changes,
      });
    }
    syncLastMessageMvuSnapshot(live);
    success = true;
    scheduleSave();
    render();
    void import("./statusbar.ts").then(m => m.refreshStatusBarStates(() => live));
    return true;
  } catch (error) {
    const live = findLiveSession(session.id);
    if (live?.mvu) {
      live.mvu.lastError = error instanceof Error ? error.message : String(error);
      scheduleSave();
    }
    if (opts.manual) showToast(`变量结算失败：${live?.mvu?.lastError ?? "未知错误"}`);
    render();
    return false;
  } finally {
    mvuBusy.delete(session.id);
    if (mvuQueued.delete(session.id)) {
      const live = findLiveSession(session.id);
      if (live && live.play?.mvuEnabled !== false) {
        window.setTimeout(() => { void runMvuSettlement(live); }, 50);
      }
    }
  }
  return success;
}
