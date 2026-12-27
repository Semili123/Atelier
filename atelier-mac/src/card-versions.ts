/** 角色卡整卡版本：保存 / 切换 / 重命名 / 预览。版本快照不复制媒体字段。 */
import type { CharacterCard, CharacterVersion } from "@core/types.ts";
import { newId, nowIso, type AppState } from "./state.ts";

const MEDIA_KEYS = ["avatarUrl", "portraitUrl", "sourceImageUrl"] as const;

export function snapshotCard(card: CharacterCard): CharacterCard {
  const snapshot = structuredClone(card);
  for (const key of MEDIA_KEYS) delete (snapshot as unknown as Record<string, unknown>)[key];
  return snapshot;
}

function comparable(card: CharacterCard): string {
  const snapshot = snapshotCard(card);
  delete (snapshot as unknown as Record<string, unknown>).updatedAt;
  return JSON.stringify(snapshot);
}

function ensureStore(state: AppState): Record<string, CharacterVersion[]> {
  state.cardVersions ??= {};
  state.cardVersionActive ??= {};
  return state.cardVersions;
}

export function cardVersionsFor(state: AppState, cardId: string): CharacterVersion[] {
  return ensureStore(state)[cardId] ??= [];
}

export function activeCardVersion(state: AppState, cardId: string): CharacterVersion | undefined {
  const versions = cardVersionsFor(state, cardId);
  const activeId = state.cardVersionActive?.[cardId];
  return versions.find(v => v.id === activeId) ?? versions.at(-1);
}

/** 首次编辑 / 首次打开版本时把当前内容记为“初始版本”。 */
export function ensureInitialVersion(state: AppState, card: CharacterCard): CharacterVersion[] {
  const versions = cardVersionsFor(state, card.id);
  if (!versions.length) {
    const version: CharacterVersion = {
      id: newId("ver"),
      name: "初始版本",
      createdAt: nowIso(),
      source: "initial",
      snapshot: snapshotCard(card),
    };
    versions.push(version);
    state.cardVersionActive![card.id] = version.id;
    return versions;
  }
  const active = state.cardVersionActive?.[card.id];
  if (!active || !versions.some(v => v.id === active)) state.cardVersionActive![card.id] = versions.at(-1)!.id;
  return versions;
}

/** 内容实际变化时生成新版本并设为当前；纯切换 / 重命名不调用。 */
export function recordCardVersion(state: AppState, card: CharacterCard, source: string, name?: string): CharacterVersion {
  const versions = ensureInitialVersion(state, card);
  const current = activeCardVersion(state, card.id);
  if (current && comparable(current.snapshot) === comparable(card)) return current;
  const version: CharacterVersion = {
    id: newId("ver"),
    name: name?.trim() || `版本 ${versions.length + 1}`,
    createdAt: nowIso(),
    source,
    snapshot: snapshotCard(card),
  };
  versions.push(version);
  state.cardVersionActive![card.id] = version.id;
  return version;
}

export function renameCardVersion(state: AppState, cardId: string, versionId: string, name: string): boolean {
  const trimmed = name.trim().slice(0, 80);
  if (!trimmed) return false;
  const version = cardVersionsFor(state, cardId).find(v => v.id === versionId);
  if (!version) return false;
  version.name = trimmed;
  return true;
}

/** 把某版本写回当前角色卡；保留原媒体字段，不删除版本历史。 */
export function activateCardVersion(state: AppState, card: CharacterCard, versionId: string): CharacterVersion | null {
  const versions = ensureInitialVersion(state, card);
  const version = versions.find(v => v.id === versionId);
  if (!version) return null;
  const preserved = Object.fromEntries(MEDIA_KEYS.map(key => [key, card[key]])) as Partial<CharacterCard>;
  const keptId = card.id, keptCreatedAt = card.createdAt;
  const snapshot = structuredClone(version.snapshot);
  for (const key of Object.keys(card) as Array<keyof CharacterCard>) {
    if (!(key in snapshot) && key !== "id" && key !== "createdAt" && !MEDIA_KEYS.includes(key as typeof MEDIA_KEYS[number])) {
      delete (card as unknown as Record<string, unknown>)[key];
    }
  }
  Object.assign(card, snapshot);
  card.id = keptId;
  card.createdAt = keptCreatedAt;
  for (const key of MEDIA_KEYS) {
    if (preserved[key] !== undefined) (card as unknown as Record<string, unknown>)[key] = preserved[key];
    else delete card[key];
  }
  card.updatedAt = nowIso();
  state.cardVersionActive![card.id] = version.id;
  return version;
}

/** 只读预览版本快照；不切当前版本。 */
export function previewCardVersion(state: AppState, cardId: string, versionId: string): CharacterVersion | undefined {
  return cardVersionsFor(state, cardId).find(v => v.id === versionId);
}

export function greetingCount(card: CharacterCard): number {
  return [card.firstMessage, ...(card.alternateGreetings ?? [])]
    .filter(value => typeof value === "string" && value.trim().length > 0).length;
}
