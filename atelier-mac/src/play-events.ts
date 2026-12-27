/** 本局设置、候选项、MVU 与涂黑解封的 DOM 事件处理（由 events.ts 提前分流调用）。 */
import type { SessionPlaySettings } from "../../atelier-core/src/types.ts";
import { state, draft, root, set, scheduleSave } from "./app-state.ts";
import { activeSession } from "./app-domain.ts";
import { render, showToast } from "./app-render.ts";
import { setInspector } from "./inspector-view.ts";
import { openCharacterEditor } from "./character-editor.ts";
import { autoGrow, sendMessage } from "./streaming.ts";
import { clearSessionCandidates, generateCandidatesForSession, setCandidateTab } from "./candidate-controller.ts";
import { initSessionMvu, runMvuSettlement, saveSessionMvuJson, setSessionMvuEnabled } from "./mvu-controller.ts";
import { getTagFilter, tapRedaction, toggleTagFilter } from "./play-panels.ts";

function fillDraft(text: string): void {
  set.draft([draft.trim(), text].filter(Boolean).join("\n"));
  render();
  const input = document.querySelector<HTMLTextAreaElement>("#composer-input");
  if (input) {
    input.focus();
    input.setSelectionRange(input.value.length, input.value.length);
    autoGrow(input);
  }
}

export function handlePlayClick(action: string, target: HTMLElement): boolean {
  if (action === "redact-tap") {
    const key = target.dataset.redactKey;
    if (key) { tapRedaction(key); render(); }
    return true;
  }
  if (action === "open-play-tab") {
    const tab = target.dataset.tab === "status" ? "status" : "play";
    setInspector(true, tab);
    return true;
  }
  if (action === "open-world-editor") {
    if (state.activeCharacterId) openCharacterEditor(state.activeCharacterId, "world");
    else showToast("当前还没有可打开世界书的角色卡。");
    return true;
  }

  const isCandidateAction = action === "generate-candidates" || action === "candidate-tab" ||
    action === "candidate-close" || action === "candidate-pick" || action === "candidate-send";
  const isMvuAction = action === "mvu-enable" || action === "mvu-settle-now" || action === "mvu-toggle-auto" ||
    action === "mvu-save-json" || action === "mvu-filter-tag" || action === "mvu-clear-filter" || action === "mvu-reinit-empty";
  if (!isCandidateAction && !isMvuAction) return false;

  const session = activeSession();
  if (isCandidateAction) {
    if (action === "generate-candidates") {
      void generateCandidatesForSession(session);
    } else if (action === "candidate-tab") {
      setCandidateTab(session.id, target.dataset.tabId || "featured");
    } else if (action === "candidate-close") {
      clearSessionCandidates(session.id);
      render();
    } else if (action === "candidate-pick") {
      const text = target.dataset.candidateText?.trim();
      if (!text) return true;
      if (target.dataset.candidateMode === "send") void sendMessage(undefined, text);
      else fillDraft(text);
    } else if (action === "candidate-send") {
      const text = target.dataset.candidateText?.trim();
      if (text) void sendMessage(undefined, text);
    }
    return true;
  }

  if (action === "mvu-enable") {
    const mvu = initSessionMvu(session);
    scheduleSave();
    showToast(`已启用 MVU（${Object.keys(mvu.statData).length ? `识别到 ${Object.keys(mvu.statData).length} 组初始变量` : "已建空变量树，可编辑 JSON 补充"}）。`);
  } else if (action === "mvu-settle-now") {
    void runMvuSettlement(session, { manual: true });
  } else if (action === "mvu-toggle-auto") {
    session.play = { ...session.play, mvuAutoSettle: !(session.play?.mvuAutoSettle !== false) };
    scheduleSave();
    render();
  } else if (action === "mvu-save-json" || action === "mvu-reinit-empty") {
    const text = action === "mvu-reinit-empty"
      ? "{}"
      : (root?.querySelector<HTMLTextAreaElement>('textarea[data-role="mvu-json-input"]')?.value ?? "{}");
    const res = saveSessionMvuJson(session, text);
    if (res.ok) showToast(res.changed ? `已更新变量（变动 ${res.changed} 项），回执已记录。` : "变量内容无变化。");
    else showToast(`保存失败：${res.error}`);
  } else if (action === "mvu-filter-tag") {
    const tag = target.dataset.tag ?? "";
    if (tag) toggleTagFilter(session.id, tag);
    render();
  } else if (action === "mvu-clear-filter") {
    const current = getTagFilter(session.id);
    if (current) toggleTagFilter(session.id, current);
    render();
  }
  return true;
}

export function handlePlayChange(rawTarget: EventTarget | null): boolean {
  const el = rawTarget as (HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement) | null;
  const field = el?.dataset?.playField as (keyof SessionPlaySettings) | undefined;
  if (!el || !field) return false;
  const session = activeSession();
  const nextPlay: SessionPlaySettings = { ...(session.play ?? {}) };
  const save = () => { session.play = nextPlay; scheduleSave(); };

  if (el instanceof HTMLInputElement && el.type === "checkbox") {
    const checked = el.checked;
    if (field === "mvuEnabled") {
      setSessionMvuEnabled(session, checked);
      return true;
    }
    (nextPlay as Record<string, unknown>)[field] = checked;
    save();
    render();
    return true;
  }

  const value = el.value;
  switch (field) {
    case "foregroundModelId":
    case "backgroundModelId":
      if (value.trim()) nextPlay[field] = value.trim();
      else delete nextPlay[field];
      save();
      render();
      return true;
    case "presetMode":
      nextPlay.presetMode = value === "none" ? "none" : "inherit";
      save();
      render();
      return true;
    case "candidateCount":
      nextPlay.candidateCount = value === "many" ? "many" : value === "medium" ? "medium" : "few";
      save();
      render();
      return true;
    case "candidateAction":
      nextPlay.candidateAction = value === "send" ? "send" : "fill";
      save();
      render();
      return true;
    case "redactKind":
      nextPlay.redactKind = value === "glitch" ? "glitch" : "bar";
      save();
      render();
      return true;
    case "mvuRules":
      nextPlay.mvuRules = value.slice(0, 4000);
      // 仅落盘不整页重绘，避免输入时丢失焦点或光标跳动（change 在失焦时触发）。
      save();
      return true;
    default:
      return false;
  }
}
