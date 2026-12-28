/** 界面事件绑定：点击、输入、键盘与文件选择。 */
import { workspace, bindSplitters } from "./workspace.ts";
import { blankCommand } from "./command-market.ts";
import { logInWithName } from "./onboarding.ts";
import { modelPromptsFor } from "./model-prompts.ts";
import { updateWorldEntryField } from "./world-entry-form.ts";
import { parseResponseOptions } from "./response-options.ts";
import { handlePlayClick, handlePlayChange } from "./play-events.ts";
import { handlePlay2Click, handlePlay2Change } from "./play2-events.ts";
import { closeLightbox } from "./image-controller.ts";
import { stripRedactTags } from "../../atelier-core/src/redaction.ts";
import { applyConversationStyle, syncConversationStyleDisplay } from "./conversation-settings.ts";
import { SAMPLER_FIELDS } from "./sampler.ts";
import { EXTENSION_CATALOG, parseExtension } from "./extensions.ts";
import { parseAlternateGreetings, readWorldEntries, writeWorldEntry } from "./character-card.ts";
import { listSillyRepository, loadSillyFiles, parseSillyAssets } from "./silly-packages.ts";
import { runTextRules, type TextRule } from "./text-rules.ts";
import { readKnowledgeFile, renderDocuments } from "./knowledge.ts";
import { legacyPresetItems } from "../../atelier-core/src/prompt-presets.ts";
import { startPresetEditor, syncPresetSystemPrompt, movePromptItem, importPresetData, exportSillyPreset, redactDiagnostic } from "./prompt-manager.ts";
import type { Preset, WorldInfoEntry, WorldBook } from "../../atelier-core/src/types.ts";
import { createBackup, importStateBackup, saveCardFile, saveState, isTauri } from "./bridge.ts";
import { parseBackup, serializeBackup } from "./backup-panel.ts";
import { DEFAULT_ACCENT, applySessionGreeting, isHexColor, linkWorldBooksByName, newId, nowIso } from "./state.ts";
import { fromStRegexToTextRules, textRulesToStRegex } from "./text-rules.ts";
import { parseStChatFile, exportStChatFile } from "./chat-st.ts";
import { activeOwnerKey, activateSessionById, moveSessionToCharacter } from "./session-ops.ts";
import { activateCardVersion, ensureInitialVersion, recordCardVersion, renameCardVersion } from "./card-versions.ts";
import { readContextBindingForm, saveSessionContextBinding } from "./context-binding.ts";
import { createSession } from "./state.ts";
import { state, loginVisible, loginDraft, editingProviderId, editingPromptModel, knowledgeQuery, deletingDocId, promptPresetEditor, extensionTab, sillyRepo, sillyRepoInput, selectedRepoFiles, pendingSillyRemoval, pendingExtensionRemoval, draft, chatError, notice, characterEditor, deleteCharacterId, chatDialog, returnToChatManager, commandMarket, quickPanel, composerSelection, pendingCommand, experience, previewOpen, contextBindingOpen, rulesOpen, ruleDraft, ruleEditId, ruleSample, ruleResult, memoryQuery, showAddProvider, streaming, convQuery, stickBottom, syncMessages, requestDiagnostics, extensionRuntimeLogs, collapsedBranches, memoryJobs, root, set, scheduleSave } from "./app-state.ts";
import { escapeHtml } from "./format.ts";
import { convItems, displayAssistantText } from "./chat-view.ts";
import { setInspector, applyTheme, setAccent, setDialogueColor, closeInspectorTabFromBar, activateInspectorTabInBar } from "./inspector-view.ts";
import { showToast } from "./app-render.ts";
import { activeCharacter, activeSession, markMemoryDirty, editorWorldEntries, editingProvider, providerDraft, importedCommands, saveSessionDraft, restoreSessionDraft, newSession } from "./app-domain.ts";
import { fileToAvatar, fileToSceneImage, pickAvatarFor } from "./media.ts";
import { openCharacterEditor, newCharacterEditor, editorPromptPreview, applyWorldEntry, importCardFile, exportEditorCard, deleteCharacter } from "./character-editor.ts";
import { openExperience, saveExperience, summarizeSession, renderMemoryResults } from "./experience-view.ts";
import { archives, chatTitle, switchChat, createChatBranch } from "./chat-dialogs.ts";
import { autoGrow, abortStream, sendMessage, startResponse, switchMessageAlternative } from "./streaming.ts";
import { addManualCheckpoint, applyDeleteMessage, applyInPlaceMessageEdit, createEditedBranch, rollbackSessionToCheckpoint, undoSessionRollback } from "./story-ops.ts";
import { saveProviderDraft, syncProviderModels, addProviderFromTemplate, useEditingProvider, deleteEditingProvider, executeCommand } from "./providers.ts";
import { render } from "./app-render.ts";
import { markQuickPanelClosed } from "./motion.ts";

function changeSearch(open: boolean): void {
  workspace.searching = open;
  workspace.searchCollapsed.clear();
  workspace.focus = workspace.leftHidden = false;
  if (!open) set.convQuery("");
  render();
  if (open) document.querySelector<HTMLInputElement>("#conv-search")?.focus();
}

export function bindEvents(): void {
  bindSplitters();
  document.addEventListener("change", (event) => {
    if (handlePlayChange(event.target)) return;
    if (handlePlay2Change(event.target)) return;
    const el = event.target as HTMLSelectElement | null;
    if (el?.id === "group-speaker-select") { set.groupPreferredSpeaker(el.value); render(); return; }
    const target = event.target as HTMLElement | null;
    const ruleCheck = target?.dataset?.ruleCheck;
    if (rulesOpen && ruleCheck) {
      const rule = ruleDraft.find(r => r.id === ruleEditId);
      if (rule) {
        if (ruleCheck === "runOnPrompt") rule.runOnPrompt = (target as HTMLInputElement).checked;
        if (ruleCheck === "runOnDisplay") rule.runOnDisplay = (target as HTMLInputElement).checked;
        render();
      }
      return;
    }
    const scopeField = target?.dataset?.ruleField;
    if (rulesOpen && scopeField === "scope") {
      const rule = ruleDraft.find(r => r.id === ruleEditId);
      const value = (target as HTMLSelectElement).value;
      if (rule && (value === "assistant" || value === "user" || value === "both")) rule.scope = value;
      return;
    }
    const key = target?.dataset?.vectorSetting;
    if (!key) return;
    if (key === "vectorSearchEnabled") state.settings.vectorSearchEnabled = (target as HTMLInputElement).checked;
    else if (key === "vectorMode") state.settings.vectorMode = (target as HTMLSelectElement).value as "local" | "ollama" | "openai";
    else if (key === "vectorModel") state.settings.vectorModel = (target as HTMLInputElement).value.trim();
    else if (key === "vectorBaseUrl") state.settings.vectorBaseUrl = (target as HTMLInputElement).value.trim();
    scheduleSave();
    render();
  });

  for (const eventName of ["input", "change"]) document.addEventListener(eventName, event => {
    const el = event.target;
    if (el instanceof HTMLElement && el.closest(".sampler-panel")) {
      queueMicrotask(() => syncConversationStyleDisplay(state.settings, root));
    }
  });
  document.addEventListener("submit", (event) => {
    const form = event.target;
    if (!(form instanceof HTMLFormElement) || form.id !== "name-setup-form") return;
    event.preventDefault();
    const name = String(new FormData(form).get("name") ?? "");
    if (!logInWithName(state, name, newId("persona"))) {
      form.querySelector<HTMLInputElement>("input")?.focus();
      return;
    }
    set.loginVisible(false);
    void saveState(state);
    render();
  });
  document.addEventListener("contextmenu", (event) => {
    if (isTauri()) return; // 桌面端由 native-bridge.ts 弹出系统 NSMenu 原生上下文菜单
    const item = (event.target as HTMLElement).closest<HTMLElement>(".conv-item[data-id]");
    if (!item?.dataset.id) return;
    event.preventDefault();
    openCharacterEditor(item.dataset.id, "card");
  });
  document.addEventListener("click", async (event) => {
    const clicked = event.target as HTMLElement;
    if (!clicked.closest(".reader-menu")) document.querySelector(".reader-menu[open]")?.removeAttribute("open");
    if (!clicked.closest(".inspector-more")) document.querySelector(".inspector-more[open]")?.removeAttribute("open");
    if (quickPanel && !clicked.closest(".quick-panel, .composer-command")) {
      set.quickPanel(null);
      document.querySelector(".quick-panel")?.remove();
      document.querySelector("[data-action=toggle-quick-panel]")?.setAttribute("aria-expanded", "false");
      markQuickPanelClosed();
    }
    const openPicker = (event.target as HTMLElement).closest(".wrap-picker");
    document.querySelectorAll<HTMLDetailsElement>(".wrap-picker[open]").forEach((picker) => {
      if (picker !== openPicker) picker.open = false;
    });
    const target = (event.target as HTMLElement).closest<HTMLElement>("[data-action]");
    if (!target) return;
    const action = target.dataset.action;
    if (action === "toggle-left") {
      workspace.leftHidden = !workspace.focus && !workspace.leftHidden;
      workspace.focus = false; render(); return;
    }
    if (action === "toggle-right") {
      setInspector(workspace.focus || !state.inspectorOpen, "status"); return;
    }
    if (action === "focus-mode") { workspace.focus = !workspace.focus; render(); return; }
    if (action === "reader-gallery" || action === "reader-chat") {
      workspace.gallery = action === "reader-gallery"; render(); return;
    }
    if (action === "toggle-search") { changeSearch(!workspace.searching); return; }
    if (action === "sidebar-view") {
      workspace.sidebar = target.dataset.view === "pick" ? "pick" : target.dataset.view === "cards" ? "cards" : "history";
      changeSearch(false); return;
    }
    if (action === "fold-history" && target.dataset.key) {
      const expand = target.getAttribute("aria-expanded") !== "true";
      if (!convQuery.trim()) workspace.expanded.set(target.dataset.key, expand);
      else if (expand) workspace.searchCollapsed.delete(target.dataset.key);
      else workspace.searchCollapsed.add(target.dataset.key);
      const list = document.getElementById("conv-list");
      if (list) list.innerHTML = convItems();
      return;
    }
    if (action === "library-edit" && target.dataset.id) { openCharacterEditor(target.dataset.id, "card"); return; }
    if (action === "dismiss-error") { set.chatError(""); render(); return; }
    if (action === "copy-message") {
      const body = target.closest(".msg")?.querySelector<HTMLElement>(".msg-bubble, .msg-image-caption, .msg-dice-wrap");
      if (body) {
        try { await navigator.clipboard.writeText(body.innerText); showToast("已复制正文"); }
        catch { showToast("无法访问剪贴板，请选择正文手动复制"); }
      }
      return;
    }
    if (action === "start-card" && target.dataset.id && !streaming) {
      const id = target.dataset.id;
      if (!state.characters.some(c => c.id === id)) return;
      saveSessionDraft();
      state.activeGroupId = undefined;
      state.activeCharacterId = id;
      set.groupPreferredSpeaker(""); set.pendingCommand(null);
      restoreSessionDraft();
      workspace.gallery = workspace.searching = false;
      workspace.sidebar = "history";
      workspace.expanded.set(id, true);
      set.convQuery("");
      const current = activeSession();
      if (draft || current.messages.length > 1 || current.messages[0]?.role === "user" || current.title || current.mvu || current.play || current.updatedAt !== current.createdAt) {
        createChatBranch();
      } else {
        set.chatError(""); set.notice(""); set.stickBottom(true); scheduleSave(); render();
      }
      return;
    }
    if (action && handlePlayClick(action, target)) return;
    if (action && handlePlay2Click(action, target)) return;
    if (action === "toggle-tree-children") {
      const id = target.dataset.id ?? "";
      if (collapsedBranches.has(id)) collapsedBranches.delete(id); else collapsedBranches.add(id);
      render(); return;
    }
    if (action === "inspect-silly-repo") {
      try {
        const listing = await listSillyRepository(sillyRepoInput);
        set.sillyRepo(listing); set.selectedRepoFiles([]); render();
      } catch (error) { showToast(error instanceof Error ? error.message : "读取仓库失败"); }
      return;
    }
    if (action === "install-silly-repo" && sillyRepo) {
      const repo = sillyRepo;
      const files = repo.files.filter((_, i) => selectedRepoFiles.includes(String(i)));
      if (!files.length) { showToast("请先选择资源文件。"); return; }
      try {
        const id = newId("silly");
        const data = await loadSillyFiles(files, id);
        if (!data.rules.length && !data.commands.length) { showToast("所选文件没有可转换的正则或快捷回复。"); return; }
        (state.sillyPackages ??= []).push({ id, name: repo.name, source: repo.source, enabled: true,
          rules: data.rules, commands: data.commands });
        set.sillyRepo(undefined); set.selectedRepoFiles([]); set.extensionTab("installed"); scheduleSave(); render();
        showToast("已导入资源，跳过 " + data.skipped + " 条不支持的内容。");
      } catch (error) { showToast(error instanceof Error ? error.message : "导入失败"); }
      return;
    }
    if (action === "remove-silly-package") {
      const id = target.dataset.id ?? "";
      if (pendingSillyRemoval !== id) { set.pendingSillyRemoval(id); showToast("再次点击移除以确认。"); return; }
      state.sillyPackages = (state.sillyPackages ?? []).filter(p => p.id !== id);
      set.pendingSillyRemoval(""); scheduleSave(); render(); return;
    }

    if (action === "open-prompt-preview" && !streaming) { set.previewOpen(true); render(); return; }
    if (action === "close-prompt-preview") {
      if (target.classList.contains("modal-backdrop") && event.target !== target) return;
      set.previewOpen(false); render(); return;
    }
    if (action === "open-context-binding" && !streaming) { set.contextBindingOpen(true); render(); return; }
    if (action === "close-context-binding") {
      if (target.classList.contains("modal-backdrop") && event.target !== target) return;
      set.contextBindingOpen(false); render(); return;
    }
    if ((action === "save-context-binding" || action === "save-context-binding-preview") && !streaming) {
      const session = activeSession();
      if (!session || session.groupId) { showToast("群聊暂不支持会话级资料绑定"); return; }
      const card = state.characters.find(c => c.id === session.characterId);
      if (!card) return;
      saveSessionContextBinding(state, session, readContextBindingForm());
      scheduleSave();
      set.contextBindingOpen(false);
      if (action === "save-context-binding-preview") set.previewOpen(true);
      render();
      showToast(action === "save-context-binding-preview" ? "绑定已保存，已打开下一轮预览" : "会话资料绑定已保存，下一轮生效");
      return;
    }
    if (action === "open-rules") {
      set.ruleDraft(structuredClone(state.textRules ?? [])); set.rulesOpen(true); set.ruleEditId(null); set.ruleResult(""); render(); return;
    }
    if (action === "open-group-create") {
      set.chatDialog({ kind: "group-new" });
      render();
      return;
    }
    if (action === "create-group-confirm") {
      const name = (document.getElementById("group-name-input") as HTMLInputElement | null)?.value.trim() || "";
      const checked = [...new Set(Array.from(document.querySelectorAll<HTMLInputElement>('input[name="group-member"]:checked')).map(i => i.value))]
        .filter(id => state.characters.some(c => c.id === id));
      const strategy = (document.getElementById("group-strategy-select") as HTMLSelectElement | null)?.value === "mention" ? "mention" : "round_robin";
      if (!name) { showToast("请填写群聊名称"); return; }
      if (checked.length < 2) { showToast("群聊至少需要选择 2 位角色"); return; }
      saveSessionDraft();
      const group = { id: newId("group"), name, memberIds: checked, strategy: strategy as "round_robin" | "mention", createdAt: nowIso() };
      (state.groups ??= []).push(group);
      const first = state.characters.find(c => c.id === checked[0])!;
      const session = createSession(first, state.activePresetId, state.settings.activeModel);
      session.groupId = group.id;
      session.title = group.name;
      state.sessions[`group:${group.id}`] = session;
      state.activeGroupId = group.id;
      set.groupPreferredSpeaker("");
      set.pendingCommand(null);
      set.chatError("");
      set.notice("");
      restoreSessionDraft();
      set.chatDialog(null);
      set.stickBottom(true);
      scheduleSave();
      render();
      showToast(`群聊《${name}》已创建`);
      return;
    }
    if (action === "select-group" && target.dataset.id) {
      if (streaming) { showToast("请等待当前回复生成完成后再切换群聊"); return; }
      saveSessionDraft();
      workspace.gallery = false;
      state.activeGroupId = target.dataset.id;
      set.groupPreferredSpeaker("");
      set.pendingCommand(null);
      set.chatError("");
      set.notice("");
      restoreSessionDraft();
      set.stickBottom(true);
      render();
      scheduleSave();
      return;
    }
    if (action === "group-next-speaker" && !streaming) {
      const session = activeSession();
      if (session.groupId) void startResponse(session, undefined, undefined, undefined, "");
      return;
    }
    if (action === "group-open-members") {
      if (state.activeGroupId) { set.chatDialog({ kind: "group-members" }); render(); }
      return;
    }
    if (action === "group-add-member") {
      const g = state.groups?.find(x => x.id === state.activeGroupId);
      const sel = (document.getElementById("group-add-select") as HTMLSelectElement | null)?.value;
      if (g && sel && !g.memberIds.includes(sel) && state.characters.some(c => c.id === sel)) {
        g.memberIds.push(sel); scheduleSave(); render();
      }
      return;
    }
    if (action === "group-remove-member" && target.dataset.id) {
      const g = state.groups?.find(x => x.id === state.activeGroupId);
      if (g && g.memberIds.length > 1) { g.memberIds = g.memberIds.filter(id => id !== target.dataset.id); scheduleSave(); render(); }
      return;
    }
    if (action === "group-save-meta") {
      const g = state.groups?.find(x => x.id === state.activeGroupId);
      if (g) {
        const name = (document.getElementById("group-rename-input") as HTMLInputElement | null)?.value.trim();
        if (name) g.name = name;
        g.strategy = (document.getElementById("group-edit-strategy") as HTMLSelectElement | null)?.value === "mention" ? "mention" : "round_robin";
        if (state.sessions[`group:${g.id}`]) state.sessions[`group:${g.id}`].title = g.name;
      }
      set.chatDialog(null);
      scheduleSave();
      render();
      showToast("群设置已保存");
      return;
    }
    if (action === "search-jump" && target.dataset.sid) {
      if (streaming) { showToast("请等待当前回复生成完成后再切换游玩"); return; }
      saveSessionDraft();
      if (activateSessionById(state, target.dataset.sid)) {
        workspace.expanded.set(activeOwnerKey(state), true);
        set.chatDialog(null);
        set.groupPreferredSpeaker("");
        set.pendingCommand(null);
        restoreSessionDraft();
        workspace.gallery = false;
        set.chatError(""); set.notice("");
        set.stickBottom(!target.dataset.mid);
        set.highlightMessageId(target.dataset.mid ?? null);
        render();
        scheduleSave();
      }
      return;
    }
    if (action === "move-chat") {
      const srcId = (document.getElementById("move-source-session") as HTMLSelectElement | null)?.value;
      const dstId = (document.getElementById("move-target-char") as HTMLSelectElement | null)?.value;
      if (!srcId || !dstId) { showToast("请选择会话和目标角色"); return; }
      saveSessionDraft();
      if (moveSessionToCharacter(state, srcId, dstId)) {
        set.pendingCommand(null);
        set.chatError("");
        set.groupPreferredSpeaker("");
        restoreSessionDraft();
        set.chatDialog({ kind: "manage" });
        scheduleSave();
        render();
        showToast("会话已移动到目标角色");
      } else {
        restoreSessionDraft();
        showToast("无法移动：请选择不同的目标角色");
      }
      return;
    }
    if (action === "export-st-chat" && target.dataset.format) {
      const session = activeSession();
      const char = state.characters.find(c => c.id === session.characterId) ?? activeCharacter();
      const fmt = target.dataset.format === "jsonl" ? "jsonl" : "json";
      const charName = session.groupId ? (session.title || "群聊") : (char?.name || "角色");
      const fileBase = charName.replace(/[\\/:*?"<>|]/g, "_");
      const content = exportStChatFile(session, fmt, charName, session.personaName || "用户");
      void saveCardFile(`${fileBase}-chat.${fmt}`, new TextEncoder().encode(content)).then(ok => { if (ok) showToast("聊天记录已导出为 SillyTavern 格式"); });
      return;
    }
    if (rulesOpen && (action?.includes("rule"))) {
      if (action === "close-rules") {
        if (target.classList.contains("modal-backdrop") && event.target !== target) return;
        set.rulesOpen(false);
      } else if (action === "export-st-rules") {
        void saveCardFile("atelier-regex-scripts.json", new TextEncoder().encode(JSON.stringify(textRulesToStRegex(ruleDraft), null, 2))).then(ok => { if (ok) showToast("已导出 ST 正则 JSON"); });
      } else if (action === "new-rule") {
        const rule: TextRule = { id: newId("rule"), name: "新规则", pattern: "", flags: "gi", replacement: "", enabled: false, scope: "assistant" };
        ruleDraft.push(rule); set.ruleEditId(rule.id); set.ruleResult("");
      } else if (action === "edit-rule") { set.ruleEditId(target.dataset.id ?? null); set.ruleResult(""); }
      else if (action === "cancel-rule") {
        set.ruleDraft(structuredClone(state.textRules ?? [])); set.ruleEditId(null); set.ruleResult("");
      } else if (action === "delete-rule") {
        set.ruleDraft(ruleDraft.filter(r => r.id !== ruleEditId));
        state.textRules = structuredClone(ruleDraft); set.ruleEditId(null); scheduleSave();
      } else if (action === "save-rule" || action === "preview-rule") {
        const rule = ruleDraft.find(r => r.id === ruleEditId);
        if (!rule) return;
        if (!rule.name.trim() || !rule.pattern) { showToast("请填写名称和表达式。"); return; }
        const results = await runTextRules([{ text: ruleSample, role: rule.scope === "user" ? "user" : "assistant" }], [{ ...rule, enabled: true }]);
        set.ruleResult(results[0]?.error ?? results[0]?.text ?? "");
        if (action === "save-rule" && !results[0]?.error) {
          state.textRules = structuredClone(ruleDraft); set.ruleEditId(null); scheduleSave();
        }
      }
      render(); return;
    }
    if (action === "pin-search-memory" && experience) {
      const session = Object.values(state.sessions).find(s => s.id === experience?.sessionId);
      const message = session?.messages.find(m => m.id === target.dataset.id);
      const content = message?.contextContent ?? message?.content;
      if (content && !experience.memory.entries.some(e => e.content === content))
        experience.memory.entries.push({ id: newId("memory"), content, enabled: true });
      render(); return;
    }

    if (action === "choose-response-option" && !streaming) {
      const session = activeSession();
      const last = session.messages[session.messages.length - 1];
      if (last?.id !== target.dataset.id || last.role !== "assistant" || last.aborted) return;
      const rawChoice = parseResponseOptions(displayAssistantText(last.content)).options[Number(target.dataset.index)];
      const choice = rawChoice ? stripRedactTags(rawChoice) : "";
      if (!choice) return;
      set.draft([draft.trim(), choice].filter(Boolean).join("\n"));
      set.pendingCommand(null);
      set.quickPanel(null);
      render();
      const input = document.querySelector<HTMLTextAreaElement>("#composer-input");
      if (input) { input.focus(); input.setSelectionRange(input.value.length, input.value.length); autoGrow(input); }
      return;
    }
    if (action === "toggle-quick-panel" && !streaming) {
      if (quickPanel) set.quickPanel(null);
      else {
        const input = document.querySelector<HTMLTextAreaElement>("#composer-input");
        set.composerSelection([input?.selectionStart ?? draft.length, input?.selectionEnd ?? draft.length]);
        set.quickPanel({ tab: "phrases", editing: null, isNew: false });
      }
      render();
      return;
    }
    if (quickPanel && action?.startsWith("quick-")) {
      const id = target.dataset.id;
      if (action === "quick-tab") {
        quickPanel.tab = target.dataset.tab === "commands" ? "commands" : "phrases";
        quickPanel.editing = null;
      } else if (action === "quick-new") {
        quickPanel.editing = { id: newId("phrase"), name: "", text: "" };
        quickPanel.isNew = true;
      } else if (action === "quick-edit") {
        const phrase = state.quickPhrases?.find((p) => p.id === id);
        if (phrase) { quickPanel.editing = structuredClone(phrase); quickPanel.isNew = false; }
      } else if (action === "quick-cancel") {
        quickPanel.editing = null;
      } else if (action === "quick-delete") {
        document.querySelector<HTMLElement>('[data-action="quick-confirm-delete"]')?.removeAttribute("hidden");
        return;
      } else if (action === "quick-confirm-delete" && quickPanel.editing) {
        state.quickPhrases = (state.quickPhrases ?? []).filter((p) => p.id !== quickPanel?.editing?.id);
        quickPanel.editing = null;
        scheduleSave();
      } else if (action === "quick-save" && quickPanel.editing) {
        const phrase = quickPanel.editing;
        if (!phrase.name.trim() || !phrase.text.trim()) { showToast("请填写短语名称和文字。"); return; }
        const list = state.quickPhrases ??= [];
        const index = list.findIndex((p) => p.id === phrase.id);
        if (index < 0) list.push(phrase); else list[index] = phrase;
        quickPanel.editing = null;
        scheduleSave();
      } else if (action === "quick-insert") {
        const phrase = state.quickPhrases?.find((p) => p.id === id);
        if (!phrase) return;
        const start = Math.min(composerSelection[0], draft.length);
        const end = Math.min(composerSelection[1], draft.length);
        set.draft(draft.slice(0, start) + phrase.text + draft.slice(end));
        const caret = start + phrase.text.length - (phrase.text.endsWith("：）") ? 1 : 0);
        set.quickPanel(null);
        render();
        const input = document.querySelector<HTMLTextAreaElement>("#composer-input");
        if (input) { input.focus(); input.setSelectionRange(caret, caret); autoGrow(input); }
        return;
      } else if (action === "quick-run" || action === "quick-edit-command" || action === "quick-new-command") {
        const commands = structuredClone(state.quickCommands ?? []);
        const imported = importedCommands().find(c => c.id === id);
        const command = commands.find((c) => c.id === id) ?? imported;
        if (action === "quick-edit-command" && imported) commands.push({ ...structuredClone(imported), id: newId("command") });
        set.quickPanel(null);
        if (action === "quick-run" && command && command.mode !== "input") { executeCommand(command); return; }
        set.commandMarket({ commands, editing: action === "quick-new-command" ? blankCommand(newId("command")) :
          action === "quick-edit-command" && command ? (imported ? commands[commands.length - 1] : command) : null,
          runId: action === "quick-run" && command ? command.id : null, deleting: false, query: "" });
        render();
        return;
      } else return;
      render();
      return;
    }
    if (action === "open-command-market" && !streaming) {
      set.quickPanel(null);
      set.commandMarket({ commands: structuredClone(state.quickCommands ?? []), editing: null, runId: null, deleting: false, query: "" });
      render();
      return;
    }
    if (action === "clear-pending-command") {
      set.pendingCommand(null);
      render();
      return;
    }
    if (commandMarket && action?.includes("command")) {
      const market = commandMarket;
      const id = target.dataset.id;
      if (action === "close-command-market") {
        if (target.classList.contains("modal-backdrop") && event.target !== target) return;
        set.commandMarket(null);
      } else if (action === "new-command") {
        market.editing = blankCommand(newId("command"));
        market.deleting = false;
      } else if (action === "edit-command") {
        const command = market.commands.find((c) => c.id === id);
        if (command) market.editing = structuredClone(command);
        market.deleting = false;
      } else if (action === "cancel-command-edit") {
        market.editing = null;
        market.deleting = false;
      } else if (action === "command-mode" && market.editing) {
        const mode = target.dataset.mode;
        if (mode === "direct" || mode === "input" || mode === "fill" || mode === "script") market.editing.mode = mode;
      } else if (action === "save-command" && market.editing) {
        const command = market.editing;
        if (!command.name.trim() || (!command.text.trim() && !command.prompt.trim())) {
          showToast("请填写指令名，并填写发送文字或 AI 提示。");
          return;
        }
        command.name = command.name.trim();
        const index = market.commands.findIndex((c) => c.id === command.id);
        if (index < 0) market.commands.push(command);
        else market.commands[index] = command;
        state.quickCommands = structuredClone(market.commands);
        market.editing = null;
        market.deleting = false;
        scheduleSave();
      } else if (action === "delete-command") {
        market.deleting = true;
      } else if (action === "confirm-delete-command" && market.editing) {
        market.commands = market.commands.filter((c) => c.id !== market.editing?.id);
        state.quickCommands = structuredClone(market.commands);
        market.editing = null;
        market.deleting = false;
        scheduleSave();
      } else if (action === "run-command") {
        const command = market.commands.find((c) => c.id === id);
        if (!command) return;
        if (command.mode === "input") market.runId = command.id;
        else { executeCommand(command); return; }
      } else if (action === "cancel-command-run") {
        market.runId = null;
      } else if (action === "confirm-command-run") {
        const command = market.commands.find((c) => c.id === market.runId);
        const input = document.querySelector<HTMLTextAreaElement>("#command-input")?.value ?? "";
        if (command) executeCommand(command, input);
        return;
      } else return;
      render();
      return;
    }
    if (action === "open-profile") {
      openExperience("persona", true);
    } else if (action === "export-json" || action === "export-png") {
      void exportEditorCard(action === "export-json" ? "json" : "png");
    } else if (action === "open-experience") {
      openExperience(target.dataset.tab === "memory" ? "memory" : "persona");
    } else if (action === "close-experience") {
      if (target.classList.contains("modal-backdrop") && event.target !== target) return;
      set.experience(null);
      if (returnToChatManager) { set.chatDialog({ kind: "manage" }); set.returnToChatManager(false); }
      render();
    } else if (action === "save-experience" && experience) {
      if (saveExperience() !== undefined) {
        set.experience(null);
        if (returnToChatManager) { set.chatDialog({ kind: "manage" }); set.returnToChatManager(false); }
        render();
        showToast("设置已保存");
      } else render();
    } else if (action === "clear-portrait" && characterEditor) {
      characterEditor.card.portraitUrl = undefined;
      render();
    } else if (action === "edit-login-persona" && experience) {
      if (experience.personas.some(p => p.id === state.loginPersonaId)) experience.personaId = state.loginPersonaId ?? "";
      render();
    } else if (action === "new-persona" && experience) {
      const id = newId("persona");
      experience.personas.push({ id, name: "新身份", description: "", placement: "story", depth: 4 });
      experience.personaId = id;
      render();
    } else if (action === "delete-persona" && experience) {
      const id = experience.personaId;
      if (id === state.loginPersonaId) return;
      experience.personas = experience.personas.filter((p) => p.id !== id);
      if (experience.defaultPersonaId === id) experience.defaultPersonaId = "";
      if (experience.appliedPersonaId === id) { experience.appliedPersonaId = ""; experience.appliedChanged = true; }
      experience.personaId = "";
      render();
    } else if (action === "default-persona" && experience) {
      experience.defaultPersonaId = experience.defaultPersonaId === experience.personaId ? "" : experience.personaId;
      render();
    } else if (action === "clear-persona-avatar" && experience) {
      const persona = experience.personas.find((p) => p.id === experience?.personaId);
      if (persona) persona.avatarUrl = undefined;
      render();
    } else if (action === "conversation-style") {
      applyConversationStyle(state.settings, target.dataset.style ?? "");
      render();
      scheduleSave();
    } else if (action === "add-shared-memory" && experience) {
      experience.sharedMemories.push({ id: newId("memory"), content: "", enabled: true });
      render();
    } else if (action === "promote-memory" && experience) {
      const content = experience.summary.trim();
      if (content && !experience.sharedMemories.some((e) => e.content.trim() === content)) {
        experience.sharedMemories.push({ id: newId("memory"), content, enabled: true });
        render();
      }
    } else if (action === "remove-shared-memory" && experience) {
      experience.sharedMemories = experience.sharedMemories.filter((e) => e.id !== target.dataset.id);
      render();
    } else if (action === "add-memory" && experience) {
      experience.memory.entries.push({ id: newId("memory"), content: "", enabled: true });
      render();
    } else if (action === "remove-memory" && experience) {
      experience.memory.entries = experience.memory.entries.filter((e) => e.id !== target.dataset.id);
      render();
    } else if ((action === "summarize-memory" || action === "rebuild-memory") && experience) {
      const session = saveExperience();
      if (session) summarizeSession(experience.charId, session, action === "rebuild-memory" || Boolean(session.memory?.dirty));
      else render();
    } else if (action === "cancel-memory" && experience) {
      memoryJobs.get(experience.sessionId)?.abort();
    } else if (action === "manager-memory" && !streaming) {
      set.chatDialog(null);
      set.returnToChatManager(true);
      openExperience("memory");
    } else if (action === "manage-chats" && !streaming && state.characters.length) {
      set.chatDialog({ kind: "manage" });
      render();
    } else if (action === "close-chat-dialog") {
      if (target.classList.contains("modal-backdrop") && event.target !== target) return;
      set.chatDialog(null);
      render();
    } else if (action === "new-chat") {
      createChatBranch();
    } else if (action === "switch-chat") {
      if (target.dataset.id) switchChat(target.dataset.id);
    } else if (action === "rename-chat" && chatDialog?.kind === "manage") {
      const id = target.dataset.id;
      const session = [activeSession(), ...archives()].find((s) => s.id === id);
      const input = Array.from(document.querySelectorAll<HTMLInputElement>("[data-chat-title]"))
        .find((el) => el.dataset.chatTitle === id);
      if (session && input?.value.trim()) {
        session.title = input.value.trim();
        scheduleSave();
        showToast("对话名称已保存");
      }
    } else if (action === "ask-delete-chat" && target.dataset.id && !streaming) {
      set.chatDialog({ kind: "delete-chat", id: target.dataset.id });
      render();
    } else if (action === "edit-message" && target.dataset.id && !streaming) {
      set.chatDialog({ kind: "edit-message", id: target.dataset.id });
      render();
    } else if (action === "save-message" && chatDialog?.kind === "edit-message" && !streaming) {
      const session = activeSession();
      const value = (document.getElementById("message-editor") as HTMLTextAreaElement | null)?.value ?? "";
      if (applyInPlaceMessageEdit(session, (chatDialog as { id: string }).id, value)) {
        set.chatDialog(null);
        render();
        scheduleSave();
      }
    } else if ((action === "edit-message-branch" || action === "edit-branch-regenerate") && chatDialog?.kind === "edit-message" && !streaming) {
      const current = activeSession();
      const value = (document.getElementById("message-editor") as HTMLTextAreaElement | null)?.value ?? "";
      const msg = current.messages.find(m => m.id === (chatDialog as { id: string }).id);
      if (!msg) return;
      const mode = msg.role === "user" ? "edit-user" : "edit-assistant";
      const next = createEditedBranch(state, current, msg.id, value, mode);
      if (!next) { showToast("内容不能为空"); return; }
      saveSessionDraft();
      set.chatDialog(null);
      set.draft("");
      set.stickBottom(true);
      scheduleSave();
      if (action === "edit-branch-regenerate" && msg.role === "user") {
        render();
        void startResponse(next, undefined, undefined, next.messages.at(-1)?.id);
        return;
      }
      render();
      showToast("已在新分支中应用修改，原对话已完整保留在归档中");
    } else if (action === "add-checkpoint" && !streaming) {
      const session = activeSession();
      const input = document.getElementById("manual-checkpoint-label") as HTMLInputElement | null;
      addManualCheckpoint(session, input?.value ?? "");
      scheduleSave();
      render();
      showToast("检查点已保存");
    } else if (action === "rollback-checkpoint" && !streaming && target.dataset.id) {
      const session = activeSession();
      memoryJobs.get(session.id)?.abort();
      const result = rollbackSessionToCheckpoint(session, target.dataset.id);
      if (!result.ok) { showToast(result.error ?? "回退失败"); return; }
      set.chatDialog({ kind: "manage" });
      set.stickBottom(true);
      scheduleSave();
      render();
      showToast(`已回退到「${result.label ?? "检查点"}」，可点击「撤销回退」恢复`);
    } else if (action === "undo-rollback" && !streaming) {
      const session = activeSession();
      memoryJobs.get(session.id)?.abort();
      const result = undoSessionRollback(session);
      if (!result.ok) { showToast(result.error ?? "没有可撤销的回退"); return; }
      set.chatDialog({ kind: "manage" });
      scheduleSave();
      render();
      showToast("已撤销回退，恢复到回退前状态");
    } else if (action === "ask-delete-message" && target.dataset.id && !streaming) {
      set.chatDialog({ kind: "delete-message", id: target.dataset.id });
      render();
    } else if (action === "confirm-chat-delete" && chatDialog && (chatDialog.kind === "delete-message" || chatDialog.kind === "delete-chat") && !streaming) {
      const { kind, id } = chatDialog;
      if (kind === "delete-message") {
        const session = activeSession();
        applyDeleteMessage(session, id);
        set.chatDialog(null);
      } else if (kind === "delete-chat") {
        memoryJobs.get(id)?.abort();
        const list = archives();
        if (activeSession().id === id) {
          const next = list.shift() ?? newSession(activeCharacter(), activeSession().presetId, state.settings.activeModel);
          state.sessions[state.activeCharacterId] = next;
        } else {
          const index = list.findIndex((s) => s.id === id);
          if (index >= 0) list.splice(index, 1);
        }
        set.chatDialog({ kind: "manage" });
        set.draft("");
      } else return;
      render();
      scheduleSave();
    } else if (action === "fork-chat" && target.dataset.id) {
      set.chatDialog({ kind: "branch", id: target.dataset.id });
      render();
      document.getElementById("branch-title")?.focus();
    } else if (action === "confirm-branch" && chatDialog?.kind === "branch" && !streaming) {
      const title = document.querySelector<HTMLInputElement>("#branch-title")?.value;
      createChatBranch(chatDialog.id, title);
    } else if (action === "regenerate" && !streaming) {
      const session = activeSession();
      const last = session.messages[session.messages.length - 1];
      if (last?.role === "assistant") startResponse(session, last.id);
    } else if (action === "swipe-message" && !streaming) {
      const session = activeSession();
      const msg = session.messages.find((m) => m.id === target.dataset.id);
      if (msg?.alternatives?.length) {
        const index = Math.max(0, Math.min(msg.alternatives.length - 1, (msg.alternativeIndex ?? 0) + Number(target.dataset.step)));
        if (switchMessageAlternative(session, msg.id, index)) {
          render();
          scheduleSave();
        }
      }
    } else if (action === "ask-delete-character") {
      set.deleteCharacterId(target.dataset.id ?? null);
      render();
    } else if (action === "cancel-delete-character") {
      if (target.classList.contains("modal-backdrop") && event.target !== target) return;
      set.deleteCharacterId(null);
      render();
    } else if (action === "confirm-delete-character") {
      if (deleteCharacterId) deleteCharacter(deleteCharacterId);
    } else if (action === "clear-editor-avatar" && characterEditor) {
      characterEditor.card.avatarUrl = undefined;
      render();
    } else if (action === "close-character-editor") {
      if (target.classList.contains("modal-backdrop") && event.target !== target) return;
      set.characterEditor(null);
      render();
    } else if (action === "load-editor-preset" && characterEditor) {
      const select = document.getElementById("editor-preset") as HTMLSelectElement | null;
      const preset = state.presets.find((p) => p.id === select?.value);
      if (preset) {
        characterEditor.prompt.systemPrompt = preset.systemPrompt;
        characterEditor.prompt.authorNote = structuredClone(preset.authorNote);
        characterEditor.prompt.items = structuredClone(preset.items);
        characterEditor.prompt.promptOrder = structuredClone(preset.promptOrder);
        render();
      }
    } else if (action === "character-tab" && characterEditor) {
      const tab = target.dataset.tab;
      if (tab === "card" || tab === "prompt" || tab === "world" || tab === "versions") {
        if (characterEditor.entry && !applyWorldEntry()) { render(); return; }
        if (tab === "versions" && !characterEditor.isNew) {
          const live = state.characters.find(c => c.id === characterEditor?.card.id);
          if (live) ensureInitialVersion(state, live);
        }
        characterEditor.tab = tab;
        characterEditor.error = "";
        render();
      }
    } else if (action === "rename-version" && characterEditor && target.dataset.id) {
      const input = document.querySelector<HTMLInputElement>(`[data-version-name="${target.dataset.id}"]`);
      if (input && renameCardVersion(state, characterEditor.card.id, target.dataset.id, input.value)) {
        scheduleSave();
        render();
        showToast("版本名称已保存");
      } else showToast("版本名称需为 1–80 个字符");
    } else if (action === "preview-version" && characterEditor && target.dataset.id) {
      characterEditor.versionPreviewId = characterEditor.versionPreviewId === target.dataset.id ? undefined : target.dataset.id;
      render();
    } else if (action === "activate-version" && characterEditor && !streaming && target.dataset.id) {
      if (characterEditor.entry && !applyWorldEntry()) { render(); return; }
      const live = state.characters.find(c => c.id === characterEditor?.card.id);
      if (!live) return;
      const version = activateCardVersion(state, live, target.dataset.id);
      if (!version) { showToast("版本不存在"); return; }
      scheduleSave();
      openCharacterEditor(live.id, "versions");
      showToast(`已切换到「${version.name}」（未保存的编辑不会保留）`);
    } else if (action === "export-world-book" && characterEditor) {
      const name = characterEditor.books.find(b => b.id === characterEditor?.bookId)?.name || characterEditor.card.name || "世界书";
      const entries = editorWorldEntries(characterEditor).map(writeWorldEntry);
      const data = { name, entries: Object.fromEntries(entries.map((e, i) => [String(i), e])) };
      void saveCardFile(name.replace(/[\\/:*?"<>|]/g, "_") + ".json",
        new TextEncoder().encode(JSON.stringify(data, null, 2))).catch(() => showToast("世界书导出失败"));
    } else if (action === "publish-local-book" && characterEditor) {
      const book: WorldBook = {
        id: newId("book"), name: `${characterEditor.card.name || "角色"}的世界书`,
        entries: characterEditor.prompt.worldInfo,
      };
      characterEditor.prompt.worldInfo = [];
      characterEditor.books.push(book);
      characterEditor.bookId = book.id;
      characterEditor.card.worldBookIds = [...(characterEditor.card.worldBookIds ?? []), book.id];
      render();
    } else if (action === "new-shared-book" && characterEditor) {
      const book: WorldBook = { id: newId("book"), name: `共享书 ${characterEditor.books.length + 1}`, entries: [] };
      characterEditor.books.push(book);
      characterEditor.bookId = book.id;
      characterEditor.card.worldBookIds = [...(characterEditor.card.worldBookIds ?? []), book.id];
      characterEditor.deleteBookPending = false;
      render();
    } else if (action === "ask-delete-book" && characterEditor) {
      characterEditor.deleteBookPending = true;
      render();
    } else if (action === "confirm-delete-book" && characterEditor) {
      const id = characterEditor.bookId;
      characterEditor.books = characterEditor.books.filter((b) => b.id !== id);
      characterEditor.card.worldBookIds = (characterEditor.card.worldBookIds ?? []).filter((b) => b !== id);
      characterEditor.bookId = "";
      characterEditor.deleteBookPending = false;
      render();
    } else if (action === "new-world-entry" && characterEditor) {
      const nextOrder = editorWorldEntries(characterEditor).reduce((n, e) => Math.max(n, e.order), 0) + 1;
      characterEditor.entry = { id: newId("wi"), keys: [], content: "", order: nextOrder, enabled: true, recursive: true };
      characterEditor.error = "";
      render();
    } else if (action === "edit-world-entry" && characterEditor) {
      const entry = editorWorldEntries(characterEditor).find((e) => e.id === target.dataset.id);
      if (entry) {
        characterEditor.entry = structuredClone(entry);
        characterEditor.error = "";
        render();
      }
    } else if (action === "apply-world-entry" && characterEditor) {
      applyWorldEntry();
      render();
    } else if (action === "cancel-world-entry" && characterEditor) {
      characterEditor.entry = null;
      characterEditor.error = "";
      render();
    } else if (action === "delete-world-entry" && characterEditor?.entry) {
      const id = characterEditor.entry.id;
      const entries = editorWorldEntries(characterEditor);
      const index = entries.findIndex((e) => e.id === id);
      if (index >= 0) entries.splice(index, 1);
      characterEditor.entry = null;
      characterEditor.error = "";
      render();
    } else if (action === "save-character-editor" && characterEditor) {
      const editor = characterEditor;
      if (editor.entry && !applyWorldEntry()) { render(); return; }
      if (!editor.card.name.trim()) {
        editor.error = "角色名称不能为空。";
        editor.tab = "card";
        render();
        return;
      }
      editor.card.name = editor.card.name.trim();
      editor.card.promptConfig = structuredClone(editor.prompt);
      state.worldBooks = structuredClone(editor.books);
      linkWorldBooksByName(state.characters, state.worldBooks);
      const bookIds = new Set(editor.books.map((book) => book.id));
      for (const card of state.characters) {
        if (card.worldBookIds) card.worldBookIds = card.worldBookIds.filter((id) => bookIds.has(id));
      }
      editor.card.updatedAt = nowIso();
      if (editor.isNew) {
        state.characters.push(editor.card);
        ensureInitialVersion(state, editor.card);
        state.sessions[editor.card.id] = newSession(editor.card, state.activePresetId, state.settings.activeModel);
        state.activeGroupId = undefined;
        state.activeCharacterId = editor.card.id;
        set.convQuery("");
        set.stickBottom(true);
      } else {
        const index = state.characters.findIndex((c) => c.id === editor.card.id);
        if (index >= 0) state.characters[index] = editor.card;
        recordCardVersion(state, editor.card, "save");
      }
      scheduleSave();
      set.characterEditor(null);
      render();
      showToast("角色设定已保存");
    } else if (action === "select-character") {
      if (streaming) { showToast("请等待当前回复生成完成后再切换人物卡"); return; }
      const id = target.dataset.id;
      if (id === state.activeCharacterId && !state.activeGroupId && workspace.gallery) {
        workspace.gallery = false; render(); return;
      }
      workspace.gallery = false;
      if (id && (id !== state.activeCharacterId || state.activeGroupId)) {
        saveSessionDraft();
        set.pendingCommand(null);
        state.activeGroupId = undefined;
        state.activeCharacterId = id;
        restoreSessionDraft();
        set.chatError("");
        set.notice("");
        set.stickBottom(true);
        render();
        scheduleSave();
      }
    } else if (action === "pick-avatar") {
      const id = target.dataset.id;
      if (id) pickAvatarFor(id);
    } else if (action === "edit-current-character") {
      openCharacterEditor(state.activeCharacterId, "card");
    } else if (action === "close-settings" || action === "open-settings") {
      setInspector(true, action === "open-settings" ? "api" : "status");
    } else if (action === "close-inspector-tab") {
      const tab = target.dataset.tab;
      if (tab && tab !== "close") {
        const valid = ["status","library","play","story","gallery","cardlab","api","appearance","generation","memory","extensions","prompts","diagnostics","data"];
        if (valid.includes(tab)) closeInspectorTabFromBar(tab as Parameters<typeof closeInspectorTabFromBar>[0]);
      }
    } else if (action === "settings-tab") {
      const tab = target.dataset.tab;
      target.closest("details.inspector-more")?.removeAttribute("open");
      if (tab === "status" || tab === "library" || tab === "play" || tab === "story" || tab === "gallery" || tab === "cardlab" || tab === "api" || tab === "appearance" || tab === "generation" || tab === "memory" || tab === "extensions" || tab === "prompts" || tab === "diagnostics" || tab === "data") {
        activateInspectorTabInBar(tab);
        setInspector(true, tab);
      }
    } else if (action === "create-backup") {
      void createBackup()
        .then(name => showToast(`备份完成：${name}`))
        .catch(error => showToast(`备份失败：${error instanceof Error ? error.message : String(error)}`));
    } else if (action === "export-backup") {
      const stamp = new Date().toISOString().replaceAll(":", "-").replace(/\..+$/, "Z");
      void saveCardFile(`atelier-backup-${stamp}.json`, new TextEncoder().encode(serializeBackup(state)))
        .then(() => showToast("备份已导出。"))
        .catch(() => showToast("备份导出失败"));
    } else if (action === "edit-prompt-preset") {
      const preset = state.presets.find(p => p.id === target.dataset.id);
      if (preset) { set.promptPresetEditor(startPresetEditor(preset)); render(); }
    } else if (action === "use-prompt-preset" && promptPresetEditor) {
      const id = target.dataset.id ?? promptPresetEditor.presetId;
      if (state.presets.some(p => p.id === id)) { activeSession().presetId = id; state.activePresetId = id; scheduleSave(); render(); }
    } else if (action === "new-prompt-preset") {
      const preset: Preset = { id: newId("preset"), name: "新提示词预设", systemPrompt: "", worldInfo: [], contextBudgetRatio: .25, items: legacyPresetItems({ id: "", name: "", systemPrompt: "", worldInfo: [], contextBudgetRatio: .25 }) };
      state.presets.push(preset); set.promptPresetEditor(startPresetEditor(preset)); scheduleSave(); render();
    } else if (action === "duplicate-prompt-preset" && promptPresetEditor) {
      const source = state.presets.find(p => p.id === promptPresetEditor?.presetId);
      if (source) { const preset = structuredClone({ ...source, id: newId("preset"), name: source.name + " 副本" }); state.presets.push(preset); set.promptPresetEditor(startPresetEditor(preset)); scheduleSave(); render(); }
    } else if (action === "delete-prompt-preset" && promptPresetEditor) {
      if (state.presets.length <= 1) { showToast("至少保留一个预设。"); return; }
      if (target.dataset.confirmed !== "true") { target.dataset.confirmed = "true"; target.textContent = "再次点击确认删除"; return; }
      state.presets = state.presets.filter(p => p.id !== promptPresetEditor?.presetId);
      for (const session of Object.values(state.sessions)) if (session.presetId === promptPresetEditor.presetId) session.presetId = state.presets[0].id;
      if (state.activePresetId === promptPresetEditor.presetId) state.activePresetId = state.presets[0].id;
      set.promptPresetEditor(null); scheduleSave(); render();
    } else if (action === "reset-prompt-preset" && promptPresetEditor) {
      const preset = state.presets.find(p => p.id === promptPresetEditor?.presetId);
      if (preset) { promptPresetEditor.items = legacyPresetItems(preset); promptPresetEditor.selectedId = undefined; render(); }
    } else if (action === "add-prompt-item" && promptPresetEditor) {
      const id = newId("prompt"); promptPresetEditor.items.push({ id, name: "自定义提示词", content: "", enabled: true, order: 0, role: "system", kind: "static" });
      promptPresetEditor.selectedId = id; render();
    } else if (action === "move-prompt-item" && promptPresetEditor) {
      movePromptItem(promptPresetEditor, target.dataset.id ?? "", Number(target.dataset.step)); render();
    } else if (action === "select-prompt-item" && promptPresetEditor) {
      promptPresetEditor.selectedId = target.dataset.id; render();
    } else if (action === "delete-prompt-item" && promptPresetEditor) {
      promptPresetEditor.items = promptPresetEditor.items.filter(i => i.id !== target.dataset.id); promptPresetEditor.selectedId = undefined; render();
    } else if (action === "export-prompt-preset" && promptPresetEditor) {
      const preset = state.presets.find(p => p.id === promptPresetEditor?.presetId);
      if (preset) void saveCardFile(preset.name.replace(/[\\/:*?"<>|]/g, "_") + ".json", new TextEncoder().encode(JSON.stringify(exportSillyPreset(preset), null, 2))).catch(() => showToast("导出失败"));
    } else if (action === "clear-diagnostics") {
      requestDiagnostics.length = 0; render();
    } else if (action === "export-diagnostic") {
      const item = requestDiagnostics.find(d => d.requestId === target.dataset.id);
      if (item) void saveCardFile("atelier-diagnostic.json", new TextEncoder().encode(redactDiagnostic(item))).catch(() => showToast("诊断导出失败"));
    } else if (action === "import-knowledge") {
      document.getElementById("rag-file")?.click();
    } else if (action === "rag-scope") {
      const doc = state.ragDocuments?.find(d => d.id === target.dataset.id);
      if (!doc) return;
      doc.characterId = doc.characterId ? undefined : state.activeCharacterId;
      doc.updatedAt = nowIso();
      scheduleSave(); render();
    } else if (action === "rag-remove") {
      set.deletingDocId(target.dataset.id ?? "");
      render();
    } else if (action === "cancel-rag-remove" || action === "confirm-rag-remove") {
      if (target.classList.contains("modal-backdrop") && event.target !== target) return;
      if (action === "confirm-rag-remove" && deletingDocId) {
        state.ragDocuments = (state.ragDocuments ?? []).filter(doc => doc.id !== deletingDocId);
        if (!state.ragDocuments.length) set.knowledgeQuery("");
        scheduleSave();
      }
      set.deletingDocId("");
      render();
    } else if (action === "extension-tab") {
      const tab = target.dataset.tab;
      if (tab === "installed" || tab === "catalog" || tab === "import") set.extensionTab(tab);
      set.pendingExtensionRemoval("");
      render();
    } else if (action === "extension-install") {
      const item = EXTENSION_CATALOG.find(e => e.id === target.dataset.id);
      const installed = state.extensions ??= [];
      if (item && !installed.some(e => e.id === item.id)) {
        installed.push(structuredClone(item));
        set.extensionTab("installed");
        scheduleSave();
        render();
      }
    } else if (action === "extension-remove") {
      const id = target.dataset.id ?? "";
      if (pendingExtensionRemoval !== id) {
        set.pendingExtensionRemoval(id);
        showToast("再次点击移除以确认。");
      } else {
        state.extensions = (state.extensions ?? []).filter(e => e.id !== id);
        delete extensionRuntimeLogs[id];
        set.pendingExtensionRemoval("");
        scheduleSave();
        render();
      }
    } else if (action === "extension-export") {
      const item = state.extensions?.find(e => e.id === target.dataset.id);
      if (item) void saveCardFile(item.id + ".atelier-extension.json",
        new TextEncoder().encode(JSON.stringify(item, null, 2))).catch(() => showToast("扩展导出失败"));
    } else if (action === "warm-night") {
      state.settings.themeMode = "dark";
      state.settings.accent = DEFAULT_ACCENT;
      state.settings.dialogueStyle = "accent";
      render();
      scheduleSave();
    } else if (action === "theme-mode") {
      const mode = target.dataset.mode;
      if (mode === "system" || mode === "light" || mode === "dark") {
        state.settings.themeMode = mode;
        render();
        scheduleSave();
      }
    } else if (action === "context-length") {
      const length = Number(target.dataset.length);
      if (length === 10240 || length === 16384 || length === 32768) {
        state.settings.contextLength = length;
        render();
        scheduleSave();
      }
    } else if (action === "dialogue-style") {
      const style = target.dataset.style;
      if (style === "normal" || style === "strong" || style === "accent" || style === "custom") {
        state.settings.dialogueStyle = style;
        render();
        scheduleSave();
      }
    } else if (action === "dialogue-color-preset") {
      if (target.dataset.color) setDialogueColor(target.dataset.color);
    } else if (action === "set-accent") {
      const color = target.dataset.color;
      if (color) setAccent(color);
    } else if (action === "send") {
      void sendMessage();
    } else if (action === "abort") {
      abortStream();
    } else if (action === "scroll-bottom") {
      const messagesEl = document.getElementById("messages");
      if (messagesEl) {
        set.stickBottom(true);
        messagesEl.scrollTo({ top: messagesEl.scrollHeight, behavior: "smooth" });
      }
    } else if (action === "new-character") {
      set.showAddProvider(false);
      newCharacterEditor();
    } else if (action === "open-add-provider") {
      set.showAddProvider(true);
      render();
    } else if (action === "add-provider-template") {
      const key = target.dataset.template;
      if (key) addProviderFromTemplate(key);
    } else if (action === "save-provider") {
      const id = editingProviderId;
      void saveProviderDraft(id).then((saved) => {
        if (saved) syncMessages[id] = "平台配置已保存。";
        render();
      });
    } else if (action === "sync-models") {
      void syncProviderModels();
    } else if (action === "add-manual-model") {
      const input = document.getElementById("manual-model") as HTMLInputElement | null;
      const model = input?.value.trim();
      const provider = editingProvider();
      if (model && !provider.models.includes(model)) {
        provider.models.push(model);
        set.editingPromptModel(model);
        render();
        const panel = root.querySelector<HTMLDetailsElement>(".model-prompt-panel");
        if (panel) panel.open = true;
        scheduleSave();
      }
    } else if (action === "add-model-prompt") {
      const provider = editingProvider();
      const model = target.dataset.model ?? "";
      if (!provider.models.includes(model)) return;
      const list = [...modelPromptsFor(provider.modelPrompts, model)];
      if (list.length >= 30) { showToast("每个模型最多保存 30 条提示词。"); return; }
      list.push({ id: newId("prompt"), name: "自定义提示词", content: "", enabled: false });
      provider.modelPrompts = { ...provider.modelPrompts, [model]: list };
      set.editingPromptModel(model);
      scheduleSave();
      render();
    } else if (action === "remove-model-prompt") {
      const provider = editingProvider();
      const model = target.dataset.model ?? "";
      if (modelPromptsFor(provider.modelPrompts, model).length) {
        provider.modelPrompts = { ...provider.modelPrompts,
          [model]: modelPromptsFor(provider.modelPrompts, model).filter(p => p.id !== target.dataset.id) };
        scheduleSave();
        render();
      }
    } else if (action === "edit-provider") {
      const id = target.dataset.id;
      if (id && state.providers.some((p) => p.id === id)) {
        set.editingProviderId(id);
        set.editingPromptModel("");
        render();
        document.getElementById("platform-editor")?.scrollIntoView({ block: "nearest", behavior: "smooth" });
      }
    } else if (action === "select-provider-model") {
      const provider = editingProvider();
      const model = target.dataset.model;
      if (model && provider.models.includes(model)) {
        set.editingPromptModel(model);
        state.settings.activeProviderId = provider.id;
        state.settings.activeModel = model;
        set.chatError("");
        render();
        scheduleSave();
      }
    } else if (action === "use-provider") {
      useEditingProvider();
    } else if (action === "delete-provider") {
      deleteEditingProvider();
    } else if (action === "close-modal") {
      if (event.target === target) {
          set.showAddProvider(false);
        render();
      }
    }
  });

  document.addEventListener("change", (event) => {
    if (handlePlayChange(event.target)) return;
    if (handlePlay2Change(event.target)) return;
    const sillyInput = event.target as HTMLInputElement;
    if (sillyInput.dataset.sillyToggle) {
      const pkg = state.sillyPackages?.find(p => p.id === sillyInput.dataset.sillyToggle);
      if (pkg) { pkg.enabled = sillyInput.checked; scheduleSave(); }
      return;
    }
    if (sillyInput.dataset.repoFile !== undefined) {
      const id = sillyInput.dataset.repoFile;
      set.selectedRepoFiles(sillyInput.checked ? [...new Set([...selectedRepoFiles, id])] : selectedRepoFiles.filter(x => x !== id));
      return;
    }
    if (sillyInput.dataset.docEnabled) {
      const doc = state.ragDocuments?.find(d => d.id === sillyInput.dataset.docEnabled);
      if (doc) {
        doc.enabled = sillyInput.checked;
        doc.updatedAt = nowIso();
        scheduleSave(); render();
      }
      return;
    }
    if (sillyInput.id === "rag-file") {
      const file = sillyInput.files?.[0];
      sillyInput.value = "";
      if (!file) return;
      if (file.size > 8 * 1024 * 1024) { showToast("知识库文件不能超过 8 MB。"); return; }
      void file.text().then(body => {
        const parsed = readKnowledgeFile(file.name, body);
        const now = nowIso();
        (state.ragDocuments ??= []).unshift({ id: newId("rag"), ...parsed, tags: [], enabled: true, createdAt: now, updatedAt: now });
        set.knowledgeQuery("");
        scheduleSave(); render(); showToast("知识库文档已导入。");
      }).catch(error => showToast(error instanceof Error ? error.message : "知识库导入失败"));
      return;
    }
    if (sillyInput.id === "silly-file") {
      const file = sillyInput.files?.[0];
      if (!file) return;
      if (file.size > 2 * 1024 * 1024) { showToast("资源文件不能超过 2 MB。"); return; }
      void file.text().then(body => {
        const id = newId("silly");
        const data = parseSillyAssets(JSON.parse(body), id);
        if (!data.rules.length && !data.commands.length) throw new Error("没有可转换的正则或快捷回复。");
        (state.sillyPackages ??= []).push({ id, name: file.name.replace(/\.json$/i, ""), source: file.name,
          enabled: true, rules: data.rules, commands: data.commands });
        set.extensionTab("installed"); scheduleSave(); render();
        showToast("资源已导入，跳过 " + data.skipped + " 条不支持的内容。");
      }).catch(error => showToast(error instanceof Error ? error.message : "导入失败"));
      return;
    }

    const ruleInput = event.target as HTMLInputElement;
    if (rulesOpen && ruleInput.dataset.ruleToggle) {
      const rule = ruleDraft.find(r => r.id === ruleInput.dataset.ruleToggle);
      if (rule) {
        rule.enabled = ruleInput.checked;
        state.textRules = structuredClone(ruleDraft); scheduleSave();
      }
      return;
    }

    const el = event.target as HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement;
    if (el.dataset.action === "switch-greeting" && !streaming) {
      const session = activeSession();
      if (session.messages.length === 1 && session.messages[0].role === "assistant" &&
          applySessionGreeting(session, activeCharacter(), Number(el.value))) {
        set.notice("");
        render();
        scheduleSave();
      }
      return;
    }
    if (el.id === "preset-import") {
      const file = (el as HTMLInputElement).files?.[0];
      if (!file) return;
      if (file.size > 8 * 1024 * 1024) { showToast("预设文件不能超过 8 MB。"); return; }
      void file.text().then(text => {
        const imported = importPresetData(JSON.parse(text), file.name, newId("preset"));
        state.presets.push(imported.preset); set.promptPresetEditor(startPresetEditor(imported.preset)); scheduleSave(); render();
        showToast(`预设已导入。${imported.warnings.join(" ")}`);
      }).catch(error => showToast(error instanceof Error ? error.message : "预设导入失败"));
      return;
    }
    if (promptPresetEditor) {
      const preset = state.presets.find(p => p.id === promptPresetEditor?.presetId);
      if (el.hasAttribute("data-preset-tokenizer") && preset) {
        preset.tokenizer = el.value === "cl100k_base" || el.value === "o200k_base" ? el.value : undefined;
        scheduleSave(); return;
      }
      if (el.hasAttribute("data-preset-sampling") && preset) {
        preset.usePresetSampling = (el as HTMLInputElement).checked; scheduleSave(); return;
      }
      if (el.id === "prompt-preset-name" && preset) { preset.name = el.value; scheduleSave(); return; }
      if (el.dataset.promptToggle) {
        const item = promptPresetEditor.items.find(i => i.id === el.dataset.promptToggle);
        if (item) item.enabled = (el as HTMLInputElement).checked;
      }
      const field = el.dataset.promptItemField;
      const item = promptPresetEditor.items.find(i => i.id === promptPresetEditor?.selectedId);
      if (field && item) {
        if (field === "name" || field === "content") item[field] = el.value;
        else if (field === "role" && (el.value === "system" || el.value === "user" || el.value === "assistant")) item.role = el.value;
        else if (field === "position" && (el.value === "top" || el.value === "bottom" || el.value === "depth")) item.position = el.value;
        else if (field === "depth" || field === "joins") item[field] = Math.max(0, Math.min(field === "joins" ? 2 : 999, Math.floor(Number(el.value) || 0)));
      }
      if (preset) { preset.items = structuredClone(promptPresetEditor.items); preset.promptOrder = undefined; syncPresetSystemPrompt(promptPresetEditor, preset); scheduleSave(); }
      if (el.dataset.promptToggle || field === "position") render();
      return;
    }
    if (el.id === "dialogue-hex") {
      if (isHexColor(el.value)) setDialogueColor(el.value);
      else el.value = state.settings.dialogueColor ?? state.settings.accent;
      el.removeAttribute("aria-invalid");
      return;
    }
    if (el.id === "prompt-model-select") {
      set.editingPromptModel(el.value);
      render();
      return;
    }
    if (el.dataset.modelPromptEnable) {
      const item = modelPromptsFor(editingProvider().modelPrompts, el.dataset.model ?? "").find(p => p.id === el.dataset.modelPromptEnable);
      if (item) { item.enabled = (el as HTMLInputElement).checked; scheduleSave(); }
      return;
    }
    if (el.id === "backup-import-file") {
      const input = el as HTMLInputElement;
      const file = input.files?.[0];
      input.value = "";
      if (!file) return;
      if (file.size > 64 * 1024 * 1024) { showToast("备份文件不能超过 64 MB。"); return; }
      void file.text().then(async (text) => {
        const raw = parseBackup(text);
        await createBackup().catch(() => undefined);
        set.state(await importStateBackup(raw));
        set.characterEditor(null);
        set.promptPresetEditor(null);
        applyTheme();
        render();
        showToast("备份已导入。");
      }).catch((error: unknown) => showToast(`导入失败：${error instanceof Error ? error.message : String(error)}`));
      return;
    }
    if (el.id === "st-chat-import-file") {
      const input = el as HTMLInputElement;
      const file = input.files?.[0];
      input.value = "";
      if (!file) return;
      void file.text().then(text => {
        const parsed = parseStChatFile(text);
        // 按 character_name 匹配角色（优先 extensions.world / name）
        const matched = state.characters.find(c => c.name === parsed.characterName);
        const targetChar = matched ?? activeCharacter();
        if (!targetChar) throw new Error("请先创建一个角色");
        saveSessionDraft();
        const prev = state.sessions[targetChar.id];
        state.chatArchives ??= {};
        if (prev) (state.chatArchives[targetChar.id] ??= []).unshift(prev);
        const s = createSession(targetChar, targetChar.promptConfig ? state.activePresetId : state.activePresetId, state.settings.activeModel);
        s.id = newId("session");
        const cleanTitle = file.name.replace(/\.(jsonl|json)$/i, "").slice(0, 60);
        s.title = cleanTitle || undefined;
        s.messages = parsed.messages;
        s.createdAt = parsed.createdAt;
        s.updatedAt = nowIso();
        s.chatMetadata = parsed.chatMetadata;
        s.sourceChatHeader = parsed.header;
        s.personaName = parsed.userName || undefined;
        if (parsed.chatMetadata && (parsed.chatMetadata as any).branch_from) s.branchFrom = (parsed.chatMetadata as any).branch_from;
        state.sessions[targetChar.id] = s;
        state.activeGroupId = undefined;
        state.activeCharacterId = targetChar.id;
        set.chatDialog({ kind: "manage" });
        restoreSessionDraft();
        scheduleSave();
        render();
        showToast(`已导入 ${parsed.messages.length} 条 ST 聊天记录（含多版本回复）${matched ? "" : "（未找到同名角色，已归入当前角色）"}`);
      }).catch(err => showToast(`聊天记录导入失败：${err instanceof Error ? err.message : String(err)}`));
      return;
    }
    if (el.id === "st-regex-import") {
      const input = el as HTMLInputElement;
      const file = input.files?.[0];
      input.value = "";
      if (!file) return;
      void file.text().then(text => {
        const imported = fromStRegexToTextRules(JSON.parse(text));
        if (!imported.length) { showToast("文件中没有可识别的 ST 正则脚本"); return; }
        ruleDraft.push(...imported);
        state.textRules = structuredClone(ruleDraft);
        scheduleSave();
        render();
        showToast(`已导入 ${imported.length} 条 ST 正则`);
      }).catch(() => showToast("正则 JSON 解析失败"));
      return;
    }
    if (el.id === "world-book-import" && characterEditor) {
      const editor = characterEditor;
      const file = (el as HTMLInputElement).files?.[0];
      if (!file) return;
      if (file.size > 8 * 1024 * 1024) { showToast("世界书文件不能超过 8 MB。"); return; }
      void file.text().then((text) => {
        const raw = JSON.parse(text);
        if (!raw || typeof raw !== "object" || !raw.entries || typeof raw.entries !== "object")
          throw new Error("世界书 JSON 缺少 entries。");
        const entries = readWorldEntries(raw);
        if (!entries.length) throw new Error("世界书没有可导入的条目。");
        if (characterEditor !== editor) return;
        const book: WorldBook = { id: newId("book"), name: typeof raw.name === "string" && raw.name.trim()
          ? raw.name.trim() : file.name.replace(/\.json$/i, ""), entries };
        editor.books.push(book);
        editor.bookId = book.id;
        editor.card.worldBookIds = [...(editor.card.worldBookIds ?? []), book.id];
        render();
        showToast("世界书已导入，请保存角色以保留。");
      }).catch((error: unknown) => showToast(error instanceof Error ? error.message : "世界书导入失败"));
      return;
    }
    if (el.id === "extension-file") {
      const file = (el as HTMLInputElement).files?.[0];
      if (!file) return;
      if (file.size > 2 * 1024 * 1024) { showToast("扩展文件不能超过 2 MB。"); return; }
      void file.text().then((text) => {
        const item = parseExtension(JSON.parse(text));
        const installed = state.extensions ??= [];
        if (installed.some(e => e.id === item.id)) { showToast("此扩展 ID 已安装，请先移除旧版。"); return; }
        installed.push(item);
        set.extensionTab("installed");
        scheduleSave();
        render();
        showToast("扩展已导入，请启用后使用。");
      }).catch((error: unknown) => showToast(error instanceof Error ? error.message : "扩展导入失败"));
      return;
    }
    if (el.dataset.extensionWorld) {
      const item = state.extensions?.find(e => e.id === el.dataset.extensionWorld);
      if (item?.script) {
        const checked = (el as HTMLInputElement).checked;
        const perms = new Set(item.permissions ?? ["text"]);
        if (checked) perms.add("world"); else perms.delete("world");
        item.permissions = [...perms] as import("./extensions.ts").ExtensionPermission[];
        scheduleSave();
      }
      return;
    }
    if (el.dataset.extensionHistory) {
      const item = state.extensions?.find(e => e.id === el.dataset.extensionHistory);
      if (item?.script) {
        const checked = (el as HTMLInputElement).checked;
        const perms = new Set(item.permissions ?? ["text"]);
        if (checked) perms.add("messages"); else perms.delete("messages");
        item.permissions = [...perms] as import("./extensions.ts").ExtensionPermission[];
        scheduleSave();
      }
      return;
    }
    if (el.dataset.extensionToggle) {
      const item = state.extensions?.find(e => e.id === el.dataset.extensionToggle);
      if (item) { item.enabled = (el as HTMLInputElement).checked; scheduleSave(); }
      return;
    }
    if (characterEditor?.entry && el.dataset.worldField === "position") {
      updateWorldEntryField(characterEditor.entry, "position", el.value);
      return;
    }
    if (characterEditor?.entry && el.dataset.worldField === "selectiveLogic") {
      if (["any", "all", "notAny", "notAll"].includes(el.value))
        characterEditor.entry.selectiveLogic = el.value as WorldInfoEntry["selectiveLogic"];
      return;
    }
    if (el.id === "character-import-file") {
      const input = el as HTMLInputElement;
      const file = input.files?.[0];
      input.value = "";
      if (file) void importCardFile(file);
      return;
    }
    if (el.id === "persona-select" && experience) {
      experience.personaId = el.value;
      render();
      return;
    }
    if (el.id === "applied-persona-select" && experience) {
      experience.appliedPersonaId = el.value;
      experience.appliedChanged = true;
      return;
    }
    if (["deepThinking", "memoryEnhancement", "ragEnabled"].includes(el.dataset.capability ?? "")) {
      const capability = el.dataset.capability as "deepThinking" | "memoryEnhancement" | "ragEnabled";
      state.settings[capability] = (el as HTMLInputElement).checked;
      render();
      scheduleSave();
      return;
    }
    if (el.hasAttribute("data-rag-topk")) {
      const value = Number.parseInt(el.value, 10);
      state.settings.ragTopK = Number.isFinite(value) ? Math.max(1, Math.min(20, value)) : 6;
      el.value = String(state.settings.ragTopK);
      scheduleSave();
      return;
    }
    if (el.hasAttribute("data-thinking-mode")) {
      state.settings.thinkingMode = el.value === "thinking" ? "thinking" : "effort";
      render();
      scheduleSave();
      return;
    }
    if (el.hasAttribute("data-thinking-effort")) {
      state.settings.thinkingEffort = el.value === "low" || el.value === "high" ? el.value : "medium";
      scheduleSave();
      return;
    }
    if (el.id === "persona-placement" && experience) {
      const persona = experience.personas.find((p) => p.id === experience?.personaId);
      if (persona && (el.value === "story" || el.value === "depth" || el.value === "none")) persona.placement = el.value;
      render();
      return;
    }
    if (el.id === "persona-avatar-file" && experience) {
      const current = experience;
      const persona = current.personas.find((p) => p.id === current.personaId);
      const file = (el as HTMLInputElement).files?.[0];
      if (file && persona) void fileToAvatar(file).then((url) => {
        if (experience !== current) return;
        persona.avatarUrl = url;
        render();
      }).catch((error) => showToast(error instanceof Error ? error.message : "头像处理失败"));
      return;
    }
    if (el.hasAttribute("data-use-temperature")) {
      (state.settings.sampler ??= {}).omitTemperature = !(el as HTMLInputElement).checked;
      render();
      scheduleSave();
      return;
    }
    if (el.hasAttribute("data-temperature-number")) {
      (el as HTMLInputElement).value = String(state.settings.temperature);
      return;
    }
    if (el.dataset.samplerNumber) {
      const field = SAMPLER_FIELDS.find((f) => f.key === el.dataset.samplerNumber);
      if (field) (el as HTMLInputElement).value = String(state.settings.sampler?.[field.key] ?? field.initial);
      return;
    }
    if (el.hasAttribute("data-extended-openai")) {
      (state.settings.sampler ??= {}).extendedOpenAI = (el as HTMLInputElement).checked;
      render();
      scheduleSave();
      return;
    }
    if (el.dataset.samplerEnable) {
      const field = SAMPLER_FIELDS.find((f) => f.key === el.dataset.samplerEnable);
      if (field) {
        const sampler = state.settings.sampler ??= {};
        if ((el as HTMLInputElement).checked) sampler[field.key] = field.initial;
        else delete sampler[field.key];
        render();
        scheduleSave();
      }
      return;
    }
    if (el.id === "editor-portrait-file" && characterEditor) {
      const editor = characterEditor;
      const file = (el as HTMLInputElement).files?.[0];
      if (file) void fileToSceneImage(file, 1400).then((url) => {
        if (characterEditor !== editor) return;
        editor.card.portraitUrl = url;
        render();
      }).catch((error) => showToast(error instanceof Error ? error.message : "图片处理失败"));
      return;
    }
    if (el.hasAttribute("data-shared-enabled") && experience) {
      const entry = experience.sharedMemories.find((e) => e.id === el.dataset.sharedEnabled);
      if (entry) entry.enabled = (el as HTMLInputElement).checked;
      return;
    }
    if (el.hasAttribute("data-memory-enabled") && experience) {
      const entry = experience.memory.entries.find((e) => e.id === el.dataset.memoryEnabled);
      if (entry) entry.enabled = (el as HTMLInputElement).checked;
      return;
    }
    if (el.id === "world-book-select" && characterEditor) {
      characterEditor.bookId = el.value;
      characterEditor.deleteBookPending = false;
      render();
      return;
    }
    if (el.hasAttribute("data-link-book") && characterEditor) {
      const ids = new Set(characterEditor.card.worldBookIds ?? []);
      if ((el as HTMLInputElement).checked) ids.add(characterEditor.bookId);
      else ids.delete(characterEditor.bookId);
      characterEditor.card.worldBookIds = [...ids];
      return;
    }
    if (el.id === "editor-avatar-file" && characterEditor) {
      const editor = characterEditor;
      const file = (el as HTMLInputElement).files?.[0];
      if (file) void fileToAvatar(file).then((url) => {
        if (characterEditor !== editor) return;
        editor.card.avatarUrl = url;
        render();
      }).catch((error) => showToast(error instanceof Error ? error.message : "头像处理失败"));
      return;
    }
    if (el.dataset.worldToggle && characterEditor) {
      const entry = editorWorldEntries(characterEditor).find((e) => e.id === el.dataset.worldToggle);
      if (entry) entry.enabled = (el as HTMLInputElement).checked;
      return;
    }
    if (el.dataset.apiField) {
      if (el.dataset.apiField === "protocol") {
        providerDraft(editingProvider()).protocol = el.value === "anthropic" || el.value === "ollama" || el.value === "kobold" ? el.value : "openai";
      }
      return;
    }
    const setting = el.dataset.setting;
    if (setting === "temperature") state.settings.temperature = Number(el.value);
    else {
      return;
    }
    render();
    scheduleSave();
  });

  document.addEventListener("input", (event) => {
    const repoField = event.target as HTMLInputElement;
    if (repoField.id === "silly-repo-url") {
      set.sillyRepoInput(repoField.value);
      if (sillyRepo) { set.sillyRepo(undefined); set.selectedRepoFiles([]); }
      return;
    }

    const input = event.target as HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement;
    if (rulesOpen && input.dataset.ruleField) {
      const rule = ruleDraft.find(r => r.id === ruleEditId);
      const key = input.dataset.ruleField;
      if (rule && (key === "name" || key === "pattern" || key === "flags" || key === "replacement")) rule[key] = input.value;
      if (rule && key === "scope" && (input.value === "assistant" || input.value === "user" || input.value === "both")) rule.scope = input.value;
      return;
    }
    if (rulesOpen && input.hasAttribute("data-rule-sample")) { set.ruleSample(input.value); return; }
    if (input.hasAttribute("data-memory-query") && experience) {
      set.memoryQuery(input.value);
      const el = document.getElementById("memory-search-results");
      if (el) el.innerHTML = renderMemoryResults();
      return;
    }

    const el = event.target as HTMLInputElement | HTMLTextAreaElement;
    if (el.dataset.modelPromptField) {
      const item = modelPromptsFor(editingProvider().modelPrompts, el.dataset.model ?? "").find(p => p.id === el.dataset.id);
      if (item && (el.dataset.modelPromptField === "name" || el.dataset.modelPromptField === "content")) {
        item[el.dataset.modelPromptField] = el.value;
        scheduleSave();
      }
      return;
    }
    if (el.id === "initial-user-name") { set.loginDraft(el.value); return; }
    if (el.hasAttribute("data-stop-sequences")) {
      (state.settings.sampler ??= {}).stopSequences = el.value.split("\n").map((s) => s.trim()).filter(Boolean).slice(0, 4);
      scheduleSave();
      return;
    }
    if (el.hasAttribute("data-temperature-number")) {
      const value = (el as HTMLInputElement).valueAsNumber;
      if (Number.isFinite(value)) {
        state.settings.temperature = Math.max(0, Math.min(2, value));
        const range = document.querySelector<HTMLInputElement>('[data-setting="temperature"]');
        if (range) range.value = String(state.settings.temperature);
        scheduleSave();
      }
      return;
    }
    if (el.dataset.samplerNumber) {
      const field = SAMPLER_FIELDS.find((f) => f.key === el.dataset.samplerNumber);
      const value = (el as HTMLInputElement).valueAsNumber;
      if (field && Number.isFinite(value)) {
        const bounded = Math.max(field.min, Math.min(field.max, value));
        (state.settings.sampler ??= {})[field.key] = field.step >= 1 ? Math.round(bounded) : bounded;
        const range = document.querySelector<HTMLInputElement>(`[data-sampler-value="${field.key}"]`);
        if (range) range.value = String(state.settings.sampler[field.key]);
        scheduleSave();
      }
      return;
    }
    if (quickPanel?.editing && el.dataset.phraseField) {
      if (el.dataset.phraseField === "name") quickPanel.editing.name = el.value;
      else if (el.dataset.phraseField === "text") quickPanel.editing.text = el.value;
      return;
    }
    if (commandMarket) {
      if (el.id === "command-search") {
        commandMarket.query = el.value;
        const query = el.value.trim().toLowerCase();
        document.querySelectorAll<HTMLElement>(".command-item").forEach((item) => {
          item.hidden = !(item.dataset.commandSearch ?? "").includes(query);
        });
        return;
      }
      const editor = commandMarket.editing;
      if (editor && el.dataset.commandField) {
        const key = el.dataset.commandField;
        if (key === "name" || key === "text" || key === "prompt") editor[key] = el.value;
        return;
      }
      if (editor && el.dataset.commandToggle) {
        const key = el.dataset.commandToggle;
        if (key === "rewrite" || key === "temporary" || key === "keepText" || key === "keepPrompt")
          editor[key] = (el as HTMLInputElement).checked;
        return;
      }
    }
    if (experience && el.dataset.personaField) {
      const persona = experience.personas.find((p) => p.id === experience?.personaId);
      if (persona) {
        if (el.dataset.personaField === "name") persona.name = el.value;
        else if (el.dataset.personaField === "description") persona.description = el.value;
        else if (el.dataset.personaField === "depth") persona.depth = Math.max(0, Math.min(100, Number(el.value) || 0));
      }
      return;
    }
    if (el.dataset.samplerValue) {
      const field = SAMPLER_FIELDS.find((f) => f.key === el.dataset.samplerValue);
      if (field) {
        (state.settings.sampler ??= {})[field.key] = Number(el.value);
        const number = document.querySelector<HTMLInputElement>(`[data-sampler-number="${field.key}"]`);
        if (number) number.value = el.value;
        scheduleSave();
      }
      return;
    }
    if (experience && el.dataset.expField) {
      const field = el.dataset.expField;
      if (field === "summary") {
        experience.summary = el.value;
        const promote = document.querySelector<HTMLButtonElement>('[data-action="promote-memory"]');
        if (promote) promote.disabled = !el.value.trim();
      }
      else if (field === "auto") experience.memory.auto = (el as HTMLInputElement).checked;
      return;
    }
    if (experience && el.dataset.sharedContent) {
      const entry = experience.sharedMemories.find((e) => e.id === el.dataset.sharedContent);
      if (entry) entry.content = el.value;
      return;
    }
    if (experience && el.dataset.memoryContent) {
      const entry = experience.memory.entries.find((e) => e.id === el.dataset.memoryContent);
      if (entry) entry.content = el.value;
      return;
    }
    if (characterEditor && el.hasAttribute("data-world-budget")) {
      characterEditor.prompt.worldBudgetRatio = Number(el.value);
      const label = document.getElementById("world-budget-label");
      if (label) label.textContent = `${Math.round(Number(el.value) * 100)}%`;
      return;
    }
    if (characterEditor && el.hasAttribute("data-book-name")) {
      const book = characterEditor.books.find((b) => b.id === characterEditor?.bookId);
      if (book) book.name = el.value;
      return;
    }
    if (characterEditor && el.dataset.editField) {
      const editor = characterEditor;
      const field = el.dataset.editField;
      if (field === "name" || field === "description" || field === "personality" ||
          field === "scenario" || field === "firstMessage") editor.card[field] = el.value;
      else if (field === "exampleDialogues") editor.card.exampleDialogues = el.value.split(/<START>/i).map(s => s.trim()).filter(Boolean);
      else if (field === "alternateGreetings") editor.card.alternateGreetings = parseAlternateGreetings(el.value);
      else if (field === "tags") editor.card.tags = [...new Set(el.value.split(/[,，]/).map((s) => s.trim()).filter(Boolean))];
      else if (field === "systemPrompt") editor.prompt.systemPrompt = el.value;
      else if (field === "authorNote") {
        editor.prompt.authorNote = el.value.trim()
          ? { content: el.value, depth: editor.prompt.authorNote?.depth ?? 1 } : undefined;
      } else if (field === "noteDepth" && editor.prompt.authorNote) {
        editor.prompt.authorNote.depth = Math.max(0, Math.floor(Number(el.value) || 0));
      } else if (field === "postHistory") {
        editor.prompt.postHistoryInstructions = el.value.trim() || undefined;
      } else if (field === "depthPrompt") {
        const trimmed = el.value.trim();
        editor.card.depthPrompt = trimmed ? { prompt: el.value, depth: editor.card.depthPrompt?.depth ?? 4, role: editor.card.depthPrompt?.role ?? "system" } : undefined;
      } else if (field === "depthPromptDepth") {
        const depth = Math.max(0, Math.floor(Number(el.value) || 0));
        if (editor.card.depthPrompt) editor.card.depthPrompt.depth = depth;
      }
      const preview = document.getElementById("editor-preview");
      if (preview) preview.innerHTML = editorPromptPreview(editor);
      return;
    }
    if (characterEditor?.entry && el.dataset.worldField) {
      updateWorldEntryField(characterEditor.entry, el.dataset.worldField, el.value, (el as HTMLInputElement).checked);
      return;
    }
    if (el.id === "world-search") {
      const query = el.value.trim().toLowerCase();
      document.querySelectorAll<HTMLElement>(".world-row").forEach((row) => {
        row.hidden = !(row.dataset.worldSearch ?? "").includes(query);
      });
      return;
    }
    if (el.dataset.apiField) {
      const form = providerDraft(editingProvider());
      const field = el.dataset.apiField;
      if (field === "name" || field === "baseUrl" || field === "apiKey") form[field] = el.value;
      else if (field === "protocol") form.protocol = el.value === "anthropic" ? "anthropic" : "openai";
      return;
    }
    if (el.id === "knowledge-filter") {
      set.knowledgeQuery(el.value);
      const list = document.getElementById("rag-documents");
      if (list) list.innerHTML = renderDocuments(state, knowledgeQuery, escapeHtml);
      return;
    }
    if (el.id === "model-filter") {
      const query = el.value.trim().toLowerCase();
      document.querySelectorAll<HTMLElement>(".model-chip").forEach((chip) => {
        chip.hidden = !(chip.dataset.model ?? "").toLowerCase().includes(query);
      });
      return;
    }
    if (el.id === "platform-filter") {
      const query = el.value.trim().toLowerCase();
      document.querySelectorAll<HTMLElement>(".template-item").forEach((item) => {
        item.hidden = !(item.dataset.search ?? "").includes(query);
      });
      return;
    }
    if (el.id === "composer-input") {
      set.draft(el.value);
      autoGrow(el as HTMLTextAreaElement);
      return;
    }
    if (el.id === "conv-search") {
      workspace.searchCollapsed.clear();
      set.convQuery(el.value);
      const list = document.getElementById("conv-list");
      if (list) list.innerHTML = convItems();
      return;
    }
    if (el.id === "accent-color") {
      setAccent(el.value);
      return;
    }
    if (el.id === "dialogue-color" || el.id === "dialogue-hex") {
      el.setAttribute("aria-invalid", String(!isHexColor(el.value)));
      if (isHexColor(el.value)) setDialogueColor(el.value);
      return;
    }
    if (el.dataset.setting === "temperature") {
      state.settings.temperature = Number(el.value);
      const number = document.querySelector<HTMLInputElement>("[data-temperature-number]");
      if (number) number.value = el.value;
      scheduleSave();
    }
  });

  document.addEventListener("keydown", (event) => {
    const el = event.target as HTMLElement;
    if (!loginVisible && (event.metaKey || event.ctrlKey) && event.key === ",") { event.preventDefault(); setInspector(true, "api"); return; }
    if (!loginVisible && (event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "b" && !el.closest(".modal")) {
      event.preventDefault(); document.querySelector<HTMLButtonElement>(".window-strip button")?.click(); return;
    }
    if (event.key === "Escape" && el.id === "conv-search") { changeSearch(false); return; }
    if (event.key === "Escape" && document.querySelector(".reader-menu[open]")) {
      document.querySelector(".reader-menu[open]")?.removeAttribute("open"); return;
    }
    if (!loginVisible && (event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "f" && !document.querySelector(".modal") && (el.id === "composer-input" || !el.closest("input, textarea, [contenteditable=true]"))) {
      event.preventDefault(); changeSearch(true); return;
    }
    if (el.id === "composer-input" && event.key === "Enter" && !event.shiftKey && !event.isComposing) {
      event.preventDefault();
      void sendMessage();
    }
    if (
      event.key === "Enter" &&
      el.classList?.contains("conv-item") &&
      !(event.target as HTMLElement).closest("[data-action='pick-avatar']")
    ) {
      event.preventDefault();
      el.click();
    }
    if (event.key === "Escape") {
      closeLightbox();
      if (previewOpen || contextBindingOpen || rulesOpen) {
        set.previewOpen(false); set.contextBindingOpen(false); set.rulesOpen(false); render(); return;
      }
      if (loginVisible) {
        event.preventDefault();
        return;
      }
      if (quickPanel) {
        if (quickPanel.editing) quickPanel.editing = null;
        else set.quickPanel(null);
        render();
        return;
      }
      if (commandMarket) {
        if (commandMarket.editing) { commandMarket.editing = null; commandMarket.deleting = false; }
        else if (commandMarket.runId) commandMarket.runId = null;
        else set.commandMarket(null);
        render();
        return;
      }
      const picker = document.querySelector<HTMLDetailsElement>(".wrap-picker[open]");
      if (picker) {
        picker.open = false;
        picker.querySelector("summary")?.focus();
        event.preventDefault();
        return;
      }
      if (experience) {
        set.experience(null);
        if (returnToChatManager) { set.chatDialog({ kind: "manage" }); set.returnToChatManager(false); }
        render();
      } else if (chatDialog) {
        set.chatDialog(null);
        render();
      } else if (deleteCharacterId) {
        set.deleteCharacterId(null);
        render();
      } else if (characterEditor) {
        set.characterEditor(null);
        render();
      } else if (showAddProvider) {
          set.showAddProvider(false);
        render();
      } else if (streaming) {
        abortStream();
      }
    }
  });
}
