/** API AI 配图控制器：OpenAI 兼容 Images API + 后台模型画面规划 + 消息内嵌图片（画廊自动聚合）。 */
import type { ChatSession } from "../../atelier-core/src/types.ts";
import {
  buildImagePlannerPrompt, mergeImagePromptWithStyle, normalizeImageGenSettings,
  normalizeImageSize, parseImagePlan,
} from "../../atelier-core/src/media-api.ts";
import { stripMvuBlocks } from "../../atelier-core/src/mvu.ts";
import { stripRedactTags } from "../../atelier-core/src/redaction.ts";
import { generateImageApi, readSecret, saveSecret } from "./bridge.ts";
import type { ImageApiBridgeRequest } from "./bridge.ts";
import type { CompleteRequestFn } from "./background-llm.ts";
import { completeWithModel } from "./background-llm.ts";
import { state, scheduleSave } from "./app-state.ts";
import { providerKey } from "./app-domain.ts";
import { render, showToast } from "./app-render.ts";
import { newId, nowIso } from "./state.ts";

export type ImageInvokeFn = (request: ImageApiBridgeRequest) => Promise<{ images: Array<{ dataBase64: string; mimeType: string; revisedPrompt?: string }> }>;

const IMAGE_KEY_ACCOUNT = "media:image-key";
let imageCustomKeyCache: string | undefined;
let imageKeyWarmed = false;

const imageBusy = new Set<string>();
const imageErrors = new Map<string, string>();
const lightboxBySession = new Map<string, { messageId: string; imageIndex: number }>();

export function isImageBusy(sessionId: string): boolean {
  return imageBusy.has(sessionId);
}

export function getImageError(sessionId: string): string | undefined {
  return imageErrors.get(sessionId);
}

export function getLightbox(sessionId: string) {
  return lightboxBySession.get(sessionId);
}

export function openLightbox(sessionId: string, messageId: string, imageIndex: number): void {
  lightboxBySession.clear();
  lightboxBySession.set(sessionId, { messageId, imageIndex });
  render();
}

export function closeLightbox(): void {
  let had = false;
  for (const k of lightboxBySession.keys()) { lightboxBySession.delete(k); had = true; }
  if (had) render();
}

export function hasSavedImageCustomKey(): boolean {
  return Boolean(imageCustomKeyCache?.trim());
}

export async function warmImageKeyFlag(): Promise<void> {
  if (imageKeyWarmed) return;
  imageKeyWarmed = true;
  try { imageCustomKeyCache = await readSecret(IMAGE_KEY_ACCOUNT); } catch { /* ignore */ }
}

export async function saveImageCustomKey(key: string): Promise<boolean> {
  try {
    await saveSecret(IMAGE_KEY_ACCOUNT, key.trim());
    imageCustomKeyCache = key.trim();
    imageKeyWarmed = true;
    showToast(key.trim() ? "配图 API Key 已存入系统钥匙串" : "已清除配图独立 API Key");
    render();
    return true;
  } catch (error) {
    showToast(`保存钥匙串失败：${error instanceof Error ? error.message : String(error)}`);
    return false;
  }
}

export function ensureSessionImageGen(session: ChatSession) {
  session.imageGen = normalizeImageGenSettings(session.imageGen);
  return session.imageGen;
}

export function resolveImageConnection(session: ChatSession) {
  const settings = ensureSessionImageGen(session);
  const providerId = settings.providerId || state.settings.activeProviderId || state.providers[0]?.id || "";
  const provider = state.providers.find(p => p.id === providerId) ?? state.providers[0];
  const baseUrl = (settings.baseUrl?.trim() || provider?.baseUrl || "").trim();
  const apiKey = settings.useCustomKey ? (imageCustomKeyCache ?? "") : providerKey(provider?.id || providerId);
  return { settings, providerId, baseUrl, apiKey, model: settings.model.trim() || "dall-e-3" };
}

function findLiveSession(sessionId: string): ChatSession | undefined {
  return Object.values(state.sessions ?? {}).find(s => s.id === sessionId);
}

function errorText(err: unknown): string {
  if (err instanceof Error) return err.message;
  if (typeof err === "string") return err;
  try { return JSON.stringify(err); } catch { return String(err); }
}

export interface GenerateStoryImageOpts {
  customPrompt?: string;
  reusePrompt?: string;
  anchorMessageId?: string;
  replaceInMessageId?: string;
  auto?: boolean;
  request?: CompleteRequestFn;
  imageInvoke?: ImageInvokeFn;
}

/** 生成剧情配图并插入为 excludeFromContext 的图片消息（不影响模型上下文与分支锚点）。 */
export async function generateImageForSession(
  session: ChatSession,
  opts: GenerateStoryImageOpts = {},
): Promise<boolean> {
  if (imageBusy.has(session.id)) {
    if (!opts.auto) showToast("当前会话已有配图正在生成，请稍候…");
    return false;
  }
  imageBusy.add(session.id);
  imageErrors.delete(session.id);
  render();

  const settings = ensureSessionImageGen(session);
  const targetAnchorId = opts.replaceInMessageId ?? opts.anchorMessageId
    ?? [...session.messages].reverse().find(m => m.role === "assistant" && !m.excludeFromContext && m.content.trim())?.id;
  const anchorMsg = targetAnchorId ? session.messages.find(m => m.id === targetAnchorId) : undefined;
  const anchorContent = anchorMsg?.content;

  try {
    const customKey = settings.useCustomKey ? (await warmAndGetImageKey(), imageCustomKeyCache ?? "") : undefined;
    const conn = resolveImageConnection(session);
    const effectiveKey = settings.useCustomKey ? (customKey ?? "") : conn.apiKey;
    if (!conn.baseUrl) throw new Error("请先在「画廊」或设置里选择生图平台或填写接口地址");
    if (settings.useCustomKey && !effectiveKey.trim()) throw new Error("已开启独立配图密钥模式，请先保存生图 API Key");

    const fallbackScene = stripRedactTags(stripMvuBlocks(anchorMsg?.content || session.messages.filter(m => m.role === "assistant").at(-1)?.content || session.compass?.routes[0]?.title || "雨夜古城街角")) .slice(0, 1500);
    const characterName = state.characters.find(c => c.id === session.characterId)?.name || "角色";
    let plan: { prompt: string; negative?: string; caption?: string };
    if (opts.reusePrompt?.trim()) {
      plan = { prompt: opts.reusePrompt.trim(), caption: anchorMsg?.imageMeta?.caption || "剧情配图" };
    } else if (opts.customPrompt?.trim()) {
      plan = { prompt: opts.customPrompt.trim(), ...(opts.customPrompt ? { caption: opts.customPrompt.trim().slice(0, 16) } : {}) };
    } else {
      const request = opts.request ?? completeWithModel;
      try {
        const planRaw = await request({
          providerId: session.play?.backgroundModelId?.includes("::") ? session.play.backgroundModelId.split("::")[0] : state.settings.activeProviderId,
          model: session.play?.backgroundModelId?.trim()
            ? (session.play.backgroundModelId.includes("::") ? session.play.backgroundModelId.split("::").slice(1).join("::") : session.play.backgroundModelId.trim())
            : state.settings.activeModel,
          messages: buildImagePlannerPrompt({
            characterName, userName: session.personaName || "用户", sceneText: fallbackScene, stylePrompt: settings.stylePrompt, customInstruction: opts.customPrompt,
          }),
          temperature: 0.6, maxTokens: 900, timeoutMs: 45_000,
        });
        plan = parseImagePlan(planRaw, fallbackScene);
      } catch {
        // 画面规划模型失败不阻塞生图：本地回退提示词
        plan = parseImagePlan("", fallbackScene);
      }
    }
    const merged = mergeImagePromptWithStyle(plan, settings);
    const size = normalizeImageSize(settings.size);
    const imageInvoke = opts.imageInvoke ?? generateImageApi;
    const result = await imageInvoke({
      baseUrl: conn.baseUrl, apiKey: effectiveKey, model: conn.model, prompt: merged.prompt,
      size, ...(settings.quality ? { quality: settings.quality } : {}),
    });
    const first = result.images[0];
    if (!first?.dataBase64) throw new Error("生图接口未返回可用图片");
    const dataUrl = `data:${first.mimeType || "image/png"};base64,${first.dataBase64}`;

    // 提交资格检查：会话仍在、锚点消息未被回滚/改写
    const live = findLiveSession(session.id);
    if (!live) return false;
    const liveAnchor = targetAnchorId ? live.messages.find(m => m.id === targetAnchorId) : undefined;
    if (targetAnchorId && (!liveAnchor || liveAnchor.content !== anchorContent)) {
      if (!opts.auto) showToast("生成期间原剧情已变更，这张配图已丢弃");
      return false;
    }
    const meta = {
      prompt: merged.prompt, model: conn.model, size,
      ...(merged.negative ? { negativePrompt: merged.negative } : {}),
      caption: plan.caption || (opts.customPrompt ? opts.customPrompt.trim().slice(0, 20) : "剧情配图"),
    };
    if (opts.replaceInMessageId) {
      if (!liveAnchor) return false;
      liveAnchor.images = [dataUrl];
      liveAnchor.imageMeta = meta;
    } else {
      live.messages.push({
        id: newId("msg"), role: "assistant", excludeFromContext: true,
        content: `🎨 ${meta.caption}`, images: [dataUrl], imageMeta: meta, createdAt: nowIso(),
      });
    }
    live.updatedAt = nowIso();
    scheduleSave();
    return true;
  } catch (error) {
    const msg = errorText(error);
    imageErrors.set(session.id, msg);
    if (!opts.auto) showToast(`配图生成失败：${msg}`);
    return false;
  } finally {
    imageBusy.delete(session.id);
    render();
  }
}

async function warmAndGetImageKey(): Promise<void> {
  if (imageCustomKeyCache === undefined) {
    try { imageCustomKeyCache = await readSecret(IMAGE_KEY_ACCOUNT); } catch { imageCustomKeyCache = ""; }
  }
}

/** 正文完成后的自动配图：按锚点消息检查，不阻塞主流程。 */
export function maybeAutoIllustrateMessage(session: ChatSession, messageId?: string): void {
  if (!session.imageGen?.autoIllustrate) return;
  void generateImageForSession(session, { auto: true, ...(messageId ? { anchorMessageId: messageId } : {}) });
}

export interface GalleryImageItem {
  messageId: string;
  imageIndex: number;
  url: string;
  prompt: string;
  caption: string;
  model?: string;
  size?: string;
  createdAt: string;
}

/** 直接从当前会话消息聚合画廊图片（天然跟随分支/回滚，不维护第二份易脏索引）。 */
export function collectGalleryImages(session: ChatSession): GalleryImageItem[] {
  const out: GalleryImageItem[] = [];
  for (const msg of session.messages) {
    if (!msg.images?.length) continue;
    msg.images.forEach((url, idx) => {
      out.push({
        messageId: msg.id, imageIndex: idx, url,
        prompt: msg.imageMeta?.prompt || msg.imageMeta?.caption || msg.content || "",
        caption: msg.imageMeta?.caption || msg.content.replace(/^🎨\s*/, "") || "剧情配图",
        ...(msg.imageMeta?.model ? { model: msg.imageMeta.model } : {}),
        ...(msg.imageMeta?.size ? { size: msg.imageMeta.size } : {}),
        createdAt: msg.createdAt,
      });
    });
  }
  return out.reverse();
}
