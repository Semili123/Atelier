/** 右侧检查器与主题外观。 */
import { renderStoryWorkshopPanel, renderTtsSettingsSection, renderGalleryPanel, renderCardLabPanel } from "./play2-panels.ts";
import { state, settingsTab, knowledgeQuery, promptPresetEditor, extensionTab, sillyRepo, sillyRepoInput,
  selectedRepoFiles, extensionRuntimeLogs, requestDiagnostics, editingPromptModel, systemDark, root, set, scheduleSave,
  streaming, syncMessages, syncingProviders, type SettingsTab } from "./app-state.ts";
import { render } from "./app-render.ts";
import { activeProvider, editingProvider, basePreset, providerDraft, providerIsReady, providerKey, isLocalUrl } from "./app-domain.ts";
import { escapeHtml, hexToRgb, contrastOn } from "./format.ts";
import { isHexColor, DEFAULT_ACCENT, THEME_PRESETS } from "./state.ts";
import { uiIcon } from "./ui.ts";
import {
  INSPECTOR_TAB_DEFS,
  DEFAULT_OPEN_INSPECTOR_TABS,
  visibleInspectorTabs,
  openInspectorTabModel,
  closeInspectorTabModel,
  inspectorTabDef,
} from "./inspector-tabs-model.ts";
import { renderConversationSettings, renderConversationStyles } from "./conversation-settings.ts";
import { renderDialogueAppearance, updateDialoguePreview } from "./dialogue-appearance.ts";
import { renderExtensions } from "./extensions.ts";
import { renderKnowledge } from "./knowledge.ts";
import { renderModelPrompts } from "./model-prompts.ts";
import { renderPresetManager, renderDiagnostics } from "./prompt-manager.ts";
import { renderSampler } from "./sampler.ts";
import { renderDataSettings } from "./backup-panel.ts";
import { renderMvuStatusPanel, renderPlaySettingsPanel } from "./play-panels.ts";
import { workspace } from "./workspace.ts";
import { activeSession } from "./app-domain.ts";

let openInspectorTabsState: SettingsTab[] = [...DEFAULT_OPEN_INSPECTOR_TABS];

export function activateInspectorTabInBar(tab: SettingsTab): void {
  openInspectorTabsState = openInspectorTabModel(openInspectorTabsState, tab);
}

export function closeInspectorTabFromBar(tab: SettingsTab): void {
  const result = closeInspectorTabModel(openInspectorTabsState, tab, settingsTab);
  openInspectorTabsState = result.openTabs;
  if (settingsTab !== result.activeTab) {
    set.settingsTab(result.activeTab);
  }
  render();
  scheduleSave();
}

export function setInspector(open: boolean, tab = settingsTab): void {
  if (open) workspace.focus = false;
  state.inspectorOpen = open;
  activateInspectorTabInBar(tab);
  set.settingsTab(tab);
  render();
  scheduleSave();
}

function wrapInspectorShell(scrollInnerHtml: string): string {
  const visible = visibleInspectorTabs(openInspectorTabsState, settingsTab);
  const overflow = INSPECTOR_TAB_DEFS.filter(t => !visible.includes(t.id));
  return `<aside class="inspector ${state.inspectorOpen ? "" : "closed"}">
    <div class="inspector-tabbar" data-tauri-drag-region>
      <div class="inspector-open-tabs" role="tablist" aria-label="右栏面板">
        ${visible.map(t => {
          const def = inspectorTabDef(t);
          const active = settingsTab === t;
          return `<div class="inspector-chip ${active ? "active" : ""}" role="tab" aria-selected="${active}">
            <button class="chip-label" data-action="settings-tab" data-tab="${t}" aria-pressed="${active}" title="${def.label}">${uiIcon(def.icon)}<span>${def.short}</span></button>
            <button class="chip-close" data-action="close-inspector-tab" data-tab="${t}" aria-label="关闭 ${def.label}" title="关闭标签">${uiIcon("close")}</button>
          </div>`;
        }).join("")}
      </div>
      <div class="spacer" data-tauri-drag-region></div>
      <details class="inspector-more">
        <summary class="tool" title="打开更多面板" aria-label="打开更多面板">${uiIcon("add")}</summary>
        <div class="inspector-more-menu">
          ${overflow.length ? overflow.map(t => `<button data-action="settings-tab" data-tab="${t.id}">${uiIcon(t.icon)}<span>${t.label}</span></button>`).join("") : `<div class="inspector-menu-empty">全部面板已打开</div>`}
        </div>
      </details>
      <button class="tool inspector-collapse" data-action="toggle-right" title="收起右栏" aria-label="收起右栏">${uiIcon("right")}</button>
    </div>
    <div class="inspector-scroll" data-tab="${settingsTab}">
      ${scrollInnerHtml}
    </div>
  </aside>`;
}

export function renderInspector(): string {
  if (settingsTab === "status" || settingsTab === "library") {
    const library = settingsTab === "library";
    const inner = library
      ? `<div class="library-list"><button class="ghost-btn" data-action="new-character">${uiIcon("add")} 新建角色</button>
          ${state.characters.map(c => `<button class="library-card" data-action="library-edit" data-id="${escapeHtml(c.id)}">
            <strong>${escapeHtml(c.name)} ${uiIcon("edit")}</strong><span>${escapeHtml(c.description.slice(0, 120))}</span></button>`).join("")}</div>`
      : state.characters.length ? renderMvuStatusPanel(activeSession()) : `<div class="conv-empty">选择人物卡后查看状态</div>`;
    return wrapInspectorShell(inner);
  }
  const settings = state.settings;
  const ep = editingProvider();
  const env = isLocalUrl(ep.baseUrl);
  const hasKey = Boolean(providerKey(ep.id));
  const accent = settings.accent;

  const swatches = THEME_PRESETS.map(
    (t) =>
      `<button class="swatch ${t.color.toLowerCase() === accent.toLowerCase() ? "selected" : ""}" style="background:${t.color}" data-action="set-accent" data-color="${t.color}" title="${t.name}（${t.color}）" aria-label="${t.name}"></button>`,
  ).join("");
  const customSelected = THEME_PRESETS.some((t) => t.color.toLowerCase() === accent.toLowerCase()) ? "" : "selected";

  const current = activeProvider();
  const providerRows = state.providers.map((p) => {
    const selected = p.id === ep.id;
    const active = p.id === settings.activeProviderId;
    const configured = providerIsReady(p);
    return `<button class="platform-row ${selected ? "selected" : ""}" data-action="edit-provider" data-id="${escapeHtml(p.id)}" aria-pressed="${selected}">
      <span class="platform-icon">${escapeHtml(p.name.slice(0, 1).toUpperCase())}</span>
      <span class="platform-info"><strong>${escapeHtml(p.name)}</strong><small>${isLocalUrl(p.baseUrl) ? "本地平台" : p.protocol === "anthropic" ? "Anthropic" : "OpenAI 兼容"} · ${configured ? "已配置" : "待配置"}</small></span>
      ${active ? '<span class="badge-current">当前</span>' : '<span class="platform-chevron">›</span>'}
    </button>`;
  }).join("");

  const form = providerDraft(ep);
  const promptModel = ep.models.includes(editingPromptModel) ? editingPromptModel :
    ep.models.includes(settings.activeModel) && ep.id === settings.activeProviderId ? settings.activeModel : ep.models[0] ?? "";
  const keyPlaceholder = hasKey ? "已保存 · 留空表示不修改" : env ? "本地模型可留空" : "sk-…";
  const keyHint = hasKey
    ? "密钥已保存（仅本机；桌面端存于 macOS 钥匙串，按平台独立存储）"
    : env
      ? "本地地址无需密钥；仍可填写以覆盖"
      : "尚未配置密钥";

  return wrapInspectorShell(`
        ${!state.characters.length && ["play", "story", "gallery"].includes(settingsTab) ? "请先选择人物卡" : settingsTab === "play" ? renderPlaySettingsPanel(activeSession()) + renderTtsSettingsSection(activeSession()) : settingsTab === "story" ? renderStoryWorkshopPanel(activeSession()) : settingsTab === "gallery" ? renderGalleryPanel(activeSession()) : settingsTab === "cardlab" ? renderCardLabPanel() : ""}
        ${settingsTab === "appearance" ? `<div class="section">
          <div class="section-title">界面模式</div>
          <button class="ghost-btn warm-night" data-action="warm-night">应用暖夜预设 · 深色与暖铜台词</button>
          <div class="mode-options">
            ${([["system", "跟随系统"], ["light", "浅色"], ["dark", "深色"]] as const).map(([id, label]) =>
              `<button class="mode-option ${settings.themeMode === id ? "selected" : ""}" data-action="theme-mode" data-mode="${id}" aria-pressed="${settings.themeMode === id}">${label}</button>`
            ).join("")}
          </div>
        </div>` : ""}
        ${settingsTab === "appearance" ? `<div class="section" id="theme-section">
          <div class="section-title">主题颜色</div>
          <div class="theme-swatches">
            ${swatches}
            <label class="swatch swatch-custom ${customSelected}" title="自定义颜色">
              <input type="color" id="accent-color" value="${escapeHtml(accent)}" aria-label="自定义主题颜色" />
            </label>
          </div>
          <div class="hint" style="margin-top:8px">当前 <code id="accent-code">${escapeHtml(accent)}</code> · 应用于按钮、选中态与主题色台词</div>
        </div>
        ${renderDialogueAppearance(settings)}` : ""}

        ${settingsTab === "api" ? `<div class="section" id="provider-section">
          <div class="section-title">当前聊天</div>
          <div class="current-platform">
            <span class="status-dot ${providerIsReady(current) ? "live" : "demo"}"></span>
            <div><strong>${escapeHtml(current.name)}</strong><small>${escapeHtml(settings.activeModel || "未选择模型")} · ${providerIsReady(current) ? "已配置" : "待配置"}</small></div>
          </div>
          <div class="platform-heading"><span class="section-title">模型平台</span><button class="ghost-btn nowrap" data-action="open-add-provider">${uiIcon("add")} 添加</button></div>
          <div class="platform-list">${providerRows}</div>
          <div class="section-title" id="platform-editor">编辑 · ${escapeHtml(ep.name)}</div>
          <div class="provider-card">
            <div class="field">
              <label>平台名称</label>
              <input data-api-field="name" value="${escapeHtml(form.name)}" placeholder="如 OpenAI" spellcheck="false" />
            </div>
            <div class="field">
              <label>接口协议</label>
              <select data-api-field="protocol">
                <option value="openai" ${form.protocol === "openai" ? "selected" : ""}>OpenAI 兼容</option>
                <option value="anthropic" ${form.protocol === "anthropic" ? "selected" : ""}>Anthropic</option>
                <option value="ollama" ${form.protocol === "ollama" ? "selected" : ""}>Ollama 原生</option>
                <option value="kobold" ${form.protocol === "kobold" ? "selected" : ""}>KoboldAI 原生</option>
              </select>
            </div>
            <div class="field">
              <label>API 地址</label>
              <input data-api-field="baseUrl" value="${escapeHtml(form.baseUrl)}" placeholder="https://api.openai.com/v1" spellcheck="false" />
              <div class="hint">填写接口基础地址，无需加 /models。</div>
            </div>
            <div class="field">
              <label>API 密钥</label>
              <input id="api-key-input" data-api-field="apiKey" type="password" value="${escapeHtml(form.apiKey)}" placeholder="${keyPlaceholder}" autocomplete="off" spellcheck="false" />
              <div class="hint">${keyHint}</div>
            </div>
            <div class="api-form-actions">
              <button class="ghost-btn" data-action="save-provider" ${syncingProviders.has(ep.id) ? "disabled" : ""}>${uiIcon("save")} 保存</button>
              <button class="primary-btn" data-action="sync-models" ${syncingProviders.has(ep.id) ? "disabled" : ""}>${uiIcon("sync")} ${syncingProviders.has(ep.id) ? "同步中…" : "同步模型"}</button>
            </div>
            ${syncMessages[ep.id] ? `<div class="hint sync-message" role="status">${escapeHtml(syncMessages[ep.id])}</div>` : ""}
            <div class="field model-field">
              <label>可选模型 · ${ep.models.length}</label>
              <input id="model-filter" placeholder="搜索模型" autocomplete="off" />
              <div class="model-chips">
                ${ep.models.length ? ep.models.map((model) => {
                  const selected = ep.id === settings.activeProviderId && model === settings.activeModel;
                  return `<button class="model-chip ${selected ? "selected" : ""}" data-action="select-provider-model" data-model="${escapeHtml(model)}" aria-pressed="${selected}">${escapeHtml(model)}</button>`;
                }).join("") : `<span class="hint">同步后选择模型，或手动添加。</span>`}
              </div>
              <div class="row">
                <input id="manual-model" placeholder="手动添加模型 ID" spellcheck="false" />
                <button class="ghost-btn nowrap" data-action="add-manual-model">添加</button>
              </div>
              <div class="hint">点击模型即可用于下一条消息。</div>
            </div>
            ${renderModelPrompts(ep.models, promptModel, ep.modelPrompts, escapeHtml)}
            <div class="provider-actions">
              ${
                ep.id === settings.activeProviderId
                  ? `<span class="badge-current">当前聊天平台</span>`
                  : `<button class="ghost-btn" data-action="use-provider">设为当前平台</button>`
              }
              <div class="spacer"></div>
              <button class="link-btn danger" data-action="delete-provider" ${state.providers.length <= 1 ? "disabled" : ""}>删除平台</button>
            </div>
          </div>
        </div>` : ""}

        ${settingsTab === "generation" ? renderConversationStyles(settings) + renderSampler(settings) + renderConversationSettings(settings, current.protocol) : ""}
        ${settingsTab === "prompts" ? renderPresetManager(state.presets, basePreset()?.id ?? state.activePresetId, promptPresetEditor, escapeHtml) : ""}
        ${settingsTab === "diagnostics" ? renderDiagnostics(requestDiagnostics, escapeHtml) : ""}
        ${settingsTab === "data" ? renderDataSettings() : ""}
        ${settingsTab === "memory" ? renderKnowledge(state, knowledgeQuery, escapeHtml, Boolean(streaming)) : ""}
        ${settingsTab === "memory" ? `<div class="section"><div class="section-title">向量检索（vectorized 世界书）</div>
          <label class="world-toggle"><input type="checkbox" data-vector-setting="vectorSearchEnabled" ${settings.vectorSearchEnabled !== false ? "checked" : ""}/> 启用向量召回</label>
          <div class="field"><label>向量来源</label><select data-vector-setting="vectorMode">
            ${([["local", "本地内置向量（免模型）"], ["ollama", "Ollama 本地语义模型"], ["openai", "OpenAI 兼容 Embedding 接口"]] as const).map(([v, l]) => `<option value="${v}" ${(settings.vectorMode ?? "local") === v ? "selected" : ""}>${l}</option>`).join("")}
          </select></div>
          ${(settings.vectorMode ?? "local") !== "local" ? `<div class="field"><label>模型名称</label><input data-vector-setting="vectorModel" value="${escapeHtml(settings.vectorModel ?? (settings.vectorMode === "ollama" ? "nomic-embed-text" : "text-embedding-3-small"))}" /></div>
          <div class="field"><label>接口地址（留空自动）</label><input data-vector-setting="vectorBaseUrl" value="${escapeHtml(settings.vectorBaseUrl ?? "")}" placeholder="${settings.vectorMode === "ollama" ? "http://127.0.0.1:11434" : "当前平台 Base URL"}" /></div>` : ""}
          <p class="hint">向量索引保存在本地向量库中；外部语义向量不可用时自动回退到本地向量。</p></div>` : ""}
        ${settingsTab === "extensions" ? renderExtensions(state.extensions ?? [], extensionTab, escapeHtml, state.sillyPackages ?? [], sillyRepo, sillyRepoInput, selectedRepoFiles, extensionRuntimeLogs) : ""}

    `);
}

export function applyTheme(): void {
  const mode = state.settings.themeMode;
  document.documentElement.dataset.theme = mode === "system" ? (systemDark.matches ? "dark" : "light") : mode;
  const accent = isHexColor(state.settings.accent) ? state.settings.accent : DEFAULT_ACCENT;
  const [r, g, b] = hexToRgb(accent);
  const style = document.documentElement.style;
  style.setProperty("--accent", accent);
  style.setProperty("--accent-soft", `rgba(${r}, ${g}, ${b}, 0.11)`);
  style.setProperty("--accent-soft-strong", `rgba(${r}, ${g}, ${b}, 0.2)`);
  style.setProperty("--accent-contrast", contrastOn(r, g, b));
  document.documentElement.dataset.dialogueStyle = state.settings.dialogueStyle ?? "strong";
  style.setProperty("--dialogue-color", isHexColor(state.settings.dialogueColor) ? state.settings.dialogueColor : accent);
}

export function updateThemeUI(): void {
  const accent = state.settings.accent.toLowerCase();
  document.querySelectorAll<HTMLElement>(".swatch[data-color]").forEach((el) => {
    el.classList.toggle("selected", (el.dataset.color ?? "").toLowerCase() === accent);
  });
  const isPreset = THEME_PRESETS.some((t) => t.color.toLowerCase() === accent);
  document.querySelector(".swatch-custom")?.classList.toggle("selected", !isPreset);
  const code = document.getElementById("accent-code");
  if (code) code.textContent = state.settings.accent;
  const input = document.getElementById("accent-color") as HTMLInputElement | null;
  if (input && input.value.toLowerCase() !== accent) input.value = state.settings.accent;
}

export function setAccent(color: string): void {
  if (!isHexColor(color)) return;
  state.settings.accent = color;
  applyTheme();
  updateThemeUI();
  scheduleSave();
}

export function setDialogueColor(color: string): void {
  if (!isHexColor(color)) return;
  state.settings.dialogueColor = color.toLowerCase();
  applyTheme();
  updateDialoguePreview(root, color);
  scheduleSave();
}
