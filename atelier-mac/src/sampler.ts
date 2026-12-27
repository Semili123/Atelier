import type { AppSettings } from "./state.ts";

type NumericSampler = "topP" | "topK" | "frequencyPenalty" | "presencePenalty" | "maxTokens" | "repetitionPenalty" | "seed";
interface SamplerField {
  key: NumericSampler;
  label: string;
  min: number;
  max: number;
  step: number;
  initial: number;
  hint: string;
  advanced?: boolean;
}

export const SAMPLER_FIELDS: SamplerField[] = [
  { key: "topP", label: "Top P", min: 0.05, max: 1, step: 0.05, initial: 0.95, hint: "候选词的累计概率上限。" },
  { key: "frequencyPenalty", label: "频率惩罚", min: -2, max: 2, step: 0.05, initial: 0.2, hint: "正值减少高频词的重复。" },
  { key: "presencePenalty", label: "存在惩罚", min: -2, max: 2, step: 0.05, initial: 0, hint: "正值鼓励引入新内容。" },
  { key: "maxTokens", label: "回复长度", min: 128, max: 16384, step: 128, initial: 2048, hint: "单次回复的词元上限。" },
  { key: "topK", label: "Top K", min: 1, max: 100, step: 1, initial: 40, hint: "限制候选词数量。", advanced: true },
  { key: "repetitionPenalty", label: "重复惩罚", min: 1, max: 2, step: 0.01, initial: 1.05, hint: "部分兼容接口支持的重复惩罚。", advanced: true },
  { key: "seed", label: "随机种子", min: 0, max: 2147483647, step: 1, initial: 42, hint: "接口支持时可提高结果的可重复性。", advanced: true },
];

export function renderSampler(settings: AppSettings): string {
  const sampler = settings.sampler ?? {};
  const field = (f: SamplerField) => {
    const value = sampler[f.key];
    const numericOnly = f.key === "seed";
    return `<div class="sampler-control">
      <div class="sampler-control-head">
        <label><input type="checkbox" data-sampler-enable="${f.key}" ${value !== undefined ? "checked" : ""} /> ${f.label}</label>
        <input class="sampler-number" type="number" data-sampler-number="${f.key}" min="${f.min}" max="${f.max}" step="${f.step}" value="${value ?? f.initial}" ${value === undefined ? "disabled" : ""} />
      </div>
      ${numericOnly ? "" : `<input class="sampler-range" type="range" data-sampler-value="${f.key}" min="${f.min}" max="${f.max}" step="${f.step}" value="${value ?? f.initial}" ${value === undefined ? "disabled" : ""} />`}
      <div class="hint">${f.hint}</div>
    </div>`;
  };
  return `<details class="section sampler-section sampler-panel">
    <summary>采样参数</summary>
    <p class="hint">表达风格会调整温度与频率惩罚。展开后可手动微调。</p>
    <div class="sampler-control">
      <div class="sampler-control-head">
        <label><input type="checkbox" data-use-temperature ${sampler.omitTemperature ? "" : "checked"} /> Temperature</label>
        <input class="sampler-number" type="number" data-temperature-number min="0" max="2" step="0.05" value="${settings.temperature}" ${sampler.omitTemperature ? "disabled" : ""} />
      </div>
      <input class="sampler-range" data-setting="temperature" type="range" min="0" max="2" step="0.05" value="${settings.temperature}" ${sampler.omitTemperature ? "disabled" : ""} />
      <div class="hint">越高越多样。关闭后交由接口决定。</div>
    </div>
    <div class="sampler-controls">
      ${SAMPLER_FIELDS.map(field).join("")}
      <label class="world-toggle"><input type="checkbox" data-extended-openai ${sampler.extendedOpenAI ? "checked" : ""} /> 启用兼容接口扩展参数</label>
      <div class="hint">Top K、重复惩罚和种子依赖接口支持。扩展参数默认不发送至 OpenAI 兼容接口。</div>
      <div class="field"><label>停止序列（每行一个，最多 4 个）</label>
        <textarea data-stop-sequences placeholder="留空使用接口默认值">${(sampler.stopSequences ?? []).join("\n").replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;")}</textarea></div>
    </div>
    <p class="hint">勾选后才发送参数。部分模型不接受同时设置 Temperature 和 Top P。</p>
  </details>`;
}

