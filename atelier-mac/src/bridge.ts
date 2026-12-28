import { invoke as tauriInvoke } from "@tauri-apps/api/core";
import { defaultState, normalizeState, type AppState, type ProviderProtocol } from "./state.ts";
import { rehydrateMedia, StateSaver, type StorageWriter } from "./storage.ts";

interface TauriInternals {
  invoke<T>(cmd: string, args?: Record<string, unknown>): Promise<T>;
}

declare global {
  interface Window {
    __TAURI_INTERNALS__?: TauriInternals;
  }
}

export interface ChatStreamPayload {
  streamId: string;
  protocol: ProviderProtocol;
  baseUrl: string;
  apiKey: string;
  model: string;
  messages: Array<{ role: string; content: string }>;
  temperature?: number;
  topP?: number;
  topK?: number;
  frequencyPenalty?: number;
  presencePenalty?: number;
  repetitionPenalty?: number;
  seed?: number;
  stopSequences?: string[];
  reasoningMode?: "effort" | "thinking" | "anthropic";
  reasoningEffort?: "low" | "medium" | "high";
  thinkingBudget?: number;
  maxTokens?: number;
}

export interface StreamHandlers {
  onDelta: (text: string) => void;
  onReasoning?: (text: string) => void;
  onDone: () => void;
  onAborted: () => void;
  onError: (message: string) => void;
  onRequest?: (diagnostic: RequestDiagnostic) => void;
  onResponse?: (diagnostic: RequestDiagnostic) => void;
}
export interface RequestDiagnostic {
  kind: "request" | "response";
  url?: string;
  status?: number;
  durationMs?: number;
  contentType?: string;
  error?: string;
  usage?: { prompt_tokens?: number; completion_tokens?: number; total_tokens?: number };
  requestBody?: string;
}

export interface StreamController {
  abort: () => void;
}

interface StreamEventPayload {
  streamId: string;
  kind: "delta" | "reasoning" | "done" | "aborted" | "error" | "diagnostic";
  text?: string | null;
  message?: string | null;
  diagnostic?: RequestDiagnostic;
}

const STORAGE_KEY = "atelier.mac.state";

export function isTauri(): boolean {
  return typeof window !== "undefined" && Boolean(window.__TAURI_INTERNALS__);
}

async function invoke<T>(cmd: string, args?: Record<string, unknown>): Promise<T> {
  if (!isTauri()) throw new Error("Tauri runtime unavailable");
  return tauriInvoke<T>(cmd, args);
}

/** 供原生菜单/原生面板桥接层调用的统一 IPC 入口（走官方 @tauri-apps/api/core）。 */
export function invokeCommand<T>(cmd: string, args?: Record<string, unknown>): Promise<T> {
  return invoke<T>(cmd, args);
}

interface LoadResult {
  state: unknown;
  warnings: string[];
  needsMigration: boolean;
}

const shardWriter: StorageWriter = {
  writeShard: (path, json) => invoke<boolean>("save_shard", { shard: path, json }),
  deleteShard: path => invoke<void>("delete_shard", { shard: path }),
  writeMedia: async (reference, bytes) => {
    await invoke<boolean>("write_media", { reference, bytes: Array.from(bytes) });
  },
};

let saver: StateSaver | undefined;
let pendingMigration = false;
let autoBackupDone = false;
const loadWarnings: string[] = [];

/** 启动时的损坏恢复/迁移提示，供界面在首帧渲染后弹出。 */
export function takeLoadWarnings(): string[] {
  return loadWarnings.splice(0, loadWarnings.length);
}

function stateSaver(): StateSaver {
  saver ??= new StateSaver(shardWriter);
  return saver;
}

async function backupNow(): Promise<void> {
  if (autoBackupDone) return;
  autoBackupDone = true;
  try {
    await invoke<string>("backup_state");
  } catch (error) {
    console.warn("[atelier] automatic backup failed", error);
  }
}

export async function loadState(): Promise<AppState> {
  if (isTauri()) {
    try {
      const result = await invoke<LoadResult>("load_state");
      for (const warning of result.warnings ?? []) {
        console.warn(`[atelier] ${warning}`);
        loadWarnings.push(warning);
      }
      pendingMigration = result.needsMigration === true;
      if (result.state) {
        const restored = await rehydrateMedia(result.state, reference =>
          invoke<string>("read_media", { reference }).catch(() => null));
        const state = normalizeState(restored);
        // 旧版数据此时还没有分片可备份，原件会由 finish_migration 单独归档。
        if (!pendingMigration) await backupNow();
        if (pendingMigration) await saveState(state);
        return state;
      }
    } catch (error) {
      console.warn("[atelier] load_state failed, falling back to defaults", error);
    }
  }
  try {
    const cached = localStorage.getItem(STORAGE_KEY);
    if (cached) return normalizeState(JSON.parse(cached));
  } catch (error) {
    console.warn("[atelier] localStorage read failed", error);
  }
  return defaultState();
}

export async function saveState(state: AppState): Promise<void> {
  if (isTauri()) {
    try {
      await stateSaver().save(state);
      if (pendingMigration) {
        pendingMigration = false;
        await invoke("finish_migration");
        console.info("[atelier] state.json 已迁移为分片存储，原文件已归档到 backups/");
      }
      return;
    } catch (error) {
      console.warn("[atelier] shard save failed", error);
      return;
    }
  }
  try {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(state));
  } catch (error) {
    console.warn("[atelier] localStorage write failed", error);
  }
}

/** 立即写入一份带时间戳的分片备份，用于重大操作前的手动存档。 */
export async function createBackup(): Promise<string> {
  if (!isTauri()) throw new Error("备份功能仅在桌面版可用");
  return invoke<string>("backup_state");
}

/** 导入完整备份 JSON，覆盖当前状态并强制全量重写分片。 */
export async function importStateBackup(raw: unknown): Promise<AppState> {
  const state = normalizeState(raw);
  stateSaver().reset();
  await saveState(state);
  return state;
}

/** Keychain account name for a provider's API key. */
export interface TtsApiBridgeRequest {
  baseUrl: string;
  apiKey?: string;
  model: string;
  voice: string;
  input: string;
  speed?: number;
  responseFormat?: string;
}

export async function synthesizeTtsApi(request: TtsApiBridgeRequest): Promise<{ audioBase64: string; mimeType: string }> {
  if (!isTauri()) throw new Error("API 语音配音需要在 Mac 桌面版运行");
  return invoke<{ audioBase64: string; mimeType: string }>("tts_synthesize", { request });
}

export interface ImageApiBridgeRequest {
  baseUrl: string;
  apiKey?: string;
  model: string;
  prompt: string;
  size?: string;
  quality?: string;
}

export async function generateImageApi(request: ImageApiBridgeRequest): Promise<{ images: Array<{ dataBase64: string; mimeType: string; revisedPrompt?: string }> }> {
  if (!isTauri()) throw new Error("API AI 配图需要在 Mac 桌面版运行");
  return invoke<{ images: Array<{ dataBase64: string; mimeType: string; revisedPrompt?: string }> }>("image_generate", { request });
}

export function secretAccount(providerId: string): string {
  return `provider:${providerId}`;
}

export async function saveCardFile(name: string, bytes: Uint8Array): Promise<boolean> {
  if (!isTauri()) {
    const blob = new Blob([new Uint8Array(bytes)]);
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = name;
    link.click();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
    return true;
  }
  try {
    const { save } = await import("@tauri-apps/plugin-dialog");
    const ext = name.includes(".") ? name.split(".").pop()!.toLowerCase() : "json";
    const target = await save({
      title: "导出文件",
      defaultPath: name,
      filters: [{ name: ext === "png" ? "PNG 图片" : ext === "json" ? "JSON 文件" : ext.toUpperCase(), extensions: [ext] }],
    });
    if (!target) return false;
    await invoke<boolean>("write_export_file", { path: target, bytes: Array.from(bytes) });
    return true;
  } catch (error) {
    console.warn("[atelier] native save dialog fallback", error);
    return invoke<boolean>("save_card_file", { name, bytes: Array.from(bytes) });
  }
}

export async function listModels(baseUrl: string, apiKey: string, protocol: ProviderProtocol): Promise<string[]> {
  if (!isTauri()) throw new Error("请在 Mac 桌面版同步模型");
  return invoke<string[]>("list_models", { request: { baseUrl, apiKey, protocol } });
}

// Browser-only dev fallback: keep secrets in page memory, never persist to localStorage.
const devSecretStore = new Map<string, string>();

export async function saveSecret(account: string, secret: string): Promise<void> {
  if (isTauri()) {
    await invoke("keychain_set", { account, secret });
    return;
  }
  devSecretStore.set(account, secret);
}

export async function readSecret(account: string): Promise<string> {
  if (isTauri()) {
    const value = await invoke<string | null>("keychain_get", { account });
    return value ?? "";
  }
  return devSecretStore.get(account) ?? "";
}

export async function deleteSecret(account: string): Promise<void> {
  if (isTauri()) {
    try {
      await invoke("keychain_delete", { account });
    } catch (error) {
      console.warn("[atelier] keychain_delete failed", error);
    }
    return;
  }
  devSecretStore.delete(account);
}

interface StreamContext {
  onRequest: (diagnostic: RequestDiagnostic) => void;
  onResponse: (diagnostic: RequestDiagnostic) => void;
  emitDelta: (text: string) => void;
  emitReasoning: (text: string) => void;
  finish: (kind: "done" | "aborted" | "error", message?: string) => void;
  setAbort: (fn: () => void) => void;
  isAborted: () => boolean;
}

function errorMessage(error: unknown): string {
  if (error instanceof Error) return error.message;
  if (typeof error === "string") return error;
  try {
    return JSON.stringify(error);
  } catch {
    return String(error);
  }
}

/**
 * Starts a streaming completion. In Tauri the request runs in Rust (no CORS,
 * key stays in the process) and pushes SSE deltas over the `chat-stream`
 * event; in browser preview a local typewriter demo simulates the stream.
 * The returned controller can abort generation at any point.
 */
export function startChatStream(payload: ChatStreamPayload, handlers: StreamHandlers): StreamController {
  let aborted = false;
  let settled = false;
  let stopBackend: (() => void) | null = null;

  const finish = (kind: "done" | "aborted" | "error", message?: string) => {
    if (settled) return;
    settled = true;
    if (kind === "done") handlers.onDone();
    else if (kind === "aborted") handlers.onAborted();
    else handlers.onError(message ?? "请求失败");
  };

  if (!isTauri()) {
    const full = demoReply(payload);
    let index = 0;
    let timer: number | undefined;
    const diagnosticBody = JSON.stringify({ model: payload.model, messages: payload.messages, stream: true });
    handlers.onRequest?.({ kind: "request", url: "browser-demo", requestBody: diagnosticBody });
    const tick = () => {
      if (aborted) {
        finish("aborted");
        return;
      }
      if (index >= full.length) {
        handlers.onResponse?.({ kind: "response", status: 200, contentType: "local-demo" });
        finish("done");
        return;
      }
      const size = Math.max(1, Math.round(full.length / 48));
      if (!settled && !aborted) handlers.onDelta(full.slice(index, index + size));
      index += size;
      timer = window.setTimeout(tick, 32);
    };
    timer = window.setTimeout(tick, 50);
    stopBackend = () => {
      window.clearTimeout(timer);
      finish("aborted");
    };
  } else {
    const ctx: StreamContext = {
      onRequest: (diagnostic) => handlers.onRequest?.(diagnostic),
      onResponse: (diagnostic) => handlers.onResponse?.(diagnostic),
      emitDelta: (text) => {
        if (!settled && !aborted && text) handlers.onDelta(text);
      },
      emitReasoning: (text) => {
        if (!settled && !aborted && text) handlers.onReasoning?.(text);
      },
      finish,
      setAbort: (fn) => {
        stopBackend = fn;
      },
      isAborted: () => aborted,
    };
    void setupTauriStream(payload, ctx);
  }

  return {
    abort: () => {
      if (settled || aborted) return;
      aborted = true;
      stopBackend?.();
    },
  };
}

async function setupTauriStream(payload: ChatStreamPayload, ctx: StreamContext): Promise<void> {
  let unlisten: (() => void) | null = null;
  let localSettled = false;
  const finish = (kind: "done" | "aborted" | "error", message?: string) => {
    if (localSettled) return;
    localSettled = true;
    ctx.finish(kind, message);
    try {
      unlisten?.();
    } catch {
      /* ignore */
    }
    unlisten = null;
  };

  try {
    const { listen } = await import("@tauri-apps/api/event");
    unlisten = await listen<StreamEventPayload>("chat-stream", (event) => {
      const ev = event.payload;
      if (!ev || ev.streamId !== payload.streamId) return;
      if (ev.kind === "delta") ctx.emitDelta(ev.text ?? "");
      else if (ev.kind === "reasoning") ctx.emitReasoning(ev.text ?? "");
      else if (ev.kind === "diagnostic" && ev.diagnostic) {
        if (ev.diagnostic.kind === "request") ctx.onRequest(ev.diagnostic);
        else ctx.onResponse(ev.diagnostic);
      }
      else if (ev.kind === "done") finish("done");
      else if (ev.kind === "aborted") finish("aborted");
      else if (ev.kind === "error") finish("error", ev.message ?? "请求失败");
    });
  } catch (error) {
    ctx.finish("error", `无法订阅流式事件：${errorMessage(error)}`);
    return;
  }

  if (ctx.isAborted()) {
    finish("aborted");
    return;
  }

  ctx.setAbort(() => {
    void invoke("chat_abort", { streamId: payload.streamId }).catch(() => {});
    // Backend emits `aborted` as soon as the request is cancelled; this is a safety net.
    window.setTimeout(() => finish("aborted"), 1200);
  });

  try {
    await invoke("chat_stream", { request: payload });
  } catch (error) {
    finish("error", errorMessage(error));
  }
}

function demoReply(payload: ChatStreamPayload): string {
  const lastUser = [...payload.messages].reverse().find((m) => m.role === "user")?.content ?? "";
  const model = payload.model || "demo";
  const wire = payload.protocol === "anthropic" ? "Anthropic Messages" : "OpenAI Chat Completions";
  return `（本地演示·${model}）我听见了：「${lastUser.slice(0, 40)}」。这是一段逐字流式输出；在桌面端为当前平台填入 API Key 后，请求会按 ${wire} 协议发往真实模型，生成中可随时点方块中止。`;
}
