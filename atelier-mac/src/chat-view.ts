import { extractStatusbarFromText } from "../../atelier-core/src/statusbar-html.ts";
import { splitInlineThink, mergeReasoning } from "../../atelier-core/src/reasoning.ts";
import { renderStatusBarFrame } from "./statusbar.ts";
/** 顶栏、对话列表与消息流视图。 */
import type { CharacterCard, ChatMessage, ChatSession } from "@core/types.ts";
import { stripMvuBlocks } from "../../atelier-core/src/mvu.ts";
import { stripRedactTags } from "../../atelier-core/src/redaction.ts";
import { workspace } from "./workspace.ts";
import { renderGalleryGrid } from "./play2-panels.ts";
import { modelOptions, renderCandidateDock, renderRedactionAwareHtml } from "./play-panels.ts";
import { renderDiceCardHtml } from "../../atelier-core/src/dice.ts";
import { getTtsPlaybackStatus } from "./tts-controller.ts";
import { state, streaming, convQuery, chatError, notice, quickPanel, draft, pendingCommand, ruleRenderGeneration, root, set, belongsToSession, highlightMessageId } from "./app-state.ts";
import { activeCharacter, activeSession, importedCommands } from "./app-domain.ts";
import { escapeHtml, avatarStyle, avatarInner, renderRichText, colorDialogue, fmtStart, fmtDay } from "./format.ts";
import { expandChatMacros } from "../../atelier-core/src/prompt.ts";
import { characterGreetings } from "./state.ts";
import { uiIcon } from "./ui.ts";
import { loginPersona } from "./onboarding.ts";
import { parseResponseOptions } from "./response-options.ts";
import { renderQuickPanel } from "./quick-panel.ts";
import { computeDisplayText } from "./regex-rules.ts";
import { searchMessagesAcrossChats, activeOwnerKey, historyPreview } from "./session-ops.ts";
import { groupPreferredSpeaker } from "./app-state.ts";

export const CAMERA_SVG
 = `<svg viewBox="0 0 16 16" width="11" height="11" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2.2 5.2h2.2l.9-1.5h5.4l.9 1.5h2.2v7.5H2.2z"/><circle cx="8" cy="8.7" r="2"/></svg>`;

export const SEARCH_SVG = `<svg viewBox="0 0 16 16" width="13" height="13" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" aria-hidden="true"><circle cx="7" cy="7" r="4.4"/><path d="M10.4 10.4L14 14"/></svg>`;

declare const __ATELIER_VERSION__: string;

function renderHistory(query: string): string {
  const owners = [
    ...state.characters.map(c => ({ key: c.id, name: c.name })),
    ...(state.groups ?? []).map(g => ({ key: `group:${g.id}`, name: g.name })),
  ];
  const active = activeOwnerKey(state);
  return owners.map(({key, name}) => {
    const current = state.sessions[key];
    const sessions = [current, ...(state.chatArchives?.[key] ?? [])].filter(s => s &&
      (!query || name.toLowerCase().includes(query) || s.title?.toLowerCase().includes(query)));
    if (!sessions.length) return "";
    const expanded = query ? !workspace.searchCollapsed.has(key) : (workspace.expanded.get(key) ?? key === active);
    return `<section class="history-group">
      <button class="history-owner" data-action="fold-history" data-key="${escapeHtml(key)}" aria-expanded="${expanded}">
        ${uiIcon("chevron")}<strong>${escapeHtml(name)}</strong><small>${sessions.length}</small>
      </button>
      ${expanded ? sessions.map(s => {
        const last = s.messages.at(-1)?.content ?? "";
        const summary = historyPreview(last).replace(/\s+/g, " ").trim();
        return `<button class="history-entry" data-action="search-jump" data-sid="${escapeHtml(s.id)}" aria-current="${active === key && current === s}">
          <strong>${escapeHtml(s.title || `${fmtStart(s.createdAt)} 开局`)}</strong>
          <span>${escapeHtml(summary.slice(0, 80) || fmtStart(s.createdAt))}</span>
        </button>`;
      }).join("") : ""}
    </section>`;
  }).join("");
}

export function convItems(): string {
  const q = convQuery.trim().toLowerCase();
  if (workspace.sidebar === "history") {
    const globalHits = q ? searchMessagesAcrossChats(state, convQuery, 12) : [];
    const searchBlock = globalHits.length ? `<div class="search-hits">${globalHits.map(h => `<div class="conv-item search-hit" data-action="search-jump" data-sid="${escapeHtml(h.sessionId)}" data-cid="${escapeHtml(h.characterId)}" data-mid="${escapeHtml(h.messageId)}" role="button" tabindex="0"><div class="conv-main"><div class="conv-title">${escapeHtml(h.speakerName || (h.role === "user" ? "用户" : "角色"))} · ${escapeHtml(h.sessionTitle)}${h.isArchived ? "（归档）" : ""}</div><div class="conv-sub">${escapeHtml(h.snippet)}</div></div></div>`).join("")}</div>` : "";
    return searchBlock + renderHistory(q) || `<div class="conv-empty">${q ? "没有匹配的游玩记录" : "选择人物卡，开始第一局"}</div>`;
  }
  const list = state.characters.filter((c) => {
    if (!q) return true;
    if (c.name.toLowerCase().includes(q)) return true;
    const session = state.sessions[c.id];
    return Boolean(session?.messages.some((m) => m.content.toLowerCase().includes(q)));
  });
  if (workspace.sidebar === "pick") {
    return list.map(c => `<button class="conv-item" data-action="start-card" data-id="${escapeHtml(c.id)}">
      <span class="conv-avatar" style="${avatarStyle(c.name)}">${avatarInner(c)}</span>
      <span class="conv-main"><strong class="conv-title">${escapeHtml(c.name)}</strong><span class="conv-sub">${escapeHtml(c.description.slice(0, 70))}</span></span>
      ${uiIcon("add")}</button>`).join("") || `<div class="conv-empty">没有匹配的人物卡</div>`;
  }
  const groupItems = (state.groups ?? []).filter(g => !q || g.name.toLowerCase().includes(q)).map(g => {
    const gs = state.sessions[`group:${g.id}`];
    const selected = state.activeGroupId === g.id ? "selected" : "";
    return `<div class="conv-item group-item ${selected}" data-action="select-group" data-id="${escapeHtml(g.id)}" role="button" tabindex="0">
      <div class="conv-avatar">${escapeHtml(g.name.slice(0, 1))}</div>
      <div class="conv-main"><div class="conv-title">👥 ${escapeHtml(g.name)}</div><div class="conv-sub">${g.memberIds.length} 位角色 · 群聊</div></div>
      <div class="conv-end"><span class="conv-date">${escapeHtml(fmtDay(gs?.createdAt ?? g.createdAt))}</span></div>
    </div>`;
  }).join("");
  return groupItems + list
    .map((c) => {
      const session = state.sessions[c.id];
      const startedIso = session?.createdAt ?? c.createdAt;
      const selected = c.id === state.activeCharacterId && !state.activeGroupId ? "selected" : "";
      const hasImg = Boolean(c.avatarUrl);
      return `
        <div class="conv-item ${selected}" data-action="select-character" data-id="${escapeHtml(c.id)}" role="button" tabindex="0">
          <button class="conv-avatar ${hasImg ? "has-img" : ""}" style="${hasImg ? "" : avatarStyle(c.name)}" data-action="pick-avatar" data-id="${escapeHtml(c.id)}" title="点击更换头像" aria-label="更换 ${escapeHtml(c.name)} 的头像">
            ${avatarInner(c)}
            <span class="conv-avatar-edit">${CAMERA_SVG}</span>
          </button>
          <div class="conv-main">
            <div class="conv-title">${escapeHtml(c.name)}</div>
            <div class="conv-sub">${session?.messages.length ?? 0} 条消息</div>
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
  const cards = workspace.sidebar === "cards";
  const pick = workspace.sidebar === "pick";
  const version = typeof __ATELIER_VERSION__ === "string" ? __ATELIER_VERSION__ : "dev";
  return `<aside class="sidebar">
    <div class="window-strip" data-tauri-drag-region><button class="tool" data-action="toggle-left" title="收起侧栏 (⌘B)" aria-label="收起侧栏">${uiIcon("left")}</button></div>
    <div class="atelier-brand compact" data-tauri-drag-region><span class="brand-mark" aria-hidden="true">A</span><span class="brand-title">Atelier</span><span class="brand-tag">酒馆</span></div>
    <nav class="side-switch"><button data-action="sidebar-view" data-view="history" aria-pressed="${!cards}">游玩</button><button data-action="sidebar-view" data-view="cards" aria-pressed="${cards}">卡片</button></nav>
    <button class="start-game" data-action="${!state.characters.length || cards ? "new-character" : "sidebar-view"}" data-view="${pick ? "history" : "pick"}" ${streaming ? "disabled" : ""}>
      ${uiIcon(pick ? "close" : "add")} ${cards || !state.characters.length ? "新建角色" : pick ? "取消选择" : "选择人物卡 · 新开游玩"}
    </button>
    <div class="side-caption"><span>${cards ? "全部卡片" : pick ? "选择开局人物" : "游玩历史"}</span>
      <button class="tool" data-action="toggle-search" title="搜索 (⌘F)">${workspace.searching ? uiIcon("close") : SEARCH_SVG}</button>
      ${!cards && !pick && state.characters.length ? `<button data-action="manage-chats" title="管理本局与分支">管理</button>` : ""}</div>
    ${workspace.searching ? `<div class="sidebar-search">${SEARCH_SVG}<input id="conv-search" placeholder="${cards || pick ? "搜索人物卡" : "搜索对话与消息"}" value="${escapeHtml(convQuery)}" spellcheck="false" autocomplete="off" /></div>` : ""}
    <div class="conv-list" id="conv-list" data-view="${workspace.sidebar}">${convItems()}</div>
    <div class="card-tools" ${cards || pick || !state.characters.length ? "" : "hidden"}>
      <label class="ghost-btn upload-label" title="导入 JSON 或 PNG 角色卡">${uiIcon("import")} 导入
        <input id="character-import-file" type="file" accept=".json,.png,.charx,application/json,image/png,application/zip" hidden />
      </label><button class="ghost-btn" data-action="open-group-create">新建群聊</button>
    </div>
    <footer class="side-footer">
      <button class="footer-persona" data-action="open-profile" title="本机身份与用户设定" ${streaming ? "disabled" : ""}>
        <span class="persona-dot" aria-hidden="true">${escapeHtml((loginPersona(state)?.name || "用").slice(0, 1))}</span>
        <span class="persona-meta"><strong>${escapeHtml(loginPersona(state)?.name || "用户")}</strong><small>Atelier v${escapeHtml(version)}</small></span>
      </button>
      <button class="tool footer-tool" data-action="native-import-card" title="导入角色卡（原生文件面板）" aria-label="导入角色卡">${uiIcon("import")}</button>
      <button class="tool footer-tool" data-action="open-settings" title="设置 (⌘,)" aria-label="打开设置">${uiIcon("settings")}</button>
    </footer>
  </aside>`;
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
  if (!isUser && msg.damperNote) metaParts.push(msg.damperNote.slice(0, 26));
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
  const statusExtract = !isUser ? extractStatusbarFromText(shown, session.play?.statusBarEnabled !== false) : null;
  const shownForBody = statusExtract ? statusExtract.cleanText : shown;
  const body = renderMessageBodyHtml(shownForBody, isUser, session, `${session.id}:${msg.id}`);
  const reasoningHtml = !isUser && msg.reasoning?.trim() ? `<details class="reasoning-box"><summary>思考过程（${msg.reasoning.length} 字）</summary><div class="reasoning-body">${escapeHtml(msg.reasoning)}</div></details>` : "";
  const statusBarHtml = statusExtract?.html ? renderStatusBarFrame(statusExtract.html, session, msg.id, _char.name) : "";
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
  const tool = (action: string, icon: string, title: string) =>
    `<button data-action="${action}" data-id="${escapeHtml(msg.id)}" title="${title}" aria-label="${title}">${uiIcon(icon)}</button>`;
  const controls = streaming ? "" : `<div class="message-actions">
    ${tool("copy-message", "copy", "复制正文")}${tool("edit-message", "edit", "编辑")}
    ${!isDiceMsg ? tool("play2-speak-message", isSpeakingThis ? "stop" : "speaker", isTtsMessageTitle(isSpeakingThis)) + tool("play2-illustrate-message", "scene", "配图") : ""}
    ${!isUser && isLast ? tool("regenerate", "sync", "重新生成") : ""}
    ${tool("fork-chat", "branch", "从此分支")}${tool("ask-delete-message", "delete", "删除")}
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
      ${diceCardHtml || imagesHtml || (body || reasoningHtml || statusBarHtml ? `<div class="msg-bubble" data-rule-message="${escapeHtml(msg.id)}">${reasoningHtml}${body}${statusBarHtml}</div>` : "")}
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
    const streamThink = splitInlineThink(streaming.text);
    const streamBodyText = streamThink.content;
    const hasText = streamBodyText.length > 0;
    const liveReasoning = mergeReasoning(streaming.reasoning, streamThink.reasoning) ?? "";
    const initialReasonHtml = liveReasoning ? `<details class="reasoning-box" open><summary>思考过程（${liveReasoning.length} 字）</summary><div class="reasoning-body">${escapeHtml(liveReasoning)}</div></details>` : "";
    const pendingLabel = streaming.genMode === "continue" ? "正在无缝续写上一段角色回复…" : streaming.genMode === "impersonate" ? `正在以「${escapeHtml(session.personaName || "玩家")}」口吻代写（将填入输入框）…` : (state.settings.deepThinking ? "深度思考中…" : escapeHtml(streaming.speakerName ?? char.name) + " 正在组织语言…");
    pendingBubble = `
      <div class="msg assistant" id="stream-msg">
        <div id="stream-reasoning" class="stream-reasoning-slot">${initialReasonHtml}</div>
        <div class="msg-bubble assistant ${hasText ? "streaming" : "pending"}" id="stream-bubble">${
          hasText ? (renderRedactionAwareHtml(parseResponseOptions(displayAssistantText(stripMvuBlocks(streamBodyText)), true).text, renderRichText, `stream:${streaming.streamId}`, session.play?.redactKind ?? "bar") ?? renderRichText(parseResponseOptions(displayAssistantText(stripMvuBlocks(streamBodyText)), true).text)) : `<span class="pending-text">${pendingLabel}</span>`
        }</div>
        <div class="msg-meta" id="stream-meta">${escapeHtml(streaming.model)}</div>
      </div>`;
  }
  const errorBar = chatError
    ? `<div class="chat-alert" role="alert"><span>请求失败：${escapeHtml(chatError)}</span><button class="tool" data-action="dismiss-error" title="关闭错误">${uiIcon("close")}</button></div>`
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
      <header class="chat-head" data-tauri-drag-region>
        ${workspace.focus || workspace.leftHidden ? `<button class="tool" data-action="toggle-left" title="展开历史 (⌘B)">${uiIcon("left")}</button>` : ""}
        <h1 data-tauri-drag-region>${escapeHtml(group?.name || char.name)}</h1>
        <button class="tool" data-action="focus-mode" aria-pressed="${workspace.focus}" title="${workspace.focus ? "退出专注" : "专注阅读"}">${uiIcon("focus")}</button>
        <button class="tool" data-action="manage-chats" title="对话与分支" ${streaming ? "disabled" : ""}>${uiIcon("branch")}</button>
        <div class="spacer" data-tauri-drag-region></div>
        ${!group ? `<button class="tool" data-action="open-context-binding" ${streaming ? "disabled" : ""} title="资料 / 上下文">${uiIcon("card")}</button>` : ""}
        <button class="tool" data-action="open-play-tab" data-tab="play" title="本局设置">${uiIcon("play")}</button>
        ${workspace.focus || !state.inspectorOpen ? `<button class="tool" data-action="toggle-right" title="展开酒馆状态">${uiIcon("right")}</button>` : ""}
      </header>
      <nav class="reader-nav"><button data-action="reader-chat" aria-pressed="${!workspace.gallery}">对话</button><button data-action="reader-gallery" aria-pressed="${workspace.gallery}">画廊</button>
        <div class="spacer" data-tauri-drag-region></div>
        ${workspace.gallery ? `<button data-action="settings-tab" data-tab="gallery">配图设置 ↗</button>` : ""}
      </nav>
      <div class="reader-content">
      ${workspace.gallery ? `<div class="reader-gallery">${renderGalleryGrid(session)}</div>` : ""}
      <div class="reader-dialogue" ${workspace.gallery ? "inert aria-hidden=true" : ""}>
      ${session.groupId ? `<div class="group-row"><button class="ghost-btn" data-action="group-open-members">成员管理</button><button class="ghost-btn" data-action="group-next-speaker" ${streaming ? "disabled" : ""} title="让下一位角色接话">下一位发言</button><select id="group-speaker-select" title="指定发言角色（默认自动按策略）" ${streaming ? "disabled" : ""}><option value="" ${!groupPreferredSpeaker ? "selected" : ""}>自动发言</option>${(state.groups?.find(g => g.id === session.groupId)?.memberIds ?? []).map(mid => { const m = state.characters.find(c => c.id === mid); return m ? `<option value="${escapeHtml(m.id)}" ${groupPreferredSpeaker === m.id ? "selected" : ""}>${escapeHtml(m.name)}</option>` : ""; }).join("")}</select></div>` : ""}
      <div class="messages-wrap">
        <div class="messages" id="messages" data-session="${escapeHtml(session.id)}">
          ${empty}${bubbles}${pendingBubble}${noticeBar}
        </div>
        <button class="scroll-bottom" id="scroll-bottom" data-action="scroll-bottom" title="回到底部" aria-label="回到底部">
          <svg viewBox="0 0 16 16" width="15" height="15" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 3v10"/><path d="M3.6 8.6L8 13l4.4-4.4"/></svg>
        </button>
      </div>
      <div class="composer">
        ${renderCandidateDock(session)}${errorBar}
        ${quickPanel ? renderQuickPanel(quickPanel, state.quickPhrases ?? [], [...(state.quickCommands ?? []), ...importedCommands()], escapeHtml) : ""}
        <div class="composer-box">
          <textarea id="composer-input" rows="2" placeholder="下一步行动" title="Enter 发送，Shift+Enter 换行">${escapeHtml(draft)}</textarea>
          <div class="composer-row">
            <button class="composer-command tool" data-action="toggle-quick-panel" title="快捷短语与指令" aria-expanded="${Boolean(quickPanel)}" ${streaming ? "disabled" : ""}>${uiIcon("add")}</button>
            <button class="tool" data-action="open-prompt-preview" title="预览发送给模型的提示词" ${streaming ? "disabled" : ""}>${uiIcon("prompts")}<span>提示词</span></button>
            ${pendingCommand?.sessionId === session.id ? `<button class="pending-command" data-action="clear-pending-command" title="移除指令">${escapeHtml(pendingCommand.command.name)} ×</button>` : ""}
            ${!streaming ? `<button class="tool composer-mini-action" data-action="continue-response" title="无缝续写最后一条角色回复">${uiIcon("continue")}<span>续写</span></button><button class="tool composer-mini-action" data-action="impersonate-response" title="以当前玩家口吻代写下一句话并填入输入框">${uiIcon("edit")}<span>代写</span></button><button class="tool composer-mini-action" data-action="open-dice-workshop" title="打开骰子与检定面板">${uiIcon("dice")}<span>骰子</span></button><button class="tool composer-mini-action" data-action="open-compass" title="打开剧情罗盘并锁定主线">${uiIcon("compass")}<span>罗盘</span></button>` : ""}
            <div class="spacer"></div>
            ${state.providers.some(p => p.models.length) || session.play?.foregroundModelId ? `<select class="reader-model" aria-label="本局前台模型" title="本局前台模型" data-play-field="foregroundModelId" ${streaming ? "disabled" : ""}>${modelOptions(session.play?.foregroundModelId, state.settings.activeModel || "跟随全局")}</select>` : `<button class="tool" data-action="open-settings">配置模型 ↗</button>`}
            ${renderComposerButton()}
          </div>
        </div>
      </div>
      </div></div>
    </main>
  `;
}

export function applyDisplayRules(): void {
  set.ruleRenderGeneration(ruleRenderGeneration + 1);
  if (streaming || !state.characters.length) return;
  const session = activeSession();
  const preset = state.presets.find(p => p.id === session.presetId) ?? state.presets[0];
  for (const node of Array.from(root.querySelectorAll<HTMLElement>(".msg-bubble[data-rule-message]"))) {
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
