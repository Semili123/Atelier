const UI_ICONS: Record<string, string> = {
  left: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M10 4v16"/>',
  right: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M14 4v16"/>',
  person: '<circle cx="12" cy="8" r="4"/><path d="M4 21a8 7 0 0 1 16 0"/>',
  speaker: '<path d="M4 9h4l5-4v14l-5-4H4zM16 9q3 3 0 6M19 6q5 6 0 12"/>',
  more: '<path stroke-width="3" d="M5 12h.01M12 12h.01M19 12h.01"/>',
  copy: '<rect x="4" y="7" width="13" height="14" rx="3"/><path d="M8 4h10q3 0 3 3v9"/>',
  chevron: '<path d="m9 6 6 6-6 6"/>',
  stop: '<rect x="5" y="5" width="14" height="14" rx="2"/>',
  status: '<rect x="4" y="3" width="16" height="18" rx="2"/><path d="M8 8h8M8 12h5M8 16h7"/>',
  play: '<path d="M4 7h16M4 17h16"/><circle cx="9" cy="7" r="2"/><circle cx="15" cy="17" r="2"/>',
  extensions: '<path d="M4 4h6v4a2 2 0 1 0 4 0V4h6v6h-3a2 2 0 1 0 0 4h3v6h-6v-3a2 2 0 1 0-4 0v3H4v-6h3a2 2 0 1 0 0-4H4z"/>',
  close: '<path d="m6 6 12 12M18 6 6 18"/>',
  command: '<path d="M9 3H7a2 2 0 0 0-2 2v4c0 2-1 3-3 3 2 0 3 1 3 3v4a2 2 0 0 0 2 2h2m6-18h2a2 2 0 0 1 2 2v4c0 2 1 3 3 3-2 0-3 1-3 3v4a2 2 0 0 1-2 2h-2"/>',
  api: '<rect x="3" y="4" width="18" height="7" rx="2"/><rect x="3" y="13" width="18" height="7" rx="2"/><path d="M7 7.5h.1M7 16.5h.1"/>',
  appearance: '<circle cx="12" cy="12" r="8"/><path d="M12 4v16"/>',
  generation: '<path d="M4 7h16M4 17h16"/><circle cx="9" cy="7" r="2" fill="var(--panel)"/><circle cx="15" cy="17" r="2" fill="var(--panel)"/>',
  sync: '<path d="M20 8a8 8 0 0 0-14-2L4 9m0-5v5h5M4 16a8 8 0 0 0 14 2l2-3m0 5v-5h-5"/>',
  add: '<path d="M12 5v14M5 12h14"/>',
  save: '<path d="M5 4h12l3 3v13H4V4zM8 4v6h8V4M8 20v-7h8v7"/>',
  import: '<path d="M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4"/>',
  export: '<path d="M12 16V4m-5 5 5-5 5 5M4 16v4h16v-4"/>',
  edit: '<path d="m4 20 4-1 12-12-3-3L5 16zM14 7l3 3"/>',
  delete: '<path d="M4 7h16M9 7V4h6v3M7 7l1 13h8l1-13M10 10v7m4-7v7"/>',
  branch: '<circle cx="6" cy="5" r="2"/><circle cx="18" cy="6" r="2"/><circle cx="6" cy="19" r="2"/><path d="M6 7v10m12-9c0 5-12 3-12 8"/>',
  memory: '<path d="M8 4h8a4 4 0 0 1 4 4v9a3 3 0 0 1-3 3H7a3 3 0 0 1-3-3V8a4 4 0 0 1 4-4zM8 9h8M8 13h8M8 17h5"/>',
  card: '<rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="9" cy="10" r="2"/><path d="M5.5 16c1-3 6-3 7 0M15 9h3m-3 4h3"/>',
  prompts: '<path d="M6 3h9l4 4v14H5V3zM14 3v5h5M8 12h8M8 16h6"/>',
  diagnostics: '<path d="M4 4h16v12H4zM8 20h8M12 16v4M8 8h2m2 0h4M8 12h6"/>',
  world: '<path d="M3 5c4-1 7 0 9 2 2-2 5-3 9-2v14c-4-1-7 0-9 2-2-2-5-3-9-2zM12 7v14"/>',
  scene: '<rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="8" cy="9" r="2"/><path d="m4 17 5-5 4 4 3-4 5 5"/>',
  focus: '<path d="M9 4H4v5m11-5h5v5M4 15v5h5m11-5v5h-5"/>',
  chat: '<path d="M5 4h14a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H9l-5 3V6a2 2 0 0 1 1-2z"/>',
  settings: '<circle cx="12" cy="12" r="3"/><path d="M12 2v3m0 14v3M2 12h3m14 0h3M5 5l2 2m10 10 2 2M19 5l-2 2M7 17l-2 2"/>',
  data: '<ellipse cx="12" cy="5" rx="7" ry="3"/><path d="M5 5v7c0 1.7 3.1 3 7 3s7-1.3 7-3V5M5 12v7c0 1.7 3.1 3 7 3s7-1.3 7-3v-7"/>',
  story: '<path d="m14 5 5 5-11 11H3v-5z"/><path d="m12 7 5 5"/>',
  gallery: '<rect x="4" y="6" width="16" height="14" rx="2"/><path d="M8 3h11a2 2 0 0 1 2 2v11"/><circle cx="9" cy="11" r="1.3"/><path d="m4 18 5-5 4 4 3-3 4 4"/>',
  cardlab: '<rect x="3" y="4" width="14" height="16" rx="2"/><path d="M7 8h6M7 12h4"/><path d="m16 16 5 5m-2-6 2 2"/>',
  dice: '<rect x="3" y="3" width="18" height="18" rx="4"/><path d="M8.5 8.5h.01M15.5 8.5h.01M12 12h.01M8.5 15.5h.01M15.5 15.5h.01" stroke-width="2.6"/>',
  compass: '<circle cx="12" cy="12" r="9"/><path d="m16 8-2.5 5.5L8 16l2.5-5.5z"/>',
  continue: '<path d="m5 4 9 8-9 8V4zM17 5v14"/>',
};
export function uiIcon(name: string): string {
  return `<svg class="ui-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${UI_ICONS[name] ?? ""}</svg>`;
}

/** Replace native dropdowns with wrapping, keyboard accessible option lists. */
export function enhanceSelects(root: HTMLElement): void {
  root.querySelectorAll<HTMLSelectElement>(".modal select, .inspector select, .composer select.reader-model").forEach((select) => {
    if (select.dataset.enhanced) return;
    select.dataset.enhanced = "true";
    select.hidden = true;
    const picker = document.createElement("details");
    picker.className = "wrap-picker";
    const summary = document.createElement("summary");
    summary.className = "wrap-picker-summary";
    const fieldLabel = select.parentElement?.closest(".field")?.querySelector("label")?.textContent?.trim();
    if (fieldLabel) summary.setAttribute("aria-label", fieldLabel);
    const label = document.createElement("span");
    const arrow = document.createElement("span");
    arrow.className = "wrap-picker-arrow";
    arrow.setAttribute("aria-hidden", "true");
    arrow.textContent = "⌄";
    label.textContent = select.selectedOptions[0]?.textContent ?? "请选择";
    summary.append(label, arrow);
    const list = document.createElement("div");
    list.className = "wrap-picker-options";
    for (const option of Array.from(select.options)) {
      const button = document.createElement("button");
      button.type = "button";
      button.textContent = option.textContent;
      button.disabled = option.disabled;
      button.className = option.selected ? "selected" : "";
      button.setAttribute("aria-pressed", String(option.selected));
      button.addEventListener("click", () => {
        select.value = option.value;
        label.textContent = option.textContent;
        list.querySelectorAll("button").forEach((item) => {
          const selected = item === button;
          item.classList.toggle("selected", selected);
          item.setAttribute("aria-pressed", String(selected));
        });
        picker.open = false;
        summary.focus();
        select.dispatchEvent(new Event("change", { bubbles: true }));
      });
      list.appendChild(button);
    }
    picker.append(summary, list);
    select.insertAdjacentElement("afterend", picker);
  });
}
