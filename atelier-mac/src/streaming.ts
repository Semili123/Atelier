/** 提示词组装、流式生成与中止、错误归一化。 */
import type { QuickCommand } from "./command-market.ts";
import { modelPromptText } from "./model-prompts.ts";
import { parseResponseOptions } from "./response-options.ts";
import { applyExtensions } from "./extensions.ts";
import { applyRegexChain } from "./regex-engine.ts";
import { promptScripts } from "./regex-rules.ts";
import { expandMacros } from "../../atelier-core/src/prompt.ts";
import { getVectorScores, resolveVectorConfig, warmVectorIndex } from "./vector-service.ts";
import { chooseNextSpeaker, mergeGroupWorldInfo, buildGroupInstruction, formatGroupHistoryMessage } from "./group-chat.ts";
import { groupPreferredSpeaker } from "./app-state.ts";
import { ragContext, retrieveRag } from "../../atelier-core/src/rag-search.ts";
import { assemblePrompt, countTokens } from "../../atelier-core/src/prompt.ts";
import { advanceStory, beginStoryTurn, storyAnchorOf, storyAnchorStillCurrent } from "../../atelier-core/src/timeline.ts";
import { recallHistoryTurns } from "../../atelier-core/src/history-recall.ts";
import { classifyGenerationError, type GenerationFailure } from "../../atelier-core/src/error-contract.ts";
import { resolvePresetSampling } from "../../atelier-core/src/prompt-presets.ts";
import { makeRequestDiagnostic } from "./prompt-manager.ts";
import { type RequestDiagnostic, startChatStream } from "./bridge.ts";
import type { ChatMessage, ChatSession } from "../../atelier-core/src/types.ts";
import { newId, nowIso } from "./state.ts";
import { state, draft, chatError, notice, quickPanel, pendingCommand, streaming, streamController, stickBottom, requestDiagnostics, set, scheduleSave, type StreamingState } from "./app-state.ts";
import { renderRichText } from "./format.ts";
import { displayAssistantText } from "./chat-view.ts";
import { renderRedactionAwareHtml } from "./play-panels.ts";
import { stripMvuBlocks, buildMvuContextPrompt } from "../../atelier-core/src/mvu.ts";
import { stripRedactTags } from "../../atelier-core/src/redaction.ts";
import { guidePromptBlock } from "../../atelier-core/src/director.ts";
import { recallMemoryBookEntries, formatMemoryBookPrompt } from "../../atelier-core/src/memory-book.ts";
import { advanceSessionGuideAfterTurn, extractMemoryBookFacts } from "./narrative-controllers.ts";
import { maybeAutoIllustrateMessage } from "./image-controller.ts";
import { maybeAutoSpeakMessage } from "./tts-controller.ts";
import { applySessionPresetMode, buildPlayPromptExtras, resolveForegroundRoute } from "../../atelier-core/src/play-settings.ts";
import { clearSessionCandidates, generateCandidatesForSession } from "./candidate-controller.ts";
import { runMvuSettlement } from "./mvu-controller.ts";
import { showToast } from "./app-render.ts";
import { streamCharacterName, activeCharacter, activeSession, sceneCard, memoryText, markMemoryDirty, activePreset, activeProvider, providerKey, previewModel, contextPreset, runTrackedExtension } from "./app-domain.ts";
import { resolveSessionContext } from "./context-binding.ts";
import { maybeAutoSummarize } from "./experience-view.ts";
import { render } from "./app-render.ts";

export function syncScrollButton(): void {
  const messagesEl = document.getElementById("messages");
  const btn = document.getElementById("scroll-bottom");
  if (!messagesEl || !btn) return;
  const show = messagesEl.scrollHeight - messagesEl.scrollTop - messagesEl.clientHeight > 160;
  btn.classList.toggle("show", show);
}

export function autoGrow(el: HTMLTextAreaElement): void {
  el.style.height = "auto";
  el.style.height = `${Math.min(el.scrollHeight, 120)}px`;
}

export function updateStreamingBubble(): void {
  if (!streaming) return;
  if (streaming.sessionId) { if (activeSession().id !== streaming.sessionId) return; }
  else if (streaming.charId !== state.activeCharacterId) return;
  const el = document.getElementById("stream-bubble");
  if (!el) {
    render();
    return;
  }
  const streamShown = parseResponseOptions(displayAssistantText(stripMvuBlocks(streaming.text)), true).text;
  el.innerHTML = renderRedactionAwareHtml(streamShown, renderRichText, `stream:${streaming.streamId}`, streaming.session.play?.redactKind ?? "bar") ?? renderRichText(streamShown);
  el.classList.remove("pending");
  el.classList.add("streaming");
  const messagesEl = document.getElementById("messages");
  if (messagesEl && stickBottom) messagesEl.scrollTop = messagesEl.scrollHeight;
}

export function humanizeError(message: string): string {
  if (message.includes("missing_api_key")) {
    return "缺少 API Key：请在右侧为当前平台填入密钥，或改用本地模型地址";
  }
  if (message.includes("missing_base_url")) return "当前平台缺少 Base URL，请在右侧填写";
  if (message.includes("missing_model")) return "请先在聊天头部选择一个模型";
  return message;
}

/** 从当前会话宏/世界书效果导出可随候选版本保存的快照。 */
function currentVariantState(session: ChatSession) {
  return {
    macroVariables: session.macroVariables ? structuredClone(session.macroVariables) : undefined,
    worldEffects: session.worldEffects ? structuredClone(session.worldEffects) : undefined,
    memorySummary: session.memorySummary,
    mvu: session.mvu ? structuredClone(session.mvu) : undefined,
  };
}

/** 对齐候选正文列表与状态快照列表，兼容旧的只有 alternatives 的存档。 */
export function ensureAlternativeStates(msg: ChatMessage, session: ChatSession): NonNullable<ChatMessage["alternativeStates"]> {
  const variants = msg.alternatives?.length ? msg.alternatives : [msg.content];
  msg.alternatives = variants;
  const states = Array.isArray(msg.alternativeStates) ? msg.alternativeStates.slice(0, variants.length) : [];
  const activeIndex = msg.alternativeIndex ?? 0;
  while (states.length < variants.length) {
    states.push(states.length === activeIndex ? currentVariantState(session) : {});
  }
  msg.alternativeStates = states;
  return states;
}

/** 切换某条消息的第 index 个候选：同时恢复对应的宏变量、世界书效果与记忆摘要。 */
export function switchMessageAlternative(session: ChatSession, msgId: string, index: number): boolean {
  const msg = session.messages.find(item => item.id === msgId);
  if (!msg || !msg.alternatives?.length) return false;
  const clamped = Math.max(0, Math.min(msg.alternatives.length - 1, index));
  const states = ensureAlternativeStates(msg, session);
  const currentIdx = msg.alternativeIndex ?? 0;
  // 先把当前会话的最新派生状态写回当前候选，再恢复目标候选的状态
  states[currentIdx] = currentVariantState(session);
  const target = states[clamped] ?? {};
  if (target.macroVariables) session.macroVariables = structuredClone(target.macroVariables);
  if (target.worldEffects) session.worldEffects = structuredClone(target.worldEffects);
  if (target.memorySummary !== undefined) session.memorySummary = target.memorySummary;
  else delete session.memorySummary;
  if (target.mvu) session.mvu = structuredClone(target.mvu);
  else if (session.mvu) delete session.mvu;
  msg.alternativeIndex = clamped;
  msg.contextContent = undefined;
  msg.content = msg.alternatives[clamped];
  markMemoryDirty(session, msg.id);
  advanceStory(session);
  return true;
}

/** 会话当前是否正持有给定会话的生成（含 beforeWorld / afterResponse 扩展阶段）。 */
export function isSessionBusy(sessionId: string): boolean {
  return Boolean(streaming && (streaming.sessionId === sessionId || streaming.session.id === sessionId));
}

/** 流是否仍指向发起时的活跃剧情（未切会话、未删除/编辑导致锚点失效）。 */
export function isStreamAnchorLive(s: NonNullable<typeof streaming>): boolean {
  const live = findLiveSession(s.session.id);
  if (!live || live !== s.session) return false;
  if (s.storyAnchor && !storyAnchorStillCurrent(live, s.storyAnchor)) return false;
  if (s.replaceMessageId && !live.messages.some(m => m.id === s.replaceMessageId)) return false;
  return true;
}

function findLiveSession(sessionId: string): ChatSession | undefined {
  for (const session of Object.values(state.sessions)) if (session?.id === sessionId) return session;
  for (const list of Object.values(state.chatArchives ?? {})) {
    const found = (list ?? []).find(session => session.id === sessionId);
    if (found) return found;
  }
  return undefined;
}

let lastFailure: GenerationFailure | undefined;
export function consumeLastFailure(): GenerationFailure | undefined {
  const value = lastFailure;
  lastFailure = undefined;
  return value;
}

export async function finishStream(streamId: string, mode: "done" | "aborted" | "error", message?: string): Promise<void> {
  if (!streaming || streaming.streamId !== streamId || streaming.finishing) return;
  const s = streaming;
  s.finishing = true;
  const diagnostic = requestDiagnostics.find(d => d.requestId === streamId);
  const httpStatus = diagnostic?.httpStatus;
  let failure: GenerationFailure | undefined;
  if (mode === "error" && message) {
    failure = classifyGenerationError(message, { httpStatus, partialText: s.text });
    lastFailure = failure;
  }
  if (diagnostic) {
    diagnostic.status = mode;
    diagnostic.durationMs = diagnostic.startedAt === undefined ? undefined : Math.round(performance.now() - diagnostic.startedAt);
    diagnostic.error = message;
  }
  const anchorValidAtStart = isStreamAnchorLive(s);
  let finalText = s.text;
  if (mode === "done" && finalText.trim() && anchorValidAtStart) {
    try {
      for (const extension of (state.extensions ?? []).filter(e => e.enabled && e.script?.trim())) {
        const result = await runTrackedExtension(extension, { hook: "afterResponse", text: finalText,
          messages: s.session.messages.map(m => ({ role: m.role, content: m.content })).slice(-40),
          characterName: streamCharacterName(s.charId, state.characters), userName: s.session.personaName });
        if (result.error) showToast(`${extension.name}：${result.error}`);
        else finalText = result.text;
        // 每个扩展 await 之后重新检查：期间若用户回退/删除/切会话，旧结果不得覆盖新剧情
        if (!isStreamAnchorLive(s)) break;
      }
    } catch (error) {
      showToast(error instanceof Error ? error.message : "回复后处理扩展执行失败，已保留原文");
    }
  }
  const stillOwned = streaming?.streamId === streamId;
  if (stillOwned) {
    set.streaming(null);
    set.streamController(null);
  }
  const commitable = s.finishing ? isStreamAnchorLive(s) : false;
  let committedPartial = false;
  if (commitable) {
    if (s.replaceMessageId) {
      const existing = s.session.messages.find((m) => m.id === s.replaceMessageId);
      const partialOk = mode === "error" && finalText.trim().length > 0;
      if (existing && (mode === "done" || mode === "aborted" || partialOk) && finalText.trim()) {
        committedPartial = partialOk || mode === "aborted";
        ensureAlternativeStates(existing, s.session);
        const variants = [...(existing.alternatives ?? [])];
        const states = [...(existing.alternativeStates ?? [])];
        variants.push(finalText);
        states.push(currentVariantState(s.session));
        existing.alternatives = variants;
        existing.alternativeStates = states;
        existing.alternativeIndex = variants.length - 1;
        markMemoryDirty(s.session, existing.id);
        if (s.command?.temporary) existing.contextContent ??= existing.content;
        else existing.contextContent = undefined;
        existing.content = finalText;
        if (s.speakerId) { existing.speakerId = s.speakerId; existing.speakerName = s.speakerName; }
        existing.model = s.model;
        existing.aborted = mode !== "done" ? true : undefined;
        if (s.command) {
          existing.promptInstruction = s.command.keepPrompt && !s.command.temporary ? s.command.prompt : undefined;
        }
        s.session.updatedAt = nowIso();
        advanceStory(s.session);
      }
    } else if (finalText.trim().length > 0) {
      s.session.messages.push({
        id: newId("msg"),
        role: "assistant",
        content: finalText,
        ...(s.speakerId ? { speakerId: s.speakerId, speakerName: s.speakerName } : {}),
        createdAt: nowIso(),
        model: s.model,
        aborted: mode !== "done" ? true : undefined,
        excludeFromContext: s.command?.temporary || undefined,
      });
      s.session.updatedAt = nowIso();
      advanceStory(s.session);
    }
  }
  if (mode === "error") {
    set.chatError(humanizeError(message ?? "请求失败"));
    set.notice(finalText.trim() && (commitable || !anchorValidAtStart)
      ? (committedPartial ? `生成中断，已保留已流出的部分内容（${failure?.category ?? "network"}）` : "")
      : "");
  } else if (mode === "aborted") {
    set.notice(finalText.trim().length > 0 ? (commitable ? "已中止生成，保留已输出的内容" : "已中止生成（原会话已变更，未写入）") : "已中止生成");
    set.chatError("");
  } else if (!commitable) {
    set.chatError("");
    set.notice("原会话或检查点已变更，本次生成结果未覆盖当前剧情（可在请求诊断中查看）。");
  } else {
    set.chatError("");
    if (!finalText.trim()) {
      set.notice(s.command ? "模型未返回正文，请检查模型参数后重试。" :
        "模型未返回正文，请检查回复长度和思考参数后重试。");
    }
  }
  render();
  scheduleSave();
  if (mode === "done" && commitable) maybeAutoSummarize(s.ownerKey ?? s.charId, s.session);
  if (mode === "done" && commitable && finalText.trim()) {
    if (s.session.play?.mvuEnabled && s.session.mvu && s.session.play.mvuAutoSettle !== false) {
      void runMvuSettlement(s.session);
    }
    if (s.session.play?.autoCandidates) {
      void generateCandidatesForSession(s.session);
    }
    if (s.session.director?.guideQueue?.some(g => g.status === "pending" || g.status === "active")) {
      advanceSessionGuideAfterTurn(s.session);
      scheduleSave();
    }
    if (s.session.memoryBookAuto === true) void extractMemoryBookFacts(s.session, { manual: false });
    const lastStoryMsgId = [...s.session.messages].reverse().find(m => m.role === "assistant" && !m.excludeFromContext && m.content.trim())?.id;
    maybeAutoIllustrateMessage(s.session, lastStoryMsgId);
    maybeAutoSpeakMessage(s.session);
  }
}

export function abortStream(): void {
  if (!streaming) return;
  if (streaming.preparing) {
    // 扩展准备阶段尚未发起网络流，直接释放占位，迟到回调会因 streamId 不匹配被忽略
    set.streaming(null);
    set.notice("已取消生成准备");
    render();
    return;
  }
  streamController?.abort();
}

export async function sendMessage(command?: QuickCommand, override?: string): Promise<void> {
  if (streaming || !state.characters.length) return;
  set.quickPanel(null);
  const session = activeSession();
  const attached = pendingCommand?.sessionId === session.id ? pendingCommand.command : undefined;
  const activeCommand = command ?? attached;
  const text = (override ?? draft).trim();
  if (!text && !activeCommand?.rewrite) return;
  const fgRoute = resolveForegroundRoute(state.providers, session, { activeProviderId: state.settings.activeProviderId, activeModel: state.settings.activeModel });
  const provider = state.providers.find(p => p.id === fgRoute.providerId) ?? activeProvider();
  if (!provider) return;
  if (!provider.baseUrl.trim()) {
    set.chatError("当前平台还没有 Base URL，请在右侧「模型平台」中补全");
    set.notice("");
    render();
    return;
  }
  if (!fgRoute.model.trim()) {
    set.chatError("当前平台还没有可选模型，请在右侧补全模型列表后再试");
    set.notice("");
    render();
    return;
  }
  if (activeCommand?.rewrite) {
    const last = session.messages[session.messages.length - 1];
    if (last?.role !== "assistant") {
      showToast("请先等待角色回复，再使用重写指令。");
      return;
    }
    if (attached && !command) set.draft("");
    set.pendingCommand(null);
    startResponse(session, last.id, { ...activeCommand,
      prompt: [activeCommand.prompt, text].filter(Boolean).join("\n") });
    return;
  }
  const userMsg: ChatMessage = { id: newId("msg"), role: "user", content: text, createdAt: nowIso(),
    personaName: session.personaName ?? state.userPersonas?.find((p) => p.id === session.personaId)?.name, personaId: session.personaId,
    excludeFromContext: activeCommand && (activeCommand.temporary || !activeCommand.keepText) || undefined,
    promptInstruction: activeCommand?.keepPrompt && !activeCommand.temporary ? activeCommand.prompt : undefined };
  session.messages.push(userMsg);
  clearSessionCandidates(session.id);
  session.updatedAt = nowIso();
  advanceStory(session);
  if (override === undefined) set.draft("");
  set.pendingCommand(null);
  set.chatError("");
  set.notice("");
  set.stickBottom(true);

  startResponse(session, undefined, activeCommand, userMsg.id);

}

export function assembleActivePrompt(session: ChatSession, replaceMessageId?: string, command?: QuickCommand, currentMessageId?: string, persistVariables = false, preferredSpeakerId = "", presetDraft?: ReturnType<typeof activePreset>, modelOverride?: string) {
  const group = session.groupId ? state.groups?.find(g => g.id === session.groupId) : undefined;
  const members = group ? group.memberIds.map(id => state.characters.find(c => c.id === id)).filter((c): c is NonNullable<typeof c> => Boolean(c)) : [];
  const speaker = group ? (chooseNextSpeaker(group, session.messages, members, preferredSpeakerId || groupPreferredSpeaker || undefined) ?? members[0]) : undefined;
  const ownerCard = state.characters.find(c => c.id === session.characterId) ?? activeCharacter();
  const resolved = group ? null : resolveSessionContext(state, session, ownerCard);
  const char = speaker ?? resolved?.card ?? activeCharacter();
  const basePreset = presetDraft ?? resolved?.preset ?? activePreset();
  const preset = group ? { ...basePreset, worldInfo: [...basePreset.worldInfo, ...mergeGroupWorldInfo(members).filter(w => !basePreset.worldInfo.some(b => b.content.trim() === w.content.trim()))], systemPrompt: speaker?.promptConfig?.systemPrompt || basePreset.systemPrompt } : basePreset;
  const personaText = resolved?.persona ?? session.persona;
  const personaName = resolved?.personaName ?? session.personaName;
  const personaId = resolved?.personaId ?? session.personaId;
  const personaPlacement = resolved?.personaPlacement ?? session.personaPlacement;
  const personaDepth = resolved?.personaDepth ?? session.personaDepth;
  const sessionPreset = applySessionPresetMode(preset, session.play);
  const fgRoute = resolveForegroundRoute(state.providers, session, { activeProviderId: state.settings.activeProviderId, activeModel: state.settings.activeModel });
  const provider = state.providers.find(p => p.id === fgRoute.providerId) ?? activeProvider();
  const extendedPreset = applyExtensions(sessionPreset, state.extensions ?? []);
  const modelInstructions = modelPromptText(provider.modelPrompts, modelOverride || fgRoute.model);
  if (modelInstructions) extendedPreset.systemPrompt = [extendedPreset.systemPrompt, modelInstructions].filter(Boolean).join("\n\n");
  const rag = ragContext(session.messages, replaceMessageId, currentMessageId);
  const macroVariables = {
    ...(persistVariables ? session.macroVariables ?? {} : structuredClone(session.macroVariables ?? {})),
    global: persistVariables ? (state.globalMacroVariables ??= {}) : structuredClone(state.globalMacroVariables ?? {}),
  };
  const scopedPreset = contextPreset(extendedPreset);
  const charName = char.name, userName = personaName || "用户";
  const allRules = [
    ...(state.textRules ?? []),
    ...(state.sillyPackages ?? []).filter(p => p.enabled).flatMap(p => p.rules),
  ];
  const scripts = promptScripts(allRules, {
    cardExtensions: char.extensions as Record<string, unknown> | undefined,
    presetExtensions: (sessionPreset.sourceSettings?.extensions as Record<string, unknown> | undefined) ??
      (sessionPreset.sourceSettings?.regex_scripts ? { regex_scripts: sessionPreset.sourceSettings.regex_scripts } : undefined),
  });
  const expandForRegex = (text: string) => expandMacros(text, {
    character: { name: charName, description: "", personality: "", scenario: "", firstMessage: "", exampleDialogues: [] },
    userName,
  }).text;
  if (scripts.some(s => s.placement.includes(5))) {
    scopedPreset.worldInfo = scopedPreset.worldInfo.map(entry => ({
      ...entry,
      content: applyRegexChain(scripts, entry.content, { placement: 5, isPrompt: true, expandMacro: expandForRegex }).text,
    }));
  }
  const kept: Array<{ m: ChatMessage; raw: string; depth?: number }> = [];
  let historyCount = 0;
  session.messages.forEach((m) => {
    if (m.id === replaceMessageId) return;
    if (m.excludeFromContext && m.id !== currentMessageId) {
      if (m.promptInstruction) kept.push({ m: { ...m, role: "system" }, raw: m.promptInstruction });
      return;
    }
    const rawContent = stripMvuBlocks(m.contextContent ?? m.content);
    historyCount++;
    const baseText = m.role === "assistant" ? parseResponseOptions(rawContent).text || "（提供了备选行动）" : rawContent;
    kept.push({
      m,
      raw: group ? formatGroupHistoryMessage({ ...m, content: baseText }, char, userName) : baseText,
      depth: undefined,
    });
  });
  let seenHistory = 0;
  const messagesForPrompt = kept.map(({ m, raw }) => {
    if (m.role === "system") return { ...m, content: raw, promptInstruction: undefined };
    const depth = historyCount - 1 - seenHistory++;
    const placement = m.role === "user" ? 1 : 2;
    const afterRegex = applyRegexChain(scripts, raw, { placement, isPrompt: true, isMarkdown: false, depth, expandMacro: expandForRegex }).text;
    return { ...m, content: afterRegex };
  });

  const recall = state.settings.ragEnabled === false ? { text: "", nextCooldowns: {} } : recallHistoryTurns(
    rag.history, rag.query || session.messages.at(-1)?.content || "",
    { branchId: session.timeline?.branchId ?? session.id, cooldowns: session.recallCooldowns, skipRecent: 10 },
  );
  if (persistVariables && Object.keys(recall.nextCooldowns).length) {
    session.recallCooldowns = { ...(session.recallCooldowns ?? {}), ...recall.nextCooldowns };
  }
  const ragHits = state.settings.ragEnabled === false ? "" : retrieveRag(
    rag.history, state.ragDocuments ?? [], rag.query, state.settings.ragTopK ?? 6, char.id,
  ).map(hit => `- [${hit.sourceType === "document" ? `知识库 · ${hit.title}` : hit.title}]${hit.source ? `（${hit.source}）` : ""}：${hit.content}`).join("\n");
  const combinedRecall = [recall.text, ragHits].filter(Boolean).join("\n\n");
  const assembled = assemblePrompt({
    card: sceneCard(char, session),
    preset: scopedPreset,
    model: previewModel(),
    now: new Date(),
    macroVariables,
    worldEffects: session.worldEffects,
    generationType: replaceMessageId ? "regenerate" : "normal",
    attempt: replaceMessageId ? (session.messages.find(m => m.id === replaceMessageId)?.alternatives?.length ?? 1) + 1 : undefined,
    personaId,
    persona: personaText,
    personaName,
    personaPlacement,
    personaDepth,
    guide: resolved?.guide,
    memorySummary: memoryText(session),
    memoryEnhancement: state.settings.memoryEnhancement === true,
    retrievedMemories: combinedRecall,
    messages: messagesForPrompt,
    vectorScores: getVectorScores(scopedPreset.worldInfo, rag.query || (session.messages.at(-1)?.content ?? ""), state.settings),
  });
  if (persistVariables) {
    session.worldEffects = assembled.worldEffects;
    const { global: _global, ...chatVariables } = macroVariables;
    session.macroVariables = chatVariables;
  }

  if (resolved?.warnings.length) {
    assembled.warnings = [...(assembled.warnings ?? []), ...resolved.warnings];
  }

  if (command?.prompt.trim() && (replaceMessageId || !command.keepPrompt || command.temporary)) {
    const last = assembled.messages.at(-1);
    const index = last?.role === "user" ? assembled.messages.length - 1 : assembled.messages.length;
    assembled.messages.splice(index, 0, { role: "system", content: command.prompt.trim() });
  }

  if (session.pendingGuidance?.trim()) {
    assembled.messages.splice(assembled.messages.length, 0, {
      role: "system", content: `【本次重写指导】\n${session.pendingGuidance.trim()}\n（仅对本次生成生效）`,
    });
  }
  const mvuActive = Boolean(session.play?.mvuEnabled && session.mvu);
  for (const extra of buildPlayPromptExtras(session.play, mvuActive)) {
    assembled.messages.push({ role: "system", content: extra });
  }
  if (mvuActive && session.mvu) {
    assembled.messages.push({ role: "system", content: buildMvuContextPrompt(session.mvu.statData) });
  }
  if (session.director) {
    const guideBlock = guidePromptBlock(session.director);
    if (guideBlock) assembled.messages.push({ role: "system", content: guideBlock });
  }
  if (session.memoryBook?.some(e => e.enabled !== false)) {
    const query = session.messages.filter(m => !m.excludeFromContext && !m.isSystem).slice(-2).map(m => stripRedactTags(stripMvuBlocks(m.content))).join("\n");
    const recalled = recallMemoryBookEntries(session.memoryBook, query, 10);
    const memBlock = formatMemoryBookPrompt(recalled);
    if (memBlock) assembled.messages.push({ role: "system", content: memBlock });
  }
  if (group && speaker) {
    const block = buildGroupInstruction(group, speaker, members);
    const pos = assembled.messages.length ? assembled.messages.length : 0;
    assembled.messages.splice(pos, 0, { role: "system", content: block });
  }
  return assembled;
}

export async function startResponse(session: ChatSession, replaceMessageId?: string, command?: QuickCommand, currentMessageId?: string, preferredSpeakerId = ""): Promise<void> {
  if (streaming) return;
  clearSessionCandidates(session.id);
  const fgRoute = resolveForegroundRoute(state.providers, session, { activeProviderId: state.settings.activeProviderId, activeModel: state.settings.activeModel });
  const provider = state.providers.find(p => p.id === fgRoute.providerId) ?? activeProvider();
  const foregroundModel = fgRoute.model.trim();
  if (!provider?.baseUrl.trim() || !foregroundModel) {
    set.chatError("请先在设置中选择模型平台和模型。");
    render();
    return;
  }
  const char = activeCharacter();
  const ownerCard = state.characters.find(c => c.id === session.characterId) ?? char;
  // sessionPreset 每次返回独立深拷贝 worldInfo：扩展改世界书只影响本轮，绝不污染角色卡或全局预设。
  const sessionPreset = (): ReturnType<typeof activePreset> => {
    if (session.groupId) {
      const base = activePreset();
      return applySessionPresetMode({ ...base, worldInfo: structuredClone(base.worldInfo) }, session.play);
    }
    return applySessionPresetMode(resolveSessionContext(state, session, ownerCard).preset, session.play);
  };
  const presetDraft = sessionPreset();
  set.chatError("");
  set.notice("");
  set.stickBottom(true);
  const streamId = newId("stream");
  // 同步占位，堵住 beforeWorld 与向量预热 await 期间的并发发起窗口
  set.streaming({ streamId, charId: char.id, sessionId: session.id,
    ownerKey: session.groupId ? `group:${session.groupId}` : char.id,
    session, model: foregroundModel, text: "", replaceMessageId, command, preparing: true });
  render();
  // ESM 活绑定：set.streaming() 写入模块绑定，但 TS 控制流分析看不到，
  // 在 `if (streaming) return` 之后会把 streaming 收窄成 null。这里显式回读。
  const liveStream = (): StreamingState | null => streaming as StreamingState | null;

  const extList = (state.extensions ?? []).filter(e => e.enabled && e.script?.trim());
  for (const extension of extList) {
    const worldCandidate = presetDraft.worldInfo.map(w => ({ ...w }));
    const res = await runTrackedExtension(extension, {
      hook: "beforeWorld", text: "", messages: [],
      worldEntries: worldCandidate,
      characterName: char.name, userName: session.personaName, generationType: replaceMessageId ? "regenerate" : "normal",
    });
    if (liveStream()?.streamId !== streamId) return; // 用户在准备阶段取消
    if (res.worldEntries) {
      const byId = new Map(res.worldEntries.map(w => [w.id, w]));
      for (const w of presetDraft.worldInfo) {
        const m = byId.get(w.id);
        if (m) { w.content = m.content; w.order = m.order; w.enabled = m.enabled; }
      }
    }
  }
  let assembled = assembleActivePrompt(session, replaceMessageId, command, currentMessageId, false, preferredSpeakerId, presetDraft, foregroundModel);
  const vecCfg = resolveVectorConfig(state.settings, state.providers);
  if (vecCfg && vecCfg.mode !== "local") {
    try {
      await warmVectorIndex(presetDraft.worldInfo, session.messages.at(-1)?.content ?? "", vecCfg, providerKey(provider.id));
      if (liveStream()?.streamId !== streamId) return;
      assembled = assembleActivePrompt(session, replaceMessageId, command, currentMessageId, false, preferredSpeakerId, presetDraft, foregroundModel);
    } catch { /* 外部向量不可用时自动回退内置向量 */ }
  }
  if (liveStream()?.streamId !== streamId) return;
  for (const extension of (state.extensions ?? []).filter(e => e.enabled && e.script?.trim())) {
    const lastUser = [...assembled.messages].reverse().find(m => m.role === "user");
    if (!lastUser) continue;
    const result = await runTrackedExtension(extension, {
      hook: "beforePrompt", text: lastUser.content,
      messages: assembled.messages.map(m => ({ role: m.role, content: m.content })).slice(-40),
      characterName: char.name, userName: session.personaName,
    });
    if (liveStream()?.streamId !== streamId) return;
    if (result.error) showToast(`${extension.name}：${result.error}`);
    else if (result.messages) assembled.messages = result.messages.map(m => ({ role: m.role as "system" | "user" | "assistant", content: m.content }));
    else lastUser.content = result.text;
  }

  const model = foregroundModel;
  session.modelId = model;
  assembled.totalTokens = assembled.messages.reduce((sum, message) => sum + countTokens(message.content, model) + 4, 0);
  const diagnostic = makeRequestDiagnostic(streamId, assembled, presetDraft, model, provider.protocol, session);
  diagnostic.status = "streaming"; diagnostic.startedAt = performance.now();
  requestDiagnostics.unshift(diagnostic);
  if (requestDiagnostics.length > 20) requestDiagnostics.length = 20;
  const groupForStream = session.groupId ? state.groups?.find(g => g.id === session.groupId) : undefined;
  const membersForStream = groupForStream ? groupForStream.memberIds.map(id => state.characters.find(c => c.id === id)).filter((c): c is NonNullable<typeof c> => Boolean(c)) : [];
  const activeSpeaker = groupForStream ? (chooseNextSpeaker(groupForStream, session.messages, membersForStream, preferredSpeakerId || groupPreferredSpeaker || undefined) ?? membersForStream[0]) : undefined;
  // 为本次生成建立可回退检查点并推进剧情分支/revision，迟到扩展结果与旧分支异步结果将被拦截
  beginStoryTurn(session, replaceMessageId ? "重生成前" : "回复生成前", newId("cp"));
  const anchor = storyAnchorOf(session);
  set.streaming({ streamId, charId: char.id, sessionId: session.id, ownerKey: session.groupId ? `group:${session.groupId}` : char.id, speakerId: activeSpeaker?.id, speakerName: activeSpeaker?.name, session, model, text: "", replaceMessageId, command, storyAnchor: anchor });
  session.pendingGuidance = undefined;
  render();
  scheduleSave();

  set.streamController(startChatStream(
    {
      streamId,
      protocol: provider.protocol,
      baseUrl: provider.baseUrl.replace(/\/+$/, ""),
      apiKey: providerKey(provider.id),
      model,
      messages: assembled.messages,
      ...resolvePresetSampling(presetDraft, { temperature: state.settings.temperature,
        topP: state.settings.sampler?.topP, maxTokens: state.settings.sampler?.maxTokens,
        omitTemperature: state.settings.sampler?.omitTemperature }),
      topK: provider.protocol === "anthropic" || provider.protocol === "ollama" || provider.protocol === "kobold" || state.settings.sampler?.extendedOpenAI ? state.settings.sampler?.topK : undefined,
      frequencyPenalty: state.settings.sampler?.frequencyPenalty,
      presencePenalty: state.settings.sampler?.presencePenalty,
      repetitionPenalty: (provider.protocol === "ollama" || provider.protocol === "kobold") || (provider.protocol === "openai" && state.settings.sampler?.extendedOpenAI) ? state.settings.sampler?.repetitionPenalty : undefined,
      seed: provider.protocol !== "anthropic" && (provider.protocol !== "openai" || state.settings.sampler?.extendedOpenAI) ? state.settings.sampler?.seed : undefined,
      stopSequences: state.settings.sampler?.stopSequences?.length ? state.settings.sampler.stopSequences : undefined,
      reasoningMode: state.settings.deepThinking
        ? provider.protocol === "anthropic" ? "anthropic" : state.settings.thinkingMode ?? "effort" : undefined,
      reasoningEffort: state.settings.deepThinking ? state.settings.thinkingEffort ?? "medium" : undefined,
      thinkingBudget: state.settings.deepThinking
        ? ({ low: 1024, medium: 4096, high: 8192 } as const)[state.settings.thinkingEffort ?? "medium"] : undefined,
    },
    {
      onRequest: (info: RequestDiagnostic) => {
        diagnostic.trace.push(`请求 ${info.url ?? ""}`); if (info.requestBody) {
          try { diagnostic.requestBody = JSON.parse(info.requestBody); } catch { diagnostic.trace.push("请求正文无法解析"); }
        }
      },
      onResponse: (info: RequestDiagnostic) => {
        if (info.status !== undefined) diagnostic.httpStatus = info.status;
        if (info.durationMs !== undefined) diagnostic.durationMs = info.durationMs;
        if (info.usage) diagnostic.upstreamUsage = info.usage;
      },
      onDelta: (chunk) => {
        if (!streaming || streaming.streamId !== streamId) return;
        streaming.text += chunk;
        updateStreamingBubble();
      },
      onDone: () => finishStream(streamId, "done"),
      onAborted: () => finishStream(streamId, "aborted"),
      onError: (message) => finishStream(streamId, "error", message),
    },
  ));
}
