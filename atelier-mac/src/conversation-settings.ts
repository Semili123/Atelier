import type { AppSettings, ProviderProtocol, SamplerSettings } from "./state.ts";
export function renderConversationSettings(settings: AppSettings, protocol: ProviderProtocol): string {
  return `<div class="section conversation-settings">
    <div class="section-title">对话能力</div>
    <div class="capability-toggles">
      <label class="capability-toggle"><span>深度思考</span>
        <input type="checkbox" role="switch" data-capability="deepThinking" ${settings.deepThinking ? "checked" : ""} /></label>
    </div>
    ${settings.deepThinking ? `<div class="thinking-settings">
      ${protocol === "openai" ? `<div class="field"><label>思考参数格式</label>
        <select data-thinking-mode>
          <option value="effort" ${settings.thinkingMode !== "thinking" ? "selected" : ""}>Reasoning Effort</option>
          <option value="thinking" ${settings.thinkingMode === "thinking" ? "selected" : ""}>Thinking（兼容接口）</option>
        </select></div>` : ""}
      ${protocol === "anthropic" || settings.thinkingMode !== "thinking" ? `<div class="field"><label>思考强度</label>
        <select data-thinking-effort>
          ${([["low", "低"], ["medium", "中"], ["high", "高"]] as const).map(([id, label]) =>
            `<option value="${id}" ${(settings.thinkingEffort ?? "medium") === id ? "selected" : ""}>${label}</option>`).join("")}
        </select></div>` : ""}
      <p class="hint">需要模型和接口支持，可能增加耗时与费用。开启时停用常规采样参数。</p>
    </div>` : ""}
    <div class="context-setting">
      <strong>上下文预算</strong><div class="context-options">
        ${([10240, 16384, 32768] as const).map((n) => `<button class="${(settings.contextLength ?? 16384) === n ? "selected" : ""}"
          data-action="context-length" data-length="${n}" aria-pressed="${(settings.contextLength ?? 16384) === n}">${n / 1024}K</button>`).join("")}
      </div>
    </div>
    <p class="hint">输入的估算词元上限，实际受模型窗口限制。历史筛选不增加额外模型调用。</p>
  </div>`;
}

type ConversationStyle = "natural" | "precise" | "creative";
const STYLES: Array<{ id: ConversationStyle; name: string; description: string;
  temperature: number; frequencyPenalty?: number }> = [
  { id: "natural", name: "自然", description: "平衡连贯与变化", temperature: 0.8 },
  { id: "precise", name: "严谨", description: "减少随机，表达稳定", temperature: 0.35 },
  { id: "creative", name: "创意", description: "增加变化，减少重复", temperature: 1.15, frequencyPenalty: 0.2 },
];

function matchesStyle(settings: AppSettings, style: typeof STYLES[number]): boolean {
  const sampler = settings.sampler ?? {};
  return settings.temperature === style.temperature && !sampler.omitTemperature &&
    sampler.frequencyPenalty === style.frequencyPenalty;
}

export function syncConversationStyleDisplay(settings: AppSettings, root: ParentNode): void {
  const active = STYLES.find(style => matchesStyle(settings, style))?.id;
  root.querySelectorAll<HTMLButtonElement>('.conversation-styles [data-style]').forEach(button => {
    const selected = button.dataset.style === active;
    button.classList.toggle("selected", selected);
    button.setAttribute("aria-pressed", String(selected));
  });
  const hint = root.querySelector<HTMLElement>(".style-custom-hint");
  if (hint) hint.hidden = Boolean(active);
}

export function applyConversationStyle(settings: AppSettings, id: string): void {
  const style = STYLES.find((entry) => entry.id === id);
  if (!style) return;
  settings.temperature = style.temperature;
  const sampler: SamplerSettings = { ...settings.sampler };
  delete sampler.omitTemperature;
  delete sampler.frequencyPenalty;
  if (style.frequencyPenalty !== undefined) sampler.frequencyPenalty = style.frequencyPenalty;
  settings.sampler = sampler;
}

export function renderConversationStyles(settings: AppSettings): string {
  const active = STYLES.find((style) => matchesStyle(settings, style));
  return `<div class="section conversation-styles">
    <div class="section-title">表达风格</div>
    <p class="hint">风格调整温度与频率惩罚。上下文预算和其他参数独立设置。</p>
    <div class="style-grid">${STYLES.map((style) => `<button class="style-card ${active?.id === style.id ? "selected" : ""}"
      data-action="conversation-style" data-style="${style.id}" aria-pressed="${active?.id === style.id}">
      <strong>${style.name}</strong><span>${style.description}</span>
    </button>`).join("")}</div>
    <p class="hint style-custom-hint" ${active ? "hidden" : ""}>当前为自定义参数。</p>
  </div>`;
}
