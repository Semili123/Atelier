import { newQuickJSWASMModuleFromVariant, type QuickJSContext, type QuickJSHandle } from "quickjs-emscripten-core";
import releaseSyncVariant from "@jitl/quickjs-wasmfile-release-sync";

let modulePromise: ReturnType<typeof newQuickJSWASMModuleFromVariant> | undefined;
function loadQuickJSModule(): ReturnType<typeof newQuickJSWASMModuleFromVariant> {
  modulePromise ??= newQuickJSWASMModuleFromVariant(releaseSyncVariant);
  return modulePromise;
}

export interface ExtensionExecutorContext {
  hook: string;
  text: string;
  messages: Array<{ role: string; content: string }>;
  worldEntries?: Array<{ id: string; content: string; order: number; enabled: boolean }>;
  characterName?: string;
  userName?: string;
  generationType?: string;
}

export interface ExtensionExecutorResult {
  raw?: unknown;
  error?: string;
}

const MAX_MEMORY_BYTES = 24 * 1024 * 1024;
const MAX_STACK_BYTES = 512 * 1024;

function errorText(error: unknown): string {
  const raw = error instanceof Error ? error.message : String(error ?? "脚本错误");
  return raw.replace(/\s+/g, " ").trim().slice(0, 240) || "脚本错误";
}

/**
 * Runs untrusted JavaScript inside an isolated QuickJS WebAssembly VM.
 * No host network, DOM, Worker or Tauri APIs exist in the VM global scope.
 */
export async function executeExtensionScript(
  script: string,
  context: ExtensionExecutorContext,
  timeoutMs = 1200,
): Promise<ExtensionExecutorResult> {
  const budget = Number.isFinite(timeoutMs) ? Math.max(50, Math.min(5000, timeoutMs)) : 1200;
  let quickjs: Awaited<ReturnType<typeof loadQuickJSModule>>;
  try {
    quickjs = await loadQuickJSModule();
  } catch {
    return { error: "扩展隔离运行时（QuickJS WASM）初始化失败，已安全跳过。" };
  }

  const runtime = quickjs.newRuntime();
  runtime.setMemoryLimit(MAX_MEMORY_BYTES);
  runtime.setMaxStackSize(MAX_STACK_BYTES);
  const deadline = Date.now() + budget;
  let timedOut = false;
  runtime.setInterruptHandler(() => {
    if (Date.now() >= deadline) {
      timedOut = true;
      return true;
    }
    return false;
  });

  const vm = runtime.newContext();
  try {
    const contextLiteral = JSON.stringify(JSON.stringify(context));
    const scriptLiteral = JSON.stringify(`"use strict";\n${script}`);
    const bootstrap = `(() => {
      "use strict";
      const deepFreeze = (value) => {
        if (value && typeof value === "object" && !Object.isFrozen(value)) {
          Object.freeze(value);
          for (const key of Object.keys(value)) deepFreeze(value[key]);
        }
        return value;
      };
      const context = deepFreeze(JSON.parse(${contextLiteral}));
      const run = new Function("context", ${scriptLiteral});
      const result = run(context);
      if (result && typeof result.then === "function") {
        throw new TypeError("扩展脚本必须同步返回结果，不支持 Promise。");
      }
      const json = JSON.stringify(result === undefined ? null : result);
      if (typeof json !== "string") throw new TypeError("扩展脚本返回值无法序列化。");
      return json;
    })()`;

    const handle = contextSafeEval(vm, bootstrap);
    try {
      const dumped = vm.dump(handle);
      if (typeof dumped !== "string") return { error: "扩展脚本未返回有效结果。" };
      return { raw: JSON.parse(dumped) };
    } finally {
      handle.dispose();
    }
  } catch (error) {
    return { error: timedOut ? "扩展脚本超出 CPU 时间预算，已终止。" : errorText(error) };
  } finally {
    vm.dispose();
    runtime.dispose();
  }
}

function contextSafeEval(vm: QuickJSContext, code: string): QuickJSHandle {
  // unwrapResult consumes the error wrapper (and disposes it) on failure.
  return vm.unwrapResult(vm.evalCode(code, "atelier-extension.js"));
}
