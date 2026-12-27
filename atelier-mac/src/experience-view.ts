/** 用户设定与记忆面板：persona 编辑、共享记忆、自动摘要。 */
import { syncLoginPersona } from "./onboarding.ts";
import { parseResponseOptions } from "./response-options.ts";
import { searchMemory } from "../../atelier-core/src/memory-search.ts";
import type { ChatMessage, ChatSession } from "@core/types.ts";
import { startChatStream } from "./bridge.ts";
import { ensureTimeline } from "../../atelier-core/src/timeline.ts";
import { countTokens } from "../../atelier-core/src/prompt.ts";
import { newId, nowIso } from "./state.ts";
import { state, experience, memoryQuery, memoryJobs, set, scheduleSave, type ExperienceTab } from "./app-state.ts";
import { escapeHtml } from "./format.ts";
import { showToast } from "./app-render.ts";
import { activeCharacter, activeSession, sessionMemory, findChatSession, activeProvider, providerKey, applyPersona } from "./app-domain.ts";
import { render } from "./app-render.ts";

export function openExperience(tab: ExperienceTab, profileMode = false): void {
  set.memoryQuery("");
  if (!state.characters.length && tab === "memory") return;
  const card = state.characters.length ? activeCharacter() : undefined;
  const session = card ? activeSession() : undefined;
  const personas = structuredClone(state.userPersonas ?? []);
  let personaId = profileMode ? state.loginPersonaId ?? "" : session?.personaId ?? "";
  if (!personas.some((p) => p.id === personaId)) {
    personaId = "";
    if (!profileMode && session?.persona?.trim()) {
      personaId = newId("persona");
      personas.push({ id: personaId, name: "当前身份", description: session.persona,
        placement: session.personaPlacement ?? "story", depth: session.personaDepth ?? 4 });
    }
  }
  set.experience({
    charId: card?.id ?? "", sessionId: session?.id ?? "", tab, profileMode,
    appliedPersonaId: session?.personaId ?? "", appliedChanged: false, personas, personaId, defaultPersonaId: state.defaultPersonaId ?? "",
    memory: structuredClone(session?.memory ?? { auto: false, entries: [] }),
    sharedMemories: structuredClone(card?.sharedMemories ?? []),
    summary: session?.memorySummary ?? "", error: "",
  });
  render();
}

export function saveExperience(): ChatSession | null | undefined {
  if (!experience) return;
  const current = experience;
  const card = state.characters.find((c) => c.id === current.charId);
  const session = findChatSession(current.charId, current.sessionId);
  if (current.tab === "memory" && (!card || !session)) return;
  if (current.tab === "persona" && current.personas.some((p) => !p.name.trim())) {
    current.error = "请为每个用户设定填写名称。";
    return;
  }
  if (current.tab === "persona") {
    state.userPersonas = structuredClone(current.personas);
    state.defaultPersonaId = current.defaultPersonaId || undefined;
    syncLoginPersona(state);
    if (session && (!current.profileMode || current.appliedPersonaId || current.appliedChanged))
      applyPersona(session, current.personas.find((p) => p.id === (current.profileMode ? current.appliedPersonaId : current.personaId)));
  } else if (card && session) {
    card.sharedMemories = structuredClone(current.sharedMemories);
    card.updatedAt = nowIso();
    session.memory = structuredClone(current.memory);
    session.memorySummary = current.summary.trim() || undefined;
    if (!session.memorySummary) {
      session.memory.throughMessageId = undefined;
      session.memory.dirty = false;
    }
  }
  if (session) session.updatedAt = nowIso();
  current.error = "";
  scheduleSave();
  return session ?? null;
}

export function remainingMemoryMessages(session: ChatSession): ChatMessage[] {
  const through = session.memory?.throughMessageId;
  const index = through ? session.messages.findIndex((m) => m.id === through) : -1;
  return session.messages.slice(index + 1).filter((m) => !m.excludeFromContext);
}

export function maybeAutoSummarize(charId: string, session: ChatSession): void {
  const memory = session.memory;
  const threshold = 12;
  if (memory?.auto && !memory?.dirty &&
      remainingMemoryMessages(session).length >= threshold && !memoryJobs.has(session.id)) {
    summarizeSession(charId, session, false);
  }
}

export function summarizeSession(charId: string, session: ChatSession, rebuild: boolean): void {
  if (memoryJobs.has(session.id)) return;
  const provider = activeProvider();
  if (!provider?.baseUrl.trim() || !state.settings.activeModel.trim()) {
    if (experience?.sessionId === session.id) {
      experience.error = "请先配置 API 平台和模型。";
      render();
    }
    return;
  }
  const memory = sessionMemory(session);
  const messages = (rebuild ? session.messages.filter((m) => !m.excludeFromContext) : remainingMemoryMessages(session)).slice(0, 24);
  if (!messages.length) {
    if (experience?.sessionId === session.id) {
      experience.error = "没有需要摘要的新消息。";
      render();
    }
    return;
  }
  const previous = session.memorySummary;
  const previousThrough = memory.throughMessageId;
  const previousDirty = memory.dirty;
  const branchAtStart = ensureTimeline(session).branchId;
  const sourceSnapshot = JSON.stringify(messages.map((m) => [m.id, m.contextContent ?? m.content]));
  const streamId = newId("memory");
  // 按卷摘要：只总结新增对话，避免把旧摘要一遍遍改写导致早期剧情越来越模糊；
  // 仅当所有卷合计超过模型上下文窗口的 15% 时才合并成一次“前情总览”。
  const contextLimit = state.settings.contextLength ?? 16384;
  const shouldMergeVolumes = rebuild || Boolean(previous && countTokens(previous) > contextLimit * 0.15);
  const volumeNo = previous ? (previous.match(/【第 \d+ 卷/g)?.length ?? 0) + 1 : 1;
  const systemPrompt = shouldMergeVolumes
    ? "请用中文把下面的剧情卷宗合并成一份精炼的「前情总览」，保留关键事件、人物关系、承诺、伏笔与未解悬念，不编造事实。只输出前情总览正文。"
    : "请用中文为下面这一段新增角色扮演对话撰写一卷独立的剧情摘要（保留已发生的事件、人物关系变化、地点、承诺、伏笔与用户偏好，按时间顺序，不编造事实，150-280 字）。不要重复已知前情，也不要复述玩家指令。只输出这一卷的摘要正文。";
  const transcript = messages.map((m) => {
    const content = m.contextContent ?? m.content;
    return `${m.role === "user" ? "用户" : "角色"}：${m.role === "assistant" ? parseResponseOptions(content).text : content}`;
  }).join("\n");
  let output = "";
  const volumeTag = `【第 ${volumeNo} 卷 · ${messages[0].role === "user" ? "对话" : "剧情"}】`;
  const finish = (success: boolean, error?: string) => {
    memoryJobs.delete(session.id);
    const live = findChatSession(charId, session.id);
    if (live !== session) return;
    const branchUnchanged = ensureTimeline(live).branchId === branchAtStart;
    const unchanged = branchUnchanged && live.memorySummary === previous && live.memory?.throughMessageId === previousThrough &&
      live.memory?.dirty === previousDirty &&
      JSON.stringify(messages.map((m) => {
        const current = live.messages.find((item) => item.id === m.id);
        return [m.id, current?.contextContent ?? current?.content];
      })) === sourceSnapshot;
    if (success && output.trim() && unchanged) {
      live.memorySummary = shouldMergeVolumes
        ? `【前情总览】\n${output.trim()}`
        : [previous?.trim(), `${volumeTag}\n${output.trim()}`].filter(Boolean).join("\n\n");
      const liveMemory = sessionMemory(live);
      liveMemory.throughMessageId = messages[messages.length - 1].id;
      liveMemory.dirty = false;
      scheduleSave();
      if (experience?.sessionId === session.id && experience.summary === (previous ?? "")) {
        experience.summary = live.memorySummary;
        experience.memory.throughMessageId = liveMemory.throughMessageId;
        experience.memory.dirty = false;
        experience.error = "";
      }
      if (experience?.sessionId !== session.id) showToast("对话记忆已更新");
    } else if (experience?.sessionId === session.id) {
      experience.error = error || (unchanged ? "摘要未生成，请重试。" : "记忆已被修改，本次摘要未覆盖现有内容。");
    } else if (error) showToast(`记忆摘要失败：${error}`);
    if (experience?.sessionId === session.id) render();
    if (success && output.trim() && unchanged && remainingMemoryMessages(live).length &&
        (rebuild || memory.auto)) {
      summarizeSession(charId, live, false);
    }
  };
  const controller = startChatStream({
    streamId, protocol: provider.protocol, baseUrl: provider.baseUrl,
    apiKey: providerKey(provider.id), model: state.settings.activeModel, temperature: 0.2, maxTokens: 1000,
    messages: [
      { role: "system", content: systemPrompt },
      { role: "user", content: shouldMergeVolumes
        ? `已有卷宗：\n${previous || "无"}\n\n新增对话：\n${transcript}`
        : transcript },
    ],
  }, {
    onDelta: (text) => { output += text; },
    onDone: () => finish(true),
    onAborted: () => finish(false, "摘要已中止。"),
    onError: (error) => finish(false, error),
  });
  memoryJobs.set(session.id, controller);
  if (experience?.sessionId === session.id) render();
}

export function renderMemoryResults(): string {
  if (!experience || !memoryQuery.trim()) return "";
  const messages = activeSession().messages.map(m => ({ ...m, content: m.contextContent ?? m.content }));
  const hits = searchMemory(messages, memoryQuery);
  const unique = new Map(hits.map(({ message }) => [message.id, message]));
  return [...unique.values()].map(message => {
    const pinned = experience?.memory.entries.some(e => e.content === message.content);
    return `<div class="memory-entry"><small>${message.role === "user" ? "用户" : "角色"}</small>
      <p class="prompt-content">${escapeHtml(message.content.slice(0, 600))}</p>
      <button class="ghost-btn" data-action="pin-search-memory" data-id="${escapeHtml(message.id)}" ${pinned ? "disabled" : ""}>${pinned ? "已加入" : "加入固定记忆"}</button></div>`;
  }).join("") || '<p class="hint">没有匹配的历史消息。</p>';
}

export function renderExperience(): string {
  if (!experience) return "";
  const d = experience;
  const busy = memoryJobs.has(d.sessionId);
  let body = "";
  if (d.tab === "persona") {
    const persona = d.personas.find((p) => p.id === d.personaId);
    body = `
      <div class="platform-heading"><strong>用户设定</strong>
        <button class="ghost-btn" data-action="new-persona">＋ 新建</button></div>
      <p class="hint">登录用户名与此处的登录身份同步。其他身份可用于不同故事。</p>
      <div class="field"><label>${d.profileMode ? "选择要编辑的身份" : "当前对话使用的身份"}</label>
        <select id="persona-select">
          ${d.profileMode ? "" : `<option value="" ${!persona ? "selected" : ""}>不使用用户设定</option>`}
          ${d.personas.map((p) => `<option value="${escapeHtml(p.id)}" ${p.id === d.personaId ? "selected" : ""}>${escapeHtml(p.name || "未命名")}${p.id === d.defaultPersonaId ? " · 默认" : ""}</option>`).join("")}
        </select>
      </div>
      ${d.profileMode && d.sessionId ? `<div class="field"><label>当前对话使用的身份</label>
        <select id="applied-persona-select">
          <option value="" ${!d.appliedPersonaId ? "selected" : ""}>不使用用户设定</option>
          ${d.personas.map(p => `<option value="${escapeHtml(p.id)}" ${p.id === d.appliedPersonaId ? "selected" : ""}>${escapeHtml(p.name)}</option>`).join("")}
        </select></div>` : ""}
      ${state.loginPersonaId && d.personaId !== state.loginPersonaId ? '<button class="ghost-btn" data-action="edit-login-persona">编辑登录身份</button>' : ""}
      ${persona ? `<div class="persona-card">
        <div class="field"><label>${persona.id === state.loginPersonaId ? "登录用户名" : "身份名称"}</label><input data-persona-field="name" maxlength="40" value="${escapeHtml(persona.name)}" /></div>
        <div class="field"><label>身份描述</label><textarea data-persona-field="description" placeholder="身份、外貌、性格及与角色的关系">${escapeHtml(persona.description)}</textarea></div>
        <div class="field"><label>身份头像</label><div class="row">
          ${persona.avatarUrl ? `<img class="persona-avatar" src="${escapeHtml(persona.avatarUrl)}" alt="身份头像" />` : ""}
          <label class="ghost-btn upload-label">选择头像<input id="persona-avatar-file" type="file" accept="image/*" hidden /></label>
          ${persona.avatarUrl ? '<button class="link-btn" data-action="clear-persona-avatar">清除</button>' : ""}
        </div></div>
        <div class="field"><label>注入位置</label><select id="persona-placement">
          ${([["story", "故事提示词"], ["depth", "对话内指定深度"], ["none", "不注入模型"]] as const).map(([id, label]) =>
            `<option value="${id}" ${persona.placement === id ? "selected" : ""}>${label}</option>`).join("")}
        </select></div>
        ${persona.placement === "depth" ? `<div class="field"><label>距对话末尾的消息数</label><input type="number" min="0" max="100" data-persona-field="depth" value="${persona.depth}" /></div>` : ""}
        <div class="row persona-actions">
          <button class="ghost-btn" data-action="default-persona">${d.defaultPersonaId === persona.id ? "取消默认" : "设为新对话默认"}</button>
          <button class="link-btn danger" data-action="delete-persona" ${persona.id === state.loginPersonaId ? "disabled" : ""}>删除身份</button>
        </div>
      </div>` : ""}
      <p class="hint">用户设定可在不同对话中选择。保存时将当前设定应用到此对话。</p>`;
  } else {
    body = `
      <div class="field"><label for="memory-search">从当前对话查找记忆</label>
        <input type="search" id="memory-search" data-memory-query value="${escapeHtml(memoryQuery)}" placeholder="输入关键词，查找并固定历史消息" /></div>
      <div id="memory-search-results">${renderMemoryResults()}</div>
      <label class="world-toggle"><input type="checkbox" data-exp-field="auto" ${d.memory.auto ? "checked" : ""}
        /> 自动生成长期摘要</label>
      <p class="hint">开启后，每积累 12 条未摘要消息会调用当前模型整理记忆，可能产生 API 费用。</p>
      ${d.memory.dirty ? '<p class="editor-error">已修改摘要覆盖的历史消息，请重建摘要以更新记忆。</p>' : ""}
      <div class="field"><label>对话摘要</label>
        <textarea data-exp-field="summary" ${busy ? "disabled" : ""} placeholder="可手动填写或让模型生成">${escapeHtml(d.summary)}</textarea>
      </div>
      <div class="api-form-actions">
        <button class="primary-btn" data-action="summarize-memory" ${busy ? "disabled" : ""}>${busy ? "摘要生成中…" : "摘要新消息"}</button>
        <button class="ghost-btn" data-action="rebuild-memory" ${busy ? "disabled" : ""}>重建摘要</button>
        ${busy ? '<button class="ghost-btn" data-action="cancel-memory">中止</button>' : ""}
      </div>
      <div class="platform-heading"><strong>角色长期记忆</strong><button class="ghost-btn" data-action="add-shared-memory">＋ 添加</button></div>
      <p class="hint">此角色的所有对话共享这些记忆。</p>
      <button class="ghost-btn" data-action="promote-memory" ${d.summary.trim() ? "" : "disabled"}>将摘要加入角色记忆</button>
      ${d.sharedMemories.map((entry) => `<div class="memory-entry">
        <label class="world-toggle"><input type="checkbox" data-shared-enabled="${escapeHtml(entry.id)}" ${entry.enabled ? "checked" : ""} /> 启用</label>
        <textarea data-shared-content="${escapeHtml(entry.id)}" placeholder="跨对话记忆">${escapeHtml(entry.content)}</textarea>
        <button class="link-btn danger" data-action="remove-shared-memory" data-id="${escapeHtml(entry.id)}">删除</button>
      </div>`).join("")}
      <div class="platform-heading"><strong>当前对话固定记忆</strong><button class="ghost-btn" data-action="add-memory">＋ 添加</button></div>
      ${d.memory.entries.map((entry) => `<div class="memory-entry">
        <label class="world-toggle"><input type="checkbox" data-memory-enabled="${escapeHtml(entry.id)}" ${entry.enabled ? "checked" : ""} /> 启用</label>
        <textarea data-memory-content="${escapeHtml(entry.id)}" placeholder="需要长期记住的事实">${escapeHtml(entry.content)}</textarea>
        <button class="link-btn danger" data-action="remove-memory" data-id="${escapeHtml(entry.id)}">删除</button>
      </div>`).join("") || '<p class="hint">添加固定记忆，供当前对话持续参考。</p>'}`;
  }
  return `<div class="modal-backdrop" data-action="close-experience">
    <div class="modal character-editor" role="dialog" aria-modal="true" aria-label="${d.tab === "persona" ? "用户设定管理" : "对话记忆"}">
      <h2>${d.tab === "persona" ? "用户设定管理" : "对话记忆"}</h2>
      <div class="editor-content">${body}</div>
      ${d.error ? `<p class="editor-error" role="alert">${escapeHtml(d.error)}</p>` : ""}
      <div class="modal-actions"><button class="ghost-btn" data-action="close-experience">取消</button>
        <button class="primary-btn" data-action="save-experience">保存</button></div>
    </div>
  </div>`;
}
