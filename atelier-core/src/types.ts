export type Role = "system" | "user" | "assistant";

export interface CharacterCard {
  id: string;
  name: string;
  description: string;
  personality: string;
  scenario: string;
  firstMessage: string;
  exampleDialogues: string[];
  avatarUrl?: string;
  portraitUrl?: string;
  alternateGreetings?: string[];
  sourceData?: Record<string, unknown>;
  sourceName?: string;
  scenes?: CharacterScene[];
  sharedMemories?: MemoryEntry[];
  tags: string[];
  /** 2 = flat V2 metadata, 3 = nested V3 metadata with extensions */
  specVersion: 2 | 3;
  extensions: Record<string, unknown>;
  creatorId?: string;
  visibility: "private" | "public";
  createdAt: string;
  updatedAt: string;
  /** Optional overrides for this character's prompt and world book. */
  promptConfig?: Pick<Preset, "systemPrompt" | "worldInfo" | "authorNote" | "worldBudgetRatio" | "items" | "promptOrder"> & {
    /** ST post_history_instructions（角色卡后置指令覆盖）。 */
    postHistoryInstructions?: string;
  };
  worldBookIds?: string[];
  /** CCv3 extensions.depth_prompt：按深度与角色注入的卡片级提示词。 */
  depthPrompt?: { prompt: string; depth: number; role: Role };
  /** 卡片原始 system_prompt（用于覆盖预设 main，区别于默认回退词）。 */
  systemPromptOverride?: string;
  /** 卡片原始 post_history_instructions。 */
  postHistoryInstructions?: string;
  /** 导入 PNG 时的原始图片 dataURL，用于零重编码导出。 */
  sourceImageUrl?: string;
}

/** 角色卡的一次整卡快照。不包含媒体字段，切换版本不会丢封面 / 立绘。 */
export interface CharacterVersion {
  id: string;
  name: string;
  createdAt: string;
  source: string;
  snapshot: CharacterCard;
}

/** 会话级资料绑定：卡版本、世界书来源、人设、常驻指导与提示词装配预设。 */
export interface SessionContextBinding {
  cardVersionId?: string | null;
  embeddedWorldbook?: boolean;
  worldBookIds?: string[];
  personaMode?: "none" | "library" | "custom";
  personaId?: string | null;
  personaName?: string;
  personaText?: string;
  guideEnabled?: boolean;
  guide?: string;
  promptPresetId?: string | null;
  updatedAt?: string;
}

export interface CharacterScene {
  id: string;
  name: string;
  scenario: string;
  backgroundUrl?: string;
}

export interface MemoryEntry {
  id: string;
  content: string;
  enabled: boolean;
}

export interface RagDocument {
  id: string;
  title: string;
  content: string;
  source?: string;
  characterId?: string;
  tags: string[];
  enabled: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface ChatMemory {
  auto: boolean;
  entries: MemoryEntry[];
  throughMessageId?: string;
  dirty?: boolean;
}

export interface WorldInfoEntry {
  id: string;
  /** Original lore entry fields retained for interchange. */
  sourceWorld?: Record<string, unknown>;
  /** Display only, never inserted into the prompt. */
  title?: string;
  /** Keyword triggers; case-insensitive substring match against recent context */
  keys: string[];
  content: string;
  /** Lower numbers are injected earlier */
  order: number;
  enabled: boolean;
  /** Optional cap for this single entry */
  maxTokens?: number;
  /** Include without a keyword match. */
  constant?: boolean;
  /** When supplied, at least one secondary keyword must also match. */
  secondaryKeys?: string[];
  selective?: boolean;
  /** Number of recent messages to scan, default 12. */
  scanDepth?: number;
  caseSensitive?: boolean;
  wholeWord?: boolean;
  /** Allow matching against content inserted by earlier world entries. */
  recursive?: boolean;
  selectiveLogic?: "any" | "all" | "notAny" | "notAll";
  /** Activation chance after matching, from 0 to 100. */
  probability?: number;
  /** Entries in the same group compete for one slot. */
  group?: string;
  groupWeight?: number;
  position?: "beforeCharacter" | "afterCharacter" | "depth" | "beforeExamples" | "afterExamples" | "authorNoteTop" | "authorNoteBottom" | "outlet";
  outletName?: string;
  excludeRecursion?: boolean;
  preventRecursion?: boolean;
  delayUntilRecursion?: number;
  groupOverride?: boolean;
  useGroupScoring?: boolean;
  ignoreBudget?: boolean;
  sticky?: number;
  cooldown?: number;
  delay?: number;
  generationTypes?: string[];
  vectorized?: boolean;
  characterFilter?: Array<{ type: "character" | "tag" | "persona"; name: string; state: "oneOf" | "required" | "excluded" }>;
  scanSources?: Array<"persona" | "description" | "personality" | "scenario" | "depthPrompt" | "creatorNotes">;
  depth?: number;
  /** Role used for depth injections in chat history. */
  role?: Role;
}

export interface WorldEffect {
  activatedAt: number;
  stickyUntil: number;
  cooldownUntil: number;
}

export interface WorldBook {
  id: string;
  name: string;
  entries: WorldInfoEntry[];
}

export interface AuthorNote {
  content: string;
  /** Insert N messages before the end of history */
  depth: number;
}

export type PromptItemKind = "static" | "character" | "persona" | "worldInfo" | "examples" | "history" | "memory";
export type PromptInjectionPosition = "top" | "depth" | "bottom";
export interface PromptItem {
  id: string;
  name: string;
  content: string;
  enabled: boolean;
  /** Lower numbers are injected first. */
  order: number;
  kind?: PromptItemKind;
  role?: Role;
  position?: PromptInjectionPosition;
  depth?: number;
  /** Additional line breaks after this prompt item, 0–2. */
  joins?: number;
  /** Stable identity shared by ST presets and character-linked overrides. */
  identifier?: string;
  /** SillyTavern marker: history is inserted here, without a separate item. */
  marker?: boolean;
  /** ST prompt.forbid_overrides：为 true 时角色卡不允许覆盖 main / jailbreak。 */
  forbidOverrides?: boolean;
  /** ST prompt.injection_order：同深度下数值越大越先排（与 ST 一致）。 */
  injectionOrder?: number;
}
export interface PromptOrderEntry { identifier: string; enabled: boolean }

export interface Preset {
  id: string;
  name: string;
  systemPrompt: string;
  worldInfo: WorldInfoEntry[];
  /** Ordered prompt blocks; imported ST prompt_order is applied per character. */
  items?: PromptItem[];
  promptOrder?: Record<string, PromptOrderEntry[]>;
  /** Compatible export: arbitrary SillyTavern preset settings. */
  sourceSettings?: Record<string, unknown>;
  /** Prefer the upstream response usage counts for the next request diagnostic. */
  tokenizer?: "cl100k_base" | "o200k_base";
  /** Fraction of the prompt budget available to world entries. */
  worldBudgetRatio?: number;
  authorNote?: AuthorNote;
  /** Fraction of the model context window reserved for assembled context */
  contextBudgetRatio: number;
  maxContextTokens?: number;
  temperature?: number;
  topP?: number;
  maxTokens?: number;
  usePresetSampling?: boolean;
}

export interface MvuPatchOperation {
  op: "add" | "replace" | "remove" | "delta";
  path: string;
  value?: unknown;
}

export interface MvuChange {
  path: string;
  op: string;
  before?: unknown;
  after?: unknown;
}

export interface MvuReceipt {
  id: string;
  at: string;
  messageId?: string;
  model?: string;
  summary?: string;
  manual?: boolean;
  changes: MvuChange[];
}

export interface SessionMvuState {
  /** 对应 DSH / MagVarUpdate 中的 stat_data 变量树。 */
  statData: Record<string, unknown>;
  updatedAt: string;
  initializedFrom?: string;
  receipts?: MvuReceipt[];
  lastError?: string;
}

/** 本局设置：只覆盖当前会话，不修改全局默认配置。 */
export interface SessionPlaySettings {
  /** 格式 `${providerId}::${model}` 或纯模型名；空 = 跟随全局模型。 */
  foregroundModelId?: string;
  /** 格式同上；空 = 跟随前台模型。 */
  backgroundModelId?: string;
  presetMode?: "inherit" | "none";
  candidateCount?: "few" | "medium" | "many";
  autoCandidates?: boolean;
  candidateAction?: "fill" | "send";
  redactionPrompt?: boolean;
  redactKind?: "bar" | "glitch";
  mvuEnabled?: boolean;
  mvuAutoSettle?: boolean;
  mvuRules?: string;
  /** 自动执行正文中的 <Check> 检定标记（本地真骰 + 结果自动续写），默认关闭。 */
  autoCheck?: boolean;
  /** 叙事阻尼器：生成前用后台模型预审设定冲突与口胡并注入约束指引。 */
  damperEnabled?: boolean;
  damperMode?: "loose" | "standard" | "strict";
  damperTimeoutMs?: number;
  /** 每轮用后台模型核对正文是否真正达成 Guide / 罗盘路线目标（失败回退轮数推进），默认开启。 */
  beatAudit?: boolean;
  /** 在隔离 iframe 中渲染消息状态栏 HTML（只读变量桥，主窗口 CSP 不放松），默认开启。 */
  statusBarEnabled?: boolean;
}

// ---------- 第三批：叙事智能 ----------
export interface DiceRollRecord {
  id: string;
  label: string;
  formula: string;
  rolls: number[];
  total: number;
  breakdown: string;
  attributeName?: string;
  attributeValue?: number;
  dc?: number;
  outcome?: "critical" | "success" | "failure" | "fumble";
  detail?: string;
  createdAt: string;
}

export type RouteHorizon = "short" | "mid" | "long";
export interface StoryRouteOption {
  id: string;
  horizon: RouteHorizon;
  title: string;
  /** 给模型/分叉用的真实剧情方向（盲盒模式揭晓前不直接展示）。 */
  direction: string;
  /** 防剧透盲盒下展示的悬念描述。 */
  tease: string;
  routeTag?: string;
}

export interface StoryCompassState {
  routes: StoryRouteOption[];
  generatedAt?: string;
  anchorMessageId?: string;
  blindBox: boolean;
  revealedIds: string[];
  /** 当前在本局内持续追踪推进的路线 id（不另开分叉也能锁定方向）。 */
  activeRouteId?: string;
  /** 最近一次后台核对该路线推进情况得到的简短提示。 */
  routeNote?: string;
}

export interface GuideItem {
  id: string;
  text: string;
  turns: number;
  elapsed: number;
  status: "pending" | "active" | "done" | "skipped";
  createdAt: string;
  /** 最近一次正文核对结论/依据。 */
  note?: string;
  /** 达到计划轮数但后台核对判定尚未达成，已顺延继续推进。 */
  extended?: boolean;
}

export interface DirectorTurn {
  id: string;
  role: "user" | "assistant";
  content: string;
  createdAt: string;
}

export interface SessionDirectorState {
  guideQueue: GuideItem[];
  chat: DirectorTurn[];
  autoAdvance: boolean;
  lastAuditAt?: string;
}

export type MemoryFactCategory = "fact" | "relationship" | "item" | "location" | "event" | "promise";
export interface MemoryBookEntry {
  id: string;
  content: string;
  category: MemoryFactCategory;
  pinned: boolean;
  enabled: boolean;
  turnIndex?: number;
  sourceMessageId?: string;
  createdAt: string;
  updatedAt: string;
}

// ---------- 第四批：API TTS / AI 配图与画廊 / AI 改卡体检 ----------
export interface TtsSessionSettings {
  enabled: boolean;
  autoRead: boolean;
  providerId?: string;
  /** 覆盖接口地址（留空使用所选平台的 Base URL）。 */
  baseUrl?: string;
  model: string;
  voice: string;
  speed: number;
  responseFormat: "mp3" | "opus" | "wav" | "flac" | "aac";
  /** 角色名 -> 音色名映射。 */
  characterVoices: Record<string, string>;
  /** 是否使用独立 TTS Keychain 密钥（而非所选平台密钥）。 */
  useCustomKey?: boolean;
}

export interface ImageGenSettings {
  enabled: boolean;
  autoIllustrate: boolean;
  providerId?: string;
  baseUrl?: string;
  model: string;
  size: string;
  quality?: string;
  stylePrompt: string;
  negativePrompt?: string;
  useCustomKey?: boolean;
}

export interface CardAuditIssue {
  code: string;
  severity: "error" | "warn" | "info";
  title: string;
  detail: string;
  path?: string;
}

export interface CardAuditReport {
  score: number;
  issues: CardAuditIssue[];
  stats: { totalChars: number; worldEntries: number; greetings: number };
}

export interface CardPatchOperation {
  op: "add" | "replace" | "remove";
  path: string;
  value?: unknown;
}

export interface ChatMessage {
  id: string;
  role: Role;
  content: string;
  createdAt: string;
  personaName?: string;
  personaId?: string;
  excludeFromContext?: boolean;
  promptInstruction?: string;
  contextContent?: string;
  /** Optional per-message token override from upstream provider */
  tokenCount?: number;
  /** Model that produced this assistant message (for per-message attribution) */
  model?: string;
  /** True when generation was interrupted by the user */
  aborted?: boolean;
  alternatives?: string[];
  alternativeIndex?: number;
  /** 每个 swipe 版本对应的派生状态快照（宏变量、世界书效果、记忆摘要），切换候选时恢复。 */
  alternativeStates?: Array<{
    macroVariables?: ChatSession["macroVariables"];
    worldEffects?: Record<string, WorldEffect>;
    memorySummary?: string;
    mvu?: SessionMvuState;
  }>;
  /** 群聊发言角色 id 与名字（或导入 ST 时的 name）。 */
  speakerId?: string;
  speakerName?: string;
  /** ST is_system 标记：消息在界面显示但不进入模型上下文。 */
  isSystem?: boolean;
  /** 导入 ST 聊天记录时保留的原始消息字段（extra、swipe_info 等），用于无损导出。 */
  sourceEntry?: Record<string, unknown>;
  /** AI 检定骰子结果卡（原文 content 为自然语言摘要，可直接进入上下文）。 */
  dice?: DiceRollRecord;
  /** 消息内嵌 AI 配图（运行时 data URL，落盘时自动抽取为 media:// 媒体分片）。 */
  images?: string[];
  imageMeta?: { prompt: string; model?: string; size?: string; negativePrompt?: string; caption?: string };
  /** 模型的思考过程（仅本地展示与导出保留，不注入后续对话上下文）。 */
  reasoning?: string;
  /** 本轮阻尼器裁定摘要徽标。 */
  damperNote?: string;
}

export interface ChatSession {
  id: string;
  title?: string;
  branchFrom?: { sessionId: string; messageId: string };
  ownerId: string;
  characterId: string;
  presetId: string;
  modelId: string;
  persona: string;
  personaId?: string;
  personaName?: string;
  personaPlacement?: "story" | "depth" | "none";
  personaDepth?: number;
  messages: ChatMessage[];
  memorySummary?: string;
  memory?: ChatMemory;
  /** SillyTavern chat/global macro variables; never contains provider secrets. */
  worldEffects?: Record<string, WorldEffect>;
  macroVariables?: { local?: Record<string, unknown>; chat?: Record<string, unknown>; global?: Record<string, unknown> };
  sceneId?: string;
  backgroundUrl?: string;
  /** 当前选用的开场白下标（0 为主开场白，1+ 为 alternateGreetings）。 */
  greetingIndex?: number;
  /** 群聊 id（群会话时存在）。 */
  groupId?: string;
  /** ST chat_metadata 保留字段。 */
  chatMetadata?: Record<string, unknown>;
  /** 导入 ST 聊天记录的首行元数据，导出时合并回填。 */
  sourceChatHeader?: Record<string, unknown>;
  /** 会话级资料绑定（M1）；未绑定的旧会话按当前内容懒生成默认值。 */
  contextBinding?: SessionContextBinding;
  /** 一次性重写指导；只在所属分支的下一次请求注入。 */
  pendingGuidance?: string;
  /** 版本族：同一楼重写 / 改输入 / 改回复产生的分支共享该 id。 */
  familyId?: string;
  /** 分支操作来源：regenerate / edit-user / edit-assistant / continue / rewind。 */
  branchOp?: string;
  /** 若该分支是某个版本族的一员，记录其面向的消息序号或锚点。 */
  familyAnchor?: string;
  /** 权威剧情时间线：分支、单调递增 revision 与可回退检查点。 */
  timeline?: StoryTimeline;
  /** 本局设置（前后台模型、候选数量、预设模式、MVU 与涂黑开关）。 */
  play?: SessionPlaySettings;
  /** 当前分支生效的 MVU 变量状态与结算回执。 */
  mvu?: SessionMvuState;
  /** 第三批：剧情罗盘、故事导演 Guide 队列、事实记忆簿。 */
  compass?: StoryCompassState;
  director?: SessionDirectorState;
  memoryBook?: MemoryBookEntry[];
  memoryBookAuto?: boolean;
  /** 第四批：API TTS 配音与 API AI 配图本局配置。 */
  tts?: TtsSessionSettings;
  imageGen?: ImageGenSettings;
  /** 按分支隔离的历史原文召回冷却（key = messageId），避免同一原文反复占用上下文。 */
  recallCooldowns?: Record<string, { branchId: string; turn: number; hash: string; at: number }>;
  createdAt: string;
  updatedAt: string;
}

export interface StoryCheckpoint {
  id: string;
  at: string;
  label: string;
  branchId: string;
  revision: number;
  messages: ChatMessage[];
  memorySummary?: string;
  memory?: ChatMemory;
  worldEffects?: Record<string, WorldEffect>;
  macroVariables?: ChatSession["macroVariables"];
  mvu?: SessionMvuState;
  guideQueue?: GuideItem[];
  greetingIndex?: number;
}

export interface StoryTimeline {
  branchId: string;
  revision: number;
  lastStoryChangeRevision: number;
  undo?: StoryCheckpoint;
  checkpoints: StoryCheckpoint[];
}

export type ModelFamily = "medium" | "max" | "apex";

export interface ModelSpec {
  id: string;
  label: string;
  family: ModelFamily;
  contextWindow: 16384 | 32768 | 131072;
  pricePer1kInput: number;
  pricePer1kOutput: number;
  /** Free replies per UTC day for this family; 0 disables the free tier */
  dailyFreeReplies: number;
  supportsDeepThink: boolean;
}

export interface Account {
  id: string;
  vipLevel: number;
  credits: number;
  /** key = model family, value = replies used on current UTC day */
  dailyUsage: Record<string, number>;
  lastResetUtcDay: string;
  apiToken?: string;
}

export interface PromptLayer {
  name: string;
  tokens: number;
  content: string;
  itemId?: string;
  role?: Role;
  enabled?: boolean;
}
export interface PromptMacroDiagnostic {
  macro: string;
  status: "unsupported" | "invalid";
  message: string;
}
export interface PromptTrace {
  stage: "macro" | "ordering" | "budget" | "history";
  message: string;
}

export interface AssembledPrompt {
  messages: Array<{ role: Role; content: string }>;
  layers: PromptLayer[];
  totalTokens: number;
  budgetTokens: number;
  droppedHistoryCount: number;
  /** 装配阶段的非致命警告（例如固定版本缺失）。 */
  warnings?: string[];
  tokenizer?: string;
  diagnostics?: PromptMacroDiagnostic[];
  trace?: PromptTrace[];
  worldEffects?: Record<string, WorldEffect>;
  worldDiagnostics?: Array<{ id: string; title: string; selected: boolean; reason: string; tokens: number; position?: string; constant?: boolean; enabled?: boolean }>;
}

export interface OpenAIChatRequest {
  model: string;
  messages: Array<{ role: Role; content: string }>;
  temperature?: number;
  top_p?: number;
  stream?: boolean;
  /** Atelier extension: bind a character card without an existing session */
  character_id?: string;
  preset_id?: string;
  user_persona?: string;
}

export interface CardChatV2Request {
  model: string;
  character: Pick<
    CharacterCard,
    "name" | "description" | "personality" | "scenario" | "firstMessage" | "exampleDialogues"
  >;
  user_name?: string;
  user_persona?: string;
  context?: string[];
  messages: Array<{ role: Role; content: string }>;
  preset_id?: string;
  stream?: boolean;
}

export interface CompletionResult {
  id: string;
  object: "chat.completion";
  created: number;
  model: string;
  choices: Array<{
    index: number;
    message: { role: "assistant"; content: string };
    finish_reason: "stop" | "length";
  }>;
  usage: {
    prompt_tokens: number;
    completion_tokens: number;
    total_tokens: number;
    credits_charged: number;
    free_reply_applied: boolean;
  };
}

export interface Store {
  getCharacter(id: string): CharacterCard | undefined;
  putCharacter(card: CharacterCard): void;
  getPreset(id: string): Preset | undefined;
  putPreset(preset: Preset): void;
  getSession(id: string): ChatSession | undefined;
  putSession(session: ChatSession): void;
  getModel(id: string): ModelSpec | undefined;
  putModel(model: ModelSpec): void;
  getAccount(id: string): Account | undefined;
  putAccount(account: Account): void;
}

export interface ModelAdapter {
  complete(input: {
    model: ModelSpec;
    messages: Array<{ role: Role; content: string }>;
    temperature?: number;
    topP?: number;
  }): Promise<string>;
}
