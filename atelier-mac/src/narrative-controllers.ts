/** 第三批叙事智能控制器：剧情罗盘、故事导演 Guide 队列、AI 检定与事实记忆簿（不反向依赖 streaming.ts）。 */
import type { ChatSession, GuideItem, MemoryBookEntry, MemoryFactCategory, StoryRouteOption } from "../../atelier-core/src/types.ts";
import {
  buildCompassPrompt, buildRouteForkSession, isRouteRevealed, parseCompassRoutes,
} from "../../atelier-core/src/compass.ts";
import {
  advanceGuideAfterTurn, buildDirectorChatPrompt, currentGuideItem, makeGuideItem,
  normalizeDirectorState, parseDirectorBrainstormReply,
} from "../../atelier-core/src/director.ts";
import {
  buildMemoryBookExtractPrompt, isDuplicateMemoryFact, normalizeMemoryBookEntries,
  parseMemoryBookFacts,
} from "../../atelier-core/src/memory-book.ts";
import { findNumericStatInMvu, formatDiceForContext, rollDiceCheck } from "../../atelier-core/src/dice.ts";
import type { CompleteRequestFn } from "./background-llm.ts";
import { completeWithModel } from "./background-llm.ts";
import { state, scheduleSave } from "./app-state.ts";
import { render, showToast } from "./app-render.ts";
import { activeSessionOwnerKey } from "./app-domain.ts";
import { archives } from "./chat-dialogs.ts";
import { newId, nowIso } from "./state.ts";
import { advanceStory } from "../../atelier-core/src/timeline.ts";
import { stripMvuBlocks } from "../../atelier-core/src/mvu.ts";
import { stripRedactTags } from "../../atelier-core/src/redaction.ts";
import { createBranchId } from "../../atelier-core/src/timeline.ts";

function findLiveSession(sessionId: string): ChatSession | undefined {
  return Object.values(state.sessions ?? {}).find(s => s.id === sessionId);
}

function bgRoute(session: ChatSession) {
  const play = session.play ?? {};
  const token = play.backgroundModelId?.trim() || play.foregroundModelId?.trim() || "";
  let providerId = state.settings.activeProviderId;
  let model = state.settings.activeModel;
  if (token.includes("::")) {
    const [pid, m] = token.split("::");
    providerId = pid; model = m;
  } else if (token) model = token;
  return { providerId, model };
}

function cleanStoryHistory(session: ChatSession, limit = 10, perMsg = 900) {
  return session.messages
    .filter(m => !m.excludeFromContext && !m.isSystem && m.content.trim())
    .slice(-limit)
    .map(m => ({ role: m.role, content: stripRedactTags(stripMvuBlocks(m.content)).slice(0, perMsg) }));
}

// ---------------- 剧情罗盘 ----------------

export function isCompassBusy(sessionId: string): boolean {
  return compassTokens.has(sessionId);
}
const compassTokens = new Map<string, symbol>();

export async function generateCompassRoutes(
  session: ChatSession,
  opts: { hint?: string; request?: CompleteRequestFn } = {},
): Promise<boolean> {
  const live = findLiveSession(session.id) ?? session;
  if (compassTokens.has(live.id)) { showToast("正在推演剧情路线，请稍候…"); return false; }
  const token = Symbol("compass");
  compassTokens.set(live.id, token);
  const anchorId = live.messages[live.messages.length - 1]?.id;
  live.compass = {
    routes: live.compass?.routes ?? [],
    blindBox: live.compass?.blindBox ?? true,
    revealedIds: live.compass?.revealedIds ?? [],
    anchorMessageId: anchorId,
  };
  render();
  const card = state.characters.find(c => c.id === live.characterId) ?? state.characters[0];
  const route = bgRoute(live);
  const request = opts.request ?? completeWithModel;
  try {
    const raw = await request({
      ...route,
      messages: buildCompassPrompt({
        characterName: card?.name || "角色",
        userName: live.personaName || "用户",
        history: cleanStoryHistory(live, 10, 900),
        memorySummary: live.memorySummary,
        mvuSummary: live.mvu ? JSON.stringify(live.mvu.statData).slice(0, 1200) : undefined,
        extraHint: opts.hint,
      }),
      temperature: 0.85,
      maxTokens: 1800,
      timeoutMs: 90_000,
    });
    const stillLive = findLiveSession(live.id);
    if (!stillLive || compassTokens.get(live.id) !== token) return false;
    if (stillLive.messages[stillLive.messages.length - 1]?.id !== anchorId) {
      showToast("推演期间剧情已推进，请重新推演路线。");
      return false;
    }
    const routes = parseCompassRoutes(raw);
    stillLive.compass = {
      routes, blindBox: stillLive.compass?.blindBox ?? true, revealedIds: [], generatedAt: nowIso(), ...(anchorId ? { anchorMessageId: anchorId } : {}),
    };
    scheduleSave();
    return true;
  } catch (error) {
    showToast(error instanceof Error ? error.message : "剧情路线推演失败");
    return false;
  } finally {
    if (compassTokens.get(live.id) === token) compassTokens.delete(live.id);
    render();
  }
}

export function setCompassBlindBox(session: ChatSession, blindBox: boolean): void {
  session.compass = session.compass
    ? { ...session.compass, blindBox, revealedIds: blindBox ? session.compass.revealedIds : [] }
    : { routes: [], blindBox, revealedIds: [] };
  scheduleSave();
}

export function revealCompassRoute(session: ChatSession, routeId: string): boolean {
  if (!session.compass) return false;
  if (isRouteRevealed(session.compass, routeId)) return false;
  session.compass = { ...session.compass, revealedIds: [...session.compass.revealedIds, routeId] };
  scheduleSave();
  render();
  return true;
}

/** 从当前会话在罗盘路线的锚点处分叉；返回新会话（未触发正文生成，由调用方决定何时 startResponse）。 */
export function forkSessionForRoute(session: ChatSession, routeId: string): { ok: boolean; session?: ChatSession; route?: StoryRouteOption; error?: string } {
  const route = session.compass?.routes.find(r => r.id === routeId);
  if (!route) return { ok: false, error: "这条路线不存在或已失效" };
  const live = findLiveSession(session.id) ?? session;
  const anchorId = live.compass?.anchorMessageId;
  const messages = anchorId && live.messages.some(m => m.id === anchorId)
    ? live.messages.slice(0, live.messages.findIndex(m => m.id === anchorId) + 1)
    : live.messages;
  const base = { ...live, messages };
  const forked = buildRouteForkSession(base, route, { sessionId: newId("session"), branchId: createBranchId(), now: nowIso() });
  archives().unshift(live);
  const ownerKey = live.groupId ? `group:${live.groupId}` : live.characterId;
  state.sessions[ownerKey] = forked;
  scheduleSave();
  render();
  return { ok: true, session: forked, route };
}

// ---------------- 故事导演与 Guide 队列 ----------------

export function ensureDirector(session: ChatSession) {
  session.director = normalizeDirectorState(session.director ?? undefined);
  return session.director;
}

export function addGuideToSession(session: ChatSession, text: string, turns = 1): boolean {
  const clean = text.trim();
  if (!clean) return false;
  const director = ensureDirector(session);
  const item = makeGuideItem(clean, turns);
  item.id = newId("guide");
  director.guideQueue = [...director.guideQueue, item].slice(0, 60);
  scheduleSave();
  render();
  return true;
}

export function updateGuideText(session: ChatSession, id: string, text: string): void {
  const director = ensureDirector(session);
  const clean = text.trim();
  if (!clean) return;
  director.guideQueue = director.guideQueue.map(g => g.id === id ? { ...g, text: clean.slice(0, 600) } : g);
  scheduleSave();
  render();
}

export function setGuideTurns(session: ChatSession, id: string, turns: number): void {
  const director = ensureDirector(session);
  const t = Math.max(1, Math.min(20, Math.round(turns) || 1));
  director.guideQueue = director.guideQueue.map(g => g.id === id ? { ...g, turns: t } : g);
  scheduleSave();
}

export function guideAction(session: ChatSession, id: string, action: "up" | "down" | "delete" | "skip" | "done"): void {
  const director = ensureDirector(session);
  const idx = director.guideQueue.findIndex(g => g.id === id);
  if (idx < 0) return;
  const list = [...director.guideQueue];
  if (action === "up" && idx > 0) { [list[idx - 1], list[idx]] = [list[idx], list[idx - 1]]; }
  else if (action === "down" && idx < list.length - 1) { [list[idx + 1], list[idx]] = [list[idx], list[idx + 1]]; }
  else if (action === "delete") list.splice(idx, 1);
  else if (action === "skip") list[idx] = { ...list[idx], status: "skipped" };
  else if (action === "done") list[idx] = { ...list[idx], status: "done", elapsed: list[idx].turns };
  director.guideQueue = list;
  scheduleSave();
  render();
}

export function setDirectorAutoAdvance(session: ChatSession, enabled: boolean): void {
  const director = ensureDirector(session);
  director.autoAdvance = enabled;
  scheduleSave();
}

/** 每轮正文完成后由 finishStream 调用：推进当前 Guide。 */
export function advanceSessionGuideAfterTurn(session: ChatSession): boolean {
  if (!session.director) return false;
  const director = normalizeDirectorState(session.director);
  const { next, completed } = advanceGuideAfterTurn(director);
  session.director = next;
  if (completed) showToast(`导演 Guide「${completed.text.slice(0, 24)}${completed.text.length > 24 ? "…" : ""}」已完成`);
  return Boolean(completed);
}

const directorTokens = new Map<string, symbol>();
const directorSuggestions = new Map<string, string[]>();

export function isDirectorBusy(sessionId: string): boolean {
  return directorTokens.has(sessionId);
}

export function getDirectorSuggestions(sessionId: string): string[] {
  return directorSuggestions.get(sessionId) ?? [];
}

export function adoptDirectorSuggestions(session: ChatSession): number {
  const items = directorSuggestions.get(session.id) ?? [];
  if (!items.length) return 0;
  const director = ensureDirector(session);
  const added = items.map(text => { const g = makeGuideItem(text, 1); g.id = newId("guide"); return g; });
  director.guideQueue = [...director.guideQueue, ...added].slice(0, 60);
  directorSuggestions.delete(session.id);
  scheduleSave();
  render();
  return added.length;
}

export async function sendDirectorBrainstorm(
  session: ChatSession,
  userMessage: string,
  opts: { request?: CompleteRequestFn } = {},
): Promise<boolean> {
  const text = userMessage.trim();
  if (!text) return false;
  if (directorTokens.has(session.id)) { showToast("导演还在思考上一条讨论，请稍候…"); return false; }
  const live = findLiveSession(session.id) ?? session;
  const token = Symbol("director");
  directorTokens.set(live.id, token);
  const director = ensureDirector(live);
  director.chat = [...director.chat, { id: newId("dt"), role: "user" as const, content: text.slice(0, 3000), createdAt: nowIso() }].slice(-40);
  render();
  const card = state.characters.find(c => c.id === live.characterId) ?? state.characters[0];
  const route = bgRoute(live);
  const request = opts.request ?? completeWithModel;
  try {
    const raw = await request({
      ...route,
      messages: buildDirectorChatPrompt({
        characterName: card?.name || "角色",
        director,
        storyDigest: cleanStoryHistory(live, 8, 500),
        userMessage: text,
      }),
      temperature: 0.8,
      maxTokens: 1500,
      timeoutMs: 90_000,
    });
    if (directorTokens.get(live.id) !== token) return false;
    const target = findLiveSession(live.id);
    if (!target || !target.director) return false;
    const parsed = parseDirectorBrainstormReply(raw);
    target.director.chat = [...target.director.chat, { id: newId("dt"), role: "assistant" as const, content: parsed.reply, createdAt: nowIso() }].slice(-40);
    if (parsed.suggestedGuides.length) directorSuggestions.set(live.id, parsed.suggestedGuides);
    else directorSuggestions.delete(live.id);
    scheduleSave();
    return true;
  } catch (error) {
    if (directorTokens.get(live.id) === token) {
      showToast(error instanceof Error ? error.message : "导演对话失败");
      const target = findLiveSession(live.id);
      if (target?.director) target.director.chat = [...target.director.chat, { id: newId("dt"), role: "assistant" as const, content: `（导演暂时无法回复：${error instanceof Error ? error.message : String(error)}）`, createdAt: nowIso() }].slice(-40);
      scheduleSave();
    }
    return false;
  } finally {
    if (directorTokens.get(live.id) === token) directorTokens.delete(live.id);
    render();
  }
}

export async function generateGuideOutline(
  session: ChatSession,
  opts: { request?: CompleteRequestFn } = {},
): Promise<boolean> {
  const live = findLiveSession(session.id) ?? session;
  if (directorTokens.has(live.id)) { showToast("导演正在处理任务，请稍候…"); return false; }
  const token = Symbol("outline");
  directorTokens.set(live.id, token);
  render();
  const card = state.characters.find(c => c.id === live.characterId) ?? state.characters[0];
  const route = bgRoute(live);
  const request = opts.request ?? completeWithModel;
  try {
    const raw = await request({
      ...route,
      messages: [
        { role: "system", content: "你是剧情总导演。根据当前剧情走向，把接下来的故事拆成 5 个按顺序推进的 Guide 阶段（每阶段一句话、明确要发生的剧情事件或转折，不写台词）。只输出 <guide_plan>[\"第1阶段...\",\"第2阶段...\",...]</guide_plan> 标签，不要其它内容。" },
        { role: "user", content: `角色：${card?.name || "角色"}\n近期剧情：\n${cleanStoryHistory(live, 8, 600).map(m => `${m.role === "user" ? "玩家" : "角色"}：${m.content}`).join("\n")}` },
      ],
      temperature: 0.8,
      maxTokens: 1000,
      timeoutMs: 90_000,
    });
    if (directorTokens.get(live.id) !== token) return false;
    const { suggestedGuides } = parseDirectorBrainstormReply(raw);
    if (!suggestedGuides.length) throw new Error("导演未给出有效阶段大纲，请重试");
    const target = findLiveSession(live.id) ?? live;
    const director = ensureDirector(target);
    director.guideQueue = [...director.guideQueue.filter(g => g.status === "done"), ...suggestedGuides.map(text => { const g: GuideItem = makeGuideItem(text, 1); g.id = newId("guide"); return g; })].slice(0, 60);
    scheduleSave();
    showToast(`已拆解并写入 ${suggestedGuides.length} 条 Guide 队列`);
    return true;
  } catch (error) {
    if (directorTokens.get(live.id) === token) showToast(error instanceof Error ? error.message : "大纲拆解失败");
    return false;
  } finally {
    if (directorTokens.get(live.id) === token) directorTokens.delete(live.id);
    render();
  }
}

// ---------------- AI 检定骰子 ----------------

export interface RollRequestOptions {
  label?: string;
  formula?: string;
  attributeName?: string;
  attributeValueText?: string;
  dcText?: string;
  bonusText?: string;
  advantage?: "normal" | "adv" | "dis";
}

/** 生成检定结果消息写入会话（不触发 LLM）；返回记录供调用方决定是否接着 startResponse。 */
export function commitDiceRollToSession(session: ChatSession, opts: RollRequestOptions): { ok: boolean; messageId?: string; error?: string } {
  let attributeValue: number | undefined;
  const rawVal = opts.attributeValueText?.trim();
  if (rawVal) {
    const n = Number(rawVal);
    if (!Number.isFinite(n)) return { ok: false, error: "属性值必须是数字" };
    attributeValue = n;
  } else if (opts.attributeName?.trim()) {
    const found = findNumericStatInMvu(session.mvu?.statData, opts.attributeName);
    if (found) attributeValue = found.value;
  }
  const dc = opts.dcText?.trim() ? Number(opts.dcText) : undefined;
  if (dc !== undefined && !Number.isFinite(dc)) return { ok: false, error: "难度 DC 必须是数字" };
  const bonus = opts.bonusText?.trim() ? Number(opts.bonusText) : undefined;
  if (bonus !== undefined && !Number.isFinite(bonus)) return { ok: false, error: "奖励加值必须是数字" };
  try {
    const record = rollDiceCheck({
      label: opts.label, formula: opts.formula, ...(attributeValue !== undefined ? { attributeValue } : {}),
      ...(opts.attributeName?.trim() ? { attributeName: opts.attributeName.trim() } : {}),
      ...(dc !== undefined ? { dc } : {}), ...(bonus !== undefined ? { bonus } : {}),
      ...(opts.advantage ? { advantage: opts.advantage } : {}),
      id: newId("dice"), now: nowIso(),
    });
    const messageId = newId("msg");
    session.messages.push({ id: messageId, role: "user", content: formatDiceForContext(record), dice: record, createdAt: nowIso() });
    session.updatedAt = nowIso();
    advanceStory(session);
    scheduleSave();
    render();
    return { ok: true, messageId };
  } catch (error) {
    return { ok: false, error: error instanceof Error ? error.message : String(error) };
  }
}

// ---------------- 事实记忆簿 ----------------

export function normalizeSessionMemoryBook(session: ChatSession): MemoryBookEntry[] {
  if (!session.memoryBook) session.memoryBook = [];
  else session.memoryBook = normalizeMemoryBookEntries(session.memoryBook);
  return session.memoryBook;
}

export function addMemoryBookEntry(session: ChatSession, content: string, category: MemoryFactCategory = "fact"): boolean {
  const clean = content.trim();
  if (!clean) return false;
  const list = normalizeSessionMemoryBook(session);
  if (isDuplicateMemoryFact(list, clean)) { showToast("记忆簿里已经有相近的事实条目了"); return false; }
  const now = nowIso();
  list.push({ id: newId("memb"), content: clean.slice(0, 500), category, pinned: false, enabled: true, turnIndex: session.messages.length, createdAt: now, updatedAt: now });
  session.memoryBook = list.slice(-400);
  scheduleSave();
  render();
  return true;
}

export function toggleMemoryBookFlag(session: ChatSession, id: string, flag: "pinned" | "enabled"): void {
  const list = normalizeSessionMemoryBook(session);
  session.memoryBook = list.map(e => e.id === id ? { ...e, [flag]: !e[flag], updatedAt: nowIso() } : e);
  scheduleSave();
  render();
}

export function editMemoryBookEntry(session: ChatSession, id: string, patch: { content?: string; category?: MemoryFactCategory }): void {
  const list = normalizeSessionMemoryBook(session);
  const clean = patch.content?.trim();
  if (patch.content !== undefined && !clean) return;
  session.memoryBook = list.map(e => e.id === id ? {
    ...e,
    ...(clean ? { content: clean.slice(0, 500) } : {}),
    ...(patch.category ? { category: patch.category } : {}),
    updatedAt: nowIso(),
  } : e);
  scheduleSave();
  render();
}

export function removeMemoryBookEntry(session: ChatSession, id: string): void {
  const list = normalizeSessionMemoryBook(session);
  session.memoryBook = list.filter(e => e.id !== id);
  scheduleSave();
  render();
}

const memoryExtractTokens = new Map<string, symbol>();

export function isMemoryBookBusy(sessionId: string): boolean {
  return memoryExtractTokens.has(sessionId);
}

/** 后台提取近期剧情事实；去重合并后最多追加 5 条/次。 */
export async function extractMemoryBookFacts(
  session: ChatSession,
  opts: { manual?: boolean; request?: CompleteRequestFn } = {},
): Promise<number> {
  const live = findLiveSession(session.id) ?? session;
  if (memoryExtractTokens.has(live.id)) return 0;
  if (live.messages.filter(m => !m.excludeFromContext).length < 2) {
    if (opts.manual) showToast("剧情太短，暂时没有可提取的新事实");
    return 0;
  }
  const token = Symbol("memextract");
  memoryExtractTokens.set(live.id, token);
  render();
  const card = state.characters.find(c => c.id === live.characterId) ?? state.characters[0];
  const route = bgRoute(live);
  const request = opts.request ?? completeWithModel;
  try {
    const existing = normalizeSessionMemoryBook(live);
    const raw = await request({
      ...route,
      messages: buildMemoryBookExtractPrompt({ characterName: card?.name || "角色", existing, messages: cleanStoryHistory(live, 6, 1200) }),
      temperature: 0.2,
      maxTokens: 900,
      timeoutMs: 75_000,
    });
    if (memoryExtractTokens.get(live.id) !== token) return 0;
    const target = findLiveSession(live.id) ?? live;
    const current = normalizeSessionMemoryBook(target);
    const parsed = parseMemoryBookFacts(raw);
    const fresh = parsed.filter(item => !isDuplicateMemoryFact(current, item.content)).slice(0, 5);
    if (fresh.length) {
      const now = nowIso();
      const lastMsg = [...target.messages].reverse().find(m => !m.excludeFromContext);
      const added: MemoryBookEntry[] = fresh.map(f => ({
        id: newId("memb"), content: f.content, category: f.category, pinned: false, enabled: true,
        turnIndex: target.messages.length, ...(lastMsg ? { sourceMessageId: lastMsg.id } : {}), createdAt: now, updatedAt: now,
      }));
      const merged = [...current, ...added];
      // 超过 400 条时优先淘汰最旧且未固定、未启用的条目
      while (merged.length > 400) {
        const dropIdx = merged.findIndex(e => !e.pinned);
        if (dropIdx < 0) break;
        merged.splice(dropIdx, 1);
      }
      target.memoryBook = merged;
      scheduleSave();
      if (opts.manual) showToast(`记忆簿新增 ${added.length} 条事实${parsed.length > fresh.length ? "（已自动去重跳过重复项）" : ""}`);
    } else if (opts.manual) {
      showToast("这几轮没有提取到不重复的新事实");
    }
    return fresh.length;
  } catch (error) {
    if (opts.manual) showToast(`记忆簿提取失败：${error instanceof Error ? error.message : String(error)}`);
    return 0;
  } finally {
    if (memoryExtractTokens.get(live.id) === token) memoryExtractTokens.delete(live.id);
    render();
  }
}
