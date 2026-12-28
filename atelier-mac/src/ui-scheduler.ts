/** 纯逻辑的调度与渲染缓存工具（不依赖 DOM，可在 Node 中直接验证）。 */

export interface FrameCoalescer {
  schedule: () => void;
  flush: () => void;
  cancel: () => void;
  pending: () => boolean;
}

/**
 * 帧级合帧器：高频事件（如 SSE token 到达）只合并成一次回调执行。
 * flush() 在流式结束/提交前同步冲刷未执行的回调，保证终态完整不丢字。
 */
export function createFrameCoalescer(
  callback: () => void,
  scheduleFn: (cb: () => void) => unknown = defaultSchedule,
  cancelFn: (handle: unknown) => void = defaultCancel,
): FrameCoalescer {
  let pendingHandle: unknown = null;
  let isPending = false;

  const run = () => {
    if (!isPending) return;
    isPending = false;
    pendingHandle = null;
    callback();
  };

  return {
    schedule() {
      if (isPending) return;
      isPending = true;
      pendingHandle = scheduleFn(run);
    },
    flush() {
      if (!isPending) return;
      if (pendingHandle !== null && cancelFn) cancelFn(pendingHandle);
      run();
    },
    cancel() {
      if (!isPending) return;
      if (pendingHandle !== null && cancelFn) cancelFn(pendingHandle);
      isPending = false;
      pendingHandle = null;
    },
    pending() {
      return isPending;
    },
  };
}

function defaultSchedule(cb: () => void): unknown {
  if (typeof requestAnimationFrame === "function") return requestAnimationFrame(cb);
  return setTimeout(cb, 32);
}

function defaultCancel(handle: unknown): void {
  if (typeof cancelAnimationFrame === "function" && typeof handle === "number") {
    cancelAnimationFrame(handle);
  } else {
    clearTimeout(handle as ReturnType<typeof setTimeout>);
  }
}

export interface RenderRegions {
  left: string;
  main: string;
  right: string;
  overlays: string;
  bodyClass: string;
}

export type RegionDiff = Record<keyof RenderRegions, boolean>;

/** 记录上一次各分区的 HTML，下一次渲染时只标记实际发生内容变化的分区。 */
export class RegionHtmlCache {
  private prev: Partial<RenderRegions> = {};
  private mounted = false;

  diff(next: RenderRegions): RegionDiff {
    const first = !this.mounted;
    const result: RegionDiff = {
      left: first || this.prev.left !== next.left,
      main: first || this.prev.main !== next.main,
      right: first || this.prev.right !== next.right,
      overlays: first || this.prev.overlays !== next.overlays,
      bodyClass: first || this.prev.bodyClass !== next.bodyClass,
    };
    this.prev = { ...next };
    this.mounted = true;
    return result;
  }

  reset(): void {
    this.prev = {};
    this.mounted = false;
  }
}
