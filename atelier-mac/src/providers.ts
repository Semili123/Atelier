/** 模型平台增删改、模型同步与快捷指令执行。 */
import type { QuickCommand } from "./command-market.ts";
import { deleteSecret, listModels, saveSecret, secretAccount } from "./bridge.ts";
import { makeProviderFromTemplate, PROVIDER_TEMPLATES } from "./state.ts";
import { state, secrets, editingProviderId, draft, chatError, commandMarket, pendingCommand, showAddProvider, streaming, providerDrafts, syncMessages, syncingProviders, set, scheduleSave } from "./app-state.ts";
import { activeSession, editingProvider, providerKey, providerDraft } from "./app-domain.ts";
import { sendMessage } from "./streaming.ts";
import { render } from "./app-render.ts";

export async function saveProviderDraft(id: string): Promise<boolean> {
  const provider = state.providers.find((p) => p.id === id);
  if (!provider) return false;
  const form = providerDraft(provider);
  const baseUrl = form.baseUrl.trim().replace(/\/+$/, "");
  try {
    const url = new URL(baseUrl);
    if (url.protocol !== "http:" && url.protocol !== "https:") throw new Error();
  } catch {
    syncMessages[id] = "请输入完整的 HTTP 或 HTTPS API 地址。";
    return false;
  }
  const key = form.apiKey.trim();
  if (key) {
    try {
      await saveSecret(secretAccount(id), key);
      secrets[id] = key;
      form.apiKey = "";
    } catch {
      syncMessages[id] = "密钥保存失败，请重试。";
      return false;
    }
  }
  provider.name = form.name.trim() || provider.name;
  provider.protocol = form.protocol;
  provider.baseUrl = baseUrl;
  form.name = provider.name;
  form.baseUrl = baseUrl;
  scheduleSave();
  return true;
}

export async function syncProviderModels(): Promise<void> {
  const id = editingProviderId;
  if (syncingProviders.has(id)) return;
  syncingProviders.add(id);
  syncMessages[id] = "";
  try {
    if (!await saveProviderDraft(id)) return;
    const provider = state.providers.find((p) => p.id === id);
    if (!provider) return;
    render();
    const models = await listModels(provider.baseUrl, providerKey(id), provider.protocol);
    if (!state.providers.some((p) => p.id === id)) return;
    if (!models.length) {
      syncMessages[id] = "接口返回空列表，已保留现有模型。";
      return;
    }
    provider.models = [...new Set(models)].sort((a, b) => a.localeCompare(b));
    if (state.settings.activeProviderId === id && !provider.models.includes(state.settings.activeModel)) {
      state.settings.activeModel = provider.models[0];
    }
    syncMessages[id] = `已同步 ${provider.models.length} 个模型。`;
    scheduleSave();
  } catch (error) {
    syncMessages[id] = error instanceof Error ? error.message : String(error);
  } finally {
    syncingProviders.delete(id);
    render();
  }
}

export function addProviderFromTemplate(key: string): void {
  const template = PROVIDER_TEMPLATES.find((t) => t.key === key);
  if (!template) return;
  const provider = makeProviderFromTemplate(template);
  state.providers.push(provider);
  set.editingProviderId(provider.id);
  provider.models = [];
  set.showAddProvider(false);
  set.chatError("");
  render();
  scheduleSave();
  document.getElementById("platform-editor")?.scrollIntoView({ block: "start" });
  const keyInput = document.getElementById("api-key-input") as HTMLInputElement | null;
  keyInput?.focus({ preventScroll: true });
}

export function useEditingProvider(): void {
  const provider = editingProvider();
  state.settings.activeProviderId = provider.id;
  if (!provider.models.includes(state.settings.activeModel)) {
    state.settings.activeModel = provider.models[0] ?? "";
  }
  set.chatError("");
  render();
  scheduleSave();
}

export function deleteEditingProvider(): void {
  if (state.providers.length <= 1) return;
  const provider = editingProvider();
  state.providers = state.providers.filter((p) => p.id !== provider.id);
  delete providerDrafts[provider.id];
  delete syncMessages[provider.id];
  delete secrets[provider.id];
  void deleteSecret(secretAccount(provider.id));
  const fallback = state.providers[0];
  set.editingProviderId(fallback.id);
  if (state.settings.activeProviderId === provider.id) {
    state.settings.activeProviderId = fallback.id;
    state.settings.activeModel = fallback.models[0] ?? "";
  }
  set.chatError("");
  render();
  scheduleSave();
}

export function executeCommand(command: QuickCommand, input = ""): void {
  if (streaming || !state.characters.length) return;
  if (command.mode === "script") {
    set.commandMarket(null);
    const scriptText = [command.text.trim(), input.trim()].filter(Boolean).join("\n");
    void import("./stscript-controller.ts").then(m => m.executeStScriptOnSession(activeSession(), scriptText));
    render();
    return;
  }
  const text = [command.text.trim(), input.trim()].filter(Boolean).join("\n") || `（${command.name}）`;
  set.commandMarket(null);
  if (command.mode === "fill") {
    set.draft([draft.trim(), text].filter(Boolean).join("\n"));
    set.pendingCommand({ command: structuredClone(command), sessionId: activeSession().id });
    render();
    document.getElementById("composer-input")?.focus();
  } else {
    render();
    void sendMessage(command, text);
  }
}
