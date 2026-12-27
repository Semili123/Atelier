/** 非破坏剧情操作：检查点回退/撤销、非破坏编辑分支（原会话完整保留进归档）。 */
import { advanceStory, captureStoryCheckpoint, ensureTimeline, rollbackToCheckpoint, undoLastRollback } from "../../atelier-core/src/timeline.ts";
import type { ChatSession } from "@core/types.ts";
import { newId, nowIso, type AppState } from "./state.ts";
import { ownerKeyFor } from "./session-ops.ts";

function markMemoryDirty(session: ChatSession, messageId: string): void {
  const memory = session.memory;
  if (!memory?.throughMessageId) return;
  const changed = session.messages.findIndex(m => m.id === messageId);
  const through = session.messages.findIndex(m => m.id === memory.throughMessageId);
  if (changed >= 0 && (through < 0 || changed <= through)) memory.dirty = true;
}

export function rollbackSessionToCheckpoint(session: ChatSession, checkpointId?: string): { ok: boolean; error?: string; label?: string } {
  const result = rollbackToCheckpoint(session, checkpointId);
  if (!result.ok) return { ok: false, error: result.error };
  session.recallCooldowns = {};
  markMemoryDirty(session, session.messages.at(-1)?.id ?? "");
  session.updatedAt = nowIso();
  return { ok: true, label: result.restored?.label };
}

export function undoSessionRollback(session: ChatSession): { ok: boolean; error?: string } {
  const result = undoLastRollback(session);
  if (!result.ok) return result;
  session.recallCooldowns = {};
  markMemoryDirty(session, session.messages.at(-1)?.id ?? "");
  session.updatedAt = nowIso();
  return { ok: true };
}

export function addManualCheckpoint(session: ChatSession, label: string): void {
  const timeline = ensureTimeline(session);
  timeline.checkpoints.push(captureStoryCheckpoint(session, label.trim().slice(0, 80) || "手动检查点", newId("cp")));
  if (timeline.checkpoints.length > 40) timeline.checkpoints.splice(0, timeline.checkpoints.length - 40);
}

/**
 * 非破坏编辑：克隆当前会话为一条新分支（原会话完整进入归档），
 * 在新分支截断到指定消息并应用修改，返回新会话供切换或立即重生成。
 */
export function createEditedBranch(
  state: AppState,
  current: ChatSession,
  messageId: string,
  newText: string,
  mode: "edit-user" | "edit-assistant" | "fork",
): ChatSession | null {
  const text = newText.trim();
  if (mode !== "fork" && !text) return null;
  const index = current.messages.findIndex(m => m.id === messageId);
  if (index < 0) return null;
  if (mode !== "fork" && current.messages[index].role !== (mode === "edit-user" ? "user" : "assistant")) return null;

  const now = nowIso();
  const next: ChatSession = structuredClone(current);
  next.id = newId("session");
  next.createdAt = now;
  next.updatedAt = now;
  next.title = `${current.title?.trim() || "对话"} · ${mode === "edit-user" ? "改输入分支" : mode === "edit-assistant" ? "改回复分支" : "分支"}`.slice(0, 80);
  next.messages = next.messages.slice(0, index + 1);
  if (mode !== "fork") {
    const target = next.messages[index];
    target.content = text;
    target.contextContent = undefined;
    target.alternatives = undefined;
    target.alternativeIndex = undefined;
    target.alternativeStates = undefined;
    target.aborted = undefined;
  }
  next.branchFrom = { sessionId: current.id, messageId };
  next.familyId = current.familyId ?? current.id;
  next.familyAnchor = messageId;
  next.branchOp = mode === "fork" ? "fork" : mode;
  next.pendingGuidance = undefined;
  next.timeline = {
    branchId: newId("br"),
    revision: 1,
    lastStoryChangeRevision: 1,
    checkpoints: [],
  };
  delete next.recallCooldowns;
  if (next.memory?.throughMessageId && !next.messages.some(m => m.id === next.memory?.throughMessageId)) {
    next.memorySummary = "";
    next.memory.throughMessageId = undefined;
    next.memory.dirty = false;
  }

  const ownerKey = ownerKeyFor(current.characterId, current.groupId);
  state.chatArchives ??= {};
  (state.chatArchives[ownerKey] ??= []).unshift(current);
  state.sessions[ownerKey] = next;
  return next;
}

/** 原地修改消息后推进剧情版本，使在途异步派生任务失效。 */
export function applyInPlaceMessageEdit(session: ChatSession, messageId: string, text: string): boolean {
  const msg = session.messages.find(m => m.id === messageId);
  const trimmed = text.trim();
  if (!msg || !trimmed) return false;
  markMemoryDirty(session, msg.id);
  msg.content = trimmed;
  msg.contextContent = undefined;
  if (msg.alternatives?.length) msg.alternatives[msg.alternativeIndex ?? 0] = trimmed;
  advanceStory(session);
  return true;
}

export function applyDeleteMessage(session: ChatSession, messageId: string): void {
  markMemoryDirty(session, messageId);
  session.messages = session.messages.filter(m => m.id !== messageId);
  session.recallCooldowns = undefined;
  advanceStory(session);
}
