/** 前端隔离状态栏管理：向 Rust statusbar:// 协议注册 HTML，维护只读 statData postMessage 变量桥。 */
import type { ChatSession } from "../../atelier-core/src/types.ts";
import { statusbarHash } from "../../atelier-core/src/statusbar-html.ts";
import { stripMvuBlocks } from "../../atelier-core/src/mvu.ts";
import { stripRedactTags } from "../../atelier-core/src/redaction.ts";
import { root } from "./app-state.ts";

interface Registration {
  status: "loading" | "ready" | "error";
  id?: string;
  error?: string;
}

const registrations = new Map<string, Registration>();
const lastSentStateByToken = new Map<string, string>();
let messageListenerBound = false;

function isTauriRuntime(): boolean {
  return typeof window !== "undefined" && Boolean((window as unknown as { __TAURI_INTERNALS__?: unknown }).__TAURI_INTERNALS__);
}

function ensureMessageListener(): void {
  if (messageListenerBound || typeof window === "undefined") return;
  messageListenerBound = true;
  window.addEventListener("message", (event) => {
    const data = event.data as { source?: string; type?: string; token?: string; height?: number } | null;
    if (!data || data.source !== "atelier-statusbar" || !data.token) return;
    const iframe = findIframeByToken(data.token);
    if (!iframe) return;
    // 只信任当前页面内实际挂载的 iframe 发来的消息
    if (event.source !== iframe.contentWindow) return;
    if (data.type === "ready") {
      const state = buildBridgeStateForToken(data.token);
      if (state) {
        iframe.contentWindow?.postMessage({ source: "atelier-statusbar", type: "state", token: data.token, state }, "*");
      }
    } else if (data.type === "height" && typeof data.height === "number" && Number.isFinite(data.height)) {
      const h = Math.max(64, Math.min(1400, Math.ceil(data.height) + 6));
      iframe.style.height = `${h}px`;
    }
  });
}

function findIframeByToken(token: string): HTMLIFrameElement | null {
  const container: ParentNode | Document = root ?? document;
  const frames = container.querySelectorAll<HTMLIFrameElement>("iframe.statusbar-frame");
  for (const f of frames) if (f.dataset.token === token) return f;
  return null;
}

function buildBridgeStateForToken(token: string): Record<string, unknown> | undefined {
  const info = tokenToContext.get(token);
  if (!info) return undefined;
  return buildBridgeState(info.getSession(), info.charName);
}

function buildBridgeState(session: ChatSession, charName = session.title): Record<string, unknown> {
  const chat = session.messages
    .filter(m => !m.excludeFromContext && !m.isSystem && m.content.trim())
    .slice(-24)
    .map(m => ({ role: m.role, content: stripRedactTags(stripMvuBlocks(m.content)).slice(0, 1200) }));
  return {
    statData: session.mvu?.statData ?? {},
    variables: session.macroVariables?.chat ?? {},
    characterName: charName,
    userName: session.personaName || "用户",
    chat,
  };
}

const tokenToContext = new Map<string, { sessionId: string; token: string; charName: string; getSession: () => ChatSession }>();

/** 同步渲染占位/iframe；首次遇到 HTML 时异步注册到 Rust 内存，完成后由调用方触发一次 render。 */
export function renderStatusBarFrame(html: string, session: ChatSession, msgId: string, charName: string): string {
  ensureMessageListener();
  const key = statusbarHash(html);
  const token = `${key}-${statusbarHash(msgId + ":" + session.id)}`;
  let reg = registrations.get(key);
  if (!reg) {
    const entry: Registration = { status: "loading" };
    reg = entry;
    registrations.set(key, entry);
    tokenToContext.set(token, { sessionId: session.id, token, charName, getSession: () => session });
    if (isTauriRuntime()) {
      void import("@tauri-apps/api/core").then(({ invoke }) => invoke<string>("register_statusbar_html", { html })).then((id) => {
        entry.status = "ready";
        entry.id = id;
        notifyRenderRefresh();
      }).catch((err) => {
        entry.status = "error";
        entry.error = err instanceof Error ? err.message : String(err);
        notifyRenderRefresh();
      });
    } else {
      // 非 Tauri 浏览器预览环境：不提供 statusbar:// 协议，明确展示降级提示
      entry.status = "error";
      entry.error = "隔离状态栏协议仅在 Atelier 桌面应用中提供";
    }
  }
  tokenToContext.set(token, { sessionId: session.id, token, charName, getSession: () => session });
  if (reg.status === "error") {
    return `<div class="statusbar-fallback">${escapeLocal("状态栏已隔离保护：")}${escapeLocal(reg.error || "不可用")}</div>`;
  }
  if (reg.status !== "ready" || !reg.id) {
    return `<div class="statusbar-loading">正在挂载隔离状态栏…</div>`;
  }
  const src = `statusbar://localhost/${reg.id}?token=${encodeURIComponent(token)}`;
  return `<iframe class="statusbar-frame" data-frame-key="${key}" data-token="${token}" sandbox="allow-scripts" referrerpolicy="no-referrer" loading="eager" src="${src}" title="角色状态栏（沙盒隔离）"></iframe>`;
}

let refreshCallback: (() => void) | null = null;
export function registerStatusBarRefreshCallback(fn: (() => void) | null): void {
  refreshCallback = fn;
}
function notifyRenderRefresh(): void {
  refreshCallback?.();
}

/** 每轮正文或 MVU 结算完成后，向仍挂载的 iframe 推送最新 statData（不刷新 iframe 文档）。 */
export function refreshStatusBarStates(getSession: () => ChatSession): void {
  if (typeof document === "undefined") return;
  document.querySelectorAll<HTMLIFrameElement>("iframe.statusbar-frame[data-token]").forEach(iframe => {
    const token = iframe.dataset.token;
    if (!token) return;
    const info = tokenToContext.get(token);
    const target = getSession();
    const state = buildBridgeState(target, info?.charName ?? target.title);
    const fingerprint = JSON.stringify(state);
    if (lastSentStateByToken.get(token) === fingerprint) return;
    lastSentStateByToken.set(token, fingerprint);
    iframe.contentWindow?.postMessage({ source: "atelier-statusbar", type: "state", token, state }, "*");
  });
}

function escapeLocal(s: string): string {
  return s.replace(/[&<>"']/g, ch => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[ch]!);
}
