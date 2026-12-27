import { executeExtensionScript, type ExtensionExecutorContext } from "./extension-sandbox-executor.ts";

self.onmessage = async (event: MessageEvent<{ script: string; context: ExtensionExecutorContext; timeoutMs?: number }>) => {
  const { script, context, timeoutMs } = event.data ?? {};
  if (typeof script !== "string" || !context || typeof context !== "object") {
    self.postMessage({ error: "扩展请求格式无效。" });
    return;
  }
  try {
    const result = await executeExtensionScript(script, context, typeof timeoutMs === "number" ? timeoutMs : 1200);
    self.postMessage(result);
  } catch {
    self.postMessage({ error: "扩展沙盒执行失败。" });
  }
};
