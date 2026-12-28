/** 第三批/第四批右侧检查器面板与全局大图浮层：剧情工坊（罗盘/导演/骰子/记忆簿）、画廊与配图、AI 改卡与体检、TTS 配音设置。 */
import type { ChatSession, MemoryFactCategory, RouteHorizon } from "../../atelier-core/src/types.ts";
import { HORIZON_LABEL, isRouteRevealed } from "../../atelier-core/src/compass.ts";
import { currentGuideItem } from "../../atelier-core/src/director.ts";
import { MEMORY_CATEGORY_LABEL } from "../../atelier-core/src/memory-book.ts";
import { renderDiceCardHtml, DICE_OUTCOME_LABEL } from "../../atelier-core/src/dice.ts";
import {
  getDirectorSuggestions, isCompassBusy, isDirectorBusy, isMemoryBookBusy,
} from "./narrative-controllers.ts";
import {
  collectGalleryImages, getImageError, getLightbox, hasSavedImageCustomKey, isImageBusy,
} from "./image-controller.ts";
import { getTtsPlaybackStatus, hasSavedTtsCustomKey } from "./tts-controller.ts";
import {
  getPendingCardPatch, isCardPatchBusy, runCardAuditForCard,
} from "./card-lab-controller.ts";
import { state, streaming } from "./app-state.ts";
import { escapeHtml } from "./format.ts";
import { uiIcon } from "./ui.ts";
import { isNarrativeAuditBusy } from "./narrative-audit.ts";

export type StorySubView = "compass" | "director" | "dice" | "memory";
let storySubView: StorySubView = "compass";

export function setStorySubView(sub: StorySubView): void {
  storySubView = sub;
}

export function getStorySubView(): StorySubView {
  return storySubView;
}

const HORIZON_ORDER: Record<RouteHorizon, number> = { short: 0, mid: 1, long: 2 };

function providerOptions(selectedId: string | undefined, kindLabel: string): string {
  const activeProvider = state.providers.find(p => p.id === state.settings.activeProviderId) ?? state.providers[0];
  const opts = [`<option value="" ${!selectedId ? "selected" : ""}>默认平台（${escapeHtml(activeProvider?.name || kindLabel)}）</option>`];
  for (const p of state.providers) {
    opts.push(`<option value="${escapeHtml(p.id)}" ${selectedId === p.id ? "selected" : ""}>${escapeHtml(p.name)} · ${escapeHtml(p.baseUrl)}</option>`);
  }
  return opts.join("");
}

function renderCompassSub(session: ChatSession): string {
  const compass = session.compass;
  const blind = compass?.blindBox !== false;
  const busy = isCompassBusy(session.id);
  const routes = [...(compass?.routes ?? [])].sort((a, b) => (HORIZON_ORDER[a.horizon] ?? 1) - (HORIZON_ORDER[b.horizon] ?? 1));
  return `
    <section class="settings-section play-section">
      <div class="play-section-head"><h4>剧情罗盘</h4><span class="tag muted">多路线推演 · 盲盒</span></div>
      <p class="play-hint">基于近期剧情与后台模型推演近、中、远时间尺度的可能走向；试玩会新建分叉会话，原分支不受影响。</p>
      ${compass?.activeRouteId ? `<div class="p2-status-banner">🧭 已锁定主线：${escapeHtml(routes.find(r => r.id === compass.activeRouteId)?.title || "已选路线")} <button class="ghost mini" data-action="compass-lock" data-id="${escapeHtml(compass.activeRouteId)}">解除锁定</button>${compass.routeNote ? `<div class="play-hint">最近推进核对：${escapeHtml(compass.routeNote)}</div>` : ""}</div>` : ""}
      <label class="play-switch-row"><input type="checkbox" data-narrative-field="compassBlindBox" ${blind ? "checked" : ""}><span class="play-switch-text">盲盒模式（先只看气质标签与悬念提示，手动解封看完整方向）</span></label>
      <div class="p2-row">
        <input class="field" type="text" data-p2-input="compass-hint" placeholder="可选倾向：如「她想主动坦白过去」" aria-label="推演倾向" />
        <button class="primary-btn small" data-action="compass-generate" ${busy || streaming ? "disabled" : ""}>${busy ? "推演中…" : routes.length ? "重新推演" : "推演路线"}</button>
      </div>
      ${routes.length ? `
        <div class="p2-toolbar">
          <span class="play-hint">共 ${routes.length} 条${compass?.generatedAt ? ` · ${escapeHtml(compass.generatedAt.slice(5, 16).replace("T", " "))}` : ""}</span>
          <div class="p2-inline-btns">
            ${blind ? `<button class="ghost small" data-action="compass-blind-all">全部解封</button>` : ""}
            <button class="ghost small" data-action="compass-random-fork" ${streaming ? "disabled" : ""}>盲抽一条试玩</button>
          </div>
        </div>
        <div class="compass-list">
          ${routes.map(r => {
            const revealed = !blind || isRouteRevealed(compass, r.id);
            return `<div class="compass-card ${revealed ? "is-open" : "is-sealed"}" data-horizon="${r.horizon}">
              <div class="compass-card-top"><span class="compass-horizon horizon-${r.horizon}">${HORIZON_LABEL[r.horizon]}</span><span class="compass-tag">${escapeHtml(r.routeTag || (revealed ? "路线" : "未解封"))}</span></div>
              ${revealed
                ? `<div class="compass-title">${escapeHtml(r.title)}</div>
                   <p class="compass-dir">${escapeHtml(r.direction)}</p>
                   <div class="compass-tease">线索：${escapeHtml(r.tease)}</div>`
                : `<div class="compass-sealed">🔒 路线封存在盲盒中，可先看提示再决定开不开</div><div class="compass-tease">悬念：${escapeHtml(r.tease || "接下来会发生什么出乎意料的事？")}</div>`}
              <div class="p2-actions-row">
                ${!revealed ? `<button class="ghost small" data-action="compass-reveal" data-id="${escapeHtml(r.id)}">解封这条</button>` : ""}
                <button class="primary-btn small" data-action="compass-fork" data-id="${escapeHtml(r.id)}" ${streaming ? "disabled" : ""}>${blind && !revealed ? "盲选并试玩" : "分叉试玩此路线"}</button>
                <button class="ghost small ${compass?.activeRouteId === r.id ? "is-on" : ""}" data-action="compass-lock" data-id="${escapeHtml(r.id)}" title="锁定为本局主线方向，每轮注入提示词并核对正文推进">${compass?.activeRouteId === r.id ? "✓ 已锁主线（点击解锁）" : "锁定主线"}</button>
              </div>
            </div>`;
          }).join("")}
        </div>` : `<div class="p2-empty">还没有推演路线。点击「推演路线」让后台模型给出 3 组时间尺度的候选剧情。</div>`}
    </section>`;
}

const GUIDE_STATUS_LABEL: Record<string, string> = {
  pending: "排队中", active: "推进中", done: "已完成", skipped: "已跳过",
};

function renderDirectorSub(session: ChatSession): string {
  const director = session.director;
  const queue = director?.guideQueue ?? [];
  const active = currentGuideItem(director);
  const suggestions = getDirectorSuggestions(session.id);
  const busy = isDirectorBusy(session.id);
  const chat = director?.chat ?? [];
  return `
    <section class="settings-section play-section">
      <div class="play-section-head"><h4>故事导演 Guide 队列</h4><span class="tag muted">${active ? "1 条生效中" : "当前空闲"}</span></div>
      <p class="play-hint">只有排在最前的未完成 Guide 会注入下一轮提示词；每轮正文完成后按设定轮数自动推进。</p>
      <label class="play-switch-row"><input type="checkbox" data-play-field="beatAudit" ${session.play?.beatAudit !== false ? "checked" : ""}><span class="play-switch-text">正文实际推进核对（AI 判定 Guide 是否达成，未达成自动顺延）${isNarrativeAuditBusy(session.id) ? " · 核对中…" : ""}</span></label>
      <label class="play-switch-row"><input type="checkbox" data-narrative-field="directorAutoAdvance" ${director?.autoAdvance !== false ? "checked" : ""}><span class="play-switch-text">每轮正文完成后自动推进 Guide 计时</span></label>
      <div class="p2-actions-row wrap">
        <button class="ghost small" data-action="director-outline" ${busy ? "disabled" : ""}>${busy ? "导演处理中…" : "AI 拆解 5 步大纲入队"}</button>
        ${suggestions.length ? `<button class="primary-btn small" data-action="director-adopt">采纳导演建议（${suggestions.length} 条）</button>` : ""}
        ${queue.length ? `<button class="ghost small" data-action="guide-clear-done">清理已完成</button>` : ""}
      </div>
      <div class="guide-list">
        ${queue.length ? queue.map((g, idx) => `<div class="guide-item status-${g.status}" data-guide-status="${g.status}">
          <div class="guide-item-top"><span class="tag ${g.id === active?.id ? "active-tag" : ""}">#${idx + 1} ${GUIDE_STATUS_LABEL[g.status]}</span><span class="play-hint">${g.elapsed}/${g.turns} 轮</span></div>
          <textarea class="field" rows="2" data-guide-id="${escapeHtml(g.id)}" data-guide-prop="text" ${g.status === "done" ? "disabled" : ""}>${escapeHtml(g.text)}</textarea>
          <div class="guide-item-bottom">
            <label class="p2-mini-label">持续 <input type="number" class="field tiny" min="1" max="20" data-guide-id="${escapeHtml(g.id)}" data-guide-prop="turns" value="${g.turns}" /> 轮</label>
            <div class="p2-inline-btns">
              <button class="ghost mini" data-action="guide-act" data-sub="up" data-id="${escapeHtml(g.id)}" ${idx === 0 ? "disabled" : ""} title="上移">↑</button>
              <button class="ghost mini" data-action="guide-act" data-sub="down" data-id="${escapeHtml(g.id)}" ${idx === queue.length - 1 ? "disabled" : ""} title="下移">↓</button>
              ${g.status === "pending" || g.status === "active" ? `<button class="ghost mini" data-action="guide-act" data-sub="done" data-id="${escapeHtml(g.id)}" title="立即完成">✓</button><button class="ghost mini" data-action="guide-act" data-sub="skip" data-id="${escapeHtml(g.id)}" title="跳过">跳过</button>` : ""}
              <button class="ghost mini danger-text" data-action="guide-act" data-sub="delete" data-id="${escapeHtml(g.id)}" title="删除">✕</button>
            </div>
          </div>
        </div>`).join("") : `<div class="p2-empty">Guide 队列为空，剧情完全自由发挥。手动添加一条或在下方让导演脑暴。</div>`}
      </div>
      <div class="p2-subblock">
        <div class="p2-mini-title">手动添加 Guide</div>
        <textarea class="field" rows="2" data-p2-input="guide-new-text" placeholder="例：前 2 轮她欲言又止，第 3 轮主动说出旧怀表的线索…"></textarea>
        <div class="p2-row">
          <label class="p2-mini-label">持续 <input type="number" class="field tiny" min="1" max="20" value="1" data-p2-input="guide-new-turns" /> 轮</label>
          <button class="primary-btn small" data-action="guide-add">加入队列</button>
        </div>
      </div>
    </section>
    <section class="settings-section play-section">
      <div class="play-section-head"><h4>导演脑暴对话</h4><span class="tag muted">后台模型</span></div>
      <div class="director-chat-log" aria-label="导演对话记录">
        ${chat.length ? chat.map(c => `<div class="director-bubble ${c.role}"><div class="director-bubble-role">${c.role === "user" ? "你" : "故事导演"}</div><div class="director-bubble-body">${escapeHtml(c.content)}</div></div>`).join("") : `<div class="p2-empty small">和导演聊聊接下来的剧情走向、伏笔或冲突。导演回复里的 &lt;guide_plan&gt; 会自动变成「采纳建议」。</div>`}
      </div>
      <textarea class="field" rows="2" data-p2-input="director-chat-input" placeholder="例：我想让节奏慢一点，突出她口是心非的试探，但别让关系倒退" ${busy ? "disabled" : ""}></textarea>
      <div class="p2-actions-row end"><button class="primary-btn small" data-action="director-send" ${busy ? "disabled" : ""}>${busy ? "思考中…" : "发给导演"}</button></div>
    </section>`;
}

function renderDiceSub(session: ChatSession): string {
  const recentDice = session.messages.filter(m => m.dice).slice(-6).reverse();
  return `
    <section class="settings-section play-section">
      <div class="play-section-head"><h4>AI 检定骰子</h4><span class="tag muted">确定性引擎</span></div>
      <p class="play-hint">所有随机在本地确定性计算（支持 NdM、kh/kl 保留高低骰、四则运算括号），结果写入消息卡并让模型严格围绕结果叙事。</p>
      <div class="dice-presets">
        <button class="ghost small" data-action="dice-preset" data-formula="1d20" data-label="命运骰">1d20 命运</button>
        <button class="ghost small" data-action="dice-preset" data-formula="2d6+3" data-label="2D6 检定">2d6+3</button>
        <button class="ghost small" data-action="dice-preset" data-formula="4d6kh3" data-label="四骰取高">4d6kh3 取高</button>
        <button class="ghost small" data-action="dice-preset" data-formula="2d20kl1" data-label="劣势骰">2d20kl1</button>
      </div>
      <div class="p2-form-grid">
        <label class="p2-field-label">名称<input class="field" type="text" data-p2-input="dice-label" placeholder="如：潜行检定 / 魅力说服" /></label>
        <label class="p2-field-label">公式<input class="field" type="text" data-p2-input="dice-formula" placeholder="如 1d20+5、2d6kh2+3（留空走属性检定）" /></label>
        <label class="p2-field-label">属性名（可读酒馆状态）<input class="field" type="text" data-p2-input="dice-attr" placeholder="如 力量 / STR（自动取 statData）" /></label>
        <label class="p2-field-label">手动属性值（可选）<input class="field" type="number" data-p2-input="dice-attr-val" placeholder="如 16（填了就优先用它）" /></label>
        <label class="p2-field-label">难度 DC（可选）<input class="field" type="number" data-p2-input="dice-dc" placeholder="如 15" /></label>
        <label class="p2-field-label">额外加值（可选）<input class="field" type="number" data-p2-input="dice-bonus" placeholder="默认 +0" /></label>
        <label class="p2-field-label">优劣势（属性检定）<select class="field" data-p2-input="dice-adv"><option value="normal">普通</option><option value="adv">优势（掷 2 取高）</option><option value="dis">劣势（掷 2 取低）</option></select></label>
      </div>
      <div class="p2-actions-row wrap">
        <button class="ghost small" data-action="dice-roll" ${streaming ? "disabled" : ""}>只掷骰记入消息</button>
        <button class="primary-btn small" data-action="dice-roll-send" ${streaming ? "disabled" : ""}>掷骰并让角色回应</button>
      </div>
      ${recentDice.length ? `<div class="p2-subblock"><div class="p2-mini-title">最近检定</div><div class="dice-recent-list">${recentDice.map(m => m.dice ? `<button class="dice-recent-chip outcome-${m.dice.outcome || "none"}" data-action="dice-reroll" data-formula="${escapeHtml(m.dice.formula)}" data-label="${escapeHtml(m.dice.label)}" title="重掷同公式">${escapeHtml(m.dice.label)} · ${m.dice.total} · ${DICE_OUTCOME_LABEL[m.dice.outcome ?? "success"] ?? m.dice.outcome} ↻</button>` : "").join("")}</div></div>` : ""}
    </section>`;
}

const MEM_CATEGORIES = Object.keys(MEMORY_CATEGORY_LABEL) as MemoryFactCategory[];

function renderMemorySub(session: ChatSession): string {
  const list = session.memoryBook ?? [];
  const busy = isMemoryBookBusy(session.id);
  const pinnedCount = list.filter(e => e.pinned).length;
  const sorted = [...list].reverse().slice(0, 100);
  return `
    <section class="settings-section play-section">
      <div class="play-section-head"><h4>事实记忆簿</h4><span class="tag muted">${list.length} 条 · 固定 ${pinnedCount}</span></div>
      <p class="play-hint">固定的条目每轮必进提示词；其余按当前话题关键词相关度召回（<code>&lt;memory_book&gt;</code> 块），不污染原有摘要记忆页。</p>
      <label class="play-switch-row"><input type="checkbox" data-narrative-field="memoryBookAuto" ${session.memoryBookAuto === true ? "checked" : ""}><span class="play-switch-text">每轮回复后自动用后台模型提取新事实（自动去重）</span></label>
      <div class="p2-actions-row wrap">
        <button class="primary-btn small" data-action="memory-extract" ${busy ? "disabled" : ""}>${busy ? "正在提取…" : "AI 提取最近剧情事实"}</button>
      </div>
      <div class="p2-subblock">
        <div class="p2-row">
          <input class="field" type="text" data-p2-input="memory-new" placeholder="手动记一条事实，如「她欠玩家一枚银币」" />
          <select class="field compact-select" data-p2-input="memory-cat">${MEM_CATEGORIES.map(c => `<option value="${c}">${MEMORY_CATEGORY_LABEL[c]}</option>`).join("")}</select>
          <button class="primary-btn small" data-action="memory-add">记下</button>
        </div>
      </div>
      <div class="memory-book-list">
        ${sorted.length ? sorted.map(e => `<div class="memory-book-item ${e.pinned ? "is-pinned" : ""} ${!e.enabled ? "is-disabled" : ""}">
          <div class="memory-book-top">
            <select class="field tiny" data-mem-id="${escapeHtml(e.id)}" data-mem-field="category">${MEM_CATEGORIES.map(c => `<option value="${c}" ${e.category === c ? "selected" : ""}>${MEMORY_CATEGORY_LABEL[c]}</option>`).join("")}</select>
            <div class="p2-inline-btns">
              <label class="p2-mini-label"><input type="checkbox" data-mem-id="${escapeHtml(e.id)}" data-mem-field="enabled" ${e.enabled ? "checked" : ""}> 启用</label>
              <button class="ghost mini ${e.pinned ? "is-on" : ""}" data-action="memory-pin" data-id="${escapeHtml(e.id)}" title="固定后每轮必召回">${e.pinned ? "★ 已固定" : "☆ 固定"}</button>
              <button class="ghost mini danger-text" data-action="memory-del" data-id="${escapeHtml(e.id)}" title="删除">✕</button>
            </div>
          </div>
          <textarea class="field" rows="2" data-mem-id="${escapeHtml(e.id)}" data-mem-field="content">${escapeHtml(e.content)}</textarea>
        </div>`).join("") : `<div class="p2-empty">记忆簿还是空的。可以手动添加，或点上方按钮让后台模型从最近剧情里提炼事实。</div>`}
        ${list.length > 100 ? `<p class="play-hint">仅显示最新 100 条（共 ${list.length} 条），召回逻辑仍覆盖全部启用条目。</p>` : ""}
      </div>
    </section>`;
}

export function renderStoryWorkshopPanel(session: ChatSession): string {
  const tabs: Array<[StorySubView, string]> = [["compass", "剧情罗盘"], ["director", "故事导演"], ["dice", "AI 检定"], ["memory", "记忆簿"]];
  return `<div class="play-settings p2-story-panel">
    <nav class="p2-subnav" aria-label="剧情工坊子功能">
      ${tabs.map(([id, label]) => `<button class="p2-subnav-btn ${storySubView === id ? "selected" : ""}" data-action="story-sub" data-sub="${id}" aria-pressed="${storySubView === id}">${label}</button>`).join("")}
    </nav>
    ${storySubView === "compass" ? renderCompassSub(session) : storySubView === "director" ? renderDirectorSub(session) : storySubView === "dice" ? renderDiceSub(session) : renderMemorySub(session)}
  </div>`;
}

export function renderTtsSettingsSection(session: ChatSession): string {
  const tts = session.tts;
  const enabled = Boolean(tts?.enabled);
  const autoRead = Boolean(tts?.autoRead);
  const playback = getTtsPlaybackStatus();
  const card = state.characters.find(c => c.id === session.characterId) ?? state.characters[0];
  const cardVoice = card ? (tts?.characterVoices?.[card.name] ?? "") : "";
  const presets = ["alloy", "ash", "ballad", "coral", "echo", "fable", "onyx", "nova", "sage", "shimmer"];
  return `<div class="play-settings">
    <section class="settings-section play-section" id="tts-settings-section">
      <div class="play-section-head"><h4>角色配音（API TTS）</h4><span class="tag muted">/audio/speech</span></div>
      <p class="play-hint">通过 OpenAI 兼容 <code>/audio/speech</code> 接口生成音频，在 Rust 侧请求绕开跨域限制；音频只缓存在内存，不写入聊天记录。</p>
      <label class="play-switch-row"><input type="checkbox" data-tts-field="enabled" ${enabled ? "checked" : ""}><span class="play-switch-text">启用角色配音（自动朗读开关与角色音色生效）</span></label>
      <label class="play-switch-row"><input type="checkbox" data-tts-field="autoRead" ${autoRead ? "checked" : ""}><span class="play-switch-text">每轮回复完成后自动朗读最新正文（自动剥离备选行动与代码块）</span></label>
      <label class="p2-field-label">配音平台<select class="field" data-tts-field="providerId">${providerOptions(tts?.providerId, "语音合成")}</select></label>
      <label class="p2-field-label">接口地址覆盖<input class="field" type="text" data-tts-field="baseUrl" value="${escapeHtml(tts?.baseUrl || "")}" placeholder="留空用平台 Base URL；可填到 /v1 或完整 /v1/audio/speech" /></label>
      <label class="p2-field-label">TTS 模型<input class="field" type="text" data-tts-field="model" value="${escapeHtml(tts?.model || "tts-1")}" placeholder="tts-1 / gpt-4o-mini-tts" /></label>
      <label class="p2-field-label">默认音色 Voice<input class="field" type="text" data-tts-field="voice" value="${escapeHtml(tts?.voice || "alloy")}" placeholder="alloy / nova / shimmer… 也可填平台自定义音色 ID" /></label>
      <div class="p2-voice-chips">${presets.map(v => `<button class="ghost mini ${(tts?.voice || "alloy") === v ? "is-on" : ""}" data-action="tts-voice-preset" data-voice="${v}">${v}</button>`).join("")}</div>
      <label class="p2-field-label">${card ? `「${escapeHtml(card.name)}」专属音色（留空用默认）` : "角色专属音色"}<input class="field" type="text" data-tts-char-voice="${escapeHtml(card?.name || "")}" value="${escapeHtml(cardVoice)}" placeholder="按说话人名自动路由不同角色音色" /></label>
      <div class="p2-form-grid two">
        <label class="p2-field-label">语速（0.5–2.0）<input class="field" type="number" step="0.1" min="0.5" max="2" data-tts-field="speed" value="${tts?.speed ?? 1}" /></label>
        <label class="p2-field-label">音频格式<select class="field" data-tts-field="responseFormat">${["mp3", "opus", "wav", "flac", "aac"].map(f => `<option value="${f}" ${(tts?.responseFormat || "mp3") === f ? "selected" : ""}>${f}</option>`).join("")}</select></label>
      </div>
      <label class="play-switch-row"><input type="checkbox" data-tts-field="useCustomKey" ${tts?.useCustomKey ? "checked" : ""}><span class="play-switch-text">使用独立 API Key（存系统钥匙串，不复用聊天平台密钥）</span></label>
      ${tts?.useCustomKey ? `<div class="p2-row">
        <input class="field" type="password" data-p2-input="tts-key" placeholder="${hasSavedTtsCustomKey() ? "已保存独立 Key（输入新值可覆盖）" : "输入 TTS 独立 API Key"}" autocomplete="off" />
        <button class="ghost small" data-action="tts-save-key">保存到钥匙串</button>
      </div>` : ""}
      <div class="p2-row">
        <input class="field" type="text" data-p2-input="tts-sample" placeholder="试听文本（留空读一段默认示例）" />
        <button class="ghost small" data-action="tts-preview">试听</button>
      </div>
      ${playback.status !== "idle" ? `<div class="p2-status-banner is-busy">正在处理：${escapeHtml(playback.label)}… <button class="ghost mini" data-action="tts-stop">停止</button></div>` : `<button class="ghost small" data-action="tts-stop">停止当前朗读</button>`}
      ${playback.error ? `<div class="p2-error-banner">上次配音提示：${escapeHtml(playback.error)}</div>` : ""}
    </section>
  </div>`;
}

export function renderGalleryPanel(session: ChatSession): string {
  const img = session.imageGen;

  const busy = isImageBusy(session.id);
  const err = getImageError(session.id);
  return `<div class="play-settings">
    <section class="settings-section play-section">
      <div class="play-section-head"><h4>AI 配图与画廊</h4><span class="tag muted">/images/generations</span></div>
      <p class="play-hint">走 OpenAI 兼容 <code>/images/generations</code>（Rust 侧请求，兼容返回 b64_json 或 url）。图片作为独立展示消息插入并排除出模型上下文，画廊直接聚合当前分支配图。</p>
      <label class="p2-field-label">生图平台<select class="field" data-img-field="providerId">${providerOptions(img?.providerId, "AI 生图")}</select></label>
      <label class="p2-field-label">接口地址覆盖<input class="field" type="text" data-img-field="baseUrl" value="${escapeHtml(img?.baseUrl || "")}" placeholder="留空用平台 Base URL；可填 /v1 或完整 /images/generations" /></label>
      <div class="p2-form-grid two">
        <label class="p2-field-label">生图模型<input class="field" type="text" data-img-field="model" value="${escapeHtml(img?.model || "dall-e-3")}" placeholder="dall-e-3 / GPT-Image-2.6 / gpt-image-1" /></label>
        <label class="p2-field-label">尺寸<select class="field" data-img-field="size">${["1024x1024", "1024x1792", "1792x1024", "1024x768", "768x1024", "auto"].map(s => `<option value="${s}" ${(img?.size || "1024x1024") === s ? "selected" : ""}>${s}</option>`).join("")}</select></label>
      </div>
      <label class="p2-field-label">质量参数（可选）<input class="field" type="text" data-img-field="quality" value="${escapeHtml(img?.quality || "")}" placeholder="留空默认；可填 standard / hd / low / medium / high" /></label>
      <label class="p2-field-label">全局画风提示词<textarea class="field" rows="2" data-img-field="stylePrompt" placeholder="例：日系视觉小说 CG 风格，柔和光影，细腻赛璐璐上色，半身特写">${escapeHtml(img?.stylePrompt || "")}</textarea></label>
      <label class="p2-field-label">规避元素（负面提示词）<input class="field" type="text" data-img-field="negativePrompt" value="${escapeHtml(img?.negativePrompt || "")}" placeholder="自动附加为 Avoid: ...，如：模糊，多余手指，文字水印" /></label>
      <label class="play-switch-row"><input type="checkbox" data-img-field="useCustomKey" ${img?.useCustomKey ? "checked" : ""}><span class="play-switch-text">使用独立生图 API Key（存系统钥匙串）</span></label>
      ${img?.useCustomKey ? `<div class="p2-row">
        <input class="field" type="password" data-p2-input="img-key" placeholder="${hasSavedImageCustomKey() ? "已保存独立 Key（输入新值可覆盖）" : "输入生图独立 API Key"}" autocomplete="off" />
        <button class="ghost small" data-action="img-save-key">保存到钥匙串</button>
      </div>` : ""}
      <div class="p2-subblock">
        <div class="p2-mini-title">手动构思 / 生成配图</div>
        <textarea class="field" rows="2" data-p2-input="gallery-prompt" placeholder="描述画面（留空则由后台模型根据最新剧情自动写画面提示词）"></textarea>
        <div class="p2-actions-row wrap">
          <button class="primary-btn small" data-action="gallery-generate" ${busy ? "disabled" : ""}>${busy ? "正在生成配图…" : "生成配图"}</button>
          <label class="p2-mini-label"><input type="checkbox" data-img-field="autoIllustrate" ${img?.autoIllustrate ? "checked" : ""}> 每轮回复自动配图</label>
        </div>
        <p class="play-hint">聊天气泡的「配图」按钮随时可点；开启上方「每轮回复自动配图」后每轮结束会额外调用生图 API（注意额度消耗）。</p>
      </div>
      ${err ? `<div class="p2-error-banner">配图错误：${escapeHtml(err)}</div>` : ""}
    </section>
    ${renderGalleryGrid(session)}
  </div>`;
}

export function renderGalleryGrid(session: ChatSession): string {
  const items = collectGalleryImages(session);
  const busy = isImageBusy(session.id);
  return `    <section class="settings-section play-section">
      <div class="play-section-head"><h4>当前分支画廊</h4><span class="tag muted">${items.length} 张</span></div>
      ${items.length ? `<div class="gallery-grid">${items.map((it, idx) => `<div class="gallery-card">
        <button class="gallery-thumb-btn" data-action="gallery-open-image" data-id="${escapeHtml(it.messageId)}" data-index="${it.imageIndex}" title="查看大图与提示词">
          <img src="${escapeHtml(it.url)}" alt="${escapeHtml(it.caption)}" loading="lazy" />
        </button>
        <div class="gallery-card-body">
          <div class="gallery-caption" title="${escapeHtml(it.prompt)}">${escapeHtml(it.caption)}</div>
          <div class="gallery-meta">${escapeHtml(it.model || "")}${it.size ? ` · ${escapeHtml(it.size)}` : ""}</div>
          <div class="p2-inline-btns">
            <button class="ghost mini" data-action="gallery-open-image" data-id="${escapeHtml(it.messageId)}" data-index="${it.imageIndex}">大图</button>
            <button class="ghost mini" data-action="gallery-replace-image" data-id="${escapeHtml(it.messageId)}" data-index="${it.imageIndex}" ${busy ? "disabled" : ""}>原提示词重绘</button>
          </div>
        </div>
      </div>`).join("")}</div>` : `<div class="p2-empty">当前分支还没有配图。在正文下方点「配图」，或打开配图设置生成第一张。</div>`}
    </section>`;
}

export function renderCardLabPanel(): string {
  const card = state.characters.find(c => c.id === state.activeCharacterId) ?? state.characters[0];
  if (!card) return `<div class="play-settings"><div class="p2-empty">还没有角色卡。</div></div>`;
  const report = runCardAuditForCard(card);
  const scoreTone = report.score >= 85 ? "ok" : report.score >= 65 ? "warn" : "bad";
  const busy = isCardPatchBusy(card.id);
  const pending = getPendingCardPatch(card.id);
  return `<div class="play-settings">
    <section class="settings-section play-section">
      <div class="play-section-head"><h4>角色卡体检报告</h4><span class="tag audit-score-${scoreTone}">${report.score} 分</span></div>
      <p class="play-hint">本地规则即时检查「${escapeHtml(card.name)}」的提示词结构、世界书触发键、宏闭合与互斥指令。</p>
      <div class="p2-stat-row">
        <span class="tag muted">正文约 ${report.stats.totalChars} 字</span>
        <span class="tag muted">内嵌世界书 ${report.stats.worldEntries} 条</span>
        <span class="tag muted">备选开场 ${report.stats.greetings} 个</span>
      </div>
      ${report.issues.length ? `<div class="audit-list">
        ${report.issues.map(i => `<div class="audit-item severity-${i.severity}">
          <div class="audit-item-head"><span class="audit-sev">${i.severity === "error" ? "严重" : i.severity === "warn" ? "建议修复" : "提示"}</span><strong>${escapeHtml(i.title)}</strong></div>
          <p>${escapeHtml(i.detail)}</p>
          ${i.path ? `<code class="audit-path">${escapeHtml(i.path)}</code>` : ""}
        </div>`).join("")}
      </div>` : `<div class="p2-status-banner">未发现结构性问题，卡片状态健康。</div>`}
      <div class="p2-actions-row wrap">
        ${report.issues.length ? `<button class="primary-btn small" data-action="cardlab-fix-audit" ${busy ? "disabled" : ""}>${busy ? "生成修复中…" : "AI 生成体检修复方案"}</button>` : ""}
        <button class="ghost small" data-action="edit-current-character">打开角色编辑器 / 版本回滚</button>
      </div>
    </section>
    <section class="settings-section play-section">
      <div class="play-section-head"><h4>AI 改卡工作台</h4><span class="tag muted">局部 JSON Patch</span></div>
      <p class="play-hint">后台模型只返回受限字段的局部修改（不改 id、脚本正则、头像等），生成预览后由你确认写入；写入前后都会留存版本快照。</p>
      <textarea class="field" rows="3" data-p2-input="cardlab-instruction" placeholder="想怎么改这张卡？例：把说话风格改得更克制、少用比喻；补充 2 条关于童年旧事的开场白；强化对用户行动的边界尊重…"></textarea>
      <div class="p2-actions-row wrap">
        <button class="primary-btn small" data-action="cardlab-generate" ${busy ? "disabled" : ""}>${busy ? "AI 正在拟修改方案…" : "生成局部修改预览"}</button>
        <button class="ghost small" data-action="cardlab-polish" ${busy ? "disabled" : ""}>文风润色（不改设定）</button>
      </div>
      ${pending ? `<div class="patch-preview-box">
        <div class="patch-preview-head"><strong>待确认修改：${escapeHtml(pending.summary || "局部调整")}</strong><span class="tag muted">${pending.preview.length} 处</span></div>
        <div class="patch-preview-list">
          ${pending.preview.map(p => `<div class="patch-preview-item">
            <div class="patch-path"><span class="tag muted">${p.op === "add" ? "新增" : p.op === "remove" ? "删除" : "替换"}</span> <code>${escapeHtml(p.path)}</code></div>
            <div class="patch-before">原：<span>${escapeHtml(p.beforePreview)}</span></div>
            ${p.op !== "remove" ? `<div class="patch-after">新：<span>${escapeHtml(p.afterPreview)}</span></div>` : ""}
          </div>`).join("")}
        </div>
        <div class="p2-actions-row end wrap">
          <button class="ghost small" data-action="cardlab-discard">放弃预览</button>
          <button class="primary-btn small" data-action="cardlab-apply">确认写入角色卡（自动存快照）</button>
        </div>
      </div>` : ""}
      <div class="p2-subblock">
        <div class="p2-mini-title">免 AI 快捷追加字段</div>
        <div class="p2-row">
          <select class="field" data-p2-input="quick-field">
            <option value="description">外貌与简介</option>
            <option value="personality">性格</option>
            <option value="scenario">场景</option>
            <option value="exampleDialogues">对话示例块</option>
            <option value="alternateGreetings">备选开场白</option>
          </select>
          <button class="primary-btn small" data-action="cardlab-quick-append">追加到卡片</button>
        </div>
        <textarea class="field" rows="2" data-p2-input="quick-text" placeholder="输入要追加的内容（立即生效并存版本快照）"></textarea>
      </div>
    </section>
  </div>`;
}

export function renderGlobalLightbox(): string {
  let html = "";
  for (const session of Object.values(state.sessions ?? {})) {
    const box = getLightbox(session.id);
    if (!box) continue;
    const msg = session.messages.find(m => m.id === box.messageId);
    const url = msg?.images?.[box.imageIndex];
    if (!msg || !url) continue;
    const meta = msg.imageMeta;
    html = `<div class="p2-lightbox" data-action="gallery-close-lightbox" role="dialog" aria-modal="true" aria-label="配图大图预览">
      <div class="p2-lightbox-dialog" data-action="gallery-lightbox-inner">
        <div class="p2-lightbox-head">
          <strong>${escapeHtml(meta?.caption || "剧情配图")}</strong>
          <div class="p2-inline-btns">
            <a class="ghost small link-btn" href="${escapeHtml(url)}" download="atelier-image-${escapeHtml(msg.id.slice(-6))}.png">下载图片</a>
            <button class="ghost small" data-action="gallery-close-lightbox" aria-label="关闭大图">关闭 ✕</button>
          </div>
        </div>
        <div class="p2-lightbox-stage"><img src="${escapeHtml(url)}" alt="${escapeHtml(meta?.caption || "剧情配图")}" /></div>
        ${meta?.prompt ? `<details class="p2-lightbox-prompt"><summary>查看画面提示词${meta.model ? ` · ${escapeHtml(meta.model)}` : ""}${meta.size ? ` · ${escapeHtml(meta.size)}` : ""}</summary><p>${escapeHtml(meta.prompt)}</p>${meta.negativePrompt ? `<p>规避：${escapeHtml(meta.negativePrompt)}</p>` : ""}</details>` : ""}
      </div>
    </div>`;
  }
  return html;
}

export { renderDiceCardHtml };
