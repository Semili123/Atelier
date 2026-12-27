import { isHexColor, type AppSettings } from "./state.ts";

export const DIALOGUE_COLORS = [
  { name: "玫瑰", color: "#c04470" }, { name: "湖蓝", color: "#2878c7" },
  { name: "翡翠", color: "#13856c" }, { name: "紫罗兰", color: "#7955c7" },
  { name: "琥珀", color: "#b6631e" }, { name: "石板", color: "#65758b" },
];

export function contrastRatio(a: string, b: string): number {
  if (!isHexColor(a) || !isHexColor(b)) return 0;
  const luminance = (hex: string) => {
    const channels = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255)
      .map(c => c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
    return channels[0] * .2126 + channels[1] * .7152 + channels[2] * .0722;
  };
  const x = luminance(a), y = luminance(b);
  return (Math.max(x, y) + .05) / (Math.min(x, y) + .05);
}

export function renderDialogueAppearance(settings: AppSettings): string {
  const color = isHexColor(settings.dialogueColor) ? settings.dialogueColor : settings.accent;
  return `<div class="section dialogue-appearance">
    <div class="section-title">对白样式</div>
    <div class="dialogue-style-options">
      ${([["normal", "原色"], ["strong", "加深"], ["accent", "主题色"], ["custom", "自定义"]] as const).map(([id, label]) =>
        `<button class="mode-option ${(settings.dialogueStyle ?? "strong") === id ? "selected" : ""}" data-action="dialogue-style" data-style="${id}">${label}</button>`).join("")}
    </div>
    ${settings.dialogueStyle === "custom" ? `<div class="dialogue-custom">
      <div class="dialogue-palette">${DIALOGUE_COLORS.map(p => `<button class="dialogue-swatch ${p.color.toLowerCase() === color.toLowerCase() ? "selected" : ""}"
        data-action="dialogue-color-preset" data-color="${p.color}" style="--swatch:${p.color}" title="${p.name}" aria-label="${p.name}"></button>`).join("")}</div>
      <div class="dialogue-color-inputs"><input type="color" id="dialogue-color" value="${color}" aria-label="选择对白颜色" />
        <input id="dialogue-hex" value="${color}" maxlength="7" spellcheck="false" aria-label="对白颜色十六进制值" /></div>
      <div class="dialogue-preview"><small>对白预览</small><div>她轻声说，<span class="dialogue">“我们继续往前走吧。”</span></div></div>
      <p class="hint" id="dialogue-contrast"></p>
    </div>` : ""}
    <p class="hint">应用于角色消息引号内的对白。</p>
  </div>`;
}

export function updateDialoguePreview(root: ParentNode, color: string): void {
  const picker = root.querySelector<HTMLInputElement>("#dialogue-color");
  const hex = root.querySelector<HTMLInputElement>("#dialogue-hex");
  if (picker) picker.value = color;
  if (hex && document.activeElement !== hex) hex.value = color;
  root.querySelectorAll<HTMLElement>(".dialogue-swatch").forEach(s => s.classList.toggle("selected", s.dataset.color?.toLowerCase() === color.toLowerCase()));
  const hint = root.querySelector<HTMLElement>("#dialogue-contrast");
  if (hint) {
    const bg = getComputedStyle(document.documentElement).getPropertyValue("--bubble-assistant").trim();
    const ratio = contrastRatio(color, bg);
    hint.textContent = ratio ? `与角色气泡对比度 ${ratio.toFixed(1)}:1${ratio < 4.5 ? " · 建议选择对比更高的颜色" : ""}` : "";
  }
}
