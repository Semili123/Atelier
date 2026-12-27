/** API TTS 控制器：OpenAI 兼容 /audio/speech 合成、角色音色路由、分段预取连播、内存 Blob 缓存（不写入会话 JSON）。 */
import type { ChatSession, TtsSessionSettings } from "../../atelier-core/src/types.ts";
import {
  extractSpeakableText, normalizeTtsSettings, resolveTtsVoice, splitSpeechChunks,
} from "../../atelier-core/src/media-api.ts";
import { stripMvuBlocks } from "../../atelier-core/src/mvu.ts";
import { parseResponseOptions } from "./response-options.ts";
import { synthesizeTtsApi, saveSecret, readSecret } from "./bridge.ts";
import type { TtsApiBridgeRequest } from "./bridge.ts";
import { state } from "./app-state.ts";
import { providerKey } from "./app-domain.ts";
import { render, showToast } from "./app-render.ts";

export type TtsInvokeFn = (request: TtsApiBridgeRequest) => Promise<{ audioBase64: string; mimeType: string }>;

const TTS_KEY_ACCOUNT = "media:tts-key";
let customKeyCache: string | undefined;
let keyWarmed = false;

const audioUrlCache = new Map<string, string>();
let activeAudio: HTMLAudioElement | null = null;
let activePlayDone: (() => void) | null = null;
let currentToken = 0;
let ttsState: { status: "idle" | "loading" | "playing"; label: string; key?: string; error?: string } = { status: "idle", label: "" };

export function getTtsPlaybackStatus() {
  return ttsState;
}

export function hasSavedTtsCustomKey(): boolean {
  return Boolean(customKeyCache?.trim());
}

export async function warmTtsKeyFlag(): Promise<void> {
  if (keyWarmed) return;
  keyWarmed = true;
  try { customKeyCache = await readSecret(TTS_KEY_ACCOUNT); } catch { /* 钥匙串暂不可读时不阻塞 */ }
}

export async function saveTtsCustomKey(key: string): Promise<boolean> {
  try {
    await saveSecret(TTS_KEY_ACCOUNT, key.trim());
    customKeyCache = key.trim();
    keyWarmed = true;
    showToast(key.trim() ? "TTS 独立 API Key 已存入系统钥匙串" : "已清除 TTS 独立 API Key");
    render();
    return true;
  } catch (error) {
    showToast(`保存钥匙串失败：${error instanceof Error ? error.message : String(error)}`);
    return false;
  }
}

export function ensureSessionTts(session: ChatSession): TtsSessionSettings {
  if (!session.tts) session.tts = defaultEmptyTts();
  else session.tts = normalizeTtsSettings(session.tts);
  return session.tts;
}
function defaultEmptyTts(): TtsSessionSettings {
  return normalizeTtsSettings(undefined);
}

export function resolveTtsConnection(session: ChatSession, settings: TtsSessionSettings, customKey?: string): { baseUrl: string; apiKey: string; model: string; responseFormat: string; speed: number } {
  const providerId = settings.providerId || state.settings.activeProviderId || state.providers[0]?.id || "";
  const provider = state.providers.find(p => p.id === providerId) ?? state.providers[0];
  const baseUrl = (settings.baseUrl?.trim() || provider?.baseUrl || "").trim();
  const apiKey = settings.useCustomKey ? (customKey ?? customKeyCache ?? "") : providerKey(provider?.id || providerId);
  return {
    baseUrl, apiKey, model: settings.model.trim() || "tts-1",
    responseFormat: settings.responseFormat || "mp3",
    speed: settings.speed || 1,
  };
}

function base64ToBlobUrl(b64: string, mimeType: string): string {
  const binary = atob(b64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  const blob = new Blob([bytes], { type: mimeType || "audio/mpeg" });
  return URL.createObjectURL(blob);
}

function putAudioCache(key: string, url: string): void {
  if (audioUrlCache.size >= 30) {
    const first = audioUrlCache.keys().next().value as string | undefined;
    if (first !== undefined) {
      const old = audioUrlCache.get(first);
      audioUrlCache.delete(first);
      // 不立刻 revoke 可能仍在播放的 URL，延迟回收
      if (old) window.setTimeout(() => { try { URL.revokeObjectURL(old); } catch { /* noop */ } }, 60_000);
    }
  }
  audioUrlCache.set(key, url);
}

function stopActiveAudioOnly(): void {
  if (activeAudio) {
    try { activeAudio.pause(); } catch { /* noop */ }
    activeAudio = null;
  }
  const done = activePlayDone;
  activePlayDone = null;
  done?.();
}

export function stopSpeaking(): void {
  currentToken++;
  stopActiveAudioOnly();
  ttsState = { status: "idle", label: "" };
  render();
}

function playUrlChunk(url: string, token: number): Promise<boolean> {
  if (typeof Audio === "undefined") return Promise.resolve(true);
  return new Promise<boolean>((resolve) => {
    let settled = false;
    const finish = (ok: boolean) => {
      if (settled) return;
      settled = true;
      activePlayDone = null;
      if (activeAudio === audio) activeAudio = null;
      try { audio.onended = null; audio.onerror = null; } catch { /* noop */ }
      resolve(ok);
    };
    const audio = new Audio(url);
    activeAudio = audio;
    activePlayDone = () => finish(true);
    audio.onended = () => finish(true);
    audio.onerror = () => finish(false);
    audio.play().catch(() => finish(false));
    if (token !== currentToken) finish(false);
  });
}

function errorText(err: unknown): string {
  if (err instanceof Error) return err.message;
  if (typeof err === "string") return err;
  try { return JSON.stringify(err); } catch { return String(err); }
}

/** 朗读消息正文（自动去掉 <options> 与机器块、保留涂黑词读音）。 */
export async function speakSessionMessage(
  session: ChatSession,
  messageId: string,
  opts: { ttsInvoke?: TtsInvokeFn } = {},
): Promise<boolean> {
  const msg = session.messages.find(m => m.id === messageId);
  if (!msg) return false;
  const settings = ensureSessionTts(session);
  const isNarration = msg.role !== "user";
  const cleanedBody = isNarration ? parseResponseOptions(stripMvuBlocks(msg.content), false).text : stripMvuBlocks(msg.content);
  const speakerName = msg.speakerName || (msg.role !== "user" ? state.characters.find(c => c.id === session.characterId)?.name : session.personaName);
  const voice = resolveTtsVoice(settings, speakerName);
  return speakTextForSession(session, cleanedBody, { voice, playKey: `msg:${msg.id}`, speakerLabel: speakerName, ttsInvoke: opts.ttsInvoke });
}

/** 朗读任意文本（试听、读消息、自动朗读本轮回复）。相同新请求会替换旧朗读。 */
export async function speakTextForSession(
  session: ChatSession,
  rawText: string,
  opts: { voice?: string; playKey?: string; speakerLabel?: string; ttsInvoke?: TtsInvokeFn; silent?: boolean } = {},
): Promise<boolean> {
  const settings = ensureSessionTts(session);
  const text = extractSpeakableText(rawText);
  if (!text) {
    if (!opts.silent) showToast("这段消息清洗后没有可朗读的正文");
    return false;
  }
  // 新请求同步领取资格并替换旧音频
  const token = ++currentToken;
  stopActiveAudioOnly();
  ttsState = { status: "loading", label: opts.speakerLabel || "配音中", ...(opts.playKey ? { key: opts.playKey } : {}) };
  render();

  const customKey = settings.useCustomKey ? await warmAndGetCustomKey() : undefined;
  if (token !== currentToken) return false;
  const conn = resolveTtsConnection(session, settings, customKey);
  if (!conn.baseUrl) {
    ttsState = { status: "idle", label: "", error: "缺少 TTS 接口地址" };
    if (!opts.silent) showToast("请先在「本局设置 → 角色配音」里选择 TTS 平台或填写接口地址");
    render();
    return false;
  }
  if (settings.useCustomKey && !conn.apiKey.trim()) {
    ttsState = { status: "idle", label: "", error: "未保存独立 API Key" };
    if (!opts.silent) showToast("已开启独立密钥模式，请先保存 TTS API Key");
    render();
    return false;
  }

  const voice = opts.voice || settings.voice || "alloy";
  const chunks = splitSpeechChunks(text, 360).slice(0, 5);
  const invokeFn = opts.ttsInvoke ?? synthesizeTtsApi;
  let firstError: string | undefined;
  let okCount = 0;

  const synthChunk = async (chunk: string): Promise<string> => {
    const cacheKey = `${conn.baseUrl}|${conn.model}|${voice}|${conn.speed}|${conn.responseFormat}|${chunk}`;
    const cached = audioUrlCache.get(cacheKey);
    if (cached) return cached;
    const res = await invokeFn({
      baseUrl: conn.baseUrl, apiKey: conn.apiKey, model: conn.model, voice, input: chunk,
      speed: conn.speed, responseFormat: conn.responseFormat,
    });
    const url = base64ToBlobUrl(res.audioBase64, res.mimeType);
    if (typeof window !== "undefined") putAudioCache(cacheKey, url);
    return url;
  };

  // 预取下一段与当前播放重叠，减少段落间停顿
  let pendingSynth: Promise<string> | null = synthChunk(chunks[0]).catch(e => { firstError ??= errorText(e); throw e; });
  try {
    for (let i = 0; i < chunks.length; i++) {
      if (token !== currentToken) return false;
      let url: string;
      try {
        url = await pendingSynth!;
      } catch (e) {
        firstError = errorText(e);
        throw new Error(firstError);
      }
      if (token !== currentToken) return false;
      pendingSynth = i + 1 < chunks.length ? synthChunk(chunks[i + 1]) : null;
      okCount++;
      if (i === 0) ttsState = { status: "playing", label: opts.speakerLabel || "正在朗读", ...(opts.playKey ? { key: opts.playKey } : {}) };
      render();
      const played = await playUrlChunk(url, token);
      if (!played && token === currentToken) throw new Error("音频播放失败，请检查输出设备或音频格式");
    }
    if (token === currentToken) {
      ttsState = { status: "idle", label: "" };
      render();
    }
    return okCount > 0;
  } catch (error) {
    if (token === currentToken) {
      const msg = errorText(error);
      ttsState = { status: "idle", label: "", error: msg };
      if (!opts.silent) showToast(`语音配音失败：${msg}`);
      render();
    }
    return false;
  }
}

async function warmAndGetCustomKey(): Promise<string> {
  if (customKeyCache === undefined) {
    try { customKeyCache = await readSecret(TTS_KEY_ACCOUNT); } catch { customKeyCache = ""; }
  }
  return customKeyCache || "";
}

/** 每轮正文完成后的自动配音（未启用开关则直接忽略，失败静默写面板错误）。 */
export function maybeAutoSpeakMessage(session: ChatSession): void {
  if (!session.tts?.enabled || !session.tts.autoRead) return;
  const lastAssistant = [...session.messages].reverse().find(m => m.role === "assistant" && !m.excludeFromContext && m.content.trim());
  if (!lastAssistant) return;
  void speakSessionMessage(session, lastAssistant.id, { ttsInvoke: undefined }).then(() => {});
}
