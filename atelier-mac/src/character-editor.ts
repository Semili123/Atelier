/** 角色卡编辑器：卡片字段、提示词覆盖、世界书与导入导出。 */
import { uiIcon } from "./ui.ts";
import { commitWorldEntry, updateWorldEntryField, validWorldEntry } from "./world-entry-form.ts";
import { cardFrontendFeatures, characterPng, exportCharacterCard, formatAlternateGreetings, importCharacterCard } from "./character-card.ts";
import { linkWorldBooksByName } from "./state.ts";
import { assemblePrompt, DEFAULT_WORLD_BUDGET_RATIO, resolveWorldInfo, worldBudgetTokens } from "../../atelier-core/src/prompt.ts";
import { saveCardFile } from "./bridge.ts";
import { newId, nowIso } from "./state.ts";
import { cardVersionsFor, ensureInitialVersion, greetingCount, previewCardVersion } from "./card-versions.ts";
import { state, draft, chatError, notice, characterEditor, deleteCharacterId, streaming, streamController, convQuery, stickBottom, memoryJobs, set, scheduleSave, type CharacterTab, type CharacterEditor } from "./app-state.ts";
import { escapeHtml, AVATAR_PLACEHOLDER_SVG } from "./format.ts";
import { showToast } from "./app-render.ts";
import { memoryText, withWorldBooks, activePreset, editorWorldEntries, previewModel, contextPreset, newSession } from "./app-domain.ts";
import { fileToAvatar, fileToSceneImage } from "./media.ts";
import { render } from "./app-render.ts";

export function openCharacterEditor(id: string, tab: CharacterTab): void {
  const card = state.characters.find((c) => c.id === id);
  if (!card) return;
  ensureInitialVersion(state, card);
  const presetId = state.sessions[id]?.presetId ?? state.activePresetId;
  const base = state.presets.find((p) => p.id === presetId) ?? state.presets[0];
  const prompt = card.promptConfig ?? base;
  set.characterEditor({
    isNew: false,
    card: structuredClone(card),
    prompt: structuredClone({
      systemPrompt: prompt.systemPrompt,
      worldInfo: prompt.worldInfo,
      authorNote: prompt.authorNote,
      worldBudgetRatio: prompt.worldBudgetRatio,
      items: prompt.items,
      promptOrder: prompt.promptOrder,
      postHistoryInstructions: (prompt as { postHistoryInstructions?: string }).postHistoryInstructions,
    }),
    tab, entry: null, books: structuredClone(state.worldBooks ?? []), bookId: "", error: "",
  });
  scheduleSave();
  render();
  document.querySelector<HTMLInputElement>('[data-edit-field="name"]')?.focus();
}

export function newCharacterEditor(): void {
  const ts = nowIso();
  const preset = activePreset();
  set.characterEditor({
    isNew: true,
    card: {
      id: newId("char"), name: "", description: "", personality: "", scenario: "",
      firstMessage: "", exampleDialogues: [], tags: [], specVersion: 3, extensions: {},
      visibility: "private", createdAt: ts, updatedAt: ts,
    },
    prompt: structuredClone({ systemPrompt: preset.systemPrompt, authorNote: preset.authorNote, worldInfo: [], items: preset.items, promptOrder: preset.promptOrder }),
    tab: "card", entry: null, books: structuredClone(state.worldBooks ?? []), bookId: "", error: "",
  });
  render();
  document.querySelector<HTMLInputElement>('[data-edit-field="name"]')?.focus();
}

export function editorPromptPreview(editor: CharacterEditor): string {
  const session = state.sessions[editor.card.id];
  const base = state.presets.find((p) => p.id === session?.presetId) ?? state.presets[0];
  const preview = assemblePrompt({
    card: editor.card,
    preset: contextPreset(withWorldBooks({ ...base, ...editor.prompt }, editor.card, editor.books)),
    model: previewModel(),
    persona: session?.persona ?? "",
    memorySummary: session ? memoryText(session) : "",
    messages: session?.messages ?? [],
  });
  return `<div class="editor-preview">
    <strong>提示词预算预览</strong>
    <div class="hint">${preview.tokenizer ?? "本地 BPE"} · ${preview.totalTokens} / ${preview.budgetTokens} tokens · 裁剪历史 ${preview.droppedHistoryCount} 条</div>
    ${preview.layers.map((layer) => `<div class="token-row"><span>${escapeHtml(layer.name)}</span><span>${layer.tokens}</span></div>`).join("")}
  </div>`;
}

export function renderCharacterEditor(editor: CharacterEditor): string {
  const { card, prompt, entry, tab } = editor;
  const field = (label: string, name: string, value: string, multiline = false) => `
    <div class="field"><label>${label}</label>
      ${multiline
        ? `<textarea data-edit-field="${name}">${escapeHtml(value)}</textarea>`
        : `<input data-edit-field="${name}" value="${escapeHtml(value)}" />`}
    </div>`;
  const session = state.sessions[card.id];
  const entries = editorWorldEntries(editor);
  const book = editor.books.find((b) => b.id === editor.bookId);
  const base = state.presets.find((p) => p.id === session?.presetId) ?? state.presets[0];
  const scopedPreset = contextPreset(withWorldBooks({ ...base, ...editor.prompt }, card, editor.books));
  const modelSpec = previewModel();
  const worldBudget = worldBudgetTokens(modelSpec, scopedPreset);
  const worldPreview = resolveWorldInfo(entries, card, session?.messages ?? [], session?.persona ?? "", worldBudget);
  const injectedCount = entries.filter(item => worldPreview.reasons.get(item.id) === "已注入").length;
  const droppedConstants = entries.filter(item => item.enabled && item.constant && worldPreview.reasons.get(item.id) === "预算不足");
  const worldBudgetWarning = droppedConstants.length
    ? `<p class="editor-error">有 ${droppedConstants.length} 条常驻条目因世界书预算不足被跳过：${escapeHtml(droppedConstants.map(item => item.title || item.keys.join(" / ") || "未命名条目").slice(0, 3).join("、"))}${droppedConstants.length > 3 ? " 等" : ""}。可提高世界书预算占比或精简条目。</p>`
    : "";
  const frontendFeatures = cardFrontendFeatures(card);
  const frontendWarning = frontendFeatures.length
    ? `<p class="hint editor-card-script-hint">此角色卡包含 ${escapeHtml(frontendFeatures.join("、"))}。Atelier 不会直接执行远程脚本，相关区块会以占位提示显示。</p>`
    : "";
  const rows = [...entries].sort((a, b) => a.order - b.order).map((item) => `
    <div class="world-row" data-world-search="${escapeHtml((item.keys.join(" ") + " " + item.content).toLowerCase())}">
      <div class="world-row-head">
        <strong>${escapeHtml(item.title || (item.constant ? "常驻条目" : item.keys.join(" / ") || "未命名条目"))}</strong>
        <button class="ghost-btn" data-action="edit-world-entry" data-id="${escapeHtml(item.id)}">编辑</button>
      </div>
      <div class="world-keywords">${item.constant ? "常驻" : escapeHtml(item.keys.join(" · "))}</div>
      <div class="hint world-row-content">${escapeHtml(item.content)}</div>
      <div class="world-card-footer">
        <label class="world-toggle"><input type="checkbox" data-world-toggle="${escapeHtml(item.id)}" ${item.enabled ? "checked" : ""} /> 启用</label>
        <span class="hint">${worldPreview.reasons.get(item.id) ?? "未命中"} · 顺序 ${item.order}</span>
      </div>
    </div>`).join("");
  let content = "";
  if (tab === "card") {
    content = `<div class="editor-avatar">
      <span class="avatar-preview">${card.avatarUrl ? `<img src="${escapeHtml(card.avatarUrl)}" alt="" />` : AVATAR_PLACEHOLDER_SVG}</span>
      <div><label class="ghost-btn upload-label">选择头像<input id="editor-avatar-file" type="file" accept="image/*" hidden /></label>
      ${card.avatarUrl ? `<button class="link-btn" data-action="clear-editor-avatar">清除</button>` : ""}
      <div class="hint">头像自动裁剪为方形</div></div>
    </div>` + field("角色名称", "name", card.name) +
      field("角色设定", "description", card.description, true) +
      field("性格", "personality", card.personality, true) +
      field("场景", "scenario", card.scenario, true) +
      field("开场白（影响重置后的对话）", "firstMessage", card.firstMessage, true) +
      field("示例对话（不同示例块之间用 <START> 分隔）", "exampleDialogues", card.exampleDialogues.join("\n<START>\n"), true) +
      field("备选开场白（不同开场白之间用 <START> 分隔，段内空行会保留）", "alternateGreetings", formatAlternateGreetings(card.alternateGreetings ?? []), true) +
      field("标签（逗号分隔）", "tags", card.tags.join(", ")) +
      `<div class="field"><label>角色立绘</label>
        ${card.portraitUrl ? `<img class="portrait-preview" src="${escapeHtml(card.portraitUrl)}" alt="角色立绘" />` : ""}
        <label class="ghost-btn upload-label">选择立绘<input id="editor-portrait-file" type="file" accept="image/*" hidden /></label>
        ${card.portraitUrl ? '<button class="link-btn" data-action="clear-portrait">清除</button>' : ""}
      </div>${frontendWarning}`;
  } else if (tab === "prompt") {
    content = `<div class="field"><label>载入预设提示词</label>
      <div class="row"><select id="editor-preset">
        ${state.presets.map((p) => `<option value="${escapeHtml(p.id)}">${escapeHtml(p.name)}</option>`).join("")}
      </select><button class="ghost-btn nowrap" data-action="load-editor-preset">载入</button></div>
      <div class="hint">替换系统提示词和作者注，保留当前世界书。</div></div>` +
      field("系统提示词", "systemPrompt", prompt.systemPrompt, true) +
      field("作者注", "authorNote", prompt.authorNote?.content ?? "", true) +
      field("作者注深度（距对话末尾的消息数）", "noteDepth", String(prompt.authorNote?.depth ?? 1)) +
      field("角色后置指令覆盖（post_history_instructions）", "postHistory", (prompt as { postHistoryInstructions?: string }).postHistoryInstructions ?? card.postHistoryInstructions ?? "", true) +
      field("角色深度提示词（depth_prompt）", "depthPrompt", card.depthPrompt?.prompt ?? "", true) +
      field("深度提示插入深度（默认 4）", "depthPromptDepth", String(card.depthPrompt?.depth ?? 4)) +
      `<p class="settings-description">提示词仅应用于此角色，作者注按深度插入对话历史。</p>
       <div id="editor-preview">${editorPromptPreview(editor)}</div>`;
  } else if (tab === "versions") {
    const versions = editor.isNew ? [] : cardVersionsFor(state, card.id);
    const activeId = state.cardVersionActive?.[card.id];
    const preview = editor.versionPreviewId && !editor.isNew ? previewCardVersion(state, card.id, editor.versionPreviewId) : undefined;
    const sourceLabel = (source: string) => source === "initial" ? "初始" : source === "save" ? "保存" : source;
    content = `<p class="hint">每次保存角色卡且内容发生变化时会生成新版本，默认名为「版本 N」。切换版本不会删除封面、立绘或历史版本。</p>
      ${preview ? `<div class="memory-entry version-preview">
        <div class="row"><strong>版本预览 · ${escapeHtml(preview.name)}</strong><span style="flex:1"></span>
          <button class="ghost-btn" data-action="preview-version" data-id="${escapeHtml(preview.id)}">关闭预览</button></div>
        <p class="hint">${escapeHtml(preview.createdAt)} · ${escapeHtml(sourceLabel(preview.source))} · 开场 ${greetingCount(preview.snapshot)} 个 · 世界书 ${preview.snapshot.promptConfig?.worldInfo?.length ?? 0} 条</p>
        <div class="field"><label>角色名称</label><div>${escapeHtml(preview.snapshot.name)}</div></div>
        <div class="field"><label>角色设定</label><pre class="prompt-content">${escapeHtml(preview.snapshot.description)}</pre></div>
        <div class="field"><label>开场白</label><pre class="prompt-content">${escapeHtml(preview.snapshot.firstMessage)}</pre></div>
      </div>` : ""}
      ${versions.length ? versions.map((version, index) => {
        const current = version.id === activeId;
        return `<div class="memory-entry version-row ${current ? "version-current" : ""}">
          <div class="row">
            <input data-version-name="${escapeHtml(version.id)}" value="${escapeHtml(version.name)}" maxlength="80" />
            <button class="ghost-btn" data-action="rename-version" data-id="${escapeHtml(version.id)}">重命名</button>
            <button class="ghost-btn" data-action="preview-version" data-id="${escapeHtml(version.id)}">${preview?.id === version.id ? "关闭预览" : "预览"}</button>
            ${current ? '<span class="badge-current">当前</span>' : `<button class="ghost-btn" data-action="activate-version" data-id="${escapeHtml(version.id)}">设为当前</button>`}
          </div>
          <p class="hint">#${index + 1} · ${escapeHtml(version.createdAt)} · ${escapeHtml(sourceLabel(version.source))} · 开场 ${greetingCount(version.snapshot)} 个</p>
        </div>`;
      }).join("") : '<p class="settings-description">保存角色后会形成「初始版本」。</p>'}`;
  } else if (entry) {
    const ef = (label: string, key: string, value: string, multi = false) => multi
      ? `<div class="field"><label>${label}</label><textarea data-world-field="${key}">${escapeHtml(value)}</textarea></div>`
      : `<div class="field"><label>${label}</label><input data-world-field="${key}" value="${escapeHtml(value)}" /></div>`;
    content = `
      <div class="world-entry-form">
        <h3>编辑世界书条目</h3>
        ${ef("条目名称（仅用于管理）", "title", entry.title ?? "")}
        ${ef("触发关键词（逗号分隔）", "keys", entry.keys.join(", "))}
        ${ef("附加关键词（可选，至少命中一个）", "secondaryKeys", (entry.secondaryKeys ?? []).join(", "))}
        ${ef("设定内容", "content", entry.content, true)}
        <label class="world-toggle"><input type="checkbox" data-world-field="constant" ${entry.constant ? "checked" : ""} /> 常驻，无需关键词</label>
        <details class="world-advanced"><summary>高级触发规则</summary>
        <div class="field"><label>附加关键词逻辑</label><select data-world-field="selectiveLogic">
          ${([["any","至少一个"],["all","全部命中"],["notAny","全部不命中"],["notAll","不能全部命中"]] as const).map(([id, label]) =>
            `<option value="${id}" ${(entry.selectiveLogic ?? "any") === id ? "selected" : ""}>${label}</option>`).join("")}
        </select></div>
        ${ef("触发概率（0–100%）", "probability", String(entry.probability ?? 100))}
        ${ef("互斥分组（可选）", "group", entry.group ?? "")}
        ${ef("分组权重", "groupWeight", String(entry.groupWeight ?? 100))}
        <div class="field"><label>注入位置</label><select data-world-field="position">
          ${([["afterCharacter","角色设定后"],["beforeCharacter","角色设定前"],["depth","对话指定深度"],
            ["beforeExamples","示例对话前"],["afterExamples","示例对话后"],["authorNoteTop","作者注顶部"],
            ["authorNoteBottom","作者注底部"],["outlet","命名出口"]] as const).map(([id, label]) =>
            `<option value="${id}" ${(entry.position ?? "afterCharacter") === id ? "selected" : ""}>${label}</option>`).join("")}
        </select></div>
        <div class="field"><label>深度注入角色</label><select data-world-field="role">
          ${(["system", "user", "assistant"] as const).map(role => `<option value="${role}" ${(entry.role ?? "system") === role ? "selected" : ""}>${role}</option>`).join("")}
        </select></div>
        ${ef("对话深度（仅指定深度生效）", "depth", String(entry.depth ?? 4))}
        ${ef("出口名称（使用 {{outlet::名称}}）", "outletName", entry.outletName ?? "")}
        <label class="world-toggle"><input type="checkbox" data-world-field="selective" ${entry.selective !== false ? "checked" : ""} /> 启用附加关键词</label>
        <label class="world-toggle"><input type="checkbox" data-world-field="caseSensitive" ${entry.caseSensitive ? "checked" : ""} /> 区分大小写</label>
        <label class="world-toggle"><input type="checkbox" data-world-field="wholeWord" ${entry.wholeWord ? "checked" : ""} /> 完整词匹配</label>
        <label class="world-toggle"><input type="checkbox" data-world-field="recursive" ${entry.recursive ? "checked" : ""} /> 允许由其他条目内容触发</label>
        <label class="world-toggle"><input type="checkbox" data-world-field="excludeRecursion" ${entry.excludeRecursion ? "checked" : ""} /> 不接受其他条目触发</label>
        <label class="world-toggle"><input type="checkbox" data-world-field="preventRecursion" ${entry.preventRecursion ? "checked" : ""} /> 不触发其他条目</label>
        ${ef("递归启用级别（0 为立即）", "delayUntilRecursion", String(entry.delayUntilRecursion ?? 0))}
        <label class="world-toggle"><input type="checkbox" data-world-field="groupOverride" ${entry.groupOverride ? "checked" : ""} /> 分组优先使用高顺序条目</label>
        <label class="world-toggle"><input type="checkbox" data-world-field="useGroupScoring" ${entry.useGroupScoring ? "checked" : ""} /> 分组优先匹配更多关键词</label>
        <label class="world-toggle"><input type="checkbox" data-world-field="ignoreBudget" ${entry.ignoreBudget ? "checked" : ""} /> 忽略世界书预算</label>
        <div class="world-numbers">
          ${ef("持续消息数", "sticky", String(entry.sticky ?? 0))}
          ${ef("冷却消息数", "cooldown", String(entry.cooldown ?? 0))}
          ${ef("启用前最少消息数", "delay", String(entry.delay ?? 0))}
        </div>
        ${ef("生成类型（逗号分隔，留空不限）", "generationTypes", (entry.generationTypes ?? []).join(", "))}
        <div class="field"><label>额外扫描来源</label>
          ${([["persona","用户设定"],["description","角色描述"],["personality","角色性格"],["scenario","场景"],
            ["depthPrompt","角色深度提示"],["creatorNotes","作者备注"]] as const).map(([key, label]) =>
            `<label class="world-toggle"><input type="checkbox" data-world-field="scan:${key}" ${entry.scanSources?.includes(key) ? "checked" : ""} /> ${label}</label>`).join("")}
        </div>
        <p class="hint">关键词支持 /正则/标志。完整词匹配适合有词边界的语言。命名出口需在提示词中引用。</p>
        </details>
        <div class="world-numbers">
          ${ef("注入顺序", "order", String(entry.order))}
          ${ef("扫描消息数", "scanDepth", String(entry.scanDepth ?? 12))}
          ${ef("词元上限（留空不限）", "maxTokens", entry.maxTokens ? String(entry.maxTokens) : "")}
        </div>
        <div class="api-form-actions">
          <button class="primary-btn" data-action="apply-world-entry">应用条目</button>
          <button class="ghost-btn" data-action="cancel-world-entry">取消</button>
          <button class="link-btn danger" data-action="delete-world-entry">删除</button>
        </div>
      </div>`;
  } else {
    content = `
      <div class="field"><label>世界书预算占比 · <span id="world-budget-label">${Math.round((prompt.worldBudgetRatio ?? DEFAULT_WORLD_BUDGET_RATIO) * 100)}%</span></label>
        <input type="range" data-world-budget min="0.05" max="0.8" step="0.05" value="${prompt.worldBudgetRatio ?? DEFAULT_WORLD_BUDGET_RATIO}" />
        <div class="hint">占用提示词上下文预算的比例（默认 ${Math.round(DEFAULT_WORLD_BUDGET_RATIO * 100)}%），当前约 ${worldBudget} tokens；超出预算的条目会跳过。</div>
      </div>
      ${worldBudgetWarning}
      <div class="field"><label>编辑的世界书</label>
        <div class="row"><select id="world-book-select">
          <option value="" ${!book ? "selected" : ""}>角色专属</option>
          ${editor.books.map((b) => `<option value="${escapeHtml(b.id)}" ${b.id === book?.id ? "selected" : ""}>${escapeHtml(b.name)}</option>`).join("")}
        </select><button class="ghost-btn nowrap" data-action="new-shared-book">＋ 共享书</button></div>
        ${!book && entries.length ? '<button class="link-btn" data-action="publish-local-book">将专属条目转为共享书</button>' : ""}
      </div>
      ${book ? `<div class="field"><label>共享书名称</label><input data-book-name value="${escapeHtml(book.name)}" /></div>
        <label class="world-toggle"><input type="checkbox" data-link-book ${card.worldBookIds?.includes(book.id) ? "checked" : ""} /> 关联到此角色</label>
        <p class="hint">共享书的修改会应用到所有关联角色。</p>
        <button class="link-btn danger" data-action="${editor.deleteBookPending ? "confirm-delete-book" : "ask-delete-book"}">${editor.deleteBookPending ? "确认删除共享书" : "删除共享书"}</button>
      ` : ""}
      <div class="platform-heading"><strong>条目 · ${entries.length}</strong>
        <button class="primary-btn" data-action="new-world-entry">＋ 添加条目</button>
      </div>
      <p class="hint">世界书预算 ${worldBudget} tokens · 已注入 ${injectedCount} / ${entries.length} 条</p>
      <div class="extension-actions">
        <label class="ghost-btn upload-label">导入世界书 JSON<input id="world-book-import" type="file" accept=".json,application/json" hidden /></label>
        <button class="ghost-btn" data-action="export-world-book">导出当前书</button>
      </div>
      <input class="world-search" id="world-search" placeholder="搜索关键词或内容" />
      <div class="world-list">${rows || '<p class="settings-description">还没有条目。</p>'}</div>`;
  }
  return `<div class="modal-backdrop" data-action="close-character-editor">
    <div class="modal character-editor" role="dialog" aria-modal="true" aria-label="编辑角色">
      <h2>${editor.isNew ? "新建角色" : `编辑角色 · ${escapeHtml(card.name)}`}</h2>
      <p class="editor-subtitle">角色设定、提示词和世界书可在此统一编辑。</p>
      <nav class="editor-tabs">
        ${([["card", "角色设定"], ["prompt", "提示词"], ["world", "世界书"], ["versions", "版本"]] as const).map(([id, label]) =>
          `<button class="settings-tab ${tab === id ? "selected" : ""}" data-action="character-tab" data-tab="${id}">${uiIcon(id)} ${label}</button>`).join("")}
      </nav>
      <div class="editor-content">${content}</div>
      ${editor.error ? `<p class="editor-error" role="alert">${escapeHtml(editor.error)}</p>` : ""}
      <div class="modal-actions editor-footer">
        ${!editor.isNew ? `<button class="ghost-btn" data-action="export-json">${uiIcon("export")} JSON</button>
          <button class="ghost-btn" data-action="export-png">${uiIcon("export")} PNG</button><span class="footer-spacer"></span>` : ""}
        <button class="ghost-btn" data-action="close-character-editor">取消</button>
        <button class="primary-btn" data-action="save-character-editor">${editor.isNew ? "创建角色" : "保存角色"}</button>
      </div>
    </div>
  </div>`;
}

export function applyWorldEntry(): boolean {
  const editor = characterEditor;
  if (!editor?.entry) return true;
  const entry = editor.entry;
  // Read the live form before committing, including selects and checkboxes.
  document.querySelectorAll<HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement>(
    ".world-entry-form [data-world-field]",
  ).forEach((field) => updateWorldEntryField(entry, field.dataset.worldField ?? "", field.value,
    field instanceof HTMLInputElement && field.checked));
  if (!validWorldEntry(entry)) {
    editor.error = "请填写设定内容和触发关键词，或启用常驻。";
    return false;
  }
  const entries = editorWorldEntries(editor);
  commitWorldEntry(entries, entry);
  editor.entry = null;
  editor.error = "";
  return true;
}

export async function importCardFile(file: File): Promise<void> {
  try {
    const card = await importCharacterCard(file, activePreset());
    linkWorldBooksByName([card], state.worldBooks ?? []);
    if (file.type === "image/png" || file.name.toLowerCase().endsWith(".png")) {
      if (!card.avatarUrl) card.avatarUrl = await fileToAvatar(file);
      if (!card.portraitUrl) card.portraitUrl = await fileToSceneImage(file, 1400);
    }
    state.characters.push(card);
    ensureInitialVersion(state, card);
    state.sessions[card.id] = newSession(card, state.activePresetId, state.settings.activeModel);
    state.activeGroupId = undefined;
    state.activeCharacterId = card.id;
    set.convQuery("");
    set.stickBottom(true);
    scheduleSave();
    const features = cardFrontendFeatures(card);
    if (features.length) set.notice(`检测到「${card.name}」包含 ${features.join("、")}；远程脚本不会执行，相关区块会以占位提示显示。`);
    render();
    showToast(`已导入「${card.name}」${features.length ? "（含前端脚本，已安全降级）" : ""}`);
  } catch (error) {
    showToast(error instanceof Error ? error.message : "角色卡导入失败");
  }
}

export async function exportEditorCard(format: "json" | "png"): Promise<void> {
  const editor = characterEditor;
  if (!editor) return;
  if (!editor.card.name.trim()) {
    editor.error = "请先填写角色名称。";
    render();
    return;
  }
  if (editor.entry && !applyWorldEntry()) { render(); return; }
  try {
    const draftCard = { ...editor.card, promptConfig: structuredClone(editor.prompt) };
    const baseId = state.sessions[editor.card.id]?.presetId ?? state.activePresetId;
    const base = state.presets.find((p) => p.id === baseId) ?? state.presets[0];
    const preset = withWorldBooks({ ...base, ...editor.prompt }, editor.card, editor.books);
    const json = exportCharacterCard(draftCard, preset);
    const bytes = format === "png" ? await characterPng(editor.card, json) :
      new TextEncoder().encode(JSON.stringify(json, null, 2));
    const filename = editor.card.name.trim().replace(/[\\/:*?"<>|]/g, "_") + "." + format;
    if (await saveCardFile(filename, bytes)) showToast("角色卡已导出");
  } catch (error) {
    showToast(error instanceof Error ? error.message : "角色卡导出失败");
  }
}

export function deleteCharacter(id: string): void {
  for (const g of state.groups ?? []) g.memberIds = g.memberIds.filter(mid => mid !== id);
  const removedGroups = (state.groups ?? []).filter(g => g.memberIds.length === 0);
  state.groups = (state.groups ?? []).filter(g => g.memberIds.length > 0);
  for (const g of removedGroups) {
    delete state.sessions[`group:${g.id}`];
    if (state.chatArchives) delete state.chatArchives[`group:${g.id}`];
  }
  if (state.activeGroupId && !state.groups.some(g => g.id === state.activeGroupId)) state.activeGroupId = undefined;

  const index = state.characters.findIndex((c) => c.id === id);
  if (index < 0) return;
  if (streaming?.charId === id) {
    const controller = streamController;
    set.streaming(null);
    set.streamController(null);
    controller?.abort();
  }
  for (const session of [state.sessions[id], ...(state.chatArchives?.[id] ?? [])]) {
    if (session) memoryJobs.get(session.id)?.abort();
  }
  state.characters.splice(index, 1);
  delete state.sessions[id];
  if (state.chatArchives) delete state.chatArchives[id];
  if (state.activeCharacterId === id) {
    state.activeCharacterId = state.characters[Math.min(index, state.characters.length - 1)]?.id ?? "";
    set.draft("");
    set.chatError("");
    set.notice("");
    set.stickBottom(true);
  }
  set.deleteCharacterId(null);
  render();
  scheduleSave();
  showToast("角色及其对话已删除");
}
