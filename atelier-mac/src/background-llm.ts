/** 后台非流式模型调用：复用 Tauri chat_stream 通道按独立 streamId 收集完整文本，不占用主对话 streaming 状态。 */
import { startChatStream, type StreamController } from "./bridge.ts";
import { providerKey, providerIsReady } from "./app-domain.ts";
import { state } from "./app-state.ts";
import { newId } from "./state.ts";
import type { ProviderConfig } from "./state.ts";

export type CompleteMessages = Array<{ role: "system" | "user" | "assistant"; content: string }>;
export type CompleteRequestFn = (input: {
  providerId: string;
  model: string;
  messages: CompleteMessages;
  temperature?: number;
  maxTokens?: number;
  timeoutMs?: number;
}) => Promise<string>;

const activeBackground = new Set<StreamController>();

export function abortAllBackgroundRequests(): void {
  for (const controller of [...activeBackground]) controller.abort();
  activeBackground.clear();
}

function resolveProviderById(providerId: string): ProviderConfig {
  return state.providers.find(p => p.id === providerId) ?? state.providers[0];
}

export const completeWithModel: CompleteRequestFn = ({ providerId, model, messages, temperature = 0.8, maxTokens = 1600, timeoutMs = 90_000 }) => {
  return new Promise<string>((resolve, reject) => {
    const provider = resolveProviderById(providerId);
    if (!provider || !provider.baseUrl.trim()) {
      reject(new Error("后台模型所属的平台缺少 Base URL，请在「模型」设置中检查。"));
      return;
    }
    if (!model.trim()) {
      reject(new Error("未指定后台模型名称。"));
      return;
    }
    if (!providerIsReady(provider)) {
      reject(new Error(`平台「${provider.name}」尚未填写 API Key，请在设置中补齐后再试。`));
      return;
    }

    const streamId = newId("bg");
    let text = "";
    let settled = false;
    let controller: StreamController | null = null;
    const timer = window.setTimeout(() => {
      if (settled) return;
      settled = true;
      controller?.abort();
      activeBackground.delete(controller as StreamController);
      reject(new Error(`后台请求超时（${Math.round(timeoutMs / 1000)} 秒未返回），请重试或换用后台模型。`));
    }, timeoutMs);

    const finish = (kind: "done" | "aborted" | "error", message?: string) => {
      if (settled) return;
      settled = true;
      window.clearTimeout(timer);
      if (controller) activeBackground.delete(controller);
      if (kind === "done") {
        const clean = text.trim();
        if (!clean) reject(new Error("后台模型返回了空内容，请重试或检查模型是否支持该请求。"));
        else resolve(clean);
      } else if (kind === "aborted") {
        reject(new Error("后台请求已取消"));
      } else {
        reject(new Error(message || "后台模型请求失败"));
      }
    };

    controller = startChatStream({
      streamId,
      protocol: provider.protocol,
      baseUrl: provider.baseUrl.replace(/\/+$/, ""),
      apiKey: providerKey(provider.id),
      model,
      messages,
      temperature,
      maxTokens,
      // 后台 JSON 任务不启用深度思考参数，避免思考预算吞掉输出 token 或拖慢结算。
    }, {
      onDelta: chunk => { text += chunk; },
      onDone: () => finish("done"),
      onAborted: () => finish("aborted"),
      onError: message => finish("error", message),
    });
    activeBackground.add(controller);
  });
};
