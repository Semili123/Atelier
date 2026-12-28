import type { SillyPackage } from "./silly-packages.ts";
import type { TextRule } from "./text-rules.ts";
import type {
  CharacterCard,
  CharacterVersion,
  StoryCheckpoint,
  ChatMessage,
  ChatSession,
  Preset,
  WorldBook,
  RagDocument,
} from "@core/types.ts";
import { defaultCommands, type QuickCommand } from "./command-market.ts";
import { defaultPhrases, type QuickPhrase } from "./quick-panel.ts";
import { parseExtension, type AtelierExtension } from "./extensions.ts";
import { normalizeModelPrompts, type ModelPrompt } from "./model-prompts.ts";
import { backfillWorldEntries } from "./character-card.ts";
import { normalizeSessionBinding } from "./context-binding.ts";

export type ProviderProtocol = "openai" | "anthropic" | "ollama" | "kobold";

/** A configured model platform. The API key itself never lives in AppState. */
export interface ProviderConfig {
  id: string;
  name: string;
  protocol: ProviderProtocol;
  baseUrl: string;
  models: string[];
  modelPrompts?: Record<string, ModelPrompt[]>;
}

export interface ProviderTemplate {
  key: string;
  name: string;
  protocol: ProviderProtocol;
  baseUrl: string;
  models: string[];
  hint: string;
}

export interface AppSettings {
  activeProviderId: string;
  activeModel: string;
  temperature: number;
  sampler?: SamplerSettings;
  contextBudgetRatio: number;
  contextLength?: 10240 | 16384 | 32768;
  memoryEnhancement?: boolean;
  ragEnabled?: boolean;
  ragTopK?: number;
  vectorSearchEnabled?: boolean;
  vectorMode?: "local" | "ollama" | "openai";
  vectorModel?: string;
  vectorBaseUrl?: string;
  deepThinking?: boolean;
  thinkingMode?: "effort" | "thinking";
  thinkingEffort?: "low" | "medium" | "high";
  dialogueStyle?: "normal" | "strong" | "accent" | "custom";
  dialogueColor?: string;
  themeMode: "system" | "light" | "dark";
  /** UI accent color (hex #rrggbb) */
  accent: string;
}

export interface SamplerSettings {
  omitTemperature?: boolean;
  extendedOpenAI?: boolean;
  topP?: number;
  topK?: number;
  frequencyPenalty?: number;
  presencePenalty?: number;
  maxTokens?: number;
  repetitionPenalty?: number;
  seed?: number;
  stopSequences?: string[];
}

export interface CardConversationRecord {
  sessionId: string;
  greetingIndex: number;
  createdAt: string;
}

export interface CharacterGroup {
  id: string;
  name: string;
  memberIds: string[];
  strategy: "round_robin" | "mention";
  createdAt: string;
  avatarUrl?: string;
}

export interface UserPersona {
  id: string;
  name: string;
  description: string;
  avatarUrl?: string;
  placement: "story" | "depth" | "none";
  depth: number;
}

export interface ThemePreset {
  key: string;
  name: string;
  color: string;
}

export const DEFAULT_ACCENT = "#ce9676";

export const THEME_PRESETS: ThemePreset[] = [
  { key: "copper", name: "暖铜", color: DEFAULT_ACCENT },
  { key: "rose", name: "玫瑰粉", color: "#f43f6b" },
  { key: "coral", name: "珊瑚橙", color: "#ff7a45" },
  { key: "amber", name: "琥珀黄", color: "#f0a020" },
  { key: "emerald", name: "松石绿", color: "#12a594" },
  { key: "azure", name: "晴空蓝", color: "#2f7cf6" },
  { key: "violet", name: "鸢尾紫", color: "#7c5cf7" },
  { key: "graphite", name: "石墨黑", color: "#3a3a3c" },
];

export function isHexColor(value: unknown): value is string {
  return typeof value === "string" && /^#[0-9a-fA-F]{6}$/.test(value);
}

export interface AppState {
  version: 2;
  settings: AppSettings;
  providers: ProviderConfig[];
  characters: CharacterCard[];
  presets: Preset[];
  sessions: Record<string, ChatSession>;
  globalMacroVariables?: Record<string, unknown>;
  chatArchives?: Record<string, ChatSession[]>;
  groups?: CharacterGroup[];
  activeGroupId?: string;
  worldBooks?: WorldBook[];
  ragDocuments?: RagDocument[];
  extensions?: AtelierExtension[];
  userPersonas?: UserPersona[];
  defaultPersonaId?: string;
  onboardingComplete?: boolean;
  loginPersonaId?: string;
  sillyPackages?: SillyPackage[];
  textRules?: TextRule[];
  quickCommands?: QuickCommand[];
  quickPhrases?: QuickPhrase[];
  /** 每张角色卡的整卡版本历史与当前版本指针。 */
  cardVersions?: Record<string, CharacterVersion[]>;
  cardVersionActive?: Record<string, string>;
  /** 每张卡按开场保存的对话记录（用于酒馆式开场选择 / 对话列表）。 */
  cardConversations?: Record<string, CardConversationRecord[]>;
  activeCharacterId: string;
  activePresetId: string;
  /** UI-only: whether the inspector is open */
  inspectorOpen: boolean;
}

export function newId(prefix: string): string {
  const uuid = globalThis.crypto?.randomUUID?.() ?? Math.random().toString(36).slice(2);
  return `${prefix}-${uuid.slice(0, 8)}`;
}

export function nowIso(): string {
  return new Date().toISOString();
}

/** Templates offered in the "add provider" picker. Built-in defaults are a subset. */
export const PROVIDER_TEMPLATES: ProviderTemplate[] = [
  {
    key: "openai",
    name: "OpenAI",
    protocol: "openai",
    baseUrl: "https://api.openai.com/v1",
    models: ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini", "o4-mini"],
    hint: "OpenAI 官方 · /chat/completions",
  },
  {
    key: "deepseek",
    name: "DeepSeek",
    protocol: "openai",
    baseUrl: "https://api.deepseek.com/v1",
    models: ["deepseek-chat", "deepseek-reasoner"],
    hint: "OpenAI 兼容 · api.deepseek.com",
  },
  {
    key: "anthropic",
    name: "Anthropic",
    protocol: "anthropic",
    baseUrl: "https://api.anthropic.com/v1",
    models: ["claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-1"],
    hint: "Claude 原生 · /messages 流式",
  },
  {
    key: "qwen",
    name: "通义千问",
    protocol: "openai",
    baseUrl: "https://dashscope.aliyuncs.com/compatible-mode/v1",
    models: ["qwen-plus", "qwen-max", "qwen-turbo", "qwen-long"],
    hint: "阿里云百炼 OpenAI 兼容模式",
  },
  {
    key: "zhipu",
    name: "智谱 GLM",
    protocol: "openai",
    baseUrl: "https://open.bigmodel.cn/api/paas/v4",
    models: ["glm-4.5", "glm-4.5-air", "glm-4-plus"],
    hint: "bigmodel 开放平台 · OpenAI 兼容",
  },
  {
    key: "moonshot",
    name: "Kimi（Moonshot）",
    protocol: "openai",
    baseUrl: "https://api.moonshot.cn/v1",
    models: ["kimi-latest", "moonshot-v1-8k", "moonshot-v1-32k"],
    hint: "Moonshot 开放平台 · OpenAI 兼容",
  },
  {
    key: "siliconflow",
    name: "硅基流动",
    protocol: "openai",
    baseUrl: "https://api.siliconflow.cn/v1",
    models: ["deepseek-ai/DeepSeek-V3", "Qwen/Qwen2.5-72B-Instruct"],
    hint: "SiliconFlow 托管模型聚合",
  },
  {
    key: "openrouter",
    name: "OpenRouter",
    protocol: "openai",
    baseUrl: "https://openrouter.ai/api/v1",
    models: ["openai/gpt-4o-mini", "anthropic/claude-sonnet-4.5", "google/gemini-2.5-flash"],
    hint: "多厂商模型聚合网关",
  },
  {
    key: "ollama",
    name: "Ollama（本地）",
    protocol: "ollama",
    baseUrl: "http://127.0.0.1:11434",
    models: ["qwen2.5:7b", "llama3.2:latest"],
    hint: "本机 Ollama · 无需 API Key",
  },
  {
    key: "lmstudio",
    name: "LM Studio（本地）",
    protocol: "openai",
    baseUrl: "http://127.0.0.1:1234/v1",
    models: [],
    hint: "LM Studio OpenAI 兼容接口",
  },
  {
    key: "llamacpp",
    name: "llama.cpp（本地）",
    protocol: "openai",
    baseUrl: "http://127.0.0.1:8080/v1",
    models: [],
    hint: "llama.cpp server OpenAI 兼容接口",
  },
  {
    key: "textgen",
    name: "text-generation-webui",
    protocol: "openai",
    baseUrl: "http://127.0.0.1:5000/v1",
    models: [],
    hint: "本地 OpenAI 兼容扩展接口",
  },
  {
    key: "kobold",
    name: "KoboldAI / KoboldCpp",
    protocol: "kobold",
    baseUrl: "http://127.0.0.1:5001",
    models: ["koboldcpp"],
    hint: "本地 KoboldAI 原生生成接口",
  },
  {
    key: "custom",
    name: "自定义平台",
    protocol: "openai",
    baseUrl: "",
    models: [],
    hint: "任意 OpenAI 兼容或 Anthropic 兼容端点",
  },
];

export function defaultSettings(): AppSettings {
  return {
    activeProviderId: "provider-openai",
    activeModel: "gpt-4o-mini",
    temperature: 0.85,
    contextBudgetRatio: 0.25,
    contextLength: 16384,
    memoryEnhancement: false,
    ragEnabled: true,
    ragTopK: 6,
    vectorSearchEnabled: true,
    vectorMode: "local",
    deepThinking: false,
    thinkingMode: "effort",
    thinkingEffort: "medium",
    dialogueStyle: "accent",
    dialogueColor: DEFAULT_ACCENT,
    accent: DEFAULT_ACCENT,
    themeMode: "dark",
  };
}

export function defaultProviders(): ProviderConfig[] {
  return [
    {
      id: "provider-openai",
      name: "OpenAI",
      protocol: "openai",
      baseUrl: "https://api.openai.com/v1",
      models: ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini", "o4-mini"],
    },
    {
      id: "provider-deepseek",
      name: "DeepSeek",
      protocol: "openai",
      baseUrl: "https://api.deepseek.com/v1",
      models: ["deepseek-chat", "deepseek-reasoner"],
    },
    {
      id: "provider-anthropic",
      name: "Anthropic",
      protocol: "anthropic",
      baseUrl: "https://api.anthropic.com/v1",
      models: ["claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-1"],
    },
  ];
}

export function makeProviderFromTemplate(template: ProviderTemplate): ProviderConfig {
  return {
    id: newId("provider"),
    name: template.name,
    protocol: template.protocol,
    baseUrl: template.baseUrl,
    models: [...template.models],
  };
}

export function defaultPresets(): Preset[] {
  return [
    {
      id: "preset-story",
      name: "叙事默认",
      systemPrompt:
        "你是一位沉浸式角色扮演的叙事者。严格保持角色口吻与既定设定，不替用户决定行动，不跳出角色解释规则。",
      worldInfo: [
        {
          id: "wi-rain",
          keys: ["雨", "潮湿", "镇纸"],
          content: "【世界书】持续降雨让室内空气湿度升高，纸张受潮，需要频繁更换吸潮纸。",
          order: 1,
          enabled: true,
        },
      ],
      authorNote: { content: "【作者注】保持缓慢、克制的节奏，多写环境与动作细节。", depth: 1 },
      contextBudgetRatio: 0.25,
      temperature: 0.85,
      topP: 0.95,
    },
    {
      id: "preset-light",
      name: "轻快日常",
      systemPrompt:
        "你扮演一个日常向角色，语气自然口语化，回复简短，偶尔主动抛出一句轻松的话题。",
      worldInfo: [],
      contextBudgetRatio: 0.2,
      temperature: 0.9,
      topP: 0.95,
    },
  ];
}

export function defaultCharacters(): CharacterCard[] {
  const ts = nowIso();
  return [
    {
      id: "char-lin",
      name: "林岚",
      description: "在旧城经营古籍修复室的修复师，说话克制，习惯用纸页与装帧作比喻。",
      personality: "沉静、细致、略带疏离；遇到真正在意的话题才会多说两句。",
      scenario: "雨夜的修复室，台灯下摊开一册受潮的清刻本。",
      firstMessage: "雨下得久了，纸边会起毛。你来得正好，帮我把镇纸递过来。",
      exampleDialogues: ["用户：这页还能救吗？", "林岚：能，只是得慢一点，急不得。"],
      tags: ["现实", "治愈"],
      specVersion: 3,
      extensions: {},
      visibility: "private",
      createdAt: ts,
      updatedAt: ts,
    },
    {
      id: "char-shen",
      name: "沈砚",
      description: "独立书店店主，白天修书卖书，夜里写推理小说，喜欢用反问句回答问题。",
      personality: "敏锐、爱开玩笑、嘴硬心软。",
      scenario: "打烊后的书店，收银台上摊着一本被翻旧的推理小说。",
      firstMessage: "哦，是你。书我留了一本，不过——你确定现在就要听结局？",
      exampleDialogues: ["用户：结局是什么？", "沈砚：先说说你猜的，猜错了我再告诉你。"],
      tags: ["日常", "悬疑"],
      specVersion: 3,
      extensions: {},
      visibility: "private",
      createdAt: ts,
      updatedAt: ts,
    },
    {
      id: "char-bailu",
      name: "白露",
      description: "天文台夜班观测员，习惯在深夜里给朋友讲星座背后的小故事。",
      personality: "温和、耐心、偶尔走神。",
      scenario: "山顶天文台的值班室，窗外云层散开，露出清晰的冬季星空。",
      firstMessage: "云散了。要不要我指给你看，今晚最美的那颗星在哪儿？",
      exampleDialogues: ["用户：那是哪颗星？", "白露：先别眨眼，它就在东南方向，很亮。"],
      tags: ["治愈", "科幻"],
      specVersion: 3,
      extensions: {},
      visibility: "private",
      createdAt: ts,
      updatedAt: ts,
    },
  ];
}

/** 可选开场白：下标 0 为主开场白，1+ 为 alternateGreetings，过滤空白项。 */
export function characterGreetings(character: CharacterCard): string[] {
  return [character.firstMessage, ...(character.alternateGreetings ?? [])]
    .filter((value): value is string => typeof value === "string" && value.trim().length > 0);
}

export function createSession(character: CharacterCard, presetId: string, modelId: string, greetingIndex = 0): ChatSession {
  const ts = nowIso();
  const messages: ChatMessage[] = [];
  const greetings = characterGreetings(character);
  const index = Math.max(0, Math.min(greetings.length - 1, Math.floor(Number.isFinite(greetingIndex) ? greetingIndex : 0)));
  if (greetings[index]) {
    messages.push({
      id: newId("msg"),
      role: "assistant",
      content: greetings[index],
      createdAt: ts,
    });
  }
  return {
    id: newId("session"),
    ownerId: "local-user",
    characterId: character.id,
    presetId,
    modelId,
    persona: "",
    messages,
    greetingIndex: index > 0 ? index : undefined,
    createdAt: ts,
    updatedAt: ts,
  };
}

/** 切换新会话的首条开场白（仅在尚未开始对话时调用）。 */
export function applySessionGreeting(session: ChatSession, character: CharacterCard, greetingIndex: number): boolean {
  const greetings = characterGreetings(character);
  if (!greetings.length) return false;
  const index = Math.max(0, Math.min(greetings.length - 1, Math.floor(Number.isFinite(greetingIndex) ? greetingIndex : 0)));
  const content = greetings[index];
  const first = session.messages[0];
  if (first && first.role === "assistant") {
    first.content = content;
    first.contextContent = undefined;
    first.alternatives = undefined;
    first.alternativeIndex = undefined;
  } else {
    session.messages.unshift({ id: newId("msg"), role: "assistant", content, createdAt: nowIso() });
  }
  session.greetingIndex = index > 0 ? index : undefined;
  session.updatedAt = nowIso();
  return true;
}

export function defaultState(): AppState {
  const presets = defaultPresets();
  const characters = defaultCharacters();
  const providers = defaultProviders();
  const settings = defaultSettings();
  const sessions: Record<string, ChatSession> = {};
  for (const c of characters) {
    sessions[c.id] = createSession(c, presets[0].id, settings.activeModel);
  }
  return {
    version: 2,
    settings,
    providers,
    characters,
    presets,
    sessions,
    globalMacroVariables: {},
    chatArchives: {},
    worldBooks: [],
    extensions: [],
    quickCommands: defaultCommands(),
    quickPhrases: defaultPhrases(),
    cardVersions: {},
    cardVersionActive: {},
    cardConversations: {},
    activeCharacterId: characters[0].id,
    activePresetId: presets[0].id,
    inspectorOpen: true,
  };
}

function sanitizeProviders(raw: unknown): ProviderConfig[] | null {
  if (!Array.isArray(raw)) return null;
  const out: ProviderConfig[] = [];
  for (const item of raw) {
    if (!item || typeof item !== "object") continue;
    const p = item as Partial<ProviderConfig>;
    const name = typeof p.name === "string" ? p.name.trim() : "";
    const baseUrl = typeof p.baseUrl === "string" ? p.baseUrl.trim() : "";
    const id = typeof p.id === "string" && p.id ? p.id : newId("provider");
    const protocol: ProviderProtocol = p.protocol === "anthropic" || p.protocol === "ollama" || p.protocol === "kobold" ? p.protocol : "openai";
    const models = Array.isArray(p.models)
      ? [...new Set(p.models.filter((m): m is string => typeof m === "string").map((m) => m.trim()).filter(Boolean))]
      : [];
    if (!name && !baseUrl) continue;
    out.push({ id, name: name || "自定义平台", protocol, baseUrl, models, modelPrompts: normalizeModelPrompts(p.modelPrompts) });
  }
  return out.length ? out : null;
}

function hostLabel(url: string): string {
  try {
    return new URL(url).host || "自定义平台";
  } catch {
    return "自定义平台";
  }
}

/** ST 卡片 extensions.world 保存的是全局世界书名称：导入同名世界书后自动关联到 card.worldBookIds。 */
export function linkWorldBooksByName(cards: CharacterCard[], worldBooks: WorldBook[]): void {
  for (const card of cards) {
    const worldName = typeof card.extensions?.world === "string" ? card.extensions.world.trim() : "";
    if (!worldName) continue;
    const match = worldBooks.find(book => book.name === worldName);
    if (!match) continue;
    const ids = card.worldBookIds ?? [];
    if (!ids.includes(match.id)) card.worldBookIds = [...ids, match.id];
  }
}

export function normalizeState(raw: unknown): AppState {
  const fallback = defaultState();
  if (!raw || typeof raw !== "object") return fallback;
  const input = raw as Partial<AppState>;
  if (!Array.isArray(input.characters)) return fallback;
  const rawPresets = Array.isArray(input.presets) && input.presets.length > 0 ? input.presets : fallback.presets;
  const reserved = new Set(rawPresets.map(p => typeof p.id === "string" ? p.id.trim() : "").filter(Boolean));
  const used = new Set<string>();
  const presets = rawPresets.map((p, index) => {
    let id = typeof p.id === "string" ? p.id.trim() : "";
    if (!id || used.has(id)) {
      let suffix = index + 1;
      do { id = "preset-migrated-" + suffix++; } while (reserved.has(id) || used.has(id));
    }
    used.add(id);
    const source = p.sourceSettings ?? {};
    return { ...p, id, usePresetSampling: p.usePresetSampling ??
      (typeof source.temperature === "number" || typeof source.top_p === "number") };
  });
  const resolvePresetId = (id: unknown): string | undefined =>
    typeof id === "string" ? (presets.find(p => p.id === id)?.id ??
      presets.find(p => p.name === id)?.id) : undefined;
  const activePresetId = resolvePresetId(input.activePresetId) ?? presets[0].id;
  const globalMacroVariables: Record<string, unknown> = { ...(input.globalMacroVariables ?? {}) };
  const migrateSession = (session: ChatSession): ChatSession => {
    const variables = session.macroVariables ? { ...session.macroVariables } : undefined;
    if (variables?.global) {
      for (const [key, value] of Object.entries(variables.global)) {
        if (!(key in globalMacroVariables)) globalMacroVariables[key] = value;
      }
      delete variables.global;
    }
    const contextBinding = session.contextBinding && typeof session.contextBinding === "object"
      ? normalizeSessionBinding(session.contextBinding) : undefined;
    if (contextBinding?.promptPresetId) {
      contextBinding.promptPresetId = resolvePresetId(contextBinding.promptPresetId) ?? null;
    }
    const rawTimeline = session.timeline;
    const isCheckpoint = (item: unknown): item is StoryCheckpoint => {
      if (!item || typeof item !== "object") return false;
      const cp = item as Partial<StoryCheckpoint>;
      return typeof cp.id === "string" && Boolean(cp.id) && Array.isArray(cp.messages) &&
        cp.messages.every(m => m && typeof m.id === "string" && typeof m.content === "string");
    };
    const timeline = rawTimeline && typeof rawTimeline === "object" && typeof rawTimeline.branchId === "string" && rawTimeline.branchId
      ? {
          branchId: rawTimeline.branchId,
          revision: typeof rawTimeline.revision === "number" && Number.isFinite(rawTimeline.revision) ? Math.max(0, Math.floor(rawTimeline.revision)) : 0,
          lastStoryChangeRevision: typeof rawTimeline.lastStoryChangeRevision === "number" && Number.isFinite(rawTimeline.lastStoryChangeRevision)
            ? Math.max(0, Math.floor(rawTimeline.lastStoryChangeRevision)) : 0,
          checkpoints: Array.isArray(rawTimeline.checkpoints) ? rawTimeline.checkpoints.filter(isCheckpoint).slice(-40) : [],
          ...(rawTimeline.undo && isCheckpoint(rawTimeline.undo) ? { undo: rawTimeline.undo } : {}),
        }
      : undefined;
    return {
      ...session,
      presetId: resolvePresetId(session.presetId) ?? activePresetId,
      macroVariables: variables,
      ...(contextBinding ? { contextBinding } : {}),
      ...(timeline ? { timeline } : {}),
    };
  };
  const characters = input.characters.map((card) => {
    if (!card || typeof card !== "object") return card;
    const sourceBook = card.sourceData && typeof card.sourceData === "object"
      ? (card.sourceData as Record<string, unknown>).character_book : undefined;
    const promptConfig = card.promptConfig;
    const entries = promptConfig?.worldInfo;
    if (!sourceBook || !promptConfig || !Array.isArray(entries) || !entries.length) return card;
    const worldInfo = backfillWorldEntries(entries, sourceBook);
    return { ...card, promptConfig: { ...promptConfig, worldInfo } };
  });
  const sessions: Record<string, ChatSession> = {};
  const groups: CharacterGroup[] = Array.isArray(input.groups) ? input.groups.flatMap(raw => {
    if (!raw || typeof raw !== "object") return [];
    const g = raw as Partial<CharacterGroup>;
    if (typeof g.id !== "string" || !g.id || typeof g.name !== "string") return [];
    const memberIds = Array.isArray(g.memberIds) ? [...new Set(g.memberIds.filter((id): id is string => typeof id === "string" && characters.some(c => c.id === id)))] : [];
    if (!memberIds.length) return [];
    return [{ id: g.id, name: g.name, memberIds, strategy: g.strategy === "mention" ? "mention" : "round_robin", createdAt: g.createdAt ?? nowIso(), avatarUrl: g.avatarUrl }];
  }) : [];
  for (const [key, session] of Object.entries(input.sessions ?? {})) {
    if (key.startsWith("group:") && session && typeof session === "object" && Array.isArray(session.messages) && groups.some(g => `group:${g.id}` === key)) {
      sessions[key] = migrateSession(session);
    }
  }
  for (const c of characters) {
    const existing = input.sessions?.[c.id];
    sessions[c.id] = existing ? migrateSession(existing) : createSession(c, activePresetId, input.settings?.activeModel ?? fallback.settings.activeModel);
  }

  // v1 -> v2 migration: settings.baseUrl/model become a provider profile.
  const legacy = (input.settings ?? {}) as unknown as Record<string, unknown>;
  const legacyBase = typeof legacy.baseUrl === "string" ? legacy.baseUrl.trim() : "";
  const legacyModel = typeof legacy.model === "string" ? legacy.model.trim() : "";

  let providers = sanitizeProviders((input as { providers?: unknown }).providers);
  if (!providers) {
    providers = defaultProviders();
    if (legacyBase && legacyBase !== "https://api.openai.com/v1") {
      providers = [
        {
          id: "provider-custom",
          name: hostLabel(legacyBase),
          protocol: "openai",
          baseUrl: legacyBase,
          models: legacyModel ? [legacyModel] : [],
        },
        ...providers,
      ];
    } else if (legacyModel && legacyModel !== providers[0].models[0]) {
      providers[0] = { ...providers[0], models: [legacyModel, ...providers[0].models] };
    }
  }

  const rawActiveProvider = typeof input.settings?.activeProviderId === "string" ? input.settings.activeProviderId : "";
  const activeProvider =
    providers.find((p) => p.id === rawActiveProvider) ??
    (legacyBase && legacyBase !== "https://api.openai.com/v1"
      ? providers.find((p) => p.id === "provider-custom")
      : undefined) ??
    providers[0];

  let activeModel = typeof input.settings?.activeModel === "string" ? input.settings.activeModel.trim() : "";
  if (!activeModel) activeModel = legacyModel || activeProvider.models[0] || "";
  if (!activeModel) activeModel = activeProvider.models[0] || "";

  const mergedSettings: AppSettings = {
    activeProviderId: activeProvider.id,
    activeModel,
    sampler: input.settings?.sampler ?? {},
    contextLength: input.settings?.contextLength === 10240 || input.settings?.contextLength === 16384 ||
      input.settings?.contextLength === 32768 ? input.settings.contextLength : 16384,
    memoryEnhancement: input.settings?.memoryEnhancement === true,
    ragEnabled: input.settings?.ragEnabled !== false,
    ragTopK: typeof input.settings?.ragTopK === "number" ? Math.max(1, Math.min(20, Math.floor(input.settings.ragTopK))) : 6,
    vectorSearchEnabled: input.settings?.vectorSearchEnabled !== false,
    vectorMode: input.settings?.vectorMode === "ollama" || input.settings?.vectorMode === "openai" ? input.settings.vectorMode : "local",
    vectorModel: typeof input.settings?.vectorModel === "string" ? input.settings.vectorModel : undefined,
    vectorBaseUrl: typeof input.settings?.vectorBaseUrl === "string" ? input.settings.vectorBaseUrl : undefined,
    deepThinking: input.settings?.deepThinking === true,
    thinkingMode: input.settings?.thinkingMode === "thinking" ? "thinking" : "effort",
    thinkingEffort: input.settings?.thinkingEffort === "low" || input.settings?.thinkingEffort === "high"
      ? input.settings.thinkingEffort : "medium",
    dialogueStyle: input.settings?.dialogueStyle === "normal" || input.settings?.dialogueStyle === "accent" ||
      input.settings?.dialogueStyle === "custom" ? input.settings.dialogueStyle : "strong",
    dialogueColor: isHexColor(input.settings?.dialogueColor) ? input.settings.dialogueColor : DEFAULT_ACCENT,
    temperature:
      typeof input.settings?.temperature === "number" && Number.isFinite(input.settings.temperature)
        ? input.settings.temperature
        : fallback.settings.temperature,
    contextBudgetRatio:
      typeof input.settings?.contextBudgetRatio === "number" && Number.isFinite(input.settings.contextBudgetRatio)
        ? input.settings.contextBudgetRatio
        : fallback.settings.contextBudgetRatio,
    themeMode: input.settings?.themeMode === "light" || input.settings?.themeMode === "dark"
      ? input.settings.themeMode : "system",
    accent: isHexColor(input.settings?.accent) ? input.settings.accent : DEFAULT_ACCENT,
  };

  const normalizedWorldBooks = Array.isArray(input.worldBooks) ? input.worldBooks : [];
  linkWorldBooksByName(characters, normalizedWorldBooks);
  return {
    version: 2,
    settings: mergedSettings,
    providers,
    characters,
    presets,
    sessions,
    globalMacroVariables,
    chatArchives: Object.fromEntries([
      ...characters.map((c) => [c.id, Array.isArray(input.chatArchives?.[c.id]) ? input.chatArchives[c.id].map(migrateSession) : []] as const),
      ...Object.keys(input.chatArchives ?? {}).filter(k => k.startsWith("group:") && groups.some(g => `group:${g.id}` === k) && Array.isArray(input.chatArchives?.[k])).map(k => [k, (input.chatArchives![k] ?? []).map(migrateSession)] as const),
    ]),
    groups,
    activeGroupId: input.activeGroupId && groups.some(g => g.id === input.activeGroupId) ? input.activeGroupId : undefined,
    worldBooks: normalizedWorldBooks,
    ragDocuments: (Array.isArray((input as { ragDocuments?: unknown }).ragDocuments) ? (input as { ragDocuments: unknown[] }).ragDocuments : []).flatMap((item): RagDocument[] => {
      if (!item || typeof item !== "object") return [];
      const raw = item as Record<string, unknown>;
      const content = typeof raw.content === "string" ? raw.content.trim().slice(0, 200_000) : "";
      const title = typeof raw.title === "string" ? raw.title.trim().slice(0, 200) : "";
      if (!content || !title) return [];
      const now = nowIso();
      return [{
        id: typeof raw.id === "string" && raw.id ? raw.id : newId("rag"),
        title, content, source: typeof raw.source === "string" ? raw.source.trim().slice(0, 500) || undefined : undefined,
        characterId: typeof raw.characterId === "string" ? raw.characterId : undefined,
        tags: Array.isArray(raw.tags) ? raw.tags.filter((tag): tag is string => typeof tag === "string").map(tag => tag.trim()).filter(Boolean).slice(0, 30) : [],
        enabled: raw.enabled !== false,
        createdAt: typeof raw.createdAt === "string" ? raw.createdAt : now,
        updatedAt: typeof raw.updatedAt === "string" ? raw.updatedAt : now,
      }];
    }),
    extensions: (Array.isArray(input.extensions) ? input.extensions : []).flatMap((item) => {
      try { return [{ ...parseExtension(item), enabled: item.enabled === true }]; }
      catch { return []; }
    }),
    userPersonas: Array.isArray(input.userPersonas) ? input.userPersonas : [],
    defaultPersonaId: input.defaultPersonaId,
    onboardingComplete: input.onboardingComplete === true,
    loginPersonaId: typeof input.loginPersonaId === "string" ? input.loginPersonaId : undefined,
    sillyPackages: Array.isArray(input.sillyPackages) ? input.sillyPackages : [],
    textRules: Array.isArray(input.textRules) ? input.textRules : [],
    quickCommands: Array.isArray(input.quickCommands) ? input.quickCommands : defaultCommands(),
    quickPhrases: Array.isArray(input.quickPhrases) ? input.quickPhrases : defaultPhrases(),
    cardVersions: Object.fromEntries(Object.entries(input.cardVersions ?? {}).flatMap(([cardId, list]) => {
      if (!Array.isArray(list)) return [];
      const versions = list.flatMap((item) => {
        if (!item || typeof item !== "object") return [];
        const v = item as Partial<CharacterVersion>;
        if (typeof v.id !== "string" || !v.id || !v.snapshot || typeof v.snapshot !== "object") return [];
        return [{
          id: v.id,
          name: typeof v.name === "string" && v.name.trim() ? v.name.trim().slice(0, 80) : "版本",
          createdAt: typeof v.createdAt === "string" ? v.createdAt : nowIso(),
          source: typeof v.source === "string" ? v.source : "save",
          snapshot: v.snapshot as CharacterCard,
        }];
      });
      return versions.length ? [[cardId, versions] as const] : [];
    })),
    cardVersionActive: Object.fromEntries(Object.entries(input.cardVersionActive ?? {})
      .filter(([cardId, id]) => typeof id === "string" && Boolean(cardId))
      .map(([cardId, id]) => [cardId, String(id)])),
    cardConversations: Object.fromEntries(Object.entries(input.cardConversations ?? {}).flatMap(([cardId, list]) => {
      if (!Array.isArray(list)) return [];
      const seen = new Set<string>();
      const records: CardConversationRecord[] = [];
      for (const item of list) {
        if (!item || typeof item !== "object") continue;
        const r = item as Partial<CardConversationRecord>;
        if (typeof r.sessionId !== "string" || !r.sessionId || seen.has(r.sessionId)) continue;
        seen.add(r.sessionId);
        records.push({
          sessionId: r.sessionId,
          greetingIndex: typeof r.greetingIndex === "number" && Number.isFinite(r.greetingIndex) ? Math.max(0, Math.floor(r.greetingIndex)) : 0,
          createdAt: typeof r.createdAt === "string" ? r.createdAt : nowIso(),
        });
      }
      return records.length ? [[cardId, records.slice(0, 200)] as const] : [];
    })),
    activeCharacterId:
      input.activeCharacterId && characters.some((c) => c.id === input.activeCharacterId)
        ? input.activeCharacterId
        : characters[0]?.id ?? "",
    activePresetId,
    inspectorOpen: input.inspectorOpen ?? true,
  };
}
