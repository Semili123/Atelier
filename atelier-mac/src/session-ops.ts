import { tokenizeRedactions } from "../../atelier-core/src/redaction.ts";
import { stripMvuBlocks } from "../../atelier-core/src/mvu.ts";
import type { ChatSession } from "@core/types.ts";
import { createSession, newId, nowIso, type AppState } from "./state.ts";

export function ownerKeyFor(characterId: string, groupId?: string): string {
  return groupId ? `group:${groupId}` : characterId;
}

export function activeOwnerKey(state: AppState): string {
  return state.activeGroupId ? `group:${state.activeGroupId}` : state.activeCharacterId;
}

/** 把指定会话移动到目标角色：目标原当前会话进入归档，源角色当前会话若被移走则补一个新会话或归档会话。 */
export function moveSessionToCharacter(state: AppState, sessionId: string, targetCharId: string): boolean {
  const targetChar = state.characters.find(c => c.id === targetCharId);
  if (!targetChar) return false;
  state.chatArchives ??= {};
  let found: ChatSession | undefined;
  let foundOwnerKey: string | undefined;
  let fromArchive = false;

  for (const key of Object.keys(state.sessions)) {
    if (state.sessions[key]?.id === sessionId) { found = state.sessions[key]; foundOwnerKey = key; fromArchive = false; break; }
  }
  if (!found) {
    for (const [key, list] of Object.entries(state.chatArchives)) {
      const idx = (list ?? []).findIndex(s => s.id === sessionId);
      if (idx >= 0) { found = list[idx]; foundOwnerKey = key; fromArchive = true; break; }
    }
  }
  if (!found || !foundOwnerKey) return false;
  if (!fromArchive && foundOwnerKey === targetCharId) return false;

  if (fromArchive) {
    state.chatArchives[foundOwnerKey] = (state.chatArchives[foundOwnerKey] ?? []).filter(s => s.id !== sessionId);
  } else {
    const replacement = state.chatArchives[foundOwnerKey]?.shift();
    if (replacement) state.sessions[foundOwnerKey] = replacement;
    else {
      const srcChar = state.characters.find(c => c.id === foundOwnerKey) ?? state.characters[0];
      const fresh = createSession(srcChar, found.presetId, found.modelId);
      fresh.id = newId("session");
      fresh.createdAt = fresh.updatedAt = nowIso();
      if (foundOwnerKey.startsWith("group:")) {
        fresh.groupId = foundOwnerKey.slice("group:".length);
        fresh.title = found.title;
      }
      state.sessions[foundOwnerKey] = fresh;
    }
  }

  if (state.sessions[targetCharId] && state.sessions[targetCharId].id !== found.id) {
    (state.chatArchives[targetCharId] ??= []).unshift(state.sessions[targetCharId]);
  }
  found.characterId = targetCharId;
  delete found.groupId;
  state.sessions[targetCharId] = found;
  state.activeGroupId = undefined;
  state.activeCharacterId = targetCharId;
  return true;
}

export interface MessageSearchHit {
  messageId: string;
  characterId: string;
  sessionId: string;
  role: string;
  speakerName?: string;
  snippet: string;
  sessionTitle: string;
  isArchived: boolean;
  groupId?: string;
}

/** Mask covered words before truncating: a slice may otherwise cut off a closing tag. */
export function historyPreview(content: string): string {
  return tokenizeRedactions(stripMvuBlocks(content)).map(t => t.type === "text" ? t.text : "▰▰▰").join("");
}

/** 跨所有角色当前会话、归档会话与群聊会话检索消息内容。 */
export function searchMessagesAcrossChats(state: AppState, query: string, limit = 40): MessageSearchHit[] {
  const q = query.trim().toLowerCase();
  if (!q) return [];
  const hits: MessageSearchHit[] = [];
  const owners: Array<{ key: string; charId: string; name: string; groupId?: string }> = [
    ...state.characters.map(c => ({ key: c.id, charId: c.id, name: c.name })),
    ...(state.groups ?? []).map(g => ({ key: `group:${g.id}`, charId: g.memberIds[0] ?? state.characters[0]?.id ?? "", name: g.name, groupId: g.id })),
  ];
  const pushSession = (session: ChatSession | undefined, owner: (typeof owners)[number], isArchived: boolean) => {
    if (!session || hits.length >= limit) return;
    const title = session.title?.trim() || historyPreview(session.messages.find(m => m.role === "user")?.content ?? "").slice(0, 16) || "对话";
    for (const m of session.messages) {
      if (hits.length >= limit) break;
      const text = historyPreview(m.content || "");
      const idx = text.toLowerCase().indexOf(q);
      if (idx < 0) continue;
      const start = Math.max(0, idx - 24);
      const end = Math.min(text.length, idx + query.trim().length + 36);
      hits.push({
        messageId: m.id,
        characterId: owner.charId,
        sessionId: session.id,
        role: m.role,
        speakerName: m.speakerName,
        snippet: `${start > 0 ? "…" : ""}${text.slice(start, end)}${end < text.length ? "…" : ""}`,
        sessionTitle: title,
        isArchived,
        groupId: owner.groupId,
      });
    }
  };
  for (const owner of owners) {
    pushSession(state.sessions[owner.key], owner, false);
    for (const s of state.chatArchives?.[owner.key] ?? []) pushSession(s, owner, true);
  }
  return hits;
}

export function jumpTargetForSession(state: AppState, sessionId: string, characterId: string): { found: boolean; isArchived: boolean; groupId?: string } {
  if (state.sessions[characterId]?.id === sessionId) return { found: true, isArchived: false };
  if ((state.chatArchives?.[characterId] ?? []).some(s => s.id === sessionId)) return { found: true, isArchived: true };
  for (const g of state.groups ?? []) {
    const key = `group:${g.id}`;
    if (state.sessions[key]?.id === sessionId) return { found: true, isArchived: false, groupId: g.id };
    if ((state.chatArchives?.[key] ?? []).some(s => s.id === sessionId)) return { found: true, isArchived: true, groupId: g.id };
  }
  return { found: false, isArchived: false };
}

/** 按会话 id 切换到目标会话（支持当前或任意角色/群的归档会话），并把原当前会话归档。 */
export function activateSessionById(state: AppState, sessionId: string): boolean {
  for (const [key, s] of Object.entries(state.sessions)) {
    if (s?.id === sessionId) {
      if (key.startsWith("group:")) state.activeGroupId = key.slice("group:".length);
      else { state.activeGroupId = undefined; state.activeCharacterId = key; }
      return true;
    }
  }
  state.chatArchives ??= {};
  for (const [key, list] of Object.entries(state.chatArchives)) {
    const idx = (list ?? []).findIndex(s => s.id === sessionId);
    if (idx < 0) continue;
    const [target] = list.splice(idx, 1);
    const current = state.sessions[key];
    if (current) list.unshift(current);
    state.sessions[key] = target;
    if (key.startsWith("group:")) state.activeGroupId = key.slice("group:".length);
    else { state.activeGroupId = undefined; state.activeCharacterId = key; }
    return true;
  }
  return false;
}
