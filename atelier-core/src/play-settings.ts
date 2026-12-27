/** 本局设置与前后台模型路由（纯函数，与 UI/网络解耦）。 */
import type { Preset, SessionPlaySettings } from "./types.ts";

export const PLAIN_STORY_SYSTEM_PROMPT =
  "你是小说续写引擎，只输出小说正文，不解释、不点评或总结。承接上一段与当前现场，叙述并扮演场景中的角色；每个动作与对白只演一次，每轮推动有意义的剧情。";

export const REDACTION_PROMPT_BLOCK = `<redaction_rules>
正文中出现档案、简报、机密记录、系统通告、角色转述的保密信息时，把不宜直接公开的词或短语（如姓名、地点、编号、日期或代号）用 <redact kind="bar">原文</redact> 或 <redact kind="glitch">原文</redact> 包裹。只包裹具体词语（通常 2–12 字），不要包裹整句话，也不要解释该标记。玩家在屏幕上可点击查看被涂黑的词。
</redaction_rules>`;

export const MVU_FOREGROUND_PROMPT_BLOCK = `<mvu_runtime>
本会话的数值与状态变量由独立的后台结算器负责更新。你只负责小说叙事正文，绝对不要在回复中输出 <UpdateVariable>、<JSONPatch>、<initvar>、状态栏代码块或变量 JSON。
</mvu_runtime>`;

export interface ModelRouteProvider {
  id: string;
  models: string[];
}

export function normalizeSessionPlay(raw: unknown): SessionPlaySettings {
  const obj = (raw && typeof raw === "object" ? raw : {}) as Partial<SessionPlaySettings>;
  const out: SessionPlaySettings = {};
  if (typeof obj.foregroundModelId === "string" && obj.foregroundModelId.trim()) out.foregroundModelId = obj.foregroundModelId.trim();
  if (typeof obj.backgroundModelId === "string" && obj.backgroundModelId.trim()) out.backgroundModelId = obj.backgroundModelId.trim();
  if (obj.presetMode === "none" || obj.presetMode === "inherit") out.presetMode = obj.presetMode;
  if (obj.candidateCount === "few" || obj.candidateCount === "medium" || obj.candidateCount === "many") out.candidateCount = obj.candidateCount;
  if (typeof obj.autoCandidates === "boolean") out.autoCandidates = obj.autoCandidates;
  if (obj.candidateAction === "fill" || obj.candidateAction === "send") out.candidateAction = obj.candidateAction;
  if (typeof obj.redactionPrompt === "boolean") out.redactionPrompt = obj.redactionPrompt;
  if (obj.redactKind === "bar" || obj.redactKind === "glitch") out.redactKind = obj.redactKind;
  if (typeof obj.mvuEnabled === "boolean") out.mvuEnabled = obj.mvuEnabled;
  if (typeof obj.mvuAutoSettle === "boolean") out.mvuAutoSettle = obj.mvuAutoSettle;
  if (typeof obj.mvuRules === "string" && obj.mvuRules.trim()) out.mvuRules = obj.mvuRules.slice(0, 4000);
  return out;
}

export function encodeModelRouteToken(providerId: string, model: string): string {
  return `${providerId}::${model}`;
}

/** 把 `${providerId}::${model}` 或裸模型名解析成实际平台与模型。 */
export function resolveModelToken(
  token: string | undefined,
  providers: ModelRouteProvider[],
  fallback: { providerId?: string; model: string },
): { providerId: string; model: string; explicit: boolean } {
  const raw = token?.trim();
  if (raw) {
    const sep = raw.indexOf("::");
    if (sep > 0) {
      const pid = raw.slice(0, sep);
      const model = raw.slice(sep + 2).trim();
      if (model) {
        const owner = providers.some(p => p.id === pid) ? pid : (fallback.providerId ?? providers[0]?.id ?? "");
        return { providerId: owner, model, explicit: true };
      }
    }
    const owner = providers.find(p => p.models.includes(raw)) ?? providers.find(p => p.id === fallback.providerId);
    return { providerId: owner?.id ?? fallback.providerId ?? providers[0]?.id ?? "", model: raw, explicit: true };
  }
  return { providerId: fallback.providerId ?? providers[0]?.id ?? "", model: fallback.model, explicit: false };
}

export function resolveForegroundRoute(
  providers: ModelRouteProvider[],
  session: { play?: SessionPlaySettings },
  global: { activeProviderId?: string; activeModel: string },
): { providerId: string; model: string } {
  const resolved = resolveModelToken(session.play?.foregroundModelId, providers, {
    providerId: global.activeProviderId, model: global.activeModel,
  });
  return { providerId: resolved.providerId, model: resolved.model };
}

export function resolveBackgroundRoute(
  providers: ModelRouteProvider[],
  session: { play?: SessionPlaySettings },
  global: { activeProviderId?: string; activeModel: string },
): { providerId: string; model: string } {
  const fg = resolveForegroundRoute(providers, session, global);
  return resolveModelToken(session.play?.backgroundModelId, providers, { providerId: fg.providerId, model: fg.model });
}

/** 应用本局“不使用酒馆预设”覆盖：去掉 ST prompt_order 条目与预设主提示，保留角色卡与世界书。 */
export function applySessionPresetMode<T extends Preset>(preset: T, play?: SessionPlaySettings): T {
  if (play?.presetMode !== "none") return preset;
  const next = structuredClone(preset) as T & { promptOrder?: unknown; items?: unknown };
  next.systemPrompt = PLAIN_STORY_SYSTEM_PROMPT;
  delete next.items;
  delete next.promptOrder;
  if (next.sourceSettings && typeof next.sourceSettings === "object") {
    const source = { ...next.sourceSettings };
    delete source.extensions;
    delete source.regex_scripts;
    next.sourceSettings = source;
  }
  return next;
}

export function buildPlayPromptExtras(play?: SessionPlaySettings, mvuActive = false): string[] {
  const blocks: string[] = [];
  if (play?.redactionPrompt) blocks.push(REDACTION_PROMPT_BLOCK);
  if (mvuActive) blocks.push(MVU_FOREGROUND_PROMPT_BLOCK);
  return blocks;
}
