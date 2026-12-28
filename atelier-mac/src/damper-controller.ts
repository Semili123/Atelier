/** 叙事阻尼器预审控制器：生成前调用后台模型，超时或失败默认放行，绝不锁死主对话。 */
import type { ChatSession } from "../../atelier-core/src/types.ts";
import {
  buildDamperPrompt, evaluateDamperVerdict, normalizeDamperMode, parseDamperOutput,
  type DamperOutcome,
} from "../../atelier-core/src/damper.ts";
import { currentGuideItem } from "../../atelier-core/src/director.ts";
import { stripMvuBlocks } from "../../atelier-core/src/mvu.ts";
import { stripRedactTags } from "../../atelier-core/src/redaction.ts";
import { resolveBackgroundRoute } from "../../atelier-core/src/play-settings.ts";
import { completeWithModel, type CompleteRequestFn } from "./background-llm.ts";
import { state } from "./app-state.ts";

export async function runDamperPreflight(
  session: ChatSession,
  userInput: string,
  opts: { request?: CompleteRequestFn } = {},
): Promise<DamperOutcome> {
  const mode = normalizeDamperMode(session.play?.damperMode);
  const timeoutMs = Math.max(5000, Math.min(60_000, session.play?.damperTimeoutMs ?? 20_000));
  const request = opts.request ?? completeWithModel;
  const route = resolveBackgroundRoute(state.providers, session, {
    activeProviderId: state.settings.activeProviderId,
    activeModel: state.settings.activeModel,
  });
  if (!route.providerId || !route.model.trim()) {
    return { action: "pass", summary: "阻尼放行（未配置后台模型）", verdict: { verdict: "pass", severity: 0, conflicts: [], guidance: "" } };
  }
  const card = state.characters.find(c => c.id === session.characterId) ?? state.characters[0];
  const recentStory = session.messages
    .filter(m => !m.excludeFromContext && !m.isSystem && m.content.trim())
    .slice(-4)
    .map(m => ({ role: m.role, content: stripRedactTags(stripMvuBlocks(m.contextContent ?? m.content)).slice(0, 800) }));
  const guide = session.director ? currentGuideItem(session.director)?.text : undefined;
  try {
    const raw = await request({
      providerId: route.providerId,
      model: route.model,
      messages: buildDamperPrompt({
        mode,
        userInput,
        characterName: card?.name ?? "角色",
        userName: session.personaName || "用户",
        cardDescription: card?.description,
        cardPersonality: card?.personality,
        recentStory,
        ...(session.mvu ? { mvuSummary: JSON.stringify(session.mvu.statData).slice(0, 1200) } : {}),
        ...(guide ? { activeGuide: guide } : {}),
      }),
      temperature: 0.1,
      maxTokens: 420,
      timeoutMs,
    });
    return evaluateDamperVerdict(parseDamperOutput(raw), mode);
  } catch {
    return {
      action: "pass",
      summary: "阻尼放行（预审超时或解析失败）",
      verdict: { verdict: "pass", severity: 0, conflicts: [], guidance: "" },
    };
  }
}
