export async function invoke<T>(cmd: string, args?: Record<string, unknown>): Promise<T> {
  const tauri = (globalThis as unknown as { window?: { __TAURI_INTERNALS__?: { invoke<T>(c: string, a?: Record<string, unknown>): Promise<T> } } }).window?.__TAURI_INTERNALS__;
  if (!tauri) throw new Error("Tauri 不可用");
  return tauri.invoke<T>(cmd, args);
}

export function isDesktop(): boolean {
  return Boolean((globalThis as unknown as { window?: { __TAURI_INTERNALS__?: unknown } }).window?.__TAURI_INTERNALS__);
}
