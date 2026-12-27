import type { StRegexScript } from "./regex-engine.ts";
import { parseStRegexScript, regexFromString, textRuleStages } from "./regex-engine.ts";

export interface TextRule {
  id: string;
  name: string;
  pattern: string;
  flags: string;
  replacement: string;
  enabled: boolean;
  scope: "assistant" | "user" | "both";
  /** 旧字段：仅作用于提示词（新逻辑优先看 runOnPrompt）。 */
  promptOnly?: boolean;
  /** 是否作用于发给模型的提示词；未设置时回退为 Boolean(promptOnly)。 */
  runOnPrompt?: boolean;
  /** 是否作用于聊天界面显示；未设置时默认 true。 */
  runOnDisplay?: boolean;
  /** 对应 ST markdownOnly（仅作用于显示、不作用于提示词）。 */
  markdownOnly?: boolean;
  /** 导出回 ST 时保留未映射的原始字段。 */
  stOriginal?: Record<string, unknown>;
}

export function runTextRules(items: Array<{ text: string; role: string }>, rules: TextRule[]):
  Promise<Array<{ text: string; error?: string }>> {
  return new Promise(resolve => {
    const worker = new Worker(new URL("./text-rules-worker.ts", import.meta.url), { type: "module" });
    const fallback = (error: string) => resolve(items.map(item => ({ text: item.text, error })));
    const timer = setTimeout(() => { worker.terminate(); fallback("规则运行超时，请简化表达式。"); }, 1000);
    worker.onmessage = event => { clearTimeout(timer); worker.terminate(); resolve(event.data); };
    worker.onerror = () => { clearTimeout(timer); worker.terminate(); fallback("文本规则运行失败。"); };
    worker.postMessage({ items, rules });
  });
}

export function renderTextRules(rules: TextRule[], editId: string | null, sample: string, result: string,
  escape: (s: string) => string): string {
  const rule = rules.find(r => r.id === editId);
  const field = (label: string, key: keyof TextRule, value: string) =>
    `<div class="field"><label>${label}</label><input data-rule-field="${key}" value="${escape(value)}" /></div>`;
  return `<div class="modal-backdrop" data-action="close-rules"><div class="modal character-editor" role="dialog" aria-modal="true" aria-label="文本规则">
    <h2>文本规则</h2><div class="editor-content">
    <p class="hint">按顺序执行正则替换，不会修改存储的消息原文。勾选「作用于提示词」会在发送给模型前过滤上下文与世界书（对应 ST 非 markdownOnly）；勾选「作用于聊天显示」只改变界面显示（对应 ST 非 promptOnly）。支持导入 / 导出 SillyTavern 正则 JSON。</p>
    ${rules.map(r => { const st = textRuleStages(r); return `<div class="memory-entry"><div class="row"><strong>${escape(r.name)}</strong>
      <span class="hint">${st.runOnPrompt ? "提示词 " : ""}${st.runOnDisplay ? "显示" : ""}</span>
      <label class="world-toggle"><input type="checkbox" data-rule-toggle="${escape(r.id)}" ${r.enabled ? "checked" : ""}/> 启用</label>
      <button class="ghost-btn" data-action="edit-rule" data-id="${escape(r.id)}">编辑</button></div>
      <p class="hint">${escape(r.pattern)}</p></div>`; }).join("")}
    <div class="row"><button class="ghost-btn" data-action="new-rule">＋ 添加规则</button>
      <button class="ghost-btn" data-action="export-st-rules">导出 ST 正则 JSON</button>
      <label class="ghost-btn upload-label">导入 ST 正则 JSON<input id="st-regex-import" type="file" accept=".json,application/json" hidden /></label></div>
    ${rule ? (() => { const st = textRuleStages(rule); return `<div class="memory-entry"><strong>编辑规则</strong>
      ${field("名称", "name", rule.name)}${field("正则表达式", "pattern", rule.pattern)}
      ${field("标志（留空则不全局替换，可填 g、i、m、u、s）", "flags", rule.flags)}
      ${field("替换文字（支持 $1 等捕获组）", "replacement", rule.replacement)}
      <div class="field"><label>消息范围</label><select data-rule-field="scope">
      ${([["assistant","角色回复"],["user","用户消息"],["both","全部消息"]] as const).map(([v,l]) =>
        `<option value="${v}" ${rule.scope === v ? "selected" : ""}>${l}</option>`).join("")}</select></div>
      <div class="row field"><label class="world-toggle"><input type="checkbox" data-rule-check="runOnPrompt" ${st.runOnPrompt ? "checked" : ""} /> 作用于模型提示词</label>
      <label class="world-toggle"><input type="checkbox" data-rule-check="runOnDisplay" ${st.runOnDisplay ? "checked" : ""} /> 作用于聊天显示</label></div>
      <div class="field"><label>测试文字</label><textarea data-rule-sample>${escape(sample)}</textarea></div>
      <button class="ghost-btn" data-action="preview-rule">预览替换</button>
      <pre class="rule-result">${escape(result)}</pre>
      <div class="row"><button class="primary-btn" data-action="save-rule">保存规则</button>
      <button class="ghost-btn" data-action="cancel-rule">取消编辑</button>
      <button class="link-btn danger" data-action="delete-rule">删除规则</button></div></div>`; })() : ""}
    </div><div class="modal-actions"><button class="ghost-btn" data-action="close-rules">关闭</button></div>
    </div></div>`;
}

export function fromStRegexToTextRules(value: unknown): TextRule[] {
  const arr = Array.isArray(value) ? value : value && typeof value === "object" && Array.isArray((value as Record<string, unknown>).regex_scripts) ? (value as Record<string, unknown>).regex_scripts as unknown[] : [];
  return arr.flatMap((raw): TextRule[] => {
    const s = parseStRegexScript(raw);
    if (!s) return [];
    const scope = s.placement.includes(1) && s.placement.includes(2) ? "both" : s.placement.includes(1) ? "user" : "assistant";
    const runOnPrompt = !s.markdownOnly;
    const runOnDisplay = !s.promptOnly;
    const compiled = regexFromString(s.findRegex);
    return [{
      id: typeof crypto !== "undefined" && crypto.randomUUID ? `rule-${crypto.randomUUID().slice(0, 8)}` : `rule-${Math.random().toString(36).slice(2, 10)}`,
      name: s.scriptName,
      pattern: compiled?.pattern ?? s.findRegex,
      flags: compiled?.flags ?? "",
      replacement: s.replaceString,
      enabled: !s.disabled,
      scope,
      promptOnly: Boolean(s.promptOnly),
      markdownOnly: Boolean(s.markdownOnly),
      runOnPrompt,
      runOnDisplay,
      stOriginal: s as unknown as Record<string, unknown>,
    }];
  });
}

export function textRulesToStRegex(rules: TextRule[]): StRegexScript[] {
  return rules.map(r => {
    const base = (r.stOriginal && typeof r.stOriginal === "object" ? { ...r.stOriginal } : {}) as Partial<StRegexScript>;
    const stages = textRuleStages(r);
    const basePlacement = Array.isArray(base.placement) ? base.placement : undefined;
    const baseScope = basePlacement
      ? (basePlacement.includes(1) && basePlacement.includes(2) ? "both" : basePlacement.includes(1) ? "user" : "assistant")
      : undefined;
    const placement = basePlacement && baseScope === r.scope
      ? basePlacement
      : r.scope === "both" ? [1, 2] : r.scope === "user" ? [1] : [2];
    const baseParsed = base.findRegex ? regexFromString(String(base.findRegex)) : null;
    const findRegex = baseParsed && baseParsed.pattern === r.pattern && baseParsed.flags === r.flags
      ? String(base.findRegex)
      : `/${r.pattern.replace(/\//g, "\\/")}/${r.flags}`;
    return {
      scriptName: r.name,
      findRegex,
      replaceString: r.replacement,
      trimStrings: Array.isArray(base.trimStrings) ? base.trimStrings : [],
      placement,
      disabled: !r.enabled,
      promptOnly: !stages.runOnDisplay,
      markdownOnly: !stages.runOnPrompt,
      runOnEdit: base.runOnEdit ?? true,
      substituteRegex: base.substituteRegex ?? 0,
      minDepth: base.minDepth ?? null,
      maxDepth: base.maxDepth ?? null,
    };
  });
}
