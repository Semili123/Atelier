import type { CommandMarket, QuickCommand } from "./command-market.ts";
import type { QuickPanel } from "./quick-panel.ts";
import type { ExtensionTab } from "./extensions.ts";
import type { PromptPresetEditor, WireDiagnostic } from "./prompt-manager.ts";
import type { RepoListing } from "./silly-packages.ts";
import type { TextRule } from "./text-rules.ts";
import type { StreamController } from "./bridge.ts";
import type { AppState, ProviderConfig, UserPersona } from "./state.ts";
import type {
  CharacterCard,
  ChatMemory,
  ChatSession,
  MemoryEntry,
  Preset,
  WorldBook,
  WorldInfoEntry,
} from "@core/types.ts";

export type SettingsTab = "status" | "library" | "play" | "story" | "gallery" | "cardlab" | "memory" | "api" | "appearance" | "generation" | "extensions" | "prompts" | "diagnostics" | "data";
export type CharacterTab = "card" | "prompt" | "world" | "versions";
export type ChatDialog = { kind: "manage" | "group-new" | "group-members" } | { kind: "edit-message" | "delete-message" | "delete-chat" | "branch"; id: string };
export type ExperienceTab = "persona" | "memory";

export interface StreamingState {
  streamId: string;
  charId: string;
  sessionId?: string;
  speakerId?: string;
  speakerName?: string;
  ownerKey?: string;
  session: ChatSession;
  model: string;
  text: string;
  /** 流式接收到的思考过程文本（reasoning_content / thinking_delta）。 */
  reasoning?: string;
  /** 本轮生成模式：continue=无缝续写最后一条角色消息；impersonate=代写玩家台词填入输入框。 */
  genMode?: "continue" | "impersonate";
  continueMessageId?: string;
  /** 自动检定续写深度（>0 表示已经是检定后的结果续写，防止无限连锁检定）。 */
  autoCheckDepth?: number;
  /** 阻尼器预审通过后注入正文的约束提示块与摘要徽标。 */
  damperBlock?: string;
  damperNote?: string;
  replaceMessageId?: string;
  command?: QuickCommand;
  /** 正在执行 beforeWorld / 向量预热 / beforePrompt 等生成前扩展，禁止并发发起。 */
  preparing?: boolean;
  /** 生成开始时的剧情锚点，提交前用于过期判定。 */
  storyAnchor?: { sessionId: string; branchId: string; revision: number };
  /** 正在执行 afterResponse 扩展（正文尚未最终落盘）。 */
  finishing?: boolean;
}

export interface ProviderDraft {
  name: string;
  protocol: ProviderConfig["protocol"];
  baseUrl: string;
  apiKey: string;
}

export interface ExtensionRuntimeLog {
  hook: string;
  ok: boolean;
  durationMs: number;
  message?: string;
  at: string;
}

export interface CharacterEditor {
  isNew: boolean;
  card: CharacterCard;
  prompt: NonNullable<CharacterCard["promptConfig"]>;
  tab: CharacterTab;
  entry: WorldInfoEntry | null;
  books: WorldBook[];
  bookId: string;
  deleteBookPending?: boolean;
  versionPreviewId?: string;
  error: string;
}

export interface ExperienceDraft {
  charId: string;
  sessionId: string;
  tab: ExperienceTab;
  personas: UserPersona[];
  personaId: string;
  profileMode: boolean;
  appliedPersonaId: string;
  appliedChanged: boolean;
  defaultPersonaId: string;
  memory: ChatMemory;
  sharedMemories: MemoryEntry[];
  summary: string;
  error: string;
}

// 共享界面状态。ESM 的 let 导出是活绑定，读取方始终拿到最新值；
// 重新赋值必须经 set，只有声明所在的模块能写。
export let state: AppState;
export let loginVisible = true;
export let loginDraft = "";
/** providerId -> API key，仅保存在内存（钥匙串 / localStorage 为持久后端）。 */
export let secrets: Record<string, string> = {};
export let editingProviderId = "";
export let editingPromptModel = "";
export let knowledgeQuery = "";
export let deletingDocId = "";
export let settingsTab: SettingsTab = "status";
export let promptPresetEditor: PromptPresetEditor | null = null;
export let extensionTab: ExtensionTab = "installed";
export let sillyRepo: RepoListing | undefined;
export let sillyRepoInput = "";
export let selectedRepoFiles: string[] = [];
export let pendingSillyRemoval = "";
export let pendingExtensionRemoval = "";
export let draft = "";
export let chatError = "";
export let notice = "";
export let characterEditor: CharacterEditor | null = null;
export let deleteCharacterId: string | null = null;
export let chatDialog: ChatDialog | null = null;
export let returnToChatManager = false;
export let commandMarket: CommandMarket | null = null;
export let quickPanel: QuickPanel | null = null;
export let composerSelection: [number, number] = [0, 0];
export let pendingCommand: { command: QuickCommand; sessionId: string } | null = null;
export let experience: ExperienceDraft | null = null;
export let previewOpen = false;
export let contextBindingOpen = false;
export let rulesOpen = false;
export let ruleDraft: TextRule[] = [];
export let ruleEditId: string | null = null;
export let ruleSample = "“你好，”她说。";
export let ruleResult = "";
export let memoryQuery = "";
export let ruleRenderGeneration = 0;
export let showAddProvider = false;
export let streaming: StreamingState | null = null;
export let streamController: StreamController | null = null;
export let saveTimer: number | undefined;
export let convQuery = "";
export let stickBottom = true;
export let highlightMessageId: string | null = null;
export let groupPreferredSpeaker = "";

export function belongsToSession(stream: { charId: string; sessionId?: string }, charId: string, sessionId: string): boolean {
  return stream.charId === charId && (stream.sessionId === undefined || stream.sessionId === sessionId);
}

export const set = {
  state(value: AppState) { state = value; },
  loginVisible(value: boolean) { loginVisible = value; },
  loginDraft(value: string) { loginDraft = value; },
  secrets(value: Record<string, string>) { secrets = value; },
  editingProviderId(value: string) { editingProviderId = value; },
  editingPromptModel(value: string) { editingPromptModel = value; },
  knowledgeQuery(value: string) { knowledgeQuery = value; },
  deletingDocId(value: string) { deletingDocId = value; },
  settingsTab(value: SettingsTab) { settingsTab = value; },
  promptPresetEditor(value: PromptPresetEditor | null) { promptPresetEditor = value; },
  extensionTab(value: ExtensionTab) { extensionTab = value; },
  sillyRepo(value: RepoListing | undefined) { sillyRepo = value; },
  sillyRepoInput(value: string) { sillyRepoInput = value; },
  selectedRepoFiles(value: string[]) { selectedRepoFiles = value; },
  pendingSillyRemoval(value: string) { pendingSillyRemoval = value; },
  pendingExtensionRemoval(value: string) { pendingExtensionRemoval = value; },
  draft(value: string) { draft = value; },
  chatError(value: string) { chatError = value; },
  notice(value: string) { notice = value; },
  characterEditor(value: CharacterEditor | null) { characterEditor = value; },
  deleteCharacterId(value: string | null) { deleteCharacterId = value; },
  chatDialog(value: ChatDialog | null) { chatDialog = value; },
  returnToChatManager(value: boolean) { returnToChatManager = value; },
  commandMarket(value: CommandMarket | null) { commandMarket = value; },
  quickPanel(value: QuickPanel | null) { quickPanel = value; },
  composerSelection(value: [number, number]) { composerSelection = value; },
  pendingCommand(value: { command: QuickCommand; sessionId: string } | null) { pendingCommand = value; },
  experience(value: ExperienceDraft | null) { experience = value; },
  previewOpen(value: boolean) { previewOpen = value; },
  contextBindingOpen(value: boolean) { contextBindingOpen = value; },
  rulesOpen(value: boolean) { rulesOpen = value; },
  ruleDraft(value: TextRule[]) { ruleDraft = value; },
  ruleEditId(value: string | null) { ruleEditId = value; },
  ruleSample(value: string) { ruleSample = value; },
  ruleResult(value: string) { ruleResult = value; },
  memoryQuery(value: string) { memoryQuery = value; },
  ruleRenderGeneration(value: number) { ruleRenderGeneration = value; },
  showAddProvider(value: boolean) { showAddProvider = value; },
  streaming(value: StreamingState | null) { streaming = value; },
  streamController(value: StreamController | null) { streamController = value; },
  saveTimer(value: number | undefined) { saveTimer = value; },
  convQuery(value: string) { convQuery = value; },
  stickBottom(value: boolean) { stickBottom = value; },
  highlightMessageId(value: string | null) { highlightMessageId = value; },
  groupPreferredSpeaker(value: string) { groupPreferredSpeaker = value; },
};

export const providerDrafts: Record<string, ProviderDraft> = {};
export const syncMessages: Record<string, string> = {};
export const syncingProviders = new Set<string>();
export const requestDiagnostics: WireDiagnostic[] = [];
export const extensionRuntimeLogs: Record<string, ExtensionRuntimeLog[]> = Object.create(null);
export const expandedChatNodes = new Set<string>();
export const collapsedBranches = new Set<string>();
export const sessionDrafts = new Map<string, string>();
export const memoryJobs = new Map<string, StreamController>();
const noopMedia = { matches: false, addEventListener() {}, removeEventListener() {} } as unknown as MediaQueryList;
export const systemDark = typeof window !== "undefined" && typeof window.matchMedia === "function"
  ? window.matchMedia("(prefers-color-scheme: dark)")
  : noopMedia;
export const root = (typeof document !== "undefined" ? document.getElementById("app") : null) as HTMLDivElement;

import { saveState } from "./bridge.ts";

/** 250ms 防抖保存；只有内容变化的分片会真正落盘。 */
export function scheduleSave(): void {
  const host = globalThis;
  host.clearTimeout(saveTimer);
  set.saveTimer(host.setTimeout(() => {
    if (typeof document !== "undefined") void saveState(state);
  }, 250) as unknown as number);
}
