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

export function sanitizeSandboxResult(raw: unknown, permissions: ExtensionPermission[], fallbackText: string): SandboxResult {
  const base: SandboxResult = { text: fallbackText };
  if (typeof raw === "string") { base.text = raw.slice(0, 100000); return base; }
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return base;
  const obj = raw as Record<string, unknown>;
  if (typeof obj.text === "string") base.text = obj.text.slice(0, 100000);
  if (permissions.includes("messages") && Array.isArray(obj.messages)) {
    const msgs = obj.messages.flatMap(m => m && typeof m === "object" ? [{ role: String((m as Record<string, unknown>).role ?? "system"), content: String((m as Record<string, unknown>).content ?? "").slice(0, 50000) }] : []).slice(0, 200);
    base.messages = msgs;
  }
  if (permissions.includes("world") && Array.isArray(obj.worldEntries)) {
    const entries = obj.worldEntries.flatMap(e => {
      if (!e || typeof e !== "object") return [];
      const r = e as Record<string, unknown>;
      if (typeof r.id !== "string" || typeof r.content !== "string") return [];
      return [{ id: r.id, content: r.content.slice(0, 50000), order: typeof r.order === "number" ? r.order : 0, enabled: r.enabled !== false }];
    }).slice(0, 200);
    base.worldEntries = entries;
  }
  return base;
}

const FORBIDDEN = /(?:importScripts|XMLHttpRequest|WebSocket|indexedDB|localStorage|sessionStorage|document|window|location|navigator|serviceWorker|SharedWorker|Worker\s*\(|fetch\s*\(|globalThis|self\s*\.|postMessage\s*\()/i;

export function validateExtensionScript(script: string): string | undefined {
  if (script.length > 20000) return "扩展脚本超过 20 KB。";
  if (FORBIDDEN.test(script)) return "扩展脚本包含被禁止的网络或宿主 API。";
  return undefined;
}

export function runExtensionScript(
  script: string,
  context: SandboxContext,
  timeoutMs = 1200,
  permissions: ExtensionPermission[] = ["text", "messages"],
): Promise<SandboxResult> {
  if (!script.trim()) return Promise.resolve({ text: context.text });
  const validationError = validateExtensionScript(script);
  if (validationError) return Promise.resolve({ text: context.text, error: validationError });
  const safeContext = {
    ...context,
    messages: permissions.includes("messages") ? context.messages : [],
    worldEntries: permissions.includes("world") ? context.worldEntries ?? [] : [],
  };
  return new Promise(resolve => {
    const worker = new Worker(new URL("./extension-sandbox-worker.ts", import.meta.url), { type: "module" });
    const timer = setTimeout(() => { worker.terminate(); resolve({ text: context.text, error: "扩展脚本运行超时。" }); }, timeoutMs);
    worker.onmessage = event => {
      clearTimeout(timer); worker.terminate();
      const payload = event.data as { raw?: unknown; error?: string };
      const sanitized = sanitizeSandboxResult(payload?.raw, permissions, context.text);
      if (payload?.error) sanitized.error = payload.error;
      resolve(sanitized);
    };
    worker.onerror = () => { clearTimeout(timer); worker.terminate(); resolve({ text: context.text, error: "扩展脚本运行失败。" }); };
    worker.postMessage({ script, context: safeContext });
  });
}
