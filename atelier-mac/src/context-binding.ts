/** M1 会话级资料绑定：卡版本、内嵌/独立世界书、人设、常驻指导与提示词预设。 */
import type {
  CharacterCard,
  CharacterVersion,
  ChatSession,
  Preset,
  SessionContextBinding,
  WorldBook,
} from "@core/types.ts";
import type { AppState } from "./state.ts";

export interface WorldSourceSummary {
  id?: string;
  name: string;
  kind: "embedded" | "book" | "preset";
  enabled: boolean;
  entries: number;
}

export interface ResolvedSessionContext {
  binding: SessionContextBinding;
  card: CharacterCard;
  cardVersion?: CharacterVersion;
  warnings: string[];
  presetId: string;
  embeddedWorldbook: boolean;
  worldBookIds: string[];
  worldSources: WorldSourceSummary[];
  persona: string;
  personaName?: string;
  personaId?: string;
  personaPlacement?: "story" | "depth" | "none";
  personaDepth?: number;
  personaSource: "none" | "library" | "custom" | "missing";
  guide: { enabled: boolean; content: string };
  preset: Preset;
}

function cardWithCurrentMedia(card: CharacterCard, snapshot: CharacterCard): CharacterCard {
  const next = structuredClone(snapshot);
  next.id = card.id;
  next.createdAt = card.createdAt;
  next.updatedAt = card.updatedAt;
  if (card.avatarUrl !== undefined) next.avatarUrl = card.avatarUrl;
  if (card.portraitUrl !== undefined) next.portraitUrl = card.portraitUrl;
  if (card.sourceImageUrl !== undefined) next.sourceImageUrl = card.sourceImageUrl;
  return next;
}

export function defaultSessionBinding(session: ChatSession, card: CharacterCard): SessionContextBinding {
  const mode: SessionContextBinding["personaMode"] = session.personaId
    ? "library" : session.persona?.trim() ? "custom" : "none";
  return {
    cardVersionId: null,
    embeddedWorldbook: true,
    worldBookIds: [...(card.worldBookIds ?? [])],
    personaMode: mode,
    personaId: session.personaId ?? null,
    personaName: session.personaName,
    personaText: mode === "custom" ? session.persona : undefined,
    guideEnabled: false,
    guide: "",
    promptPresetId: session.presetId,
  };
}

export function effectiveSessionBinding(session: ChatSession, card: CharacterCard): SessionContextBinding {
  return session.contextBinding ?? defaultSessionBinding(session, card);
}

function resolvePersona(state: AppState, session: ChatSession, binding: SessionContextBinding, card: CharacterCard) {
  const mode = binding.personaMode ?? defaultSessionBinding(session, card).personaMode ?? "none";
  if (mode === "none") {
    return { mode: "none" as const, source: "none" as const, persona: "", personaName: undefined, personaId: undefined,
      personaPlacement: session.personaPlacement ?? "story" as const, personaDepth: session.personaDepth ?? 4 };
  }
  if (mode === "custom") {
    return {
      mode: "custom" as const,
      source: (binding.personaText ?? "").trim() ? "custom" as const : "none" as const,
      persona: binding.personaText ?? "",
      personaName: binding.personaName?.trim() || session.personaName || "用户",
      personaId: undefined,
      personaPlacement: session.personaPlacement === "depth" ? "depth" as const : "story" as const,
      personaDepth: session.personaDepth ?? 4,
    };
  }
  const personaId = binding.personaId ?? session.personaId;
  const persona = state.userPersonas?.find(p => p.id === personaId);
  if (persona) {
    return {
      mode: "library" as const, source: "library" as const,
      persona: persona.description ?? "", personaName: persona.name.trim() || "用户", personaId: persona.id,
      personaPlacement: persona.placement ?? "story", personaDepth: persona.depth ?? 4,
    };
  }
  // 人设库里找不到时保留会话里已有的文本，避免悄悄清空用户设定。
  if (session.persona?.trim()) {
    return {
      mode: "library" as const, source: "missing" as const,
      persona: session.persona, personaName: session.personaName || "用户", personaId,
      personaPlacement: session.personaPlacement ?? "story", personaDepth: session.personaDepth ?? 4,
    };
  }
  return { mode: "library" as const, source: "missing" as const, persona: "", personaName: undefined, personaId,
    personaPlacement: session.personaPlacement ?? "story" as const, personaDepth: session.personaDepth ?? 4 };
}

/**
 * 纯函数解析一轮实际生效的资料。所有选项来自会话绑定；缺失或不存在的版本不会回退到当前卡，
 * 而是给出 warning 并按 dsh-tavern 语义跳过角色卡内容。
 */
export function resolveSessionContext(state: AppState, session: ChatSession, currentCard: CharacterCard): ResolvedSessionContext {
  const binding = effectiveSessionBinding(session, currentCard);
  const warnings: string[] = [];
  const versions = state.cardVersions?.[currentCard.id] ?? [];
  let card = currentCard;
  let cardVersion: CharacterVersion | undefined;
  const fixedId = binding.cardVersionId || null;
  if (fixedId) {
    cardVersion = versions.find(v => v.id === fixedId);
    if (cardVersion) {
      card = cardWithCurrentMedia(currentCard, cardVersion.snapshot);
    } else {
      warnings.push("绑定的角色卡版本不存在，已跳过角色卡正文。");
      card = {
        ...currentCard,
        description: "", personality: "", scenario: "", firstMessage: "",
        exampleDialogues: [], alternateGreetings: [],
        promptConfig: undefined, systemPromptOverride: undefined,
        postHistoryInstructions: undefined, depthPrompt: undefined,
      };
    }
  }
  const requestedPresetId = binding.promptPresetId || session.presetId || state.activePresetId;
  const base = state.presets.find(p => p.id === requestedPresetId) ?? state.presets[0];
  const promptPresetId = base.id;
  if (requestedPresetId !== base.id) warnings.push("绑定的提示词预设不存在，已回退到默认预设。");
  const embeddedWorldbook = binding.embeddedWorldbook !== false;
  const cardPrompt = card.promptConfig;
  let preset: Preset = { ...base, worldInfo: [...(base.worldInfo ?? [])] };
  if (cardPrompt) {
    const override: NonNullable<CharacterCard["promptConfig"]> = { ...cardPrompt };
    if (!embeddedWorldbook) delete (override as { worldInfo?: unknown }).worldInfo;
    preset = { ...base, ...override, worldInfo: override.worldInfo ?? [...(base.worldInfo ?? [])] };
  }
  if (!embeddedWorldbook && cardPrompt) {
    // 关闭内嵌世界书时保留预设自身条目，不把卡内条目带进来。
    preset.worldInfo = [...(base.worldInfo ?? [])];
  }
  const requestedBookIds = binding.worldBookIds ?? currentCard.worldBookIds ?? [];
  const selectedBooks: WorldBook[] = [];
  for (const id of requestedBookIds) {
    const book = state.worldBooks?.find(item => item.id === id);
    if (book) selectedBooks.push(book);
    else warnings.push(`绑定的世界书不存在：${id}`);
  }
  preset = {
    ...preset,
    worldInfo: structuredClone([
      ...preset.worldInfo,
      ...selectedBooks.flatMap(book => book.entries),
    ]),
  };
  const persona = resolvePersona(state, session, binding, currentCard);
  const worldSources: WorldSourceSummary[] = [];
  const embeddedEntries = cardPrompt?.worldInfo?.length ?? 0;
  if (embeddedWorldbook) {
    worldSources.push({
      name: `${card.name} · 内嵌世界书`, kind: "embedded", enabled: true, entries: embeddedEntries,
    });
  }
  const bookIds = new Set(binding.worldBookIds ?? currentCard.worldBookIds ?? []);
  for (const book of state.worldBooks ?? []) {
    if (bookIds.has(book.id)) {
      worldSources.push({ id: book.id, name: book.name, kind: "book", enabled: true, entries: book.entries.length });
    }
  }
  const baseEntries = cardPrompt && embeddedWorldbook ? 0 : (base.worldInfo?.length ?? 0);
  if (baseEntries) {
    worldSources.push({ name: `预设 · ${base.name}`, kind: "preset", enabled: true, entries: baseEntries });
  }
  return {
    binding, card, cardVersion, warnings,
    presetId: promptPresetId,
    embeddedWorldbook,
    worldBookIds: [...bookIds],
    worldSources,
    persona: persona.persona, personaName: persona.personaName, personaId: persona.personaId,
    personaPlacement: persona.personaPlacement, personaDepth: persona.personaDepth,
    personaSource: persona.source,
    guide: { enabled: binding.guideEnabled === true, content: binding.guide ?? "" },
    preset,
  };
}

export function normalizeSessionBinding(raw: Partial<SessionContextBinding>): SessionContextBinding {
  const personaMode = raw.personaMode === "none" || raw.personaMode === "custom" || raw.personaMode === "library"
    ? raw.personaMode : "library";
  return {
    cardVersionId: typeof raw.cardVersionId === "string" && raw.cardVersionId.trim() ? raw.cardVersionId.trim() : null,
    embeddedWorldbook: raw.embeddedWorldbook !== false,
    worldBookIds: Array.isArray(raw.worldBookIds)
      ? [...new Set(raw.worldBookIds
        .filter((id): id is string => typeof id === "string")
        .map(id => id.trim())
        .filter(Boolean))] : [],
    personaMode,
    personaId: typeof raw.personaId === "string" && raw.personaId.trim() ? raw.personaId.trim() : null,
    personaName: typeof raw.personaName === "string" ? raw.personaName.slice(0, 120) : undefined,
    personaText: typeof raw.personaText === "string" ? raw.personaText : undefined,
    guideEnabled: raw.guideEnabled === true,
    guide: typeof raw.guide === "string" ? raw.guide : "",
    promptPresetId: typeof raw.promptPresetId === "string" && raw.promptPresetId.trim() ? raw.promptPresetId.trim() : null,
    updatedAt: raw.updatedAt,
  };
}

/** 从「资料 / 上下文」弹窗读取表单，供事件处理与测试共用。 */
export function readContextBindingForm(root: ParentNode = document): Partial<SessionContextBinding> {
  const value = (selector: string) => root.querySelector<HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement>(selector)?.value ?? "";
  const checked = (selector: string) => root.querySelector<HTMLInputElement>(selector)?.checked === true;
  const selectedBooks = Array.from(root.querySelectorAll<HTMLInputElement>('input[name="binding-worldbook"]:checked'))
    .map(input => input.value);
  return {
    cardVersionId: value("#binding-version") || null,
    embeddedWorldbook: checked("#binding-embedded-worldbook"),
    worldBookIds: selectedBooks,
    personaMode: (value("#binding-persona-mode") || "none") as SessionContextBinding["personaMode"],
    personaId: value("#binding-persona-id") || null,
    personaName: value("#binding-persona-name").trim() || undefined,
    personaText: value("#binding-persona-text"),
    guideEnabled: checked("#binding-guide-enabled"),
    guide: value("#binding-guide"),
    promptPresetId: value("#binding-preset") || null,
  };
}

/** 保存绑定并同步会话兼容字段，下一轮装配立即生效。 */
export function saveSessionContextBinding(state: AppState, session: ChatSession, raw: Partial<SessionContextBinding>): SessionContextBinding {
  const binding = normalizeSessionBinding({
    ...effectiveSessionBinding(session, state.characters.find(c => c.id === session.characterId) ?? state.characters[0]),
    ...raw,
    updatedAt: new Date().toISOString(),
  });
  session.contextBinding = binding;
  if (binding.promptPresetId && state.presets.some(preset => preset.id === binding.promptPresetId)) {
    session.presetId = binding.promptPresetId;
  }
  const card = state.characters.find(c => c.id === session.characterId) ?? state.characters[0];
  const persona = resolvePersona(state, session, binding, card);
  session.persona = persona.persona;
  session.personaId = persona.personaId;
  session.personaName = persona.personaName;
  session.personaPlacement = persona.personaPlacement;
  session.personaDepth = persona.personaDepth;
  return binding;
}
