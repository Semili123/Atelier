import { refreshStatusBarStates, registerStatusBarRefreshCallback } from "./statusbar.ts";
import "./styles.css";
import "./prompt-manager.css";
import "./workspace.css";
import "./macos-native.css";
import { RegionHtmlCache } from "./ui-scheduler.ts";
import { initNativeIntegration } from "./native-bridge.ts";
import { initCommandPalette, renderCommandPaletteOverlay } from "./command-palette.ts";
import { workspace, readingPosition } from "./workspace.ts";
import { enhanceSelects, uiIcon } from "./ui.ts";
import { fitDialogs } from "./dialog-layout.ts";
import { blankCommand, renderCommandMarket, type CommandMarket, type QuickCommand } from "./command-market.ts";
import { renderQuickPanel, type QuickPanel } from "./quick-panel.ts";
import { buildChatTree, type ChatNode } from "./chat-tree.ts";
import { loginPersona, logInWithName, renderLogin, syncLoginPersona } from "./onboarding.ts";
import { modelPromptsFor, modelPromptText, renderModelPrompts } from "./model-prompts.ts";
import { renderDialogueAppearance, updateDialoguePreview } from "./dialogue-appearance.ts";
import { commitWorldEntry, updateWorldEntryField, validWorldEntry } from "./world-entry-form.ts";
import { parseResponseOptions } from "./response-options.ts";
import { applyConversationStyle, renderConversationStyles, renderConversationSettings, syncConversationStyleDisplay } from "./conversation-settings.ts";
import { renderSampler, SAMPLER_FIELDS } from "./sampler.ts";
import { applyExtensions, EXTENSION_CATALOG, parseExtension, renderExtensions, type ExtensionTab } from "./extensions.ts";
import { characterPng, exportCharacterCard, importCharacterCard, readWorldEntries, writeWorldEntry } from "./character-card.ts";
import { searchMemory } from "../../atelier-core/src/memory-search.ts";
import { listSillyRepository, loadSillyFiles, parseSillyAssets, type RepoListing, type SillyPackage } from "./silly-packages.ts";
import { renderTextRules, runTextRules, type TextRule } from "./text-rules.ts";
import { runExtensionScript } from "./extension-sandbox.ts";
import { readKnowledgeFile, renderKnowledge, renderDocuments } from "./knowledge.ts";
import { ragContext, retrieveRag } from "../../atelier-core/src/rag-search.ts";
import { assemblePrompt, expandChatMacros, resolveWorldInfo, countTokens } from "../../atelier-core/src/prompt.ts";
import { legacyPresetItems, resolvePresetSampling } from "../../atelier-core/src/prompt-presets.ts";
import { startPresetEditor, syncPresetSystemPrompt, movePromptItem, importPresetData, exportSillyPreset,
  makeRequestDiagnostic, renderPresetManager, renderDiagnostics, redactDiagnostic, type PromptPresetEditor, type WireDiagnostic } from "./prompt-manager.ts";
import type { RequestDiagnostic } from "./bridge.ts";
import type {
  CharacterCard,
  ChatMessage,
  ChatSession,
  ModelSpec,
  Preset,
  WorldInfoEntry,
  WorldBook,
  ChatMemory,
  MemoryEntry,
} from "../../atelier-core/src/types.ts";
import {
  createBackup,
  deleteSecret,
  importStateBackup,
  loadState,
  listModels,
  readSecret,
  saveSecret,
  saveCardFile,
  saveState,
  secretAccount,
  startChatStream,
  takeLoadWarnings,
  type StreamController,
} from "./bridge.ts";
import { parseBackup, renderDataSettings, serializeBackup } from "./backup-panel.ts";
import {
  createSession,
  DEFAULT_ACCENT,
  defaultPresets,
  isHexColor,
  makeProviderFromTemplate,
  newId,
  normalizeState,
  nowIso,
  PROVIDER_TEMPLATES,
  THEME_PRESETS,
  type AppState,
  type ProviderConfig,
  type UserPersona,
} from "./state.ts";
import {
  state,
  loginVisible,
  loginDraft,
  secrets,
  editingProviderId,
  editingPromptModel,
  knowledgeQuery,
  deletingDocId,
  settingsTab,
  promptPresetEditor,
  extensionTab,
  sillyRepo,
  sillyRepoInput,
  selectedRepoFiles,
  pendingSillyRemoval,
  pendingExtensionRemoval,
  draft,
  chatError,
  notice,
  characterEditor,
  deleteCharacterId,
  chatDialog,
  returnToChatManager,
  commandMarket,
  quickPanel,
  composerSelection,
  pendingCommand,
  experience,
  previewOpen,
  contextBindingOpen,
  rulesOpen,
  ruleDraft,
  ruleEditId,
  ruleSample,
  ruleResult,
  memoryQuery,
  ruleRenderGeneration,
  showAddProvider,
  streaming,
  streamController,
  saveTimer,
  convQuery,
  stickBottom,
  providerDrafts,
  syncMessages,
  syncingProviders,
  requestDiagnostics,
  extensionRuntimeLogs,
  expandedChatNodes,
  collapsedBranches,
  sessionDrafts,
  memoryJobs,
  systemDark,
  root,
  set,
  highlightMessageId,
  scheduleSave,
} from "./app-state.ts";
import type { SettingsTab, CharacterTab, ChatDialog, ExperienceTab, StreamingState, ProviderDraft, ExtensionRuntimeLog, CharacterEditor, ExperienceDraft } from "./app-state.ts";
import { escapeHtml, fmtStart, fmtDay, hexToRgb, contrastOn, avatarStyle, avatarInner, colorDialogue, renderRichText, AVATAR_PLACEHOLDER_SVG } from "./format.ts";
import { renderSidebar, renderChat, applyDisplayRules, displayAssistantText } from "./chat-view.ts";
import { setInspector, renderInspector, applyTheme, setAccent, setDialogueColor } from "./inspector-view.ts";
import { registerRenderer, showToast } from "./app-render.ts";
import { renderGlobalLightbox } from "./play2-panels.ts";
import { warmTtsKeyFlag } from "./tts-controller.ts";
import { warmImageKeyFlag } from "./image-controller.ts";
import { applyMotion, beginMotionFrame, type MotionFrame, type MotionSnapshot } from "./motion.ts";
import { activeCharacter, activeSession, sessionMemory, findChatSession, sceneCard, memoryText, markMemoryDirty, withWorldBooks, activePreset, editorWorldEntries, activeProvider, editingProvider, providerKey, previewModel, contextPreset, providerDraft, importedCommands, saveSessionDraft, restoreSessionDraft, runTrackedExtension, applyPersona, newSession, PREVIEW_CONTEXT_WINDOW } from "./app-domain.ts";
import { fileToAvatar, fileToSceneImage, pickAvatarFor } from "./media.ts";
import { openCharacterEditor, newCharacterEditor, editorPromptPreview, renderCharacterEditor, applyWorldEntry, importCardFile, exportEditorCard, deleteCharacter } from "./character-editor.ts";
import { openExperience, saveExperience, maybeAutoSummarize, summarizeSession, renderMemoryResults, renderExperience } from "./experience-view.ts";
import { archives, chatTitle, switchChat, createChatBranch, renderModals } from "./chat-dialogs.ts";
import { syncScrollButton, autoGrow, abortStream, sendMessage, startResponse } from "./streaming.ts";
import { saveProviderDraft, syncProviderModels, addProviderFromTemplate, useEditingProvider, deleteEditingProvider, executeCommand } from "./providers.ts";
import { bindEvents } from "./events.ts";



/** providerId -> API key. Lives only in memory (backed by Keychain / localStorage). */



























/* ---------- theme ---------- */







/* ---------- formatting helpers ---------- */












/* ---------- avatars ---------- */




/* ---------- topbar ---------- */


/* ---------- sidebar (conversation list) ---------- */



/* ---------- chat ---------- */





/* ---------- inspector ---------- */



/* ---------- modals ---------- */
























document.addEventListener("toggle", event => {
  const node = event.target;
  if (!(node instanceof HTMLDetailsElement) || !node.dataset.treeNode || !node.isConnected) return;
  if (node.open) expandedChatNodes.add(node.dataset.treeNode);
  else expandedChatNodes.delete(node.dataset.treeNode);
}, true);



function captureMotion(): MotionFrame {
  const modal = [
    chatDialog ? `chat:${chatDialog.kind}:${"id" in chatDialog ? chatDialog.id : ""}` : "",
    experience ? `experience:${experience.profileMode ? "profile" : "chat"}:${experience.sessionId}` : "",
    rulesOpen ? "text-rules" : "",
    previewOpen ? "prompt-preview" : "",
    contextBindingOpen ? "context-binding" : "",
    commandMarket ? "command-market" : "",
    deletingDocId ? `delete-doc:${deletingDocId}` : "",
    deleteCharacterId ? `delete-character:${deleteCharacterId}` : "",
    showAddProvider ? "add-provider" : "",
    characterEditor ? `character-editor:${characterEditor.isNew ? "new" : characterEditor.card.id}` : "",
  ].filter(Boolean).join("|");
  const session = !loginVisible && state.characters.length ? activeSession() : undefined;
  const char = !loginVisible && state.characters.length ? activeCharacter() : undefined;
  const sessionKey = loginVisible || !session
    ? ""
    : `${state.activeGroupId ? `group:${state.activeGroupId}` : state.activeCharacterId}:${session.id}`;
  const streamVisible = Boolean(session && char && streaming && (
    session.groupId
      ? streaming.sessionId === session.id
      : streaming.charId === char.id && (streaming.sessionId === undefined || streaming.sessionId === session.id)
  ));
  const snapshot: MotionSnapshot = {
    login: loginVisible,
    modal,
    editorPanel: characterEditor ? `character:${characterEditor.tab}` : experience ? `experience:${experience.tab}` : "",
    settingsTab,
    inspectorOpen: state.inspectorOpen,
    sessionKey,
    messageIds: session?.messages.map((message) => message.id) ?? [],
    streamingKey: streamVisible && streaming ? `${sessionKey}:${streaming.streamId}` : "",
    streamingReplaceId: streamVisible && streaming?.replaceMessageId ? streaming.replaceMessageId : "",
    quickOpen: Boolean(quickPanel),
    quickView: quickPanel ? `${quickPanel.tab}:${quickPanel.editing ? "edit" : "list"}` : "",
  };
  return beginMotionFrame(snapshot);
}

const regionCache = new RegionHtmlCache();

function emptyMainHtml(): string {
  return `<main class="chat"><div class="chat-head" data-tauri-drag-region><button data-action="toggle-left" title="游玩历史">${uiIcon("left")}</button><button data-action="open-settings">设置</button></div><div class="empty"><p>还没有角色</p><button class="primary-btn" data-action="new-character">＋ 新建角色</button></div></main>`;
}

function replaceRegionNode(bodyEl: HTMLElement, selector: string, html: string, position: "left" | "main" | "right"): void {
  const tpl = document.createElement("template");
  tpl.innerHTML = html.trim();
  const nextEl = tpl.content.firstElementChild as HTMLElement | null;
  if (!nextEl) return;
  const oldEl = bodyEl.querySelector<HTMLElement>(`:scope > ${selector}`);
  if (oldEl) {
    oldEl.replaceWith(nextEl);
  } else if (position === "left") {
    bodyEl.prepend(nextEl);
  } else {
    bodyEl.appendChild(nextEl);
  }
}

function render(): void {
  const motionFrame = captureMotion();
  if (loginVisible) {
    applyTheme();
    root.innerHTML = renderLogin(loginDraft, false, escapeHtml);
    regionCache.reset();
    applyMotion(root, motionFrame);
    const input = root.querySelector<HTMLInputElement>("#initial-user-name");
    input?.focus();
    input?.select();
    return;
  }

  const samplerOpen = document.querySelector<HTMLDetailsElement>(".sampler-panel")?.open ?? false;
  const modelPromptOpen = document.querySelector<HTMLDetailsElement>(".model-prompt-panel")?.open ?? false;
  const oldList = document.getElementById("conv-list");
  const listScroll = oldList && oldList.dataset.view === workspace.sidebar ? oldList.scrollTop : 0;
  const oldPanel = document.querySelector<HTMLElement>(".inspector-scroll");
  const panelScroll = oldPanel && oldPanel.dataset.tab === settingsTab ? oldPanel.scrollTop : 0;
  const focusComposer = document.activeElement?.id === "composer-input";
  const oldMessages = document.getElementById("messages");
  const restoreReading = stickBottom ? null : readingPosition(oldMessages);
  applyTheme();

  const bodyClass = `body ${workspace.leftHidden || workspace.focus ? "hide-left" : ""} ${!state.inspectorOpen || workspace.focus ? "hide-right" : ""}`.replace(/\s+/g, " ").trim();
  const leftHtml = renderSidebar();
  const mainHtml = state.characters.length ? renderChat() : emptyMainHtml();
  const rightHtml = renderInspector();
  const overlaysHtml = `${renderModals()}${renderGlobalLightbox()}${renderCommandPaletteOverlay()}`;

  let appEl = root.querySelector<HTMLElement>(":scope > .app");
  let bodyEl = appEl?.querySelector<HTMLElement>(":scope > .body");
  let changedLeft = true;
  let changedMain = true;
  let changedRight = true;

  if (!appEl || !bodyEl) {
    root.innerHTML = `
    <div class="app">
      <div class="${bodyClass}">
        ${leftHtml}
        <div class="splitter" data-split="left" title="拖动调整宽度，双击复位"></div>
        ${mainHtml}
        <div class="splitter" data-split="right" title="拖动调整宽度，双击复位"></div>
        ${rightHtml}
      </div>
      <div id="app-overlays">${overlaysHtml}</div>
    </div>
  `;
    regionCache.diff({ left: leftHtml, main: mainHtml, right: rightHtml, overlays: overlaysHtml, bodyClass });
    appEl = root.querySelector<HTMLElement>(":scope > .app")!;
    bodyEl = appEl.querySelector<HTMLElement>(":scope > .body")!;
  } else {
    const diff = regionCache.diff({ left: leftHtml, main: mainHtml, right: rightHtml, overlays: overlaysHtml, bodyClass });
    changedLeft = diff.left;
    changedMain = diff.main;
    changedRight = diff.right;
    if (diff.bodyClass) bodyEl.className = bodyClass;
    if (diff.left) replaceRegionNode(bodyEl, "aside.sidebar", leftHtml, "left");
    if (diff.main) replaceRegionNode(bodyEl, "main.chat", mainHtml, "main");
    if (diff.right) replaceRegionNode(bodyEl, "aside.inspector", rightHtml, "right");
    if (diff.overlays) {
      const overlayHost = appEl.querySelector<HTMLElement>("#app-overlays");
      if (overlayHost) overlayHost.innerHTML = overlaysHtml;
      else bodyEl.insertAdjacentHTML("afterend", `<div id="app-overlays">${overlaysHtml}</div>`);
    }
  }

  if (changedLeft) {
    const list = document.getElementById("conv-list");
    if (list) list.scrollTop = listScroll;
  }
  enhanceSelects(root);
  if (changedMain) applyDisplayRules();
  applyMotion(root, motionFrame);
  if (highlightMessageId) {
    const targetId = highlightMessageId;
    window.setTimeout(() => {
      const el = Array.from(root.querySelectorAll<HTMLElement>("[data-msg-id]")).find(n => n.dataset.msgId === targetId);
      el?.scrollIntoView({ block: "center" });
      if (highlightMessageId === targetId) set.highlightMessageId(null);
    }, 60);
  }
  if (state.settings.dialogueStyle === "custom" && isHexColor(state.settings.dialogueColor)) {
    updateDialoguePreview(root, state.settings.dialogueColor);
  }
  const samplerPanel = root.querySelector<HTMLDetailsElement>(".sampler-panel");
  if (samplerPanel && changedRight) samplerPanel.open = samplerOpen;
  const modelPromptPanel = root.querySelector<HTMLDetailsElement>(".model-prompt-panel");
  if (modelPromptPanel && changedRight) modelPromptPanel.open = modelPromptOpen;
  fitDialogs(root);
  if (changedRight) {
    const panel = document.querySelector<HTMLElement>(".inspector-scroll");
    if (panel) panel.scrollTop = panelScroll;
  }
  const messagesEl = document.getElementById("messages");
  if (messagesEl) {
    if (messagesEl.dataset.scrollBound !== "1") {
      messagesEl.dataset.scrollBound = "1";
      messagesEl.addEventListener("scroll", () => {
        set.stickBottom(messagesEl.scrollHeight - messagesEl.scrollTop - messagesEl.clientHeight < 80);
        syncScrollButton();
      });
    }
    if (changedMain) {
      if (stickBottom) messagesEl.scrollTop = messagesEl.scrollHeight;
      else restoreReading?.(messagesEl);
      syncScrollButton();
    }
  }
  if (changedMain && state.characters.length) { try { refreshStatusBarStates(() => activeSession()); } catch { /* ignore bridge push errors */ } }
  if (characterEditor || deleteCharacterId || chatDialog || experience) return;
  const input = document.getElementById("composer-input") as HTMLTextAreaElement | null;
  if (input && !showAddProvider && changedMain) {
    autoGrow(input);
    if (focusComposer) {
      input.focus({ preventScroll: true });
      input.setSelectionRange(input.value.length, input.value.length);
    }
  }
}




/* ---------- sending & streaming ---------- */







/* ---------- characters & providers ---------- */









/* ---------- events ---------- */


async function init(): Promise<void> {
  set.state(await loadState());
  void warmTtsKeyFlag();
  void warmImageKeyFlag();
  set.state(normalizeState(state));
  set.loginDraft(loginPersona(state)?.name ?? "");
  set.loginVisible(!(state.onboardingComplete && loginDraft.trim()));
  if (!state.presets?.length) state.presets = defaultPresets();
  set.editingProviderId(state.settings.activeProviderId);

  const loaded: Record<string, string> = {};
  await Promise.all(
    state.providers.map(async (p) => {
      try {
        const secret = await readSecret(secretAccount(p.id));
        if (secret) loaded[p.id] = secret;
      } catch (error) {
        console.warn(`[atelier] keychain read skipped for provider ${p.id}`, error);
      }
    }),
  );
  // v1 stored a single key under account "api_key"; adopt it for the first provider once.
  if (Object.keys(loaded).length === 0) {
    try {
      const legacyKey = await readSecret("api_key");
      if (legacyKey && state.providers[0]) {
        loaded[state.providers[0].id] = legacyKey;
        await saveSecret(secretAccount(state.providers[0].id), legacyKey);
        await deleteSecret("api_key");
      }
    } catch (error) {
      console.warn("[atelier] legacy key migration skipped", error);
    }
  }
  set.secrets(loaded);

  systemDark.addEventListener("change", () => {
    if (state.settings.themeMode === "system") applyTheme();
  });
  bindEvents();
  initNativeIntegration();
  initCommandPalette();
  let fitTimer: number | undefined;
  const scheduleDialogFit = () => {
    window.clearTimeout(fitTimer);
    fitTimer = window.setTimeout(() => fitDialogs(root), 100);
  };
  window.addEventListener("resize", scheduleDialogFit);
  root.addEventListener("input", (event) => {
    if (event.target instanceof HTMLElement && event.target.closest(".modal")) scheduleDialogFit();
    if (event.target instanceof HTMLTextAreaElement && event.target.id === "composer-input") saveSessionDraft();
  });
  applyTheme();
  render();
  for (const warning of takeLoadWarnings()) showToast(warning);
  // Persist the normalized / migrated state (e.g. v1 -> v2 provider profiles).
  scheduleSave();
}

void init();
registerRenderer(render);
registerStatusBarRefreshCallback(() => render());
