import type { ExtensionPermission } from "./extensions.ts";

export interface SandboxContext {
  hook: "beforePrompt" | "afterResponse" | "beforeWorld";
  text: string;
  messages: Array<{ role: string; content: string }>;
  worldEntries?: Array<{ id: string; content: string; order: number; enabled: boolean }>;
  characterName?: string;
  userName?: string;
  generationType?: string;
}

export interface SandboxResult {
  text: string;
  messages?: Array<{ role: string; content: string }>;
  worldEntries?: Array<{ id: string; content: string; order: number; enabled: boolean }>;
  error?: string;
}

const VALID_PERMISSIONS = new Set<ExtensionPermission>(["text", "messages", "world"]);
const VALID_ROLES = new Set(["system", "user", "assistant"]);
const MAX_MESSAGE_CONTENT = 50_000;
const MAX_TEXT_RESULT = 100_000;

function normalizePermissions(permissions?: ExtensionPermission[]): ExtensionPermission[] {
  return [...new Set((permissions ?? ["text"]).filter(p => VALID_PERMISSIONS.has(p)))];
}

export function sanitizeSandboxResult(raw: unknown, permissions: ExtensionPermission[], fallbackText: string): SandboxResult {
  const base: SandboxResult = { text: fallbackText };
  const perms = new Set(normalizePermissions(permissions));
  if (typeof raw === "string") {
    if (perms.has("text")) base.text = raw.slice(0, MAX_TEXT_RESULT);
    return base;
  }
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return base;
  const obj = raw as Record<string, unknown>;
  if (perms.has("text") && typeof obj.text === "string") base.text = obj.text.slice(0, MAX_TEXT_RESULT);
  if (perms.has("messages") && Array.isArray(obj.messages)) {
    base.messages = obj.messages.flatMap(m => {
      if (!m || typeof m !== "object") return [];
      const record = m as Record<string, unknown>;
      const role = typeof record.role === "string" ? record.role : "";
      if (!VALID_ROLES.has(role) || typeof record.content !== "string") return [];
      return [{ role, content: record.content.slice(0, MAX_MESSAGE_CONTENT) }];
    }).slice(0, 200);
  }
  if (perms.has("world") && Array.isArray(obj.worldEntries)) {
    const entries = obj.worldEntries.flatMap(e => {
      if (!e || typeof e !== "object") return [];
      const r = e as Record<string, unknown>;
      if (typeof r.id !== "string" || typeof r.content !== "string" || !r.id) return [];
      const rawOrder = typeof r.order === "number" && Number.isFinite(r.order) ? Math.trunc(r.order) : 0;
      return [{ id: r.id.slice(0, 80), content: r.content.slice(0, MAX_MESSAGE_CONTENT), order: Math.max(-1_000_000, Math.min(1_000_000, rawOrder)), enabled: r.enabled !== false }];
    }).slice(0, 200);
    base.worldEntries = entries;
  }
  return base;
}

export function validateExtensionScript(script: string): string | undefined {
  if (script.length > 20_000) return "扩展脚本超过 20 KB。";
  if (script.includes("\0")) return "扩展脚本包含非法空字符。";
  return undefined;
}

/**
 * Runs an extension script in a dedicated module Worker backed by an isolated
 * QuickJS WASM VM. The outer Worker timeout is a second line of defence after
 * QuickJS's instruction interrupt handler and memory cap.
 */
export function runExtensionScript(
  script: string,
  context: SandboxContext,
  timeoutMs = 1200,
  permissions: ExtensionPermission[] = ["text"],
): Promise<SandboxResult> {
  const fallback = context.text;
  if (!script.trim()) return Promise.resolve({ text: fallback });
  const validationError = validateExtensionScript(script);
  if (validationError) return Promise.resolve({ text: fallback, error: validationError });
  const perms = normalizePermissions(permissions);
  const budget = Number.isFinite(timeoutMs) ? Math.max(50, Math.min(3000, timeoutMs)) : 1200;
  const safeContext = {
    hook: context.hook,
    text: String(context.text ?? "").slice(0, 200_000),
    messages: perms.includes("messages")
      ? context.messages.slice(-40).map(m => ({ role: String(m.role).slice(0, 24), content: String(m.content).slice(0, MAX_MESSAGE_CONTENT) }))
      : [],
    worldEntries: perms.includes("world")
      ? (context.worldEntries ?? []).slice(0, 200).map(e => ({
          id: String(e.id).slice(0, 80), content: String(e.content).slice(0, MAX_MESSAGE_CONTENT),
          order: Number.isFinite(e.order) ? e.order : 0, enabled: e.enabled !== false,
        }))
      : [],
    characterName: String(context.characterName ?? "").slice(0, 80),
    userName: String(context.userName ?? "").slice(0, 80),
    generationType: String(context.generationType ?? "normal").slice(0, 40),
  };
  if (JSON.stringify(safeContext).length > 1_000_000) {
    return Promise.resolve({ text: fallback, error: "扩展上下文超过 1 MB 安全上限，已跳过。" });
  }

  return new Promise(resolve => {
    let settled = false;
    let worker: Worker | null = null;
    const finish = (result: SandboxResult) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      worker?.terminate();
      resolve(result);
    };
    const timer = setTimeout(() => {
      finish({ text: fallback, error: "扩展脚本运行超时，已终止隔离环境。" });
    }, budget + 500);
    try {
      worker = new Worker(new URL("./extension-sandbox-worker.ts", import.meta.url), { type: "module" });
      worker.onmessage = event => {
        const payload = (event.data ?? {}) as { raw?: unknown; error?: string };
        const sanitized = sanitizeSandboxResult(payload.raw, perms, fallback);
        if (typeof payload.error === "string" && payload.error) sanitized.error = payload.error.slice(0, 300);
        finish(sanitized);
      };
      worker.onerror = () => finish({ text: fallback, error: "扩展脚本运行失败。" });
      worker.onmessageerror = () => finish({ text: fallback, error: "扩展脚本返回了无法解析的数据。" });
      worker.postMessage({ script, context: safeContext, timeoutMs: budget });
    } catch {
      finish({ text: fallback, error: "无法启动扩展隔离环境。" });
    }
  });
}
