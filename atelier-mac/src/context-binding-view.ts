/** 「资料 / 上下文」弹窗：编辑会话级资料绑定；只读展示解析结果入口。 */
import { state } from "./app-state.ts";
import { activeCharacter, activeSession } from "./app-domain.ts";
import { resolveSessionContext } from "./context-binding.ts";
import { escapeHtml } from "./format.ts";

export function renderContextBindingModal(): string {
  const session = activeSession();
  const card = state.characters.find(c => c.id === session.characterId) ?? activeCharacter();
  if (!session || !card) return "";
  const resolved = resolveSessionContext(state, session, card);
  const binding = resolved.binding;
  const versions = state.cardVersions?.[card.id] ?? [];
  const personaMode = binding.personaMode ?? "none";
  const selectedBooks = new Set(resolved.worldBookIds);
  return `<div class="modal-backdrop" data-action="close-context-binding">
    <div class="modal character-editor" role="dialog" aria-modal="true" aria-label="资料与上下文">
      <h2>资料 / 上下文 · ${escapeHtml(card.name)}</h2>
      <p class="hint">绑定只影响当前会话；保存后下一轮生效。分支会继承父会话绑定，父子之后各自修改互不影响。</p>
      <div class="editor-content">
        <div class="field"><label for="binding-version">角色卡版本</label>
          <select id="binding-version">
            <option value="" ${!binding.cardVersionId ? "selected" : ""}>跟随当前版本</option>
            ${versions.map(v => `<option value="${escapeHtml(v.id)}" ${binding.cardVersionId === v.id ? "selected" : ""}>固定：${escapeHtml(v.name)}${v.id === state.cardVersionActive?.[card.id] ? "（当前）" : ""}</option>`).join("")}
          </select>
          ${binding.cardVersionId && !resolved.cardVersion ? '<p class="editor-error">所选固定版本已不存在，装配时会跳过角色卡正文。</p>' : ""}
        </div>
        <label class="world-toggle"><input type="checkbox" id="binding-embedded-worldbook" ${resolved.embeddedWorldbook ? "checked" : ""} /> 启用角色卡内嵌世界书</label>
        <div class="field"><label>独立世界书（可多选）</label>
          ${(state.worldBooks ?? []).length ? state.worldBooks!.map(book => `<label class="world-toggle" style="display:flex;padding:3px 0"><input type="checkbox" name="binding-worldbook" value="${escapeHtml(book.id)}" ${selectedBooks.has(book.id) ? "checked" : ""} /> ${escapeHtml(book.name)} · ${book.entries.length} 条</label>`).join("") : '<p class="hint">还没有独立世界书，可在角色编辑器的世界书页创建共享书。</p>'}
        </div>
        <div class="field"><label for="binding-persona-mode">用户人设来源</label>
          <select id="binding-persona-mode">
            <option value="none" ${personaMode === "none" ? "selected" : ""}>不选人设</option>
            <option value="library" ${personaMode === "library" ? "selected" : ""}>人设库</option>
            <option value="custom" ${personaMode === "custom" ? "selected" : ""}>本会话自定义覆盖</option>
          </select>
        </div>
        <div class="field"><label for="binding-persona-id">人设库条目</label>
          <select id="binding-persona-id">
            <option value="">（未选择）</option>
            ${(state.userPersonas ?? []).map(p => `<option value="${escapeHtml(p.id)}" ${binding.personaId === p.id ? "selected" : ""}>${escapeHtml(p.name || "未命名")}</option>`).join("")}
          </select>
        </div>
        <div class="field"><label for="binding-persona-name">自定义人设名称</label><input id="binding-persona-name" value="${escapeHtml(binding.personaName ?? "")}" maxlength="120" /></div>
        <div class="field"><label for="binding-persona-text">本会话自定义人设</label><textarea id="binding-persona-text" rows="4">${escapeHtml(binding.personaText ?? "")}</textarea></div>
        <label class="world-toggle"><input type="checkbox" id="binding-guide-enabled" ${binding.guideEnabled ? "checked" : ""} /> 启用作者注释 / 常驻指导</label>
        <div class="field"><label for="binding-guide">常驻指导文本</label><textarea id="binding-guide" rows="4">${escapeHtml(binding.guide ?? "")}</textarea></div>
        <div class="field"><label for="binding-preset">提示词装配预设</label>
          <select id="binding-preset">
            ${state.presets.map(p => `<option value="${escapeHtml(p.id)}" ${resolved.presetId === p.id ? "selected" : ""}>${escapeHtml(p.name)}</option>`).join("")}
          </select>
        </div>
        <div class="memory-entry">
          <strong>当前生效来源</strong>
          <p class="hint">角色内容：${resolved.cardVersion ? `固定版本「${escapeHtml(resolved.cardVersion.name)}」` : "当前版本"} · 人设：${resolved.personaSource === "none" ? "无" : resolved.personaSource === "library" ? "人设库" : resolved.personaSource === "custom" ? "本会话自定义" : "来源缺失（沿用旧文本）"} · 常驻指导：${resolved.guide.enabled && resolved.guide.content.trim() ? "已启用" : "未启用"}</p>
          <p class="hint">世界书来源：${resolved.worldSources.length ? resolved.worldSources.map(s => `${escapeHtml(s.name)}（${s.entries} 条）`).join("、") : "无"}</p>
        </div>
      </div>
      <div class="modal-actions">
        <button class="ghost-btn" data-action="close-context-binding">取消</button>
        <button class="ghost-btn" data-action="save-context-binding-preview">保存并预览</button>
        <button class="primary-btn" data-action="save-context-binding">保存绑定</button>
      </div>
    </div>
  </div>`;
}
