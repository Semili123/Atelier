import { exportSillyPreset, legacyPresetItems, parseSillyPreset } from "../../atelier-core/src/prompt-presets.ts";
import { tokenizerLabel } from "../../atelier-core/src/tokenizer.ts";
import type { AssembledPrompt, ChatSession, Preset, PromptItem, Role } from "../../atelier-core/src/types.ts";
import type { RequestDiagnostic } from "./bridge.ts";

export interface PromptPresetEditor {
  presetId: string;
  items: PromptItem[];
  error?: string;
  selectedId?: string;
}

export function startPresetEditor(preset: Preset): PromptPresetEditor {
  return { presetId: preset.id, items: structuredClone(preset.items ?? legacyPresetItems(preset)).sort((a, b) => a.order - b.order) };
}

export function syncPresetSystemPrompt(editor: PromptPresetEditor, preset: Preset): void {
  const item = editor.items.find(item => item.identifier === "main" || item.id === "main");
  if (item) preset.systemPrompt = item.content;
}

export function movePromptItem(editor: PromptPresetEditor, id: string, delta: number): void {
  const index = editor.items.findIndex(item => item.id === id);
  const next = index + delta;
  if (index < 0 || next < 0 || next >= editor.items.length) return;
  [editor.items[index], editor.items[next]] = [editor.items[next], editor.items[index]];
}

export function importPresetData(value: unknown, filename: string, id: string): { preset: Preset; warnings: string[] } {
  const parsed = parseSillyPreset(value, filename.replace(/\.json$/i, ""));
  return { preset: { id, name: parsed.name, systemPrompt: parsed.items.find(i => i.identifier === "main")?.content ?? "",
    worldInfo: [], contextBudgetRatio: .25, usePresetSampling: true, items: parsed.items, promptOrder: parsed.promptOrder, sourceSettings: parsed.sourceSettings,
    temperature: typeof parsed.sourceSettings.temperature === "number" ? parsed.sourceSettings.temperature : undefined,
    topP: typeof parsed.sourceSettings.top_p === "number" ? parsed.sourceSettings.top_p : undefined,
    maxContextTokens: typeof parsed.sourceSettings.openai_max_context === "number" ? parsed.sourceSettings.openai_max_context : undefined,
    maxTokens: typeof parsed.sourceSettings.openai_max_tokens === "number" ? parsed.sourceSettings.openai_max_tokens : undefined,
  }, warnings: parsed.warnings };
}

export { exportSillyPreset };

export interface WireDiagnostic {
  requestId: string;
  sessionId?: string;
  at: string;
  protocol: string;
  model: string;
  presetName: string;
  tokenizer: string;
  promptTokens: number;
  budgetTokens: number;
  droppedHistoryCount: number;
  macros: number;
  layers: Array<{ name: string; tokens: number }>;
  trace: string[];
  status: "ready" | "streaming" | "done" | "aborted" | "error";
  startedAt?: number;
  durationMs?: number;
  httpStatus?: number;
  requestBody?: unknown;
  upstreamUsage?: { prompt_tokens?: number; completion_tokens?: number; total_tokens?: number };
  error?: string;
  /** 最近一次实际发送给模型的最终消息快照（只保存在内存，供只读预览）。 */
  messages?: Array<{ role: string; content: string }>;
  warnings?: string[];
}

export function makeRequestDiagnostic(requestId: string, assembled: AssembledPrompt, preset: Preset, model: string,
  protocol: string, session: ChatSession): WireDiagnostic {
  return { requestId, sessionId: session.id, at: new Date().toISOString(), protocol, model, presetName: preset.name,
    tokenizer: assembled.tokenizer ?? tokenizerLabel(model), promptTokens: assembled.totalTokens, budgetTokens: assembled.budgetTokens,
    droppedHistoryCount: assembled.droppedHistoryCount, macros: assembled.diagnostics?.length ?? 0,
    layers: assembled.layers.map(layer => ({ name: layer.name, tokens: layer.tokens })),
    trace: [...(assembled.trace?.map(t => t.message) ?? []), ...(assembled.diagnostics?.map(d => `${d.macro}：${d.message}`) ?? []),
      `会话 ${session.id}`], status: "ready",
    messages: assembled.messages.map(message => ({ role: message.role, content: message.content })),
    warnings: assembled.warnings ? [...assembled.warnings] : undefined };
}

export function renderPresetManager(presets: Preset[], activeId: string, editor: PromptPresetEditor | null,
  escape: (s: string) => string): string {
  const items = editor?.items ?? [];
  return `<div class="section"><div class="platform-heading"><span class="section-title">提示词预设</span>
    <button class="ghost-btn" data-action="new-prompt-preset">＋ 新建</button></div>
    <p class="hint">兼容 SillyTavern 预设。条目按顺序注入；角色可单独覆盖顺序。</p>
    <div class="preset-list">${presets.map(p => `<button class="preset-row ${p.id === activeId ? "selected" : ""}" data-action="edit-prompt-preset" data-id="${escape(p.id)}">
      <span><strong>${escape(p.name)}</strong><small>${(p.items?.length ?? 0) || "兼容"} 条目${p.id === activeId ? " · 当前" : ""}</small></span><span>›</span></button>`).join("")}</div>
    <div class="extension-actions"><label class="ghost-btn upload-label">导入 ST 预设<input id="preset-import" type="file" accept=".json,application/json" hidden /></label>
      <button class="ghost-btn" data-action="export-prompt-preset" ${!editor ? "disabled" : ""}>导出 ST 预设</button></div>
    ${editor ? `<div class="field"><label>预设名称</label><input id="prompt-preset-name" value="${escape(presets.find(p => p.id === editor.presetId)?.name ?? "")}" /></div>
      ${activeId !== editor.presetId ? `<button class="primary-btn" data-action="use-prompt-preset" data-id="${escape(editor.presetId)}">用于当前对话</button>` : '<p class="hint">当前对话正在使用此预设。</p>'}
      <label class="world-toggle"><input type="checkbox" data-preset-sampling ${presets.find(p => p.id === editor.presetId)?.usePresetSampling ? "checked" : ""} /> 使用预设采样参数</label>
      <p class="hint">启用后优先使用预设的 Temperature 和 Top P；未提供的参数使用全局设置。</p>
      <div class="field"><label>分词估算方式</label><select data-preset-tokenizer>
        ${(["auto", "cl100k_base", "o200k_base"] as const).map(value => `<option value="${value}" ${(presets.find(p => p.id === editor.presetId)?.tokenizer ?? "auto") === value ? "selected" : ""}>${value === "auto" ? "自动选择" : value}</option>`).join("")}
      </select><p class="hint">非对应模型的分词器仅供预算估算。</p></div>
      <div class="platform-heading"><span class="section-title">提示词条目</span><button class="ghost-btn" data-action="add-prompt-item">＋ 添加</button></div>
      <div class="prompt-item-list">${items.map((item, i) => `<div class="prompt-item ${item.enabled ? "" : "disabled"} ${editor.selectedId === item.id ? "selected" : ""}">
        <div class="row"><label class="world-toggle"><input type="checkbox" data-prompt-toggle="${escape(item.id)}" ${item.enabled ? "checked" : ""} /> ${escape(item.name)}</label>
        <div class="prompt-order-actions"><button data-action="move-prompt-item" data-id="${escape(item.id)}" data-step="-1" aria-label="上移" ${!i ? "disabled" : ""}>↑</button>
        <button data-action="move-prompt-item" data-id="${escape(item.id)}" data-step="1" aria-label="下移" ${i === items.length - 1 ? "disabled" : ""}>↓</button>
        <button data-action="select-prompt-item" data-id="${escape(item.id)}" aria-label="编辑条目">编辑</button></div></div>
        <div class="hint">${item.kind === "history" ? "对话历史插入位置" : item.kind ? `内建条目 · ${item.kind}` : `${item.role ?? "system"} · ${item.position === "depth" ? `深度 ${item.depth ?? 4}` : item.position ?? "top"}`} · ${item.order}</div>
      </div>`).join("")}</div>
      ${renderPromptItemEditor(editor, escape)}
      <p class="hint">「上移 / 下移」改变实际发送顺序；深度条目按距历史末尾的消息数插入。普通条目留空不发送。</p>
      <div class="extension-actions"><button class="ghost-btn" data-action="duplicate-prompt-preset">复制预设</button><button class="ghost-btn" data-action="reset-prompt-preset">恢复默认条目</button><button class="link-btn danger" data-action="delete-prompt-preset">删除</button></div>` : ""}</div>`;
}

function renderPromptItemEditor(editor: PromptPresetEditor, escape: (s: string) => string): string {
  const item = editor.items.find(i => i.id === editor.selectedId);
  if (!item) return "";
  const builtIn = Boolean(item.kind && item.kind !== "static");
  return `<div class="prompt-item-editor memory-entry"><div class="field"><label>条目名称</label><input data-prompt-item-field="name" value="${escape(item.name)}" /></div>
    <div class="field"><label>内容${builtIn ? "（由内建来源提供）" : ""}</label><textarea data-prompt-item-field="content" rows="8" ${builtIn ? "disabled" : ""}>${escape(item.content)}</textarea></div>
    <div class="row"><div class="field"><label>角色</label><select data-prompt-item-field="role" ${builtIn ? "disabled" : ""}>${(["system", "user", "assistant"] as Role[]).map(r => `<option value="${r}" ${item.role === r ? "selected" : ""}>${r}</option>`).join("")}</select></div>
    <div class="field"><label>注入位置</label><select data-prompt-item-field="position" ${builtIn ? "disabled" : ""}><option value="top" ${item.position !== "depth" && item.position !== "bottom" ? "selected" : ""}>按预设顺序</option><option value="bottom" ${item.position === "bottom" ? "selected" : ""}>对话末尾</option><option value="depth" ${item.position === "depth" ? "selected" : ""}>对话深度</option></select></div></div>
    <div class="field"><label>深度（距历史末尾的消息数）</label><input type="number" min="0" max="999" data-prompt-item-field="depth" value="${item.depth ?? 4}" ${item.position !== "depth" ? "disabled" : ""}/></div>
    <div class="field"><label>附加换行（0–2）</label><input type="number" min="0" max="2" data-prompt-item-field="joins" value="${item.joins ?? 0}" /></div>
    <button class="link-btn danger" data-action="delete-prompt-item" data-id="${escape(item.id)}">删除条目</button></div>`;
}

export function renderDiagnostics(diagnostics: WireDiagnostic[], escape: (s: string) => string): string {
  return `<div class="section"><div class="platform-heading"><span class="section-title">请求诊断</span><button class="ghost-btn" data-action="clear-diagnostics">清空</button></div>
    <p class="hint">仅保存在本机内存，刷新后清除。请求正文与错误摘要不会包含 API Key。</p>
    ${diagnostics.length ? diagnostics.map((d, index) => `<details class="memory-entry" ${index === 0 ? "open" : ""}><summary>${escape(d.status)} · ${escape(d.model)} · ${d.promptTokens} tokens</summary>
      <div class="token-row"><span>${escape(d.presetName)}</span><span>${escape(d.tokenizer)}</span></div>
      <p class="hint">预算 ${d.budgetTokens} · 历史裁剪 ${d.droppedHistoryCount} · 宏提示 ${d.macros} · ${d.durationMs === undefined ? "尚未完成" : `${d.durationMs} ms`}${d.httpStatus ? ` · HTTP ${d.httpStatus}` : ""}</p>
      ${d.upstreamUsage ? `<p class="hint">上游 usage：${escape(JSON.stringify(d.upstreamUsage))}（以服务商返回为准）</p>` : ""}
      ${d.error ? `<p class="editor-error">${escape(d.error)}</p>` : ""}
      ${d.layers.map(l => `<div class="token-row"><span>${escape(l.name)}</span><span>${l.tokens}</span></div>`).join("")}
      ${d.trace.map(t => `<p class="hint">${escape(t)}</p>`).join("")}
      <button class="ghost-btn" data-action="export-diagnostic" data-id="${escape(d.requestId)}">导出脱敏诊断</button>
      ${d.requestBody ? `<details><summary>实际请求体</summary><pre class="prompt-content">${escape(JSON.stringify(d.requestBody, null, 2))}</pre></details>` : ""}
    </details>`).join("") : '<p class="hint">发送一条消息后，这里会显示实际请求诊断。</p>'}</div>`;
}

export function redactDiagnostic(value: unknown): string {
  return JSON.stringify(value, (key, item) => {
    if (/(?:api.?key|authorization|(?:^|_)token$)/i.test(key)) return "[REDACTED]";
    return typeof item === "string" ? item.replace(/(?:sk-[A-Za-z0-9_-]{6,}|Bearer\s+\S+)/g, "[REDACTED]") : item;
  }, 2);
}
