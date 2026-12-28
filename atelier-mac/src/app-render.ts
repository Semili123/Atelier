/** 渲染入口的间接层：视图触发重绘，main 注册实际实现，避免视图与 main 互相 import。 */
let renderer: () => void = () => {};

export function registerRenderer(fn: () => void): void {
  renderer = fn;
}

export function render(): void {
  renderer();
}

let toastTimer: number | undefined;
let toastRemoveTimer: number | undefined;

/** 轻量提示条，2.2 秒后柔和退场。 */
export function showToast(text: string): void {
  if (typeof document === "undefined") return;
  window.clearTimeout(toastTimer);
  window.clearTimeout(toastRemoveTimer);
  document.querySelector(".toast")?.remove();
  const el = document.createElement("div");
  el.className = "toast";
  el.textContent = text;
  el.setAttribute("role", "status");
  document.body.appendChild(el);
  toastTimer = window.setTimeout(() => {
    el.classList.add("is-leaving");
    toastRemoveTimer = window.setTimeout(() => el.remove(), 160);
  }, 2200);
}
