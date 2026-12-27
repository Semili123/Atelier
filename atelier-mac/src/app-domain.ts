/** 从共享状态派生的领域辅助：当前角色/会话/预设/平台与草稿、扩展运行记录。 */
import type { QuickCommand } from "./command-market.ts";
import { runExtensionScript } from "./extension-sandbox.ts";
import type { CharacterCard, ChatSession, ModelSpec, Preset, WorldInfoEntry, WorldBook, ChatMemory } from "../../atelier-core/src/types.ts";
import { createSession, nowIso, type ProviderConfig, type UserPersona } from "./state.ts";
import { state, secrets, editingProviderId, draft, providerDrafts, extensionRuntimeLogs, sessionDrafts, set, type ProviderDraft, type ExtensionRuntimeLog, type CharacterEditor } from "./app-state.ts";


export function activeCharacter(): CharacterCard {
  return state.characters.find((c) => c.id === state.activeCharacterId) ?? state.characters[0];
}

export function activeSessionOwnerKey(): string {
  return state.activeGroupId ? `group:${state.activeGroupId}` : state.activeCharacterId;
}

export function activeSession(): ChatSession {
  const char = activeCharacter();
  const key = activeSessionOwnerKey();
  let session = state.sessions[key];
  if (!session) {
    const group = state.activeGroupId ? state.groups?.find(g => g.id === state.activeGroupId) : undefined;
    const baseChar = group ? (state.characters.find(c => c.id === group.memberIds[0]) ?? char) : char;
    session = newSession(baseChar, state.activePresetId, state.settings.activeModel);
    if (group) {
      session.groupId = group.id;
      session.title = group.name;
    }
    state.sessions[key] = session;
  }
  return session;
}

export function sessionMemory(session: ChatSession): ChatMemory {
  return session.memory ??= { auto: false, entries: [] };
}

export function findChatSession(charId: string, sessionId: string): ChatSession | undefined {
  const current = state.sessions[charId];
  return current?.id === sessionId ? current : state.chatArchives?.[charId]?.find((s) => s.id === sessionId);
}

export function sceneCard(card: CharacterCard, session: ChatSession): CharacterCard {
  const scene = card.scenes?.find((s) => s.id === session.sceneId);
  return scene ? { ...card, scenario: scene.scenario } : card;
}

export function memoryText(session: ChatSession): string {
  const card = state.characters.find((c) => c.id === session.characterId);
  const notes = [...(card?.sharedMemories ?? []), ...(session.memory?.entries ?? [])]
    .filter((e) => e.enabled && e.content.trim()).map((e) => `• ${e.content.trim()}`);
  const summary = session.memorySummary?.trim() ?? "";
  return [...new Set(notes), summary && !notes.includes(`• ${summary}`) ? `对话摘要：\n${summary}` : ""]
    .filter(Boolean).join("\n");
}

export function markMemoryDirty(session: ChatSession, messageId: string): void {
  const memory = session.memory;
  if (!memory?.throughMessageId) return;
  const changed = session.messages.findIndex((m) => m.id === messageId);
  const through = session.messages.findIndex((m) => m.id === memory.throughMessageId);
  if (changed >= 0 && (through < 0 || changed <= through)) memory.dirty = true;
}

export function basePreset(): Preset {
  if (!state.characters.length) return state.presets[0];
  const id = activeSession().presetId;
  return state.presets.find((p) => p.id === id) ?? state.presets[0];
}

export function withWorldBooks(preset: Preset, card: CharacterCard, books: WorldBook[]): Preset {
  const linked = new Set(card.worldBookIds ?? []);
  return { ...preset, worldInfo: [
    ...preset.worldInfo,
    ...books.filter((book) => linked.has(book.id)).flatMap((book) => book.entries),
  ] };
}

export function activePreset(): Preset {
  if (!state.characters.length) return basePreset();
  const card = activeCharacter();
  return withWorldBooks({ ...basePreset(), ...card.promptConfig }, card, state.worldBooks ?? []);
}

export function editorWorldEntries(editor: CharacterEditor): WorldInfoEntry[] {
  return editor.books.find((book) => book.id === editor.bookId)?.entries ?? editor.prompt.worldInfo;
}

export function activeProvider(): ProviderConfig {
  return state.providers.find((p) => p.id === state.settings.activeProviderId) ?? state.providers[0];
}

export function editingProvider(): ProviderConfig {
  return state.providers.find((p) => p.id === editingProviderId) ?? activeProvider();
}

export function providerKey(providerId: string): string {
  return secrets[providerId] ?? "";
}

export function isLocalUrl(url: string): boolean {
  return /localhost|127\.0\.0\.1/.test(url);
}

export function providerIsReady(provider: ProviderConfig | undefined): boolean {
  if (!provider || !provider.baseUrl.trim()) return false;
  return isLocalUrl(provider.baseUrl) || Boolean(providerKey(provider.id));
}

export function previewModel(): ModelSpec {
  const model = state.settings.activeModel || "preview";
  return {
    id: model,
    label: model,
    family: "medium",
    contextWindow: PREVIEW_CONTEXT_WINDOW,
    pricePer1kInput: 0,
    pricePer1kOutput: 0,
    dailyFreeReplies: 0,
    supportsDeepThink: false,
  };
}

export function contextPreset(preset: Preset): Preset {
  const limit = state.settings.contextLength ?? 16384;
  return { ...preset, contextBudgetRatio: state.settings.contextBudgetRatio,
    maxContextTokens: Math.min(preset.maxContextTokens ?? limit, limit) };
}

export function providerDraft(provider: ProviderConfig): ProviderDraft {
  return providerDrafts[provider.id] ??= {
    name: provider.name, protocol: provider.protocol, baseUrl: provider.baseUrl, apiKey: "",
  };
}

export function importedCommands(): QuickCommand[] {
  return (state.sillyPackages ?? []).filter(p => p.enabled).flatMap(p => p.commands);
}

export function sessionDraftKey(charId = activeSessionOwnerKey(), sessionId = activeSession().id): string { return `${charId}:${sessionId}`; }

export function saveSessionDraft(): void { sessionDrafts.set(sessionDraftKey(), draft); }

export function restoreSessionDraft(): void { set.draft(sessionDrafts.get(sessionDraftKey()) ?? ""); }

export function recordExtensionLog(id: string, log: ExtensionRuntimeLog): void {
  const list = extensionRuntimeLogs[id] ??= [];
  list.unshift(log);
  if (list.length > 8) list.length = 8;
}

export async function runTrackedExtension(extension: { id: string; name: string; script?: string; permissions?: import("./extensions.ts").ExtensionPermission[] }, context: Parameters<typeof runExtensionScript>[1]): Promise<import("./extension-sandbox.ts").SandboxResult> {
  const started = performance.now();
  const result = await runExtensionScript(extension.script ?? "", context, 1200, extension.permissions)
    .catch(() => ({ text: context.text, error: "无法启动扩展脚本，已跳过。" }));
  recordExtensionLog(extension.id, { hook: context.hook, ok: !result.error, durationMs: Math.round(performance.now() - started), message: result.error, at: nowIso() });
  return result;
}


export const PREVIEW_CONTEXT_WINDOW = 131072;

export function applyPersona(session: ChatSession, persona?: UserPersona): void {
  session.personaId = persona?.id;
  session.personaName = persona?.name.trim() || undefined;
  session.persona = persona?.description.trim() ?? "";
  session.personaPlacement = persona?.placement ?? "story";
  session.personaDepth = persona?.depth ?? 4;
}

export function newSession(character: CharacterCard, presetId: string, modelId: string, greetingIndex = 0): ChatSession {
  const session = createSession(character, presetId, modelId, greetingIndex);
  applyPersona(session, state.userPersonas?.find((p) => p.id === state.defaultPersonaId));
  return session;
}

export function streamCharacterName(charId: string, characters: CharacterCard[]): string {
  return characters.find(c => c.id === charId)?.name ?? "";
}
