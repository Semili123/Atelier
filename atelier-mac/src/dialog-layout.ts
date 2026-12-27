/**
 * Size dialogs to their contents, within the available window. Long text wraps
 * once the viewport limit is reached.
 */
export function fitDialogs(root: HTMLElement): void {
  const canvas = document.createElement("canvas");
  const context = canvas.getContext("2d");
  if (!context) return;
  const viewportWidth = document.documentElement.clientWidth;
  const available = Math.max(1, Math.min(1120, viewportWidth - 40));
  root.querySelectorAll<HTMLElement>(".modal").forEach((dialog) => {
    const minimum = Math.min(available, dialog.classList.contains("character-editor") ? 720 : 420);
    let width = minimum;
    const measure = (value: string, element: Element) => {
      const style = getComputedStyle(element);
      context.font = `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
      // Only the portion needed to reach the width limit needs measuring.
      for (const line of value.split("\n")) {
        const length = context.measureText(line.slice(0, 240)).width;
        width = Math.min(available, Math.max(width, Math.ceil(length + 72)));
        if (width >= available) break;
      }
    };
    const walker = document.createTreeWalker(dialog, NodeFilter.SHOW_TEXT);
    let node: Node | null;
    while (width < available && (node = walker.nextNode())) {
      const parent = node.parentElement;
      const value = node.textContent?.trim();
      if (!parent || !value || parent.closest("[hidden], select, textarea, svg")) continue;
      measure(value, parent);
    }
    if (width < available) {
      dialog.querySelectorAll<HTMLInputElement | HTMLTextAreaElement>("input:not([type=checkbox]):not([type=file]), textarea")
        .forEach((field) => {
          if (!field.hidden) measure(field.value, field);
        });
    }
    dialog.style.setProperty("--dialog-width", `${width}px`);
    dialog.querySelectorAll<HTMLTextAreaElement>("textarea").forEach((field) => {
      field.style.height = "auto";
      field.style.height = `${field.scrollHeight + 2}px`;
    });
  });
}
