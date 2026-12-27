/** 会话管理、分支树与各类确认弹窗。 */
import { renderCommandMarket } from "./command-market.ts";
import { buildChatTree, type ChatNode } from "./chat-tree.ts";
import { renderTextRules } from "./text-rules.ts";
import type { ChatSession } from "../../atelier-core/src/types.ts";
import { newId, nowIso, PROVIDER_TEMPLATES } from "./state.ts";
import { state, deletingDocId, draft, chatError, notice, characterEditor, deleteCharacterId, chatDialog, commandMarket, pendingCommand, previewOpen, contextBindingOpen, rulesOpen, ruleDraft, ruleEditId, ruleSample, ruleResult, showAddProvider, streaming, stickBottom, expandedChatNodes, collapsedBranches, requestDiagnostics, set, scheduleSave } from "./app-state.ts";
import { renderContextBindingModal } from "./context-binding-view.ts";
import { resolveSessionContext } from "./context-binding.ts";
import { computeRequestCacheDiff, type CacheSlotStatus } from "../../atelier-core/src/request-cache-diff.ts";
import { escapeHtml } from "./format.ts";
import { activeSessionOwnerKey, activeCharacter, activeSession, saveSessionDraft, restoreSessionDraft, newSession } from "./app-domain.ts";
import { renderCharacterEditor } from "./character-editor.ts";
import { renderExperience } from "./experience-view.ts";
import { assembleActivePrompt } from "./streaming.ts";
import { render } from "./app-render.ts";

export function archives(): ChatSession[] {
  state.chatArchives ??= {};
  return state.chatArchives[activeSessionOwnerKey()] ??= [];
}

export function chatTitle(session: ChatSession): string {
  return session.title?.trim() || session.messages.find((m) => m.role === "user")?.content.slice(0, 24) || "新对话";
}

export function switchChat(id: string): void {
  if (streaming) return;
  const current = activeSession();
  saveSessionDraft();
  if (current.id === id) { set.chatDialog(null); render(); return; }
  const list = archives();
  const index = list.findIndex((s) => s.id === id);
  if (index < 0) return;
  const [next] = list.splice(index, 1);
  list.unshift(current);
  state.sessions[activeSessionOwnerKey()] = next;
  restoreSessionDraft();
  set.pendingCommand(null);
  set.chatError("");
  set.notice("");
  set.chatDialog(null);
  set.stickBottom(true);
  render();
  scheduleSave();
}

export function createChatBranch(messageId?: string, title?: string): void {
  if (streaming) return;
  const current = activeSession();
  saveSessionDraft();
  let next: ChatSession;
  if (messageId) {
    const index = current.messages.findIndex((m) => m.id === messageId);
    if (index < 0) return;
    next = structuredClone(current);
    next.id = newId("session");
    next.messages = next.messages.slice(0, index + 1);
    if (next.memory?.throughMessageId && !next.messages.some((m) => m.id === next.memory?.throughMessageId)) {
      next.memorySummary = "";
      next.memory.throughMessageId = undefined;
      next.memory.dirty = false;
    }
    next.branchFrom = { sessionId: current.id, messageId };
    next.title = title?.trim() || branchTitle(current);
    next.familyId = current.familyId ?? current.id;
    next.branchOp = "fork";
    // Fork 是独立剧情时间线：不共享父分支的 branchId、检查点与召回冷却
    next.timeline = { branchId: newId("br"), revision: 0, lastStoryChangeRevision: 0, checkpoints: [] };
    next.recallCooldowns = {};
    next.createdAt = next.updatedAt = nowIso();
  } else {
    next = newSession(activeCharacter(), current.presetId, state.settings.activeModel);
    if (current.contextBinding) next.contextBinding = structuredClone(current.contextBinding);
    next.familyId = newId("family");
    next.title = `对话 ${archives().length + 2}`;
  }
  if (current.groupId) next.groupId = current.groupId;
  archives().unshift(current);
  state.sessions[activeSessionOwnerKey()] = next;
  restoreSessionDraft();
  set.pendingCommand(null);
  set.chatError("");
  set.notice("");
  set.chatDialog(null);
  set.stickBottom(true);
  render();
  scheduleSave();
}

export function branchTitle(session: ChatSession): string {
  const base = chatTitle(session).replace(/ · 分支(?: \d+)?$/, "");
  return `${base} · 分支 ${archives().length + 1}`;
}

export function renderChatTree(sessions: ChatSession[], currentId: string): string {
  const nodes = buildChatTree(sessions);
  const renderNode = ({ session: item, children }: ChatNode): string => {
    const groups = new Map<string, ChatNode[]>();
    for (const child of children) {
      const key = child.session.branchFrom?.messageId ?? "";
      groups.set(key, [...(groups.get(key) ?? []), child]);
    }
    const current = item.id === currentId;
    const missing = item.branchFrom && !sessions.some(s => s.id === item.branchFrom?.sessionId);
    return `<li class="tree-branch">
      <details class="tree-node ${current ? "tree-current" : ""}" data-tree-node="${escapeHtml(item.id)}" ${expandedChatNodes.has(item.id) ? "open" : ""}>
        <summary><span class="tree-dot"></span><span class="tree-name">${escapeHtml(chatTitle(item))}</span>
          ${current ? '<span class="badge-current">当前</span>' : ""}<small>${item.messages.length} 条</small></summary>
        <div class="tree-details">
          ${missing ? '<p class="hint">原对话已删除，保留此分支。</p>' : ""}
          <div class="field"><label>对话名称</label><input data-chat-title="${escapeHtml(item.id)}" value="${escapeHtml(chatTitle(item))}" /></div>
          <div class="tree-actions">
            ${!current ? `<button class="ghost-btn" data-action="switch-chat" data-id="${escapeHtml(item.id)}">打开</button>` : ""}
            <button class="ghost-btn" data-action="rename-chat" data-id="${escapeHtml(item.id)}">保存名称</button>
            <button class="link-btn danger" data-action="ask-delete-chat" data-id="${escapeHtml(item.id)}">删除</button>
          </div>
        </div>
      </details>
      ${groups.size ? `<button class="tree-fold" data-action="toggle-tree-children" data-id="${escapeHtml(item.id)}" aria-expanded="${!collapsedBranches.has(item.id)}">
        ${collapsedBranches.has(item.id) ? "展开分支" : "收起分支"} · ${children.length}</button>
      <ul class="tree-children" ${collapsedBranches.has(item.id) ? "hidden" : ""}>${[...groups.entries()].map(([messageId, descendants]) => {
        const index = item.messages.findIndex(m => m.id === messageId);
        const source = item.messages[index]?.content.replace(/\s+/g, " ").slice(0, 55);
        return `<li class="tree-junction"><div class="tree-origin"><span>⑂</span>
          ${index >= 0 ? `第 ${index + 1} 条处分支` : "分支起点已删除"}${source ? " · " + escapeHtml(source) : ""}</div>
          <ul class="tree-children">${descendants.map(renderNode).join("")}</ul></li>`;
      }).join("")}</ul>` : ""}
    </li>`;
  };
  return `<ul class="branch-tree">${nodes.map(renderNode).join("")}</ul>`;
}

export function renderChatDialog(): string {
  if (!chatDialog || !state.characters.length) return "";
  const session = activeSession();
  let title = "";
  let body = "";
  let actions = "";
  if (chatDialog.kind === "manage") {
    title = "对话树";
    const timeline = session.timeline;
    body = `<p class="hint">沿树枝查看故事走向。展开节点可打开、重命名或删除对话。消息菜单可创建新的分支。</p>
      <details class="memory-entry" open><summary>剧情检查点与回退${timeline ? ` · 分支 ${escapeHtml(timeline.branchId.slice(-6))} · revision ${timeline.revision}` : ""}</summary>
        <p class="hint">每次发送或重生成前都会自动存档消息、宏变量与世界书效果（最多保留最近 40 个）。回退会开启新分支且版本号不回退，旧异步结果不会覆盖当前剧情。</p>
        <div class="row"><input id="manual-checkpoint-label" placeholder="给当前剧情状态起个名字（可选）" maxlength="80" /><button class="ghost-btn" data-action="add-checkpoint">保存检查点</button></div>
        ${timeline?.undo ? `<div class="row"><span class="hint">最近一次回退可恢复</span><button class="ghost-btn" data-action="undo-rollback" ${streaming ? "disabled" : ""}>↩ 撤销回退</button></div>` : ""}
        ${timeline?.checkpoints.length ? [...timeline.checkpoints].reverse().map((cp, index) => `<div class="token-row"><span>${escapeHtml(cp.label)} · ${cp.messages.length} 条消息 · ${escapeHtml(cp.at.slice(11, 19))}</span><button class="ghost-btn" data-action="rollback-checkpoint" data-id="${escapeHtml(cp.id)}" ${streaming || (index === 0 && timeline.branchId === cp.branchId) ? "disabled" : ""}>回退到此</button></div>`).join("") : '<p class="hint">发送一条消息后这里会出现自动检查点。</p>'}
      </details>
      ${renderChatTree([session, ...archives()], session.id)}
      <details class="memory-entry"><summary>导入 / 导出 SillyTavern 聊天记录 · 跨角色移动</summary>
        <p class="hint">支持 ST 的 .json（数组）与 .jsonl 聊天记录，保留多版本回复（swipes）、备选切换位置与会话元数据。</p>
        <div class="row"><button class="ghost-btn" data-action="export-st-chat" data-format="json">导出 ST .json</button>
          <button class="ghost-btn" data-action="export-st-chat" data-format="jsonl">导出 ST .jsonl</button>
          <label class="ghost-btn upload-label">导入 ST 聊天<input id="st-chat-import-file" type="file" accept=".json,.jsonl,application/json" hidden /></label></div>
        <div class="field"><label>把会话移动到另一个角色</label>
          <div class="row"><select id="move-source-session">
            ${[session, ...archives()].map(s => `<option value="${escapeHtml(s.id)}" ${s.id === session.id ? "selected" : ""}>${escapeHtml((s.title || (s.id === session.id ? "当前对话" : "归档对话")) + `（${s.messages.length} 条）`)}</option>`).join("")}
          </select><select id="move-target-char">
            ${state.characters.filter(c => c.id !== (session.groupId ? "__group__" : activeCharacter().id)).map(c => `<option value="${escapeHtml(c.id)}">${escapeHtml(c.name)}</option>`).join("")}
          </select><button class="ghost-btn" data-action="move-chat">移动</button></div></div>
      </details>`;
    actions = `<button class="ghost-btn" data-action="manager-memory">当前对话记忆</button>
      ${session.messages.length ? `<button class="ghost-btn" data-action="fork-chat" data-id="${escapeHtml(session.messages.at(-1)!.id)}">从末尾分支</button>` : ""}
      <button class="primary-btn" data-action="new-chat">＋ 新建对话</button>`;
  } else if (chatDialog.kind === "group-new") {
    title = "新建多角色群聊";
    body = `<div class="field"><label>群聊名称</label><input id="group-name-input" maxlength="60" placeholder="例如：修仙宗门群像" value="" /></div>
      <div class="field"><label>选择参与角色（至少 2 位）</label>
        <div class="editor-content">${state.characters.map(c => `<label class="world-toggle" style="display:flex;padding:4px 0"><input type="checkbox" name="group-member" value="${escapeHtml(c.id)}" /> ${escapeHtml(c.name)}</label>`).join("")}</div></div>
      <div class="field"><label>发言顺序策略</label><select id="group-strategy-select">
        <option value="round_robin">轮流发言（按成员顺序）</option>
        <option value="mention">点名优先（@角色名 优先回答，未点名则轮流）</option>
      </select></div>`;
    actions = `<button class="primary-btn" data-action="create-group-confirm">创建群聊</button>`;
  } else if (chatDialog.kind === "group-members") {
    const g = state.activeGroupId ? state.groups?.find(x => x.id === state.activeGroupId) : undefined;
    if (!g) return "";
    title = `群聊成员 · ${g.name}`;
    const notIn = state.characters.filter(c => !g.memberIds.includes(c.id));
    body = `<div class="field"><label>群聊名称</label><input id="group-rename-input" maxlength="60" value="${escapeHtml(g.name)}" /></div>
      <div class="field"><label>发言顺序策略</label><select id="group-edit-strategy">
        <option value="round_robin" ${g.strategy === "round_robin" ? "selected" : ""}>轮流发言</option>
        <option value="mention" ${g.strategy === "mention" ? "selected" : ""}>点名优先</option>
      </select></div>
      <p class="hint">当前成员（至少保留 1 位）：</p>
      ${g.memberIds.map(mid => { const c = state.characters.find(x => x.id === mid); return c ? `<div class="memory-entry row"><strong>${escapeHtml(c.name)}</strong><span style="flex:1"></span><button class="ghost-btn" data-action="group-remove-member" data-id="${escapeHtml(c.id)}" ${g.memberIds.length <= 1 ? "disabled" : ""}>移出群聊</button></div>` : ""; }).join("")}
      ${notIn.length ? `<div class="row field"><select id="group-add-select">${notIn.map(c => `<option value="${escapeHtml(c.id)}">${escapeHtml(c.name)}</option>`).join("")}</select><button class="ghost-btn" data-action="group-add-member">＋ 添加成员</button></div>` : ""}`;
    actions = `<button class="primary-btn" data-action="group-save-meta">保存群设置</button>`;
  } else if (chatDialog.kind === "branch") {
    title = "从此消息创建分支";
    const index = session.messages.findIndex((m) => m.id === (chatDialog as { id: string }).id);
    if (index < 0) return "";
    const message = session.messages[index];
    const excerpt = message.content.replace(/\s+/g, " ").trim();
    body = `<p class="settings-description">复制截至此处的 ${index + 1} 条消息，原对话保持不变。</p>
      <div class="branch-preview"><span>${message.role === "user" ? "你的消息" : "角色消息"}</span>
        <p>${escapeHtml(excerpt.slice(0, 100))}${excerpt.length > 100 ? "…" : ""}</p></div>
      <div class="field"><label for="branch-title">新对话名称</label>
        <input id="branch-title" maxlength="100" value="${escapeHtml(branchTitle(session))}" /></div>`;
    actions = '<button class="primary-btn" data-action="confirm-branch">创建分支</button>';
  } else if (chatDialog.kind === "edit-message") {
    title = "编辑消息";
    const msg = session.messages.find((m) => m.id === (chatDialog as { id: string }).id);
    if (!msg) return "";
    body = `<div class="field"><textarea id="message-editor" rows="8">${escapeHtml(msg.content)}</textarea></div>
      <p class="hint">「原地保存」会推进剧情版本并保留后续消息；「另存为新分支」不改动当前对话，原对话完整保留在归档中。</p>`;
    actions = `<button class="ghost-btn" data-action="edit-message-branch">另存为新分支</button>
      ${msg.role === "user" ? '<button class="ghost-btn" data-action="edit-branch-regenerate">在新分支重新生成</button>' : ""}
      <button class="primary-btn" data-action="save-message">原地保存</button>`;
  } else {
    title = chatDialog.kind === "delete-chat" ? "删除对话？" : "删除消息？";
    body = '<p class="settings-description">删除后无法撤销。</p>';
    actions = `<button class="primary-btn delete-confirm" data-action="confirm-chat-delete">确认删除</button>`;
  }
  return `<div class="modal-backdrop" data-action="close-chat-dialog">
    <div class="modal chat-dialog" role="dialog" aria-modal="true" aria-label="${title}">
      <h2>${title}</h2>${body}
      <div class="modal-actions"><button class="ghost-btn" data-action="close-chat-dialog">${chatDialog.kind === "branch" ? "取消" : "关闭"}</button>${actions}</div>
    </div>
  </div>`;
}

export function renderModals(): string {
  let html = renderChatDialog() + renderExperience();
  if (rulesOpen) html += renderTextRules(ruleDraft, ruleEditId, ruleSample, ruleResult, escapeHtml);
  if (previewOpen && state.characters.length) {
    const session = structuredClone(activeSession());
    const command = pendingCommand?.sessionId === session.id ? pendingCommand.command : undefined;
    const lastRequest = requestDiagnostics.find(d => d.sessionId === session.id && d.messages?.length);
    let draftId: string | undefined;
    if (draft.trim()) {
      draftId = "preview-draft";
      session.messages.push({ id: draftId, role: "user", content: draft.trim(), createdAt: nowIso(),
        excludeFromContext: command && (command.temporary || !command.keepText) || undefined,
        promptInstruction: command?.keepPrompt && !command.temporary ? command.prompt : undefined });
    }
    const p = assembleActivePrompt(session, undefined, command, draftId);
    const droppedConstants = (p.worldDiagnostics ?? []).filter(d => d.enabled !== false && d.constant && d.reason === "预算不足");
    const warnings = p.warnings ?? [];
    const ownerCard = state.characters.find(c => c.id === session.characterId) ?? activeCharacter();
    const resolved = session.groupId || !ownerCard ? null : resolveSessionContext(state, session, ownerCard);
    const bindingMeta = resolved ? `<div class="memory-entry">
      <strong>本轮绑定</strong>
      <p class="hint">角色内容：${resolved.cardVersion ? `固定版本「${escapeHtml(resolved.cardVersion.name)}」` : "当前版本"} · 提示词预设：${escapeHtml(resolved.preset.name)} · 人设：${resolved.personaSource === "none" ? "无" : resolved.personaSource === "library" ? `人设库${resolved.personaName ? `（${escapeHtml(resolved.personaName)}）` : ""}` : resolved.personaSource === "custom" ? "本会话自定义" : "来源缺失（沿用旧文本）"} · 常驻指导：${resolved.guide.enabled && resolved.guide.content.trim() ? "已启用" : "未启用"}</p>
      <p class="hint">世界书来源：${resolved.worldSources.length ? resolved.worldSources.map(s => `${escapeHtml(s.name)}（${s.entries} 条）`).join("、") : "无"}</p>
    </div>` : "";
    const cacheDiff = computeRequestCacheDiff(p.messages, lastRequest?.messages, {
      model: state.settings.activeModel, previousModel: lastRequest?.model,
    });
    const cacheLabel: Record<CacheSlotStatus, string> = { hit: "一致前缀", break: "首处差异", cascade: "差异之后", appended: "本次新增" };
    const cacheRate = cacheDiff.totals.prefixHitRate === null ? "—" : `${(cacheDiff.totals.prefixHitRate * 100).toFixed(1)}%`;
    html += `<div class="modal-backdrop" data-action="close-prompt-preview"><div class="modal character-editor" role="dialog" aria-modal="true" aria-label="提示词预览">
      <h2>提示词预览 <small class="hint">实际发送与下一轮预测</small></h2><div class="editor-content">
      ${warnings.length ? `<p class="editor-error">${warnings.map(w => escapeHtml(w)).join("<br/>")}</p>` : ""}
      ${bindingMeta}
      <p class="hint">下方为「下一轮预测」（按当前绑定、世界书和输入框草稿重新装配，不写入历史、不调用模型）。</p>
      <strong>${p.tokenizer ?? "本地 BPE"} · ${p.totalTokens} / ${p.budgetTokens} tokens · 未选入 ${p.droppedHistoryCount} 条历史</strong>
      ${droppedConstants.length ? `<p class="editor-error">有 ${droppedConstants.length} 条常驻世界书条目因预算不足未注入：${escapeHtml(droppedConstants.map(d => d.title).slice(0, 3).join("、"))}${droppedConstants.length > 3 ? " 等" : ""}。可在角色编辑器提高世界书预算占比或精简条目。</p>` : ""}
      <details><summary>预算分层</summary>${p.layers.map(l => `<div class="token-row"><span>${escapeHtml(l.name)}</span><span>${l.tokens}</span></div>`).join("")}</details>
      ${p.worldDiagnostics?.length ? `<details open><summary>世界书触发诊断（已注入 ${p.worldDiagnostics.filter(d => d.selected).length} / ${p.worldDiagnostics.length} 条，注入 ${p.worldDiagnostics.filter(d => d.selected).reduce((n, d) => n + d.tokens, 0)} tokens）</summary>${p.worldDiagnostics.map(d => `<div class="token-row"><span>${d.selected ? "✅" : "⏸"} ${escapeHtml(d.title)} · ${escapeHtml(d.reason)}</span><span>${d.tokens} tokens</span></div>`).join("")}</details>` : ""}
      <div class="memory-entry">
        <strong>前缀缓存预测 · 一致率 ${cacheRate}</strong>
        <p class="hint">${cacheDiff.status === "no-previous" ? "本会话还没有历史请求可供对比；下一轮预测中的条目均为新增。" :
          cacheDiff.status === "identical" ? "下一轮预测的消息序列与上次实际发送完全一致（供应商仍会按 TTL 与缓存策略决定是否命中）。" :
          escapeHtml(cacheDiff.breakReason ?? "前缀存在差异")}</p>
        ${lastRequest ? `<p class="hint">命中 ${cacheDiff.totals.hitTokens} tok · 差异 ${cacheDiff.totals.breakTokens} tok · 差异波及 ${cacheDiff.totals.cascadeTokens} tok · 新增 ${cacheDiff.totals.appendedTokens} tok</p>` : ""}
        ${cacheDiff.diffPreview ? `<div class="cache-diff-preview"><div>上次：${escapeHtml(cacheDiff.diffPreview.before.join(" / ").slice(0, 160))}</div><div>本次：${escapeHtml(cacheDiff.diffPreview.after.join(" / ").slice(0, 160))}</div></div>` : ""}
      </div>
      <details class="memory-entry" ${lastRequest ? "" : "open"}><summary>最近一次实际发送${lastRequest ? ` · ${escapeHtml(lastRequest.model)} · ${lastRequest.promptTokens} tokens` : " · 尚无记录"}</summary>
        ${lastRequest ? `<p class="hint">${escapeHtml(lastRequest.at)} · ${escapeHtml(lastRequest.presetName)} · 仅保存在本机内存，重启后清空。</p>
          ${(lastRequest.messages ?? []).map((m, i) => `<details class="memory-entry"><summary>${i + 1} · ${escapeHtml(m.role)}</summary><pre class="prompt-content">${escapeHtml(m.content)}</pre></details>`).join("")}`
          : '<p class="hint">发送一条消息后，这里会显示真正送入模型的最终消息。</p>'}
      </details>
      ${p.messages.map((m, i) => {
        const status = cacheDiff.messageStatus[i];
        return `<details class="memory-entry"><summary>下一轮 ${i + 1} · ${escapeHtml(m.role)} ${status ? `<span class="cache-badge cache-${status}">${cacheLabel[status]}</span>` : ""}</summary><pre class="prompt-content">${escapeHtml(m.content)}</pre></details>`;
      }).join("")}
      </div><div class="modal-actions"><button class="ghost-btn" data-action="close-prompt-preview">关闭</button></div></div></div>`;
  }
  if (contextBindingOpen && state.characters.length) html += renderContextBindingModal();
  if (commandMarket) html += renderCommandMarket(commandMarket, escapeHtml);
  if (deletingDocId) {
    const doc = state.ragDocuments?.find(d => d.id === deletingDocId);
    if (doc) html += `<div class="modal-backdrop" data-action="cancel-rag-remove">
      <div class="modal" role="alertdialog" aria-modal="true" aria-label="删除知识库文档">
        <h2>删除「${escapeHtml(doc.title)}」？</h2>
        <p>此操作只会移除知识库中的副本，不影响原文件。</p>
        <div class="modal-actions"><button class="ghost-btn" data-action="cancel-rag-remove">取消</button>
        <button class="primary-btn delete-confirm" data-action="confirm-rag-remove">删除文档</button></div>
      </div></div>`;
  }
  if (deleteCharacterId) {
    const card = state.characters.find((c) => c.id === deleteCharacterId);
    if (card) html += `<div class="modal-backdrop" data-action="cancel-delete-character">
      <div class="modal" role="alertdialog" aria-modal="true" aria-label="确认删除角色">
        <h2>删除「${escapeHtml(card.name)}」？</h2>
        <p class="settings-description">角色设定、世界书和此角色的对话记录将一并删除。此操作无法撤销。</p>
        <div class="modal-actions">
          <button class="ghost-btn" data-action="cancel-delete-character">取消</button>
          <button class="primary-btn delete-confirm" data-action="confirm-delete-character">删除角色</button>
        </div>
      </div>
    </div>`;
  }
  if (showAddProvider) {
    html += `
    <div class="modal-backdrop" data-action="close-modal">
      <div class="modal" role="dialog" aria-label="添加模型平台">
        <h2>添加模型平台</h2>
        <p class="settings-description">选择平台以填入接口地址，随后填写密钥并同步模型。</p>
        <input class="platform-search" id="platform-filter" placeholder="搜索平台名称或协议" autocomplete="off" />
        <div class="template-list">
          ${([
            ["常用平台", ["openai", "deepseek", "anthropic", "qwen", "zhipu", "moonshot"]],
            ["聚合与本地", ["siliconflow", "openrouter", "ollama"]],
            ["其他", ["custom"]],
          ] as const).map(([label, keys]) => `<div class="template-group">
            <div class="section-title">${label}</div>
            ${keys.map((key) => PROVIDER_TEMPLATES.find((t) => t.key === key)).filter((t): t is NonNullable<typeof t> => Boolean(t)).map((t) => `
              <button class="template-item" data-action="add-provider-template" data-template="${t.key}"
                data-search="${escapeHtml((t.name + " " + t.key + " " + t.hint + " " + t.protocol).toLowerCase())}">
                <span class="tpl-name">${escapeHtml(t.name)}</span>
                <span class="tpl-hint">${escapeHtml(t.hint)}</span>
              </button>`).join("")}
          </div>`).join("")}
        </div>
        <div class="modal-actions">
          <button class="ghost-btn" data-action="close-modal">取消</button>
        </div>
      </div>
    </div>`;
  }
  if (characterEditor) html += renderCharacterEditor(characterEditor);
  return html;
}
