/** 第三批/第四批事件分发：纯面板动作、设置字段变更、骰子/罗盘/导演/记忆簿/ TTS /画廊/改卡触发。 */
import type { ChatSession, MemoryFactCategory } from "../../atelier-core/src/types.ts";
import { state, streaming, scheduleSave } from "./app-state.ts";
import { activeSession } from "./app-domain.ts";
import { render, showToast } from "./app-render.ts";
import { startResponse } from "./streaming.ts";
import {
  addGuideToSession, addMemoryBookEntry, adoptDirectorSuggestions,
  commitDiceRollToSession, editMemoryBookEntry,
  extractMemoryBookFacts, forkSessionForRoute, generateCompassRoutes, generateGuideOutline,
  guideAction, removeMemoryBookEntry, revealCompassRoute, sendDirectorBrainstorm, setCompassBlindBox,
  setDirectorAutoAdvance, setGuideTurns, toggleMemoryBookFlag, updateGuideText,
} from "./narrative-controllers.ts";
import { setStorySubView } from "./play2-panels.ts";
import type { StorySubView } from "./play2-panels.ts";
import {
  ensureSessionTts, getTtsPlaybackStatus, saveTtsCustomKey, speakSessionMessage, speakTextForSession, stopSpeaking,
} from "./tts-controller.ts";
import {
  ensureSessionImageGen, generateImageForSession, openLightbox, closeLightbox, saveImageCustomKey,
} from "./image-controller.ts";
import {
  applyPendingCardPatch, discardPendingCardPatch, generateCardPatchPreview, quickAppendToCard,
} from "./card-lab-controller.ts";

function readP2Input(name: string): string {
  const el = document.querySelector<HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement>(`[data-p2-input="${name}"]`);
  return el?.value ?? "";
}

function liveSession(): ChatSession {
  return activeSession();
}

async function handleForkRoute(session: ChatSession, routeId: string): Promise<void> {
  if (streaming) { showToast("正在生成正文，请等本轮结束后再试玩其它路线"); return; }
  const res = forkSessionForRoute(session, routeId);
  if (!res.ok || !res.session) { showToast(res.error || "分叉失败"); return; }
  const title = res.route?.title || "新路线";
  showToast(`已创建路线分支「${title.slice(0, 20)}」，正在生成开场正文…`);
  await startResponse(res.session);
}

export function handlePlay2Click(action: string, target: HTMLElement): boolean {
  const session = liveSession();

  if (action === "story-sub") {
    const sub = target.dataset.sub as StorySubView | undefined;
    if (sub === "compass" || sub === "director" || sub === "dice" || sub === "memory") {
      setStorySubView(sub);
      render();
    }
    return true;
  }

  // ---------- 剧情罗盘 ----------
  if (action === "compass-generate") {
    void generateCompassRoutes(session, { hint: readP2Input("compass-hint").trim() || undefined }).then(ok => {
      if (ok) showToast("已推演近/中/远多尺度候选路线");
    });
    return true;
  }
  if (action === "compass-reveal") {
    if (target.dataset.id) revealCompassRoute(session, target.dataset.id);
    return true;
  }
  if (action === "compass-blind-all") {
    if (session.compass) {
      session.compass = { ...session.compass, revealedIds: session.compass.routes.map(r => r.id) };
      scheduleSave(); render();
    }
    return true;
  }
  if (action === "compass-fork") {
    if (target.dataset.id) void handleForkRoute(session, target.dataset.id);
    return true;
  }
  if (action === "compass-random-fork") {
    const routes = session.compass?.routes ?? [];
    if (!routes.length) { showToast("先点击「推演路线」生成候选路线"); return true; }
    const pick = routes[Math.floor(Math.random() * routes.length)];
    void handleForkRoute(session, pick.id);
    return true;
  }

  // ---------- 故事导演与 Guide ----------
  if (action === "guide-add") {
    const text = readP2Input("guide-new-text");
    const turns = Number(readP2Input("guide-new-turns") || "1") || 1;
    if (!addGuideToSession(session, text, turns)) showToast("请输入要注入的导演指引");
    return true;
  }
  if (action === "guide-act") {
    const sub = target.dataset.sub as "up" | "down" | "delete" | "skip" | "done" | undefined;
    if (target.dataset.id && sub) guideAction(session, target.dataset.id, sub);
    return true;
  }
  if (action === "guide-clear-done") {
    ensureSessionDirectorForClear(session);
    session.director!.guideQueue = session.director!.guideQueue.filter(g => g.status === "pending" || g.status === "active");
    scheduleSave(); render();
    return true;
  }
  if (action === "director-outline") {
    void generateGuideOutline(session);
    return true;
  }
  if (action === "director-send") {
    const input = document.querySelector<HTMLTextAreaElement>('[data-p2-input="director-chat-input"]');
    const text = input?.value.trim() || "";
    if (input) input.value = "";
    if (!text) { showToast("先输入想跟导演讨论的内容"); return true; }
    void sendDirectorBrainstorm(session, text);
    return true;
  }
  if (action === "director-adopt") {
    const n = adoptDirectorSuggestions(session);
    showToast(n ? `已把 ${n} 条建议加入 Guide 队列` : "没有可采纳的建议");
    return true;
  }

  // ---------- AI 检定骰子 ----------
  if (action === "dice-preset") {
    const formulaEl = document.querySelector<HTMLInputElement>('[data-p2-input="dice-formula"]');
    const labelEl = document.querySelector<HTMLInputElement>('[data-p2-input="dice-label"]');
    if (formulaEl) formulaEl.value = target.dataset.formula || "1d20";
    if (labelEl) labelEl.value = target.dataset.label || "检定";
    formulaEl?.focus();
    return true;
  }
  if (action === "dice-roll" || action === "dice-roll-send") {
    if (streaming) { showToast("正文生成中，请等本轮结束或中止后再掷骰"); return true; }
    const res = commitDiceRollToSession(session, {
      label: readP2Input("dice-label").trim(),
      formula: readP2Input("dice-formula").trim(),
      attributeName: readP2Input("dice-attr").trim(),
      attributeValueText: readP2Input("dice-attr-val").trim(),
      dcText: readP2Input("dice-dc").trim(),
      bonusText: readP2Input("dice-bonus").trim(),
      advantage: (readP2Input("dice-adv") as "normal" | "adv" | "dis") || "normal",
    });
    if (!res.ok) { showToast(res.error || "掷骰参数有误"); return true; }
    if (action === "dice-roll-send") void startResponse(session);
    return true;
  }
  if (action === "dice-reroll") {
    if (streaming) { showToast("正文生成中，请等本轮结束后再掷骰"); return true; }
    const res = commitDiceRollToSession(session, { formula: target.dataset.formula || "1d20", label: target.dataset.label || "重掷检定" });
    if (!res.ok) showToast(res.error || "重掷失败");
    return true;
  }

  // ---------- 记忆簿 ----------
  if (action === "memory-add") {
    const text = readP2Input("memory-new").trim();
    const cat = (readP2Input("memory-cat") || "fact") as MemoryFactCategory;
    if (!addMemoryBookEntry(session, text, cat)) {
      if (text) showToast("这条事实与已有条目相近，未重复添加");
      else showToast("先输入要记住的事实");
    }
    return true;
  }
  if (action === "memory-pin") {
    if (target.dataset.id) toggleMemoryBookFlag(session, target.dataset.id, "pinned");
    return true;
  }
  if (action === "memory-del") {
    if (target.dataset.id) removeMemoryBookEntry(session, target.dataset.id);
    return true;
  }
  if (action === "memory-extract") {
    void extractMemoryBookFacts(session, { manual: true });
    return true;
  }

  // ---------- TTS 语音配音（API） ----------
  if (action === "tts-voice-preset") {
    const tts = ensureSessionTts(session);
    tts.voice = target.dataset.voice || "alloy";
    scheduleSave(); render();
    return true;
  }
  if (action === "tts-save-key") {
    void saveTtsCustomKey(readP2Input("tts-key"));
    return true;
  }
  if (action === "tts-stop") {
    stopSpeaking();
    return true;
  }
  if (action === "tts-preview") {
    const sample = readP2Input("tts-sample").trim() || "夜色落在窗台边，我把那封没有署名的信轻轻推到你面前。";
    void speakTextForSession(session, sample, { speakerLabel: "试听", playKey: "tts:preview" });
    return true;
  }
  if (action === "play2-speak-message") {
    const playback = getTtsPlaybackStatus();
    if (playback.key === `msg:${target.dataset.id}` && playback.status !== "idle") { stopSpeaking(); return true; }
    if (target.dataset.id) void speakSessionMessage(session, target.dataset.id);
    return true;
  }
  if (action === "play2-illustrate-message") {
    const msgId = target.dataset.id;
    if (!msgId) return true;
    void generateImageForSession(session, { anchorMessageId: msgId });
    return true;
  }

  // ---------- 画廊与生图 ----------
  if (action === "img-save-key") {
    void saveImageCustomKey(readP2Input("img-key"));
    return true;
  }
  if (action === "gallery-generate") {
    const prompt = readP2Input("gallery-prompt").trim();
    void generateImageForSession(session, prompt ? { customPrompt: prompt } : {});
    return true;
  }
  if (action === "gallery-open-image") {
    if (target.dataset.id) openLightbox(session.id, target.dataset.id, Number(target.dataset.index || "0"));
    return true;
  }
  if (action === "gallery-close-lightbox") {
    closeLightbox();
    return true;
  }
  if (action === "gallery-lightbox-inner") {
    return true;
  }
  if (action === "gallery-replace-image") {
    const msgId = target.dataset.id;
    const msg = session.messages.find(m => m.id === msgId);
    if (msgId && msg?.imageMeta?.prompt) {
      void generateImageForSession(session, { replaceInMessageId: msgId, reusePrompt: msg.imageMeta.prompt });
    }
    return true;
  }

  // ---------- AI 改卡与体检 ----------
  if (action === "cardlab-generate" || action === "cardlab-polish" || action === "cardlab-fix-audit") {
    const card = state.characters.find(c => c.id === session.characterId) ?? state.characters[0];
    if (!card) return true;
    const instruction = readP2Input("cardlab-instruction").trim();
    const mode = action === "cardlab-polish" ? "polish-style" : action === "cardlab-fix-audit" ? "fix-audit" : "custom";
    void generateCardPatchPreview(card, instruction, mode);
    return true;
  }
  if (action === "cardlab-apply") {
    const card = state.characters.find(c => c.id === session.characterId) ?? state.characters[0];
    if (card) {
      const res = applyPendingCardPatch(card.id);
      if (!res.ok && res.error) showToast(res.error);
    }
    return true;
  }
  if (action === "cardlab-discard") {
    const card = state.characters.find(c => c.id === session.characterId) ?? state.characters[0];
    if (card) discardPendingCardPatch(card.id);
    return true;
  }
  if (action === "cardlab-quick-append") {
    const card = state.characters.find(c => c.id === session.characterId) ?? state.characters[0];
    const field = (readP2Input("quick-field") || "description") as "description" | "personality" | "scenario" | "exampleDialogues" | "alternateGreetings";
    if (card) quickAppendToCard(card.id, field, readP2Input("quick-text"));
    return true;
  }

  return false;
}

function ensureSessionDirectorForClear(session: ChatSession): void {
  session.director = session.director ?? { guideQueue: [], chat: [], autoAdvance: true };
}

export function handlePlay2Change(el: EventTarget | null): boolean {
  if (!(el instanceof HTMLElement)) return false;
  const session = liveSession();

  const narrativeField = el.dataset.narrativeField;
  if (narrativeField) {
    const checked = (el as HTMLInputElement).checked;
    if (narrativeField === "compassBlindBox") { setCompassBlindBox(session, checked); scheduleSave(); render(); return true; }
    if (narrativeField === "directorAutoAdvance") { setDirectorAutoAdvance(session, checked); scheduleSave(); render(); return true; }
    if (narrativeField === "memoryBookAuto") { session.memoryBookAuto = checked; scheduleSave(); render(); return true; }
  }

  const guideId = el.dataset.guideId;
  const guideProp = el.dataset.guideProp;
  if (guideId && guideProp) {
    if (guideProp === "text") updateGuideText(session, guideId, (el as HTMLTextAreaElement).value);
    else if (guideProp === "turns") setGuideTurns(session, guideId, Number((el as HTMLInputElement).value));
    return true;
  }

  const memId = el.dataset.memId;
  const memField = el.dataset.memField;
  if (memId && memField) {
    if (memField === "enabled") {
      const entry = (session.memoryBook ?? []).find(e => e.id === memId);
      if (entry && entry.enabled !== (el as HTMLInputElement).checked) toggleMemoryBookFlag(session, memId, "enabled");
    } else if (memField === "content") {
      editMemoryBookEntry(session, memId, { content: (el as HTMLTextAreaElement).value });
    } else if (memField === "category") {
      editMemoryBookEntry(session, memId, { category: (el as HTMLSelectElement).value as MemoryFactCategory });
    }
    return true;
  }

  const charVoiceKey = el.dataset.ttsCharVoice;
  if (charVoiceKey !== undefined) {
    const tts = ensureSessionTts(session);
    const val = (el as HTMLInputElement).value.trim();
    const nextVoices = { ...(tts.characterVoices ?? {}) };
    if (val) nextVoices[charVoiceKey] = val;
    else delete nextVoices[charVoiceKey];
    tts.characterVoices = nextVoices;
    scheduleSave(); render();
    return true;
  }

  const ttsField = el.dataset.ttsField;
  if (ttsField) {
    const tts = ensureSessionTts(session);
    const checked = (el as HTMLInputElement).checked;
    const value = (el as HTMLInputElement | HTMLSelectElement).value;
    if (ttsField === "enabled") tts.enabled = checked;
    else if (ttsField === "autoRead") tts.autoRead = checked;
    else if (ttsField === "useCustomKey") tts.useCustomKey = checked;
    else if (ttsField === "speed") tts.speed = Math.max(0.5, Math.min(2, Number(value) || 1));
    else if (ttsField === "providerId") {
      if (value) tts.providerId = value; else delete tts.providerId;
    } else if (ttsField === "baseUrl") {
      if (value.trim()) tts.baseUrl = value.trim(); else delete tts.baseUrl;
    } else if (ttsField === "model" || ttsField === "voice") {
      (tts as unknown as Record<string, unknown>)[ttsField] = value.trim() || (ttsField === "model" ? "tts-1" : "alloy");
    } else if (ttsField === "responseFormat") {
      tts.responseFormat = value as typeof tts.responseFormat;
    }
    scheduleSave(); render();
    return true;
  }

  const imgField = el.dataset.imgField;
  if (imgField) {
    const img = ensureSessionImageGen(session);
    const checked = (el as HTMLInputElement).checked;
    const value = (el as HTMLInputElement | HTMLSelectElement).value;
    if (imgField === "enabled") img.enabled = checked;
    else if (imgField === "autoIllustrate") img.autoIllustrate = checked;
    else if (imgField === "useCustomKey") img.useCustomKey = checked;
    else if (imgField === "providerId") { if (value) img.providerId = value; else delete img.providerId; }
    else if (imgField === "baseUrl") { if (value.trim()) img.baseUrl = value.trim(); else delete img.baseUrl; }
    else if (imgField === "quality") { if (value.trim()) img.quality = value.trim(); else delete img.quality; }
    else if (imgField === "model") img.model = value.trim() || "dall-e-3";
    else if (imgField === "size") img.size = value;
    else if (imgField === "stylePrompt") img.stylePrompt = value;
    else if (imgField === "negativePrompt") img.negativePrompt = value;
    scheduleSave(); render();
    return true;
  }

  return false;
}
