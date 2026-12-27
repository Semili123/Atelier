/** 权威剧情时间线：branchId / revision 单调递增、checkpoint 快照、过期异步判定（ADR-0001/0006 纯 TS 实现）。 */
import type { ChatMessage, ChatSession, StoryCheckpoint, StoryTimeline } from "./types.ts";

export type { StoryCheckpoint, StoryTimeline } from "./types.ts";

const MAX_CHECKPOINTS = 40;
const MAX_MESSAGES_SNAPSHOT = 2000;

export function createBranchId(): string {
  const cryptoObj = globalThis.crypto;
  if (cryptoObj?.randomUUID) return `br-${cryptoObj.randomUUID().slice(0, 8)}`;
  return `br-${Math.random().toString(36).slice(2, 10)}${Date.now().toString(36).slice(-4)}`;
}

export function ensureTimeline(session: ChatSession): StoryTimeline {
  const raw = session.timeline;
  if (raw && typeof raw.branchId === "string" && raw.branchId && typeof raw.revision === "number" && Number.isFinite(raw.revision)) {
    raw.checkpoints = Array.isArray(raw.checkpoints) ? raw.checkpoints : [];
    raw.lastStoryChangeRevision = Number.isFinite(raw.lastStoryChangeRevision) ? raw.lastStoryChangeRevision : raw.revision;
    return raw;
  }
  const timeline: StoryTimeline = { branchId: createBranchId(), revision: 0, lastStoryChangeRevision: 0, checkpoints: [] };
  session.timeline = timeline;
  return timeline;
}

function snapshotMessages(messages: ChatMessage[]): ChatMessage[] {
  return structuredClone(messages.slice(0, MAX_MESSAGES_SNAPSHOT));
}

export function captureStoryCheckpoint(session: ChatSession, label: string, id: string, at = new Date().toISOString()): StoryCheckpoint {
  return {
    id, at, label,
    branchId: ensureTimeline(session).branchId,
    revision: ensureTimeline(session).revision,
    messages: snapshotMessages(session.messages),
    memorySummary: session.memorySummary,
    memory: session.memory ? structuredClone(session.memory) : undefined,
    worldEffects: session.worldEffects ? structuredClone(session.worldEffects) : undefined,
    macroVariables: session.macroVariables ? structuredClone(session.macroVariables) : undefined,
    mvu: session.mvu ? structuredClone(session.mvu) : undefined,
    guideQueue: session.director ? structuredClone(session.director.guideQueue) : undefined,
    greetingIndex: session.greetingIndex,
  };
}

export function restoreStoryCheckpoint(session: ChatSession, checkpoint: StoryCheckpoint): void {
  session.messages = checkpoint.messages.map(message => structuredClone(message));
  if (checkpoint.mvu) session.mvu = structuredClone(checkpoint.mvu);
  else delete session.mvu;
  if (checkpoint.guideQueue) {
    if (session.director) session.director.guideQueue = structuredClone(checkpoint.guideQueue);
    else session.director = { guideQueue: structuredClone(checkpoint.guideQueue), chat: [], autoAdvance: true };
  }
  if (checkpoint.memorySummary !== undefined) session.memorySummary = checkpoint.memorySummary;
  else delete session.memorySummary;
  if (checkpoint.memory) session.memory = structuredClone(checkpoint.memory);
  else delete session.memory;
  if (checkpoint.worldEffects) session.worldEffects = structuredClone(checkpoint.worldEffects);
  else delete session.worldEffects;
  if (checkpoint.macroVariables) session.macroVariables = structuredClone(checkpoint.macroVariables);
  else delete session.macroVariables;
  if (checkpoint.greetingIndex !== undefined) session.greetingIndex = checkpoint.greetingIndex;
  else delete session.greetingIndex;
}

/** 推进一次权威剧情变更（正文提交、重生成替换、编辑、删除、swipe 切换等）。 */
export function advanceStory(session: ChatSession): StoryTimeline {
  const timeline = ensureTimeline(session);
  timeline.revision += 1;
  timeline.lastStoryChangeRevision = timeline.revision;
  timeline.undo = undefined;
  session.updatedAt = new Date().toISOString();
  return timeline;
}

export interface StoryAnchor {
  sessionId: string;
  branchId: string;
  revision: number;
}

export function storyAnchorOf(session: ChatSession): StoryAnchor {
  const timeline = ensureTimeline(session);
  return { sessionId: session.id, branchId: timeline.branchId, revision: timeline.revision };
}

/**
 * 后台派生任务（扩展 afterResponse、记忆摘要、状态结算）的结果是否仍然可提交：
 * 同一 branch，且 anchor.revision 在 [lastStoryChangeRevision, revision] 内。
 */
export function storyAnchorStillCurrent(session: ChatSession, anchor: StoryAnchor): boolean {
  if (session.id !== anchor.sessionId) return false;
  const timeline = ensureTimeline(session);
  return timeline.branchId === anchor.branchId &&
    anchor.revision >= timeline.lastStoryChangeRevision &&
    anchor.revision <= timeline.revision;
}

/** 生成前保存 checkpoint 并推进版本（开始一轮正文生成或替换）。 */
export function beginStoryTurn(session: ChatSession, label: string, checkpointId: string): StoryTimeline {
  const timeline = ensureTimeline(session);
  timeline.checkpoints.push(captureStoryCheckpoint(session, label, checkpointId));
  if (timeline.checkpoints.length > MAX_CHECKPOINTS) {
    timeline.checkpoints.splice(0, timeline.checkpoints.length - MAX_CHECKPOINTS);
  }
  timeline.branchId = createBranchId();
  return advanceStory(session);
}

/** 回退到某个 checkpoint（或最近一个）：恢复原剧情，创建新 branchId，revision 只增不减，并记录 undo。 */
export function rollbackToCheckpoint(session: ChatSession, checkpointId?: string): { ok: boolean; restored?: StoryCheckpoint; error?: string } {
  const timeline = ensureTimeline(session);
  if (!timeline.checkpoints.length) return { ok: false, error: "没有可回退的剧情检查点" };
  const index = checkpointId
    ? timeline.checkpoints.findIndex(item => item.id === checkpointId)
    : timeline.checkpoints.length - 1;
  if (index < 0) return { ok: false, error: "检查点不存在或已超出保留上限" };
  const target = timeline.checkpoints[index];
  const undo = captureStoryCheckpoint(session, `回退撤销前 · 第 ${timeline.revision} 版`, `undo-${Date.now()}`);
  restoreStoryCheckpoint(session, target);
  timeline.checkpoints.splice(index);
  timeline.branchId = createBranchId();
  timeline.undo = undo;
  advanceStory(session);
  // advanceStory 会清空 undo，重新放回刚生成的撤销快照
  timeline.undo = undo;
  return { ok: true, restored: target };
}

export function undoLastRollback(session: ChatSession): { ok: boolean; error?: string } {
  const timeline = ensureTimeline(session);
  if (!timeline.undo) return { ok: false, error: "没有可撤销的回退" };
  const undo = timeline.undo;
  restoreStoryCheckpoint(session, undo);
  timeline.branchId = createBranchId();
  advanceStory(session);
  return { ok: true };
}
