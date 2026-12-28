/** Window-only navigation: never store focused mode or temporary searches in chat data. */
export const workspace = {
  leftHidden: false, focus: false, gallery: false, searching: false,
  sidebar: 'history' as 'history' | 'cards' | 'pick',
  expanded: new Map<string, boolean>(),
  searchCollapsed: new Set<string>(),
};

/** Anchor the first visible paragraph, not a pixel offset from the start of a long chat. */
export function readingPosition(list: HTMLElement | null) {
  const top = list?.scrollTop ?? 0;
  const width = list?.clientWidth;
  const session = list?.dataset.session;
  const viewport = list?.getBoundingClientRect().top ?? 0;
  const visible = (el: Element) => el.getBoundingClientRect().bottom > viewport;
  const msg = top > 0 && list ? Array.from(list.querySelectorAll<HTMLElement>("[data-msg-id]")).find(visible) : null;
  const paragraphs = msg?.querySelectorAll(".msg-bubble > p");
  const index = paragraphs ? Array.from(paragraphs).findIndex(visible) : -1;
  const anchor = paragraphs?.[index] ?? msg;
  const offset = anchor ? anchor.getBoundingClientRect().top - viewport : 0;
  const id = msg?.dataset.msgId;
  return (next: HTMLElement) => {
    if (session !== next.dataset.session) return;
    next.scrollTop = top;
    if (!id || width === next.clientWidth) return;
    const row = next.querySelector(`[data-msg-id="${CSS.escape(id)}"]`);
    const target = row?.querySelectorAll(".msg-bubble > p")[index] ?? row;
    if (target) next.scrollTop += target.getBoundingClientRect().top - next.getBoundingClientRect().top - offset;
  };
}

function keepReadingPosition() {
  const list = document.getElementById("messages");
  if (!list) return () => {};
  const bottom = list.scrollHeight - list.clientHeight - list.scrollTop < 2;
  const restore = readingPosition(list);
  return () => {
    if (bottom) list.scrollTop = list.scrollHeight;
    else restore(list);
  };
}

export function bindSplitters(): void {
  const style = document.documentElement.style;
  document.addEventListener('dblclick', e => {
    const side = (e.target as HTMLElement).dataset.split;
    if (!side) return;
    const restore = keepReadingPosition();
    style.removeProperty(`--${side}-width`);
    restore();
  });
  document.addEventListener('pointerdown', e => {
    const bar = e.target as HTMLElement;
    const side = bar.dataset.split;
    if (!side || e.button !== 0) return;
    e.preventDefault();
    const restore = keepReadingPosition();
    bar.setPointerCapture(e.pointerId);
    bar.onpointermove = move => {
      const width = side === 'left' ? move.clientX : innerWidth - move.clientX;
      style.setProperty(`--${side}-width`, `${width}px`);
    };
    bar.onlostpointercapture = () => { bar.onpointermove = null; restore(); };
  });
}
