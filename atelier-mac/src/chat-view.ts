/** 顶栏、对话列表与消息流视图。 */
import type { CharacterCard, ChatMessage, ChatSession } from "@core/types.ts";
import { stripMvuBlocks } from "../../atelier-core/src/mvu.ts";
import { stripRedactTags } from "../../atelier-core/src/redaction.ts";
import { renderCandidateDock, renderRedactionAwareHtml } from "./play-panels.ts";
import { renderDiceCardHtml } from "../../atelier-core/src/dice.ts";
import { getTtsPlaybackStatus } from "./tts-controller.ts";
import { state, streaming, convQuery, chatError, notice, quickPanel, draft, pendingCommand, ruleRenderGeneration, root, set, belongsToSession, highlightMessageId } from "./app-state.ts";
import { activeCharacter, activeSession, sceneCard, importedCommands } from "./app-domain.ts";
import { escapeHtml, avatarStyle, avatarInner, renderRichText, colorDialogue, fmtStart, fmtDay } from "./format.ts";
import { expandChatMacros } from "../../atelier-core/src/prompt.ts";
import { characterGreetings } from "./state.ts";
import { uiIcon } from "./ui.ts";
import { loginPersona } from "./onboarding.ts";
import { parseResponseOptions } from "./response-options.ts";
import { renderQuickPanel } from "./quick-panel.ts";
import { computeDisplayText } from "./regex-rules.ts";
import { searchMessagesAcrossChats, activeOwnerKey } from "./session-ops.ts";
import { groupPreferredSpeaker } from "./app-state.ts";

export const CAMERA_SVG
 = `<svg viewBox="0 0 16 16" width="11" height="11" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2.2 5.2h2.2l.9-1.5h5.4l.9 1.5h2.2v7.5H2.2z"/><circle cx="8" cy="8.7" r="2"/></svg>`;

export const SEARCH_SVG = `<svg viewBox="0 0 16 16" width="13" height="13" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" aria-hidden="true"><circle cx="7" cy="7" r="4.4"/><path d="M10.4 10.4L14 14"/></svg>`;

export function renderTopbar(): string {
  return `
    <header class="titlebar" data-tauri-drag-region>
      <div class="brand"><span class="brand-mark">A</span>Atelier</div>
      <div class="spacer" data-tauri-drag-region></div>
      <button class="ghost-btn" data-action="open-profile" title="本机身份与用户设定" ${streaming ? "disabled" : ""}>${uiIcon("card")} ${escapeHtml(loginPersona(state)?.name ?? "用户设定")}</button>
      <button class="ghost-btn ${state.inspectorOpen ? "active" : ""}" data-action="open-settings" title="设置 (⌘,)" aria-expanded="${state.inspectorOpen}">${uiIcon("settings")} 设置</button>
    </header>
  `;
}

export function convItems(): string {
  const q = convQuery.trim().toLowerCase();
  const list = state.characters.filter((c) => {
    if (!q) return true;
    if (c.name.toLowerCase().includes(q)) return true;
    const session = state.sessions[c.id];
    return Boolean(session?.messages.some((m) => m.content.toLowerCase().includes(q)));
  });
    const globalHits = q ? searchMessagesAcrossChats(state, convQuery, 12) : [];
  const searchBlock = globalHits.length ? `<div class="search-hits">${globalHits.map(h => `<div class="conv-item search-hit" data-action="search-jump" data-sid="${escapeHtml(h.sessionId)}" data-cid="${escapeHtml(h.characterId)}" data-mid="${escapeHtml(h.messageId)}" role="button" tabindex="0"><div class="conv-main"><div class="conv-title">${escapeHtml(h.speakerName || (h.role === "user" ? "用户" : "角色"))} · ${escapeHtml(h.sessionTitle)}${h.isArchived ? "（归档）" : ""}</div><div class="conv-sub">${escapeHtml(h.snippet)}</div></div></div>`).join("")}</div>` : "";
  if (list.length === 0 && !searchBlock) {
    return `<div class="conv-empty">${state.characters.length ? "没有匹配的对话" : "还没有角色"}</div>`;
  }
  if (searchBlock && list.length === 0) return searchBlock;
  const groupItems = (state.groups ?? []).filter(g => !q || g.name.toLowerCase().includes(q)).map(g => {
    const gs = state.sessions[`group:${g.id}`];
    const selected = state.activeGroupId === g.id ? "selected" : "";
    return `<div class="conv-item group-item ${selected}" data-action="select-group" data-id="${escapeHtml(g.id)}" role="button" tabindex="0">
      <div class="conv-avatar">${escapeHtml(g.name.slice(0, 1))}</div>
      <div class="conv-main"><div class="conv-title">👥 ${escapeHtml(g.name)}</div><div class="conv-sub">${g.memberIds.length} 位角色 · 群聊</div></div>
      <div class="conv-end"><span class="conv-date">${escapeHtml(fmtDay(gs?.createdAt ?? g.createdAt))}</span></div>
    </div>`;
  }).join("");
  return groupItems + searchBlock + list
    .map((c) => {
      const session = state.sessions[c.id];
      const startedIso = session?.createdAt ?? c.createdAt;
      const selected = c.id === state.activeCharacterId && !state.activeGroupId ? "selected" : "";
      const hasImg = Boolean(c.avatarUrl);
      return `
        <div class="conv-item ${selected}" data-action="select-character" data-id="${c.id}" role="button" tabindex="0">
          <button class="conv-avatar ${hasImg ? "has-img" : ""}" style="${hasImg ? "" : avatarStyle(c.name)}" data-action="pick-avatar" data-id="${c.id}" title="点击更换头像" aria-label="更换 ${escapeHtml(c.name)} 的头像">
            ${avatarInner(c)}
            <span class="conv-avatar-edit">${CAMERA_SVG}</span>
          </button>
          <div class="conv-main">
            <div class="conv-title">${escapeHtml(c.name)}</div>
            <div class="conv-sub">开始于 ${escapeHtml(fmtStart(startedIso))}</div>
          </div>
          <div class="conv-end">
            <span class="conv-date">${escapeHtml(fmtDay(startedIso))}</span>
            <button class="delete-character-btn" data-action="ask-delete-character" data-id="${escapeHtml(c.id)}" title="删除角色" aria-label="删除 ${escapeHtml(c.name)}">
              <svg class="ui-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 7h16M9 7V4h6v3M7 7l1 13h8l1-13M10 10v7m4-7v7"/></svg>
            </button>
          </div>
        </div>
      `;
    })
    .join("");
}

export function renderSidebar(): string {
  return `
    <aside class="sidebar">
      <div class="sidebar-head">
        <span class="sidebar-title">对话</span>
        <span class="sidebar-count">${state.characters.length}</span>
      </div>
      <div class="sidebar-search">
        ${SEARCH_SVG}
        <input id="conv-search" placeholder="搜索对话" value="${escapeHtml(convQuery)}" spellcheck="false" autocomplete="off" />
      </div>
      <div class="sidebar-hint">右键角色可编辑设定</div>
      <div class="conv-list" id="conv-list">${convItems()}</div>
      <div class="sidebar-foot">
        <button class="primary-btn new-char-btn" data-action="new-character">${uiIcon("add")} 新建角色</button>
        <label class="ghost-btn upload-label import-button" title="导入 JSON 或 PNG 角色卡">${uiIcon("import")} 导入
          <input id="character-import-file" type="file" accept=".json,.png,application/json,image/png" hidden />
        </label>
        <button class="ghost-btn group-create-btn" data-action="open-group-create" title="新建多角色群聊">群聊</button>
      </div>
    </aside>
  `;
}

export function renderMessageBodyHtml(shown: string, isUser: boolean, session: ChatSession, msgKey: string): string {
  const cleaned = stripMvuBlocks(shown);
  const kind = session.play?.redactKind ?? "bar";
  if (isUser) return renderRedactionAwareHtml(cleaned, t => colorDialogue(escapeHtml(t)), msgKey, kind) ?? colorDialogue(escapeHtml(cleaned));
  const text = parseResponseOptions(cleaned, false).text;
  return renderRedactionAwareHtml(text, renderRichText, msgKey, kind) ?? renderRichText(text);
}

function renderMessage(msg: ChatMessage, _char: CharacterCard, isLast: boolean): string {
  const isUser = msg.role === "user";
  const session = activeSession();
  const metaParts: string[] = [];
  if (isUser && msg.personaName) metaParts.push(msg.personaName);
  if (!isUser && session.groupId) {
    const speakerName = msg.speakerName || state.characters.find(c => c.id === msg.speakerId)?.name || _char.name;
    metaParts.push(`【${speakerName}】`);
  }
  if (!isUser && msg.model) metaParts.push(msg.model);
  if (!isUser && msg.aborted) metaParts.push("已中止");
  if (!isUser && session.mvu?.receipts?.some(r => r.messageId === msg.id)) metaParts.push("MVU 已结算");
  const userAvatar = isUser ? state.userPersonas?.find((p) => p.id === msg.personaId)?.avatarUrl : undefined;
  const meta = metaParts.length ? `<span class="message-attribution">${userAvatar ? `<img src="${escapeHtml(userAvatar)}" alt="" />` : ""}${escapeHtml(metaParts.join(" · "))}</span>` : "";
  const preset = state.presets.find(p => p.id === session.presetId) ?? state.presets[0];
  const shown = computeDisplayText(msg, session.messages, {
    cardExtensions: _char.extensions as Record<string, unknown> | undefined,
    presetExtensions: (preset?.sourceSettings?.extensions as Record<string, unknown> | undefined) ?? undefined,
    globalRules: state.textRules ?? [],
    sillyRules: (state.sillyPackages ?? []).filter(p => p.enabled).flatMap(p => p.rules),
    characterName: _char.name,
    userName: session.personaName || "用户",
  });
  const parsed = isUser ? null : parseResponseOptions(stripMvuBlocks(shown), Boolean(msg.aborted));
  const body = renderMessageBodyHtml(shown, isUser, session, `${session.id}:${msg.id}`);
  const isDiceMsg = Boolean(msg.dice);
  const imageItems = msg.images ?? [];
  const ttsPlayingKey = getTtsPlaybackStatus().key;
  const isSpeakingThis = ttsPlayingKey === `msg:${msg.id}` && getTtsPlaybackStatus().status !== "idle";
  const diceCardHtml = msg.dice ? `<div class="msg-dice-wrap" data-rule-message="${escapeHtml(msg.id)}">${renderDiceCardHtml(msg.dice)}</div>` : "";
  const imagesHtml = imageItems.length ? `<div class="msg-images-block" data-rule-message="${escapeHtml(msg.id)}">
    <div class="msg-image-grid">${imageItems.map((url, idx) => `<button type="button" class="msg-image-btn" data-action="gallery-open-image" data-id="${escapeHtml(msg.id)}" data-index="${idx}" title="点击看大图"><img src="${escapeHtml(url)}" alt="${escapeHtml(msg.imageMeta?.caption || "剧情配图")}" loading="lazy" /></button>`).join("")}</div>
    <div class="msg-image-caption"><span>${escapeHtml(msg.imageMeta?.caption || msg.content.replace(/^🎨\s*/, "") || "剧情配图")}</span>${msg.imageMeta?.model ? `<small>${escapeHtml(msg.imageMeta.model)}${msg.imageMeta.size ? ` · ${escapeHtml(msg.imageMeta.size)}` : ""}</small>` : ""}</div>
  </div>` : "";
  const choices = parsed?.options.length ? `<div class="response-options" aria-label="角色提供的备选行动">
    <span class="response-options-label">备选行动</span>
    ${parsed.options.map((option, index) => `<button class="response-option" data-action="choose-response-option"
      data-id="${escapeHtml(msg.id)}" data-index="${index}" ${!isLast || streaming || msg.aborted ? "disabled" : ""}
      title="填入输入框">${escapeHtml(stripRedactTags(option))}</button>`).join("")}
    ${isLast && !streaming && !msg.aborted ? '<small>点击选项填入输入框</small>' : ""}
  </div>` : "";
  const variants = msg.alternatives ?? [];
  const variantIndex = msg.alternativeIndex ?? 0;
  const controls = streaming ? "" : `<div class="message-actions">
    ${!isDiceMsg ? `<button data-action="play2-speak-message" data-id="${escapeHtml(msg.id)}" title="${isTtsMessageTitle(isSpeakingThis)}">${isSpeakingThis ? "⏹ 停止" : "🔊 朗读"}</button><button data-action="play2-illustrate-message" data-id="${escapeHtml(msg.id)}" title="根据这条消息调用生图 API 配图">🎨 配图</button>` : ""}
    <button data-action="edit-message" data-id="${escapeHtml(msg.id)}">${uiIcon("edit")} 编辑</button>
    <button data-action="fork-chat" data-id="${escapeHtml(msg.id)}" title="从这条消息创建新对话">${uiIcon("branch")} 从此分支</button>
    ${!isUser && isLast ? `<button data-action="regenerate">${uiIcon("sync")} 重新生成</button>` : ""}
    <button data-action="ask-delete-message" data-id="${escapeHtml(msg.id)}">${uiIcon("delete")} 删除</button>
  </div>`;
  const swipes = variants.length > 1 ? `<span class="swipe-controls">
    <button data-action="swipe-message" data-id="${escapeHtml(msg.id)}" data-step="-1" ${variantIndex <= 0 || streaming ? "disabled" : ""}>‹</button>
    ${variantIndex + 1} / ${variants.length}
    <button data-action="swipe-message" data-id="${escapeHtml(msg.id)}" data-step="1" ${variantIndex >= variants.length - 1 || streaming ? "disabled" : ""}>›</button>
  </span>` : "";
  const greetings = characterGreetings(_char);
  const canSwitchGreeting = !isUser && !session.groupId && !streaming && session.messages.length === 1 &&
    session.messages[0]?.id === msg.id && greetings.length > 1;
  const greetingIndex = Math.max(0, Math.min(greetings.length - 1, session.greetingIndex ?? 0));
  const greetingPicker = canSwitchGreeting ? `<div class="greeting-switcher">
    <label for="greeting-select-${escapeHtml(msg.id)}">开场白</label>
    <select id="greeting-select-${escapeHtml(msg.id)}" data-action="switch-greeting">
      ${greetings.map((greeting, index) => `<option value="${index}" ${index === greetingIndex ? "selected" : ""}>${index === 0 ? "主开场白" : `备选开场白 ${index}`} · ${escapeHtml(greeting.replace(/\s+/g, " ").slice(0, 26))}${greeting.length > 26 ? "…" : ""}</option>`).join("")}
    </select>
  </div>` : "";
  return `
    <div class="msg ${isUser ? "user" : "assistant"}${highlightMessageId === msg.id ? " msg-highlight" : ""}" data-msg-id="${escapeHtml(msg.id)}">
      ${diceCardHtml || imagesHtml || (body ? `<div class="msg-bubble" data-rule-message="${escapeHtml(msg.id)}">${body}</div>` : "")}
      ${choices}${greetingPicker}
      <div class="msg-meta">${meta}${swipes}</div>
      ${controls}
    </div>
  `;
}

export function renderComposerButton(): string {
  if (streaming) {
    return `<button class="send-btn stop" id="send-btn" data-action="abort" title="中止生成（Esc）" aria-label="中止生成"><span class="stop-square"></span></button>`;
  }
  return `<button class="send-btn" id="send-btn" data-action="send" title="发送（Enter）" aria-label="发送"><svg viewBox="0 0 16 16" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 13V3.2"/><path d="M3.6 7.6L8 3.2l4.4 4.4"/></svg></button>`;
}

export function renderChat(): string {
  const char = activeCharacter();
  const session = activeSession();
  const group = session.groupId ? state.groups?.find(g => g.id === session.groupId) : undefined;
  const bubbles = session.messages.map((m, i) => renderMessage(m, char, i === session.messages.length - 1)).join("");
  let pendingBubble = "";
  if (streaming && (session.groupId ? streaming.sessionId === session.id : belongsToSession(streaming, char.id, session.id))) {
    const hasText = streaming.text.length > 0;
    pendingBubble = `
      <div class="msg assistant" id="stream-msg">
        <div class="msg-bubble assistant ${hasText ? "streaming" : "pending"}" id="stream-bubble">${
          hasText ? (renderRedactionAwareHtml(parseResponseOptions(displayAssistantText(stripMvuBlocks(streaming.text)), true).text, renderRichText, `stream:${streaming.streamId}`, session.play?.redactKind ?? "bar") ?? renderRichText(parseResponseOptions(displayAssistantText(stripMvuBlocks(streaming.text)), true).text)) : `<span class="pending-text">${state.settings.deepThinking ? "深度思考中…" : escapeHtml(streaming.speakerName ?? char.name) + " 正在组织语言…"}</span>`
        }</div>
        <div class="msg-meta" id="stream-meta">${escapeHtml(streaming.model)}</div>
      </div>`;
  }
  const errorBar = chatError
    ? `<div class="msg assistant"><div class="msg-bubble error">请求失败：${escapeHtml(chatError)}</div></div>`
    : "";
  const noticeBar = notice
    ? `<div class="msg assistant"><div class="notice">${escapeHtml(notice)}</div></div>`
    : "";
  const empty =
    session.messages.length === 0 && !streaming
      ? `<div class="empty">还没有对话。<br/>在下方输入第一句话，开始和 ${escapeHtml(char.name)} 的故事。</div>`
      : "";
  return `
    <main class="chat">
      <div class="chat-head">
        <h1>${group ? "👥 " + escapeHtml(group.name) : escapeHtml(char.name)}</h1>
        <span class="sub">${group ? `${group.memberIds.length} 位角色 · ${group.strategy === "mention" ? "点名优先" : "轮流发言"}` : escapeHtml(session.title || sceneCard(char, session).scenario || char.description)}</span>
        <div class="spacer"></div>
        ${session.groupId ? `<button class="ghost-btn" data-action="group-open-members">成员管理</button><button class="ghost-btn" data-action="group-next-speaker" ${streaming ? "disabled" : ""} title="让下一位角色接话">下一位发言</button><select id="group-speaker-select" title="指定发言角色（默认自动按策略）" ${streaming ? "disabled" : ""}><option value="" ${!groupPreferredSpeaker ? "selected" : ""}>自动发言</option>${(state.groups?.find(g => g.id === session.groupId)?.memberIds ?? []).map(mid => { const m = state.characters.find(c => c.id === mid); return m ? `<option value="${escapeHtml(m.id)}" ${groupPreferredSpeaker === m.id ? "selected" : ""}>${escapeHtml(m.name)}</option>` : ""; }).join("")}</select>` : `<button class="ghost-btn" data-action="open-context-binding" ${streaming ? "disabled" : ""} title="卡版本、世界书、人设、常驻指导与提示词预设">${uiIcon("card")} 资料 / 上下文</button>`}<button class="ghost-btn head-play-btn" data-action="open-play-tab" data-tab="status" ${streaming ? "disabled" : ""} title="查看当前会话的 MVU 状态卡与结算回执">酒馆状态</button><button class="ghost-btn head-play-btn" data-action="open-play-tab" data-tab="play" ${streaming ? "disabled" : ""} title="本局设置：预设、前后台模型、候选项与 MVU">本局设置</button><button class="ghost-btn" data-action="manage-chats" ${streaming ? "disabled" : ""}>${uiIcon("branch")} 对话与分支</button>
      </div>
      <div class="messages-wrap">
        <div class="messages" id="messages">
          ${empty}${bubbles}${pendingBubble}${noticeBar}${errorBar}
        </div>
        <button class="scroll-bottom" id="scroll-bottom" data-action="scroll-bottom" title="回到底部" aria-label="回到底部">
          <svg viewBox="0 0 16 16" width="15" height="15" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 3v10"/><path d="M3.6 8.6L8 13l4.4-4.4"/></svg>
        </button>
      </div>
      <div class="composer">
        ${renderCandidateDock(session)}
        ${quickPanel ? renderQuickPanel(quickPanel, state.quickPhrases ?? [], [...(state.quickCommands ?? []), ...importedCommands()], escapeHtml) : ""}
        <div class="composer-box">
          <button class="composer-command prompt-preview-button" data-action="open-prompt-preview" title="预览发送给模型的提示词" aria-label="提示词预览" ${streaming ? "disabled" : ""}>${uiIcon("prompt")}<span>提示词</span></button>
          <button class="composer-command" data-action="toggle-quick-panel" title="快捷短语与指令" aria-label="快捷短语与指令" aria-expanded="${Boolean(quickPanel)}" ${streaming ? "disabled" : ""}>${uiIcon("command")}</button>
          ${pendingCommand?.sessionId === session.id ? `<button class="pending-command" data-action="clear-pending-command" title="移除指令">${escapeHtml(pendingCommand.command.name)} ×</button>` : ""}
          <textarea id="composer-input" rows="1" placeholder="输入消息（Enter 发送，Shift+Enter 换行）">${escapeHtml(draft)}</textarea>
          ${renderComposerButton()}
        </div>
      </div>
    </main>
  `;
}

export function applyDisplayRules(): void {
  set.ruleRenderGeneration(ruleRenderGeneration + 1);
  if (streaming || !state.characters.length) return;
  const session = activeSession();
  const preset = state.presets.find(p => p.id === session.presetId) ?? state.presets[0];
  for (const node of Array.from(root.querySelectorAll<HTMLElement>("[data-rule-message]"))) {
    const message = session.messages.find(m => m.id === node.dataset.ruleMessage);
    if (!message || !node.isConnected) continue;
    const shown = computeDisplayText(message, session.messages, {
      cardExtensions: activeCharacter().extensions as Record<string, unknown> | undefined,
      presetExtensions: (preset?.sourceSettings?.extensions as Record<string, unknown> | undefined) ?? undefined,
      globalRules: state.textRules ?? [],
      sillyRules: (state.sillyPackages ?? []).filter(p => p.enabled).flatMap(p => p.rules),
      characterName: activeCharacter().name,
      userName: session.personaName || "用户",
    });
    const html = renderMessageBodyHtml(shown, message.role === "user", session, `${session.id}:${message.id}`);
    if (node.innerHTML !== html) node.innerHTML = html;
  }
}

export function displayAssistantText(text: string): string {
  const session = activeSession();
  return expandChatMacros(text, activeCharacter().name, session.personaName);
}

function isTtsMessageTitle(active: boolean): string {
  return active ? "停止朗读这条消息" : "用 API 语音朗读这条消息（首次需在本局设置开启）";
}
