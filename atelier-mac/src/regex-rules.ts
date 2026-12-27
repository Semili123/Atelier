import type { StRegexScript } from "./regex-engine.ts";
import { fromLegacyTextRule, readStRegexScripts, textRuleStages } from "./regex-engine.ts";
import type { TextRule } from "./text-rules.ts";

export interface ScopedRegexSource {
  cardExtensions?: Record<string, unknown>;
  presetExtensions?: Record<string, unknown>;
}

/** 按 ST SCRIPT_TYPES 顺序（GLOBAL → SCOPED 角色 → PRESET 预设）收集脚本。 */
export function collectScopedScripts(source: ScopedRegexSource): StRegexScript[] {
  return [
    ...readStRegexScripts(source.cardExtensions?.regex_scripts),
    ...readStRegexScripts(source.presetExtensions?.regex_scripts ?? source.presetExtensions?.regexScripts),
  ];
}

/** 提示词端脚本：全局启用且作用于提示词的规则 + 角色/预设正则。 */
export function promptScripts(globalRules: TextRule[], source: ScopedRegexSource): StRegexScript[] {
  const legacy = globalRules.filter(r => r.enabled && textRuleStages(r).runOnPrompt).map(rule => fromLegacyTextRule(rule));
  return [...legacy, ...collectScopedScripts(source)];
}

/** 显示端脚本：全局启用且作用于显示的规则 + 角色/预设正则。 */
export function displayScripts(globalRules: TextRule[], source: ScopedRegexSource): StRegexScript[] {
  const legacy = globalRules.filter(r => r.enabled && textRuleStages(r).runOnDisplay).map(rule => fromLegacyTextRule(rule));
  return [...legacy, ...collectScopedScripts(source)];
}

export interface RegexWorkerItem { text: string; placement: number; depth: number }

export function runStRegexRules(
  scripts: StRegexScript[],
  items: RegexWorkerItem[],
  options: { isPrompt: boolean; characterName?: string; userName?: string },
): Promise<string[]> {
  if (!scripts.length || !items.length) return Promise.resolve(items.map(i => i.text));
  return new Promise(resolve => {
    const worker = new Worker(new URL("./text-rules-worker.ts", import.meta.url), { type: "module" });
    const timer = setTimeout(() => { worker.terminate(); resolve(items.map(i => i.text)); }, 1500);
    worker.onmessage = event => { clearTimeout(timer); worker.terminate(); resolve(event.data as string[]); };
    worker.onerror = () => { clearTimeout(timer); worker.terminate(); resolve(items.map(i => i.text)); };
    worker.postMessage({ mode: "st", scripts, items, options });
  });
}

import { applyRegexChain } from "./regex-engine.ts";
import { expandMacros } from "../../atelier-core/src/macros.ts";
import type { ChatMessage } from "../../atelier-core/src/types.ts";

/** 统一计算一条消息在界面上的显示文本：先应用显示正则（全局+角色+预设），再做宏展开。 */
export function computeDisplayText(
  message: Pick<ChatMessage, "id" | "role" | "content" | "contextContent">,
  allMessages: ChatMessage[],
  context: { cardExtensions?: Record<string, unknown>; presetExtensions?: Record<string, unknown>; globalRules: TextRule[]; characterName: string; userName: string; sillyRules?: TextRule[] },
): string {
  const raw = message.contextContent ?? message.content;
  const scripts = displayScripts([...context.globalRules, ...(context.sillyRules ?? [])], context);
  const index = allMessages.findIndex(m => m.id === message.id);
  const depth = index >= 0 ? allMessages.length - 1 - index : 0;
  const placement = message.role === "user" ? 1 : 2;
  const afterRegex = applyRegexChain(scripts, raw, {
    placement, isPrompt: false, isMarkdown: true, depth,
    expandMacro: s => expandMacros(s, {
      character: { name: context.characterName, description: "", personality: "", scenario: "", firstMessage: "", exampleDialogues: [] },
      userName: context.userName,
    }).text,
  }).text;
  return expandMacros(afterRegex, {
    character: { name: context.characterName, description: "", personality: "", scenario: "", firstMessage: "", exampleDialogues: [] },
    userName: context.userName,
  }).text;
}
