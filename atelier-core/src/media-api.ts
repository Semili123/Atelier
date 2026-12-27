/** API TTS 与 API 剧情配图：文本清洗、分段、音色路由、提示词规划解析与画廊聚合（纯函数）。 */
import type { ChatSession, ImageGenSettings, TtsSessionSettings } from "./types.ts";

export function defaultTtsSettings(): TtsSessionSettings {
  return { enabled: false, autoRead: false, model: "tts-1", voice: "alloy", speed: 1, responseFormat: "mp3", characterVoices: {} };
}

export function normalizeTtsSettings(raw?: Partial<TtsSessionSettings> | null): TtsSessionSettings {
  const base = defaultTtsSettings();
  if (!raw) return base;
  const fmt = ["mp3", "opus", "wav", "flac", "aac"].includes(String(raw.responseFormat)) ? raw.responseFormat! : "mp3";
  return {
    enabled: Boolean(raw.enabled),
    autoRead: Boolean(raw.autoRead),
    ...(raw.providerId ? { providerId: String(raw.providerId) } : {}),
    ...(raw.baseUrl ? { baseUrl: String(raw.baseUrl) } : {}),
    model: String(raw.model || base.model).trim().slice(0, 120) || base.model,
    voice: String(raw.voice || base.voice).trim().slice(0, 120) || base.voice,
    speed: Math.min(4, Math.max(0.25, Number(raw.speed) || 1)),
    responseFormat: fmt,
    characterVoices: raw.characterVoices && typeof raw.characterVoices === "object" ? Object.fromEntries(Object.entries(raw.characterVoices).map(([k, v]) => [k.slice(0, 60), String(v).slice(0, 120)])) : {},
    ...(raw.useCustomKey ? { useCustomKey: true } : {}),
  };
}

export function defaultImageGenSettings(): ImageGenSettings {
  return { enabled: false, autoIllustrate: false, model: "dall-e-3", size: "1024x1024", stylePrompt: "", negativePrompt: "", useCustomKey: false };
}

export function normalizeImageGenSettings(raw?: Partial<ImageGenSettings> | null): ImageGenSettings {
  const base = defaultImageGenSettings();
  if (!raw) return base;
  const size = normalizeImageSize(raw.size);
  return {
    enabled: Boolean(raw.enabled),
    autoIllustrate: Boolean(raw.autoIllustrate),
    ...(raw.providerId ? { providerId: String(raw.providerId) } : {}),
    ...(raw.baseUrl ? { baseUrl: String(raw.baseUrl) } : {}),
    model: String(raw.model || base.model).trim().slice(0, 120) || base.model,
    size,
    ...(raw.quality ? { quality: String(raw.quality).trim().slice(0, 30) } : {}),
    stylePrompt: String(raw.stylePrompt ?? "").slice(0, 600),
    negativePrompt: String(raw.negativePrompt ?? "").slice(0, 600),
    ...(raw.useCustomKey ? { useCustomKey: true } : {}),
  };
}

/** 清洗成适合朗读的文本：去掉机器块、代码块、涂黑标记（保留词本身）、Markdown 符号。 */
export function extractSpeakableText(raw: string, maxChars = 1800): string {
  const text = raw
    .replace(/<think>[\s\S]*?(?:<\/think>|$)/gi, "")
    .replace(/<UpdateVariable>[\s\S]*?(?:<\/UpdateVariable>|$)/gi, "")
    .replace(/<JSONPatch>[\s\S]*?(?:<\/JSONPatch>|$)/gi, "")
    .replace(/<initvar>[\s\S]*?(?:<\/initvar>|$)/gi, "")
    .replace(/<options>[\s\S]*?(?:<\/options>|$)/gi, "")
    .replace(/```[\s\S]*?(?:```|$)/g, " ")
    .replace(/\[\[(?:涂黑|redact):([^\]]*)\]\]/gi, "$1")
    .replace(/\[\/?redact\]/gi, "")
    .replace(/<redact[^>]*>([\s\S]*?)<\/redact>/gi, "$1")
    .replace(/<redact[^>]*>/gi, "")
    .replace(/<[^>]+>/g, " ")
    .replace(/[*_~#>`]+/g, "")
    .replace(/\s+/g, " ")
    .trim();
  if (text.length <= maxChars) return text;
  const cut = text.slice(0, maxChars);
  const lastStop = Math.max(cut.lastIndexOf("。"), cut.lastIndexOf("！"), cut.lastIndexOf("？"));
  return lastStop > maxChars * 0.5 ? cut.slice(0, lastStop + 1) : cut;
}

/** 按标点切成多段以避开单次 TTS 接口输入长度限制。 */
export function splitSpeechChunks(text: string, maxChars = 380): string[] {
  const clean = text.replace(/\s+/g, " ").trim();
  if (!clean) return [];
  const sentences = clean.match(/[^。！？.!?\n]+[。！？.!?]?/g) ?? [clean];
  const out: string[] = [];
  let buf = "";
  for (const s of sentences) {
    if (buf && buf.length + s.length > maxChars) { out.push(buf); buf = ""; }
    if (s.length > maxChars) {
      for (let i = 0; i < s.length; i += maxChars) out.push(s.slice(i, i + maxChars));
    } else {
      buf += s;
    }
  }
  if (buf) out.push(buf);
  return out.filter(Boolean);
}

/** 多角色音色路由：发言者名 -> characterVoices 映射 -> 默认音色。 */
export function resolveTtsVoice(settings: TtsSessionSettings, speakerName?: string): string {
  const map = settings.characterVoices || {};
  if (speakerName?.trim()) {
    const sp = speakerName.trim().toLowerCase();
    for (const [k, v] of Object.entries(map)) {
      if (k.trim() && v.trim() && (k.trim().toLowerCase() === sp || sp.includes(k.trim().toLowerCase()) || k.trim().toLowerCase().includes(sp))) return v.trim();
    }
  }
  return settings.voice.trim() || "alloy";
}

export function normalizeImageSize(size?: string): string {
  const s = (size || "").trim().toLowerCase();
  return /^\d{3,4}x\d{3,4}$/.test(s) ? s : "1024x1024";
}

/** 后台模型规划画面提示词：输出 {prompt, negative?, caption?}。 */
export function buildImagePlannerPrompt(input: {
  characterName: string;
  userName: string;
  sceneText: string;
  stylePrompt?: string;
  customInstruction?: string;
}): Array<{ role: "system" | "user"; content: string }> {
  return [
    {
      role: "system",
      content: [
        "你是剧情配图的画面导演。把给定的一段小说正文提炼成可直接用于文生图模型的视觉提示词。",
        "要求：聚焦此刻最关键的画面瞬间，写清人物外貌/服装（沿用上下文）、动作、表情、场景环境、光线、镜头构图与画风；剔除抽象心理描写和对话引号；不要在画面里写字幕或水印。",
        "只输出 JSON：{\"prompt\":\"详细英文画面提示词（80-200词）\",\"negative\":\"可选英文反向词，如 low quality, blurry, extra fingers\",\"caption\":\"10字以内中文图注\"}。不要输出解释。",
      ].join("\n"),
    },
    {
      role: "user",
      content: [
        `角色：${input.characterName}，玩家：${input.userName}`,
        input.stylePrompt?.trim() ? `画风要求：${input.stylePrompt.trim()}` : "",
        input.customInstruction?.trim() ? `玩家指定画面重点：${input.customInstruction.trim()}` : "",
        "正文段落：",
        input.sceneText.slice(0, 4000),
      ].filter(Boolean).join("\n"),
    },
  ];
}

export function parseImagePlan(raw: string, fallbackScene: string): { prompt: string; negative?: string; caption?: string } {
  const cleaned = raw.replace(/<think>[\s\S]*?<\/think>/gi, "").replace(/```(?:json)?/gi, "");
  const start = cleaned.indexOf("{");
  const end = cleaned.lastIndexOf("}");
  if (start >= 0 && end > start) {
    try {
      const obj = JSON.parse(cleaned.slice(start, end + 1)) as Record<string, unknown>;
      const p = typeof obj.prompt === "string" ? obj.prompt.trim().slice(0, 2000) : "";
      if (p.length >= 8) {
        return {
          prompt: p,
          ...(typeof obj.negative === "string" && obj.negative.trim() ? { negative: obj.negative.trim().slice(0, 500) } : {}),
          ...(typeof obj.caption === "string" && obj.caption.trim() ? { caption: obj.caption.trim().slice(0, 40) } : {}),
        };
      }
    } catch { /* 回退本地提取 */ }
  }
  // 本地回退：取最近正文前 600 字清洗标签后作提示词，保证配图依然可生成
  const cleanedScene = fallbackScene.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim().slice(0, 600);
  return { prompt: cleanedScene || "atmospheric cinematic scene, dramatic lighting, detailed illustration" };
}

export function mergeImagePromptWithStyle(plan: { prompt: string; negative?: string }, settings: Pick<ImageGenSettings, "stylePrompt" | "negativePrompt">): { prompt: string; negative?: string } {
  const prompt = [settings.stylePrompt?.trim(), plan.prompt.trim()].filter(Boolean).join(", ").slice(0, 3000);
  const negative = [settings.negativePrompt?.trim(), plan.negative?.trim()].filter(Boolean).join(", ").slice(0, 800);
  return { prompt, ...(negative ? { negative } : {}) };
}

export interface GalleryImageItem {
  messageId: string;
  imageIndex: number;
  src: string;
  prompt: string;
  model: string;
  size?: string;
  caption: string;
  createdAt: string;
}

/** 画廊直接由当前分支消息聚合，自动与回滚/分支切换保持一致（最新在前）。 */
export function collectGalleryImages(session: ChatSession): GalleryImageItem[] {
  const out: GalleryImageItem[] = [];
  for (const m of session.messages) {
    if (!m.images?.length) continue;
    m.images.forEach((src, idx) => {
      if (typeof src !== "string" || (!src.startsWith("data:image/") && !src.startsWith("media://") && !src.startsWith("https://") && !src.startsWith("http://"))) return;
      out.unshift({
        messageId: m.id, imageIndex: idx, src,
        prompt: m.imageMeta?.prompt || "",
        model: m.imageMeta?.model || "",
        ...(m.imageMeta?.size ? { size: m.imageMeta.size } : {}),
        caption: m.imageMeta?.caption || m.content.replace(/^🎨\s*/, "").slice(0, 60) || "剧情配图",
        createdAt: m.createdAt,
      });
    });
  }
  return out;
}
