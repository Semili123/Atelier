export interface ModelPrompt {
  id: string;
  name: string;
  content: string;
  enabled: boolean;
}

export function normalizeModelPrompts(raw: unknown): Record<string, ModelPrompt[]> {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return {};
  const result: Record<string, ModelPrompt[]> = Object.create(null) as Record<string, ModelPrompt[]>;
  for (const [model, values] of Object.entries(raw)) {
    if (!model.trim() || !Array.isArray(values)) continue;
    result[model] = values.slice(0, 30).flatMap((v: unknown): ModelPrompt[] => {
      if (!v || typeof v !== "object") return [];
      const p = v as Partial<ModelPrompt>;
      if (typeof p.id !== "string" || typeof p.content !== "string") return [];
      return [{ id: p.id, name: typeof p.name === "string" ? p.name.slice(0, 80) : "自定义提示词",
        content: p.content.slice(0, 20000), enabled: p.enabled === true }];
    });
  }
  return result;
}

export function modelPromptsFor(prompts: Record<string, ModelPrompt[]> | undefined, model: string): ModelPrompt[] {
  return prompts && Object.hasOwn(prompts, model) && Array.isArray(prompts[model]) ? prompts[model] : [];
}

export function modelPromptText(prompts: Record<string, ModelPrompt[]> | undefined, model: string): string {
  return modelPromptsFor(prompts, model).filter(p => p.enabled && p.content.trim())
    .map(p => p.content.trim()).join("\n\n");
}

export function renderModelPrompts(
  models: string[], selected: string, prompts: Record<string, ModelPrompt[]> | undefined,
  escape: (s: string) => string,
): string {
  if (!models.length) return '<p class="hint">添加模型后可配置独立提示词。</p>';
  return `<details class="model-prompt-panel">
    <summary>模型附加提示词</summary>
    <p class="hint">为每个模型保存可选提示词。仅启用的内容会加入该模型的系统提示词。</p>
    <div class="field"><label>配置模型</label><select id="prompt-model-select">
      ${models.map(m => `<option value="${escape(m)}" ${m === selected ? "selected" : ""}>${escape(m)}</option>`).join("")}
    </select></div>
    ${modelPromptsFor(prompts, selected).map(p => `<div class="model-prompt-card">
      <div class="field"><label>配置名称</label><input data-model-prompt-field="name" data-id="${escape(p.id)}" data-model="${escape(selected)}" value="${escape(p.name)}" maxlength="80" /></div>
      <div class="field"><label>提示词内容</label><textarea data-model-prompt-field="content" data-id="${escape(p.id)}" data-model="${escape(selected)}" maxlength="20000">${escape(p.content)}</textarea></div>
      <div class="extension-actions">
        <label class="world-toggle"><input type="checkbox" data-model-prompt-enable="${escape(p.id)}" data-model="${escape(selected)}" ${p.enabled ? "checked" : ""} /> 启用</label>
        <button class="link-btn danger" data-action="remove-model-prompt" data-id="${escape(p.id)}" data-model="${escape(selected)}">删除</button>
      </div></div>`).join("") || '<p class="hint">此模型尚无附加提示词。</p>'}
    <button class="ghost-btn" data-action="add-model-prompt" data-model="${escape(selected)}">＋ 添加提示词</button>
  </details>`;
}
