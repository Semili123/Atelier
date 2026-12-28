import { matchCandidateRoute } from "../../atelier-core/src/candidates.ts";
/** 第一批与第二批功能的视图：候选停靠栏、本局设置、酒馆状态卡、涂黑按钮渲染。 */
import type { ChatSession } from "../../atelier-core/src/types.ts";
import { candidateItemsForTab, candidateTabs } from "../../atelier-core/src/candidates.ts";
import { buildMvuStatusViewModel, type MvuRow } from "../../atelier-core/src/mvu.ts";
import { redactionPlaceholder, toPlaceholderText, tokenizeRedactions, type RedactToken } from "../../atelier-core/src/redaction.ts";
import { uiIcon } from "./ui.ts";
import { fmtStart, escapeHtml } from "./format.ts";
import { streaming, state } from "./app-state.ts";
import { getCandidateDock } from "./candidate-controller.ts";
import { isMvuBusy } from "./mvu-controller.ts";

const redactionClickCounts = new Map<string, number>();
const tagFilterBySession = new Map<string, string>();

export function getTagFilter(sessionId: string): string {
  return tagFilterBySession.get(sessionId) ?? "";
}

export function toggleTagFilter(sessionId: string, tag: string): void {
  tagFilterBySession.set(sessionId, getTagFilter(sessionId) === tag ? "" : tag);
}

export function tapRedaction(key: string): void {
  const current = redactionClickCounts.get(key) ?? 0;
  redactionClickCounts.set(key, current >= 3 ? 0 : current + 1);
}

function glitchMask(text: string, seedText: string): string {
  const glyphs = ["▓", "▒", "░", "Ξ", "¤", "§", "¤", "?", "∆", "0", "1"];
  let seed = 0;
  for (let i = 0; i < seedText.length; i++) seed = (seed * 31 + seedText.charCodeAt(i)) >>> 0;
  const len = Math.max(1, Math.min(12, Array.from(text).length));
  let out = "";
  for (let i = 0; i < len; i++) {
    seed = (seed * 1664525 + 1013904223) >>> 0;
    out += glyphs[seed % glyphs.length];
  }
  return out;
}

/**
 * 若文本不含涂黑标记则返回 null（走原有渲染路径）；否则用私有区占位符先渲染 Markdown/对话着色，
 * 最后替换成自包含转义的安全 <button>。原文与提示词完全不变。
 */
export function renderRedactionAwareHtml(
  shown: string,
  renderPlain: (textWithPlaceholders: string) => string,
  msgKey: string,
  defaultKind: "bar" | "glitch" = "bar",
): string | null {
  if (!/<redact|\[redact\]|\[\[(?:涂黑|redact)/i.test(shown)) return null;
  const tokens: RedactToken[] = tokenizeRedactions(shown, defaultKind);
  const covers = tokens.filter((t): t is Extract<RedactToken, { type: "redact" }> => t.type === "redact");
  if (!covers.length) return tokens.map(t => t.text).length ? renderPlain(tokens.map(t => t.text).join("")) : null;
  let html = renderPlain(toPlaceholderText(tokens));
  covers.forEach((token, idx) => {
    const key = `${msgKey}:${token.id}`;
    const count = redactionClickCounts.get(key) ?? 0;
    const revealed = count >= 3;
    const inner = token.kind === "glitch" && !revealed
      ? escapeHtml(glitchMask(token.text, key))
      : escapeHtml(token.text);
    const cls = `redact-cover ${token.kind}${revealed ? " revealed" : ""}${count > 0 && !revealed ? ` peek-${count}` : ""}`;
    const title = revealed ? "已揭开 · 点击重新盖上" : `点击揭开涂黑内容（还需 ${3 - count} 次）`;
    const button = `<button type="button" class="${cls}" data-action="redact-tap" data-redact-key="${escapeHtml(key)}" title="${title}" aria-label="${title}">${inner}</button>`;
    html = html.split(redactionPlaceholder(idx)).join(button);
  });
  return html;
}

export function renderCandidateDock(session: ChatSession): string {
  const busy = streaming?.sessionId === session.id;
  const dock = getCandidateDock(session.id);
  const loading = dock?.status === "loading";
  const clickMode = session.play?.candidateAction === "send" ? "send" : "fill";

  const toolbar = `<div class="candidate-launchbar">
    <div class="candidate-launch-left">
      <button type="button" class="candidate-gen-btn" data-action="generate-candidates" ${busy || loading ? "disabled" : ""} title="用后台模型独立生成多方向行动候选，不修改正文">
        ${uiIcon("prompts")} ${loading ? "正在生成候选…" : "生成候选项"}
      </button>
      <button type="button" class="candidate-sub-btn" data-action="regenerate" ${busy ? "disabled" : ""}>${uiIcon("sync")} 重新生成正文</button>
    </div>
    <details class="reader-menu"><summary class="candidate-sub-btn">更多 ﹀</summary>
      <div><button data-action="open-play-tab" data-tab="play">本局设置</button>
      <button data-action="settings-tab" data-tab="story">剧情工坊</button>
      <button data-action="settings-tab" data-tab="gallery">配图设置</button>
      <button data-action="open-settings">全局设置</button></div>
    </details>
  </div>`;

  if (!dock || (dock.status === "idle" && !dock.data)) return `<div class="candidate-dock">${toolbar}</div>`;

  const errorBanner = dock.status === "error"
    ? `<div class="candidate-error" role="alert">
        <div class="candidate-error-main"><span aria-hidden="true">⚠</span><span>这次没能生成选项，可以再点「生成候选项」</span></div>
        <button class="tool" data-action="candidate-close" title="关闭错误">${uiIcon("close")}</button>
        <details class="candidate-error-detail"><summary>查看错误详情</summary><p>${escapeHtml(dock.error || "未知错误")}</p></details>
      </div>`
    : "";

  let panel = "";
  if (dock.data) {
    const tabs = candidateTabs(dock.data);
    const activeTab = tabs.some(t => t.id === dock.activeTab) ? dock.activeTab : "featured";
    const items = candidateItemsForTab(dock.data, activeTab).slice(0, 5);
    panel = `<section class="candidate-panel" aria-label="剧情候选项">
      <div class="candidate-tabs-row">
        <div class="candidate-tabs" role="tablist">
          ${tabs.map(t => `<button type="button" role="tab" aria-selected="${t.id === activeTab}" class="candidate-tab ${t.id === activeTab ? "selected" : ""}" data-action="candidate-tab" data-tab-id="${escapeHtml(t.id)}">${escapeHtml(t.label)}</button>`).join("")}
        </div>
        <button type="button" class="candidate-close" data-action="candidate-close" title="收起候选面板" aria-label="收起候选面板">×</button>
      </div>
      <div class="candidate-items">
        ${items.map(item => { const routeTag = dock.data ? matchCandidateRoute(dock.data, item) : undefined; return `<div class="candidate-item">
          <button type="button" class="candidate-text" data-action="candidate-pick" data-candidate-mode="${clickMode}" data-candidate-text="${escapeHtml(item)}" title="${clickMode === "send" ? "点击直接发送" : "点击填入输入框"}">${routeTag ? `<span class="route-badge" title="绑定剧情罗盘路线">🧭 ${escapeHtml(routeTag.label)}</span>` : ""}${escapeHtml(item)}</button>
          <button type="button" class="candidate-send-btn" data-action="candidate-send" data-candidate-text="${escapeHtml(item)}" title="直接作为你的下一步行动发送" aria-label="直接发送该行动">↵</button>
        </div>`; }).join("") || `<p class="candidate-empty">该分类暂无候选，切到「精选」看看。</p>`}
      </div>
      <div class="candidate-foot">点击${clickMode === "send" ? "直接发送行动" : "填入输入框"} · 点右侧 ↵ 直接发送${loading ? " · 正在更新…" : ""}</div>
    </section>`;
  }

  return `<div class="candidate-dock">${errorBanner}${panel}${toolbar}</div>`;
}

export function modelOptions(selectedToken: string | undefined, noneLabel: string): string {
  const allModels: string[] = [];
  for (const p of state.providers) {
    for (const m of p.models) allModels.push(`${p.id}::${m}`);
  }
  if (selectedToken && selectedToken.includes("::") && !allModels.includes(selectedToken)) allModels.push(selectedToken);
  const isSelected = (pId: string, m: string, val: string) =>
    selectedToken === val || selectedToken === m;
  const options = [`<option value="" ${selectedToken ? "" : "selected"}>${escapeHtml(noneLabel)}</option>`];
  for (const p of state.providers) {
    const models = [...p.models];
    if (selectedToken?.startsWith(`${p.id}::`)) {
      const m = selectedToken.slice(p.id.length + 2);
      if (m && !models.includes(m)) models.push(m);
    }
    for (const m of models) {
      const val = `${p.id}::${m}`;
      const sel = isSelected(p.id, m, val);
      options.push(`<option value="${escapeHtml(val)}" ${sel ? "selected" : ""}>${escapeHtml(m)}${state.providers.length > 1 ? ` · ${escapeHtml(p.name)}` : ""}</option>`);
    }
  }
  return options.join("");
}

function switchRow(field: string, title: string, desc: string, checked: boolean): string {
  return `<label class="play-switch-row">
    <span class="play-switch-text"><strong>${escapeHtml(title)}</strong><small>${escapeHtml(desc)}</small></span>
    <input type="checkbox" data-play-field="${escapeHtml(field)}" ${checked ? "checked" : ""} />
  </label>`;
}

export function renderPlaySettingsPanel(session: ChatSession): string {
  const play = session.play ?? {};
  const globalModel = state.settings.activeModel || "未设置";
  const presetLabel = state.presets.find(p => p.id === session.presetId)?.name ?? "当前绑定预设";
  return `<div class="play-settings">
    <section class="settings-section play-section">
      <div class="play-section-head"><h4>预设</h4><span class="tag muted">本局覆盖</span></div>
      <label class="field">酒馆预设
        <select data-play-field="presetMode">
          <option value="inherit" ${play.presetMode !== "none" ? "selected" : ""}>使用当前预设（${escapeHtml(presetLabel)}）</option>
          <option value="none" ${play.presetMode === "none" ? "selected" : ""}>不使用酒馆预设（纯叙事规则 + 世界书）</option>
        </select>
      </label>
      <p class="play-hint">选择「不使用酒馆预设」时，保留角色卡正文与绑定世界书，但不应用 SillyTavern 的 prompt_order 条目与越狱提示。</p>
    </section>

    <section class="settings-section play-section">
      <div class="play-section-head"><h4>候选项</h4></div>
      <label class="field">候选项数量
        <select data-play-field="candidateCount">
          <option value="few" ${(play.candidateCount ?? "few") === "few" ? "selected" : ""}>少量候选（2 位演员 + 精选 3 项）</option>
          <option value="medium" ${play.candidateCount === "medium" ? "selected" : ""}>适中候选（3 位演员 + 精选 4 项）</option>
          <option value="many" ${play.candidateCount === "many" ? "selected" : ""}>丰富候选（最多 4 位演员 + 精选 5 项）</option>
        </select>
      </label>
      <label class="field">点击候选卡片时
        <select data-play-field="candidateAction">
          <option value="fill" ${(play.candidateAction ?? "fill") === "fill" ? "selected" : ""}>填入输入框（可再修改）</option>
          <option value="send" ${play.candidateAction === "send" ? "selected" : ""}>直接作为我的行动发送</option>
        </select>
      </label>
      ${switchRow("autoCandidates", "正文后自动生成候选项", "每轮正文生成完成后，在后台额外调用模型产出候选项", Boolean(play.autoCandidates))}
    </section>

    <section class="settings-section play-section">
      <div class="play-section-head"><h4>舞台与涂黑</h4><span class="tag muted">解封式阅读</span></div>
      <label class="field">涂黑样式
        <select data-play-field="redactKind">
          <option value="bar" ${(play.redactKind ?? "bar") === "bar" ? "selected" : ""}>黑条涂黑（点击 3 次揭开）</option>
          <option value="glitch" ${play.redactKind === "glitch" ? "selected" : ""}>乱码故障（点击 3 次恢复原文）</option>
        </select>
      </label>
      ${switchRow("redactionPrompt", "提示模型使用涂黑标记", "档案/机密桥段自动用 <redact> 包裹敏感词；关闭也会渲染已有标记", Boolean(play.redactionPrompt))}
      <p class="play-hint">涂黑只改变屏幕显示，存档与发给模型的上下文始终保留原文。支持 <code>&lt;redact&gt;词&lt;/redact&gt;</code>、<code>[[涂黑:词]]</code>。</p>
    </section>

    <section class="settings-section play-section">
      <div class="play-section-head"><h4>模型</h4><span class="tag muted">前后台分离</span></div>
      <label class="field">前台模型（写正文）
        <select data-play-field="foregroundModelId">${modelOptions(play.foregroundModelId, `跟随全局（${globalModel}）`)}</select>
      </label>
      <label class="field">后台模型（结算变量 / 生成候选）
        <select data-play-field="backgroundModelId">${modelOptions(play.backgroundModelId, "跟随前台")}</select>
      </label>
      <p class="play-hint">「后台模型」选跟随前台时与前台共用同一模型；也可指定便宜/本地小模型专门跑变量结算与候选项生成。</p>
    </section>

    <section class="settings-section play-section">
      <div class="play-section-head"><h4>MVU 变量结算</h4><span class="tag muted">后台事务</span></div>
      ${switchRow("mvuEnabled", "启用 MVU 变量系统", "自动初始化/维护当前会话的 stat_data 状态变量", Boolean(play.mvuEnabled))}
      ${switchRow("mvuAutoSettle", "每轮自动后台结算", "正文完成后按最新剧情更新变量并生成回执；回滚剧情自动恢复对应变量", play.mvuAutoSettle !== false)}
      <label class="field">自定义结算规则（可选）
        <textarea rows="3" data-play-field="mvuRules" placeholder="例如：好感度范围 0–100，只有明确亲密接触才增加；金钱单位为「元」。">${escapeHtml(play.mvuRules ?? "")}</textarea>
      </label>
      <div class="play-actions-row">
        <button type="button" class="ghost small" data-action="open-play-tab" data-tab="status">打开酒馆状态面板 →</button>
      </div>
    </section>
    <section class="settings-section play-section">
      <div class="play-section-head"><h4>叙事阻尼器 · 自动检定 · 状态栏沙盒</h4><span class="tag muted">第一档</span></div>
      ${switchRow("damperEnabled", "叙事阻尼器（生成前预审）", "后台模型预审玩家行动的合理性/OOC 冲突；超时或失败自动放行，绝不卡死对话", Boolean(play.damperEnabled))}
      <label class="field">阻尼处置模式
        <select data-play-field="damperMode">
          <option value="loose" ${play.damperMode === "loose" ? "selected" : ""}>宽松：只拦严重越界/设定冲突</option>
          <option value="standard" ${(play.damperMode ?? "standard") === "standard" ? "selected" : ""}>标准：拦截明显冲突（推荐）</option>
          <option value="strict" ${play.damperMode === "strict" ? "selected" : ""}>严格：细纠状态/OOC 偏离</option>
        </select>
      </label>
      ${switchRow("autoCheck", "骰子自动检定闭环", "识别正文 <Check d20+4 dc=15/> 标记：本地真掷骰→剥离标签写检定卡→带权威结果自动续写（最多连锁 3 层防循环）", Boolean(play.autoCheck))}
      ${switchRow("beatAudit", "导演/罗盘正文推进核对", "每轮核对正文是否真正推进了 Guide 与锁定路线（不再只数轮数），未达成自动顺延 Guide", play.beatAudit !== false)}
      ${switchRow("statusBarEnabled", "隔离 HTML 状态栏（statusbar:// 沙盒）", "把状态栏 HTML 交给独立源 iframe 渲染，卡片脚本读 postMessage 变量，不触碰主窗口", play.statusBarEnabled !== false)}
    </section>

    <section class="settings-section play-section">
      <div class="play-section-head"><h4>原生操作与 STScript 脚本</h4><span class="tag muted">本地即时</span></div>
      <div class="p2-actions-row wrap">
        <button class="primary-btn small" data-action="continue-response" ${streaming ? "disabled" : ""}>⏩ 无缝续写（Continue）</button>
        <button class="ghost small" data-action="impersonate-response" ${streaming ? "disabled" : ""}>✍ 代写玩家（Impersonate）</button>
      </div>
      <label class="field" style="margin-top:8px">STScript 本地脚本台（也可用输入框直接输入 /... 执行）</label>
      <textarea id="play-stscript-input" class="field" rows="3" placeholder="/setvar mood 紧张&#10;/setvar hp 90&#10;/echo 当前心情是 {{getvar::mood}}"></textarea>
      <div class="p2-actions-row wrap">
        <button class="primary-btn small" data-action="stscript-run">在本地执行脚本（不调 LLM）</button>
        <button class="ghost small" data-action="stscript-example" data-script="/setvar mood 紧张\n/setvar hp 75\n/echo 心情={{getvar::mood}} HP={{getvar::hp}}">填入示例脚本</button>
      </div>
      <p class="play-hint">支持 /setvar /getvar /addvar /incvar /decvar /deletevar /echo /if {…} /else {…} /return 与 {{getvar::变量}}、{{random:a,b}} 等宏；执行结果以系统本地消息展示且不进模型上下文。角色卡导入支持 .charx 压缩包（自动提取卡面、内嵌世界书与头像资产）。</p>
    </section>
  </div>`;
}

function renderMvuRows(rows: MvuRow[]): string {
  return rows.map(r => {
    const valHtml = r.tags?.length
      ? `<span class="mvu-val-pills">${r.tags.map(t => `<span class="mvu-val-pill">${escapeHtml(t)}</span>`).join("")}</span>`
      : escapeHtml(r.valueText);
    const delta = r.delta
      ? `<em class="mvu-delta ${r.deltaTone ?? "neutral"}">${escapeHtml(r.delta)}</em>`
      : "";
    return `<div class="mvu-kv"><span class="mvu-k">${escapeHtml(r.label)}</span><span class="mvu-dots" aria-hidden="true"></span><span class="mvu-v">${valHtml}${delta}</span></div>`;
  }).join("");
}

export function renderMvuStatusPanel(session: ChatSession): string {
  const enabled = Boolean(session.play?.mvuEnabled);
  const busy = isMvuBusy(session.id);
  const filter = getTagFilter(session.id);
  const links = `<div class="mvu-quick-links">
    <button type="button" class="ghost small" data-action="edit-current-character">打开人物卡 ↗</button>
    <button type="button" class="ghost small" data-action="open-world-editor">打开世界书 ↗</button>
  </div>`;

  const card = state.characters.find(c => c.id === session.characterId);
  const group = state.groups?.find(g => g.id === session.groupId);
  const name = group?.name || card?.name || session.title || "当前游玩";
  const profile = `<div class="mvu-time-block dossier"><small>游玩档案</small><strong>${escapeHtml(name)}</strong>
    <span>${escapeHtml(fmtStart(session.createdAt))} 开局 · ${session.messages.length} 条消息</span></div>`;
  if (!enabled || !session.mvu) {
    return `<div class="mvu-panel">
      ${links}
      <div class="mvu-notebook">
        ${profile}
        ${!group && card?.tags?.length ? `<div class="mvu-tag-pills">${card.tags.slice(0, 8).map(tag => `<span class="mvu-tag-pill">${escapeHtml(tag)}</span>`).join("")}</div>` : ""}
        ${group ? `<section class="mvu-card"><h4 class="mvu-card-title">群聊成员</h4>${escapeHtml(state.characters.filter(c => group.memberIds.includes(c.id)).map(c => c.name).join("、"))}</section>` :
          [["人物简介", card?.description], ["开场场景", card?.scenario]].map(([label, text]) => text ? `<section class="mvu-card"><h4 class="mvu-card-title">${label}</h4><p>${escapeHtml(text.slice(0, 240))}${text.length > 240 ? "…" : ""}</p></section>` : "").join("")}
      </div>
      <section class="settings-section mvu-empty-card">
        <h4>剧情状态 · 未初始化</h4>
        <p>启用后，后台模型会在每轮对话后更新状态。回滚剧情时，状态也会随之恢复。</p>
        <div class="mvu-empty-actions">
          <button type="button" class="primary" data-action="mvu-enable">启用 MVU 并自动初始化</button>
        </div>
        <details class="mvu-details">
          <summary>粘贴初始变量 JSON 初始化（或含 initvar 的开场白）</summary>
          <textarea rows="6" data-role="mvu-json-input" spellcheck="false" placeholder='例如：{"时间":"周五·晚上","你":{"位置":"家","好感度":10},"标签":["日常"]}'></textarea>
          <button type="button" class="secondary small" data-action="mvu-save-json">以此初始化</button>
        </details>
      </section>
    </div>`;
  }

  const vm = buildMvuStatusViewModel(session.mvu.statData, session.mvu.receipts);
  const matchesFilter = (text: string) => !filter || text.toLowerCase().includes(filter.toLowerCase());
  const groups = vm.groups.filter(g => {
    if (!filter) {
      const row = g.rows[0];
      const duplicateTime = g.key === "__overview" && g.rows.length === 1 && !row.delta &&
        /^(当前时间|时间|时间段|时段|星期|time|当前日期|日期|date)$/i.test(row.label) && row.valueText === vm.timeSummary;
      return !duplicateTime;
    }
    if (matchesFilter(g.title)) return true;
    return [...g.rows, ...g.subgroups.flatMap(s => s.rows)].some(r =>
      matchesFilter(r.label) || matchesFilter(r.valueText) || r.tags?.some(t => matchesFilter(t)));
  });

  const receipts = [...(session.mvu.receipts ?? [])].reverse().slice(0, 8);
  const rawJson = JSON.stringify(session.mvu.statData, null, 2);

  return `<div class="mvu-panel">
    ${links}
    <div class="mvu-status-bar">
      <span class="mvu-status-pill ${busy ? "busy" : session.play?.mvuAutoSettle !== false ? "on" : "paused"}">
        ${busy ? "⟳ 后台结算中…" : session.play?.mvuAutoSettle !== false ? "● 自动结算已开启" : "‖ 自动结算已暂停"}
      </span>
      <div class="mvu-status-actions">
        <button type="button" class="secondary small" data-action="mvu-settle-now" ${busy ? "disabled" : ""}>立即结算</button>
        <button type="button" class="ghost small" data-action="mvu-toggle-auto">${session.play?.mvuAutoSettle !== false ? "暂停自动" : "恢复自动"}</button>
      </div>
    </div>

    ${session.mvu.lastError ? `<div class="mvu-error-box"><strong>上次结算未完成（原变量未改动）</strong><p>${escapeHtml(session.mvu.lastError)}</p></div>` : ""}

    <div class="mvu-notebook">
      <div class="mvu-time-block">
        <div class="mvu-time-head"><small>TIME</small> ${escapeHtml(vm.timeSummary)}</div>
        <div class="mvu-time-sub">档案更新 ${session.mvu.receipts?.length ? `· 累计 ${session.mvu.receipts.length} 份回执` : "· 尚未结算"}${vm.changedCount ? ` · 上轮变动 ${vm.changedCount} 项` : ""}</div>
      </div>
      ${profile}
      ${vm.tags.length ? `<div class="mvu-tag-pills">
        ${vm.tags.map(t => `<button type="button" class="mvu-tag-pill ${filter === t ? "selected" : ""}" data-action="mvu-filter-tag" data-tag="${escapeHtml(t)}">${escapeHtml(t)}</button>`).join("")}
      </div>` : ""}
      ${filter ? `<div class="mvu-filter-hint">正在按「${escapeHtml(filter)}」筛选 · <button type="button" class="link-btn" data-action="mvu-clear-filter">清除筛选</button></div>` : ""}
      ${groups.length ? groups.map(g => `<section class="mvu-card">
        <h4 class="mvu-card-title"><span class="mvu-pin" aria-hidden="true">${g.icon}</span>${escapeHtml(g.title)}</h4>
        ${g.rows.length ? `<div class="mvu-card-body">${renderMvuRows(g.rows)}</div>` : ""}
        ${g.subgroups.map(sg => `<div class="mvu-subgroup"><h5>${escapeHtml(sg.title)}</h5>${renderMvuRows(sg.rows)}</div>`).join("")}
      </section>`).join("") : !filter && vm.groups.length ? "" : `<div class="mvu-empty-vars">${filter ? "没有符合筛选条件的变量。" : "变量树为空：可直接编辑下方 JSON 添加初始字段，或写一段剧情后点「立即结算」。"}</div>`}
    </div>

    <details class="mvu-details">
      <summary>编辑变量 JSON（当前 stat_data）</summary>
      <textarea rows="10" data-role="mvu-json-input" spellcheck="false">${escapeHtml(rawJson)}</textarea>
      <div class="play-actions-row">
        <button type="button" class="secondary small" data-action="mvu-save-json">保存变量并生成回执</button>
        <button type="button" class="ghost small" data-action="mvu-reinit-empty" title="清空所有变量重新开始">清空变量</button>
      </div>
    </details>

    <details class="mvu-details">
      <summary>结算回执与变更记录（${session.mvu.receipts?.length ?? 0}）</summary>
      ${receipts.length ? receipts.map(r => `<div class="mvu-receipt">
        <div class="mvu-receipt-head"><span>${escapeHtml(new Date(r.at).toLocaleTimeString("zh-CN", { hour: "2-digit", minute: "2-digit" }))}</span><span>${r.manual ? "手动" : escapeHtml(r.model ?? "")}</span></div>
        ${r.summary ? `<p class="mvu-receipt-summary">${escapeHtml(r.summary)}</p>` : ""}
        ${r.changes.length ? r.changes.slice(0, 6).map(c => `<div class="mvu-receipt-change"><code>${escapeHtml(c.path.replace(/^\/stat_data\//, ""))}</code><span>${c.before === undefined ? "∅" : escapeHtml(typeof c.before === "object" ? JSON.stringify(c.before).slice(0, 24) : String(c.before))} → ${c.after === undefined ? "∅" : escapeHtml(typeof c.after === "object" ? JSON.stringify(c.after).slice(0, 24) : String(c.after))}</span></div>`).join("") : `<div class="mvu-receipt-empty">本轮无字段变化</div>`}
      </div>`).join("") : `<p class="play-hint">每轮自动结算或手动编辑后，会在这里留下字段级变更回执。</p>`}
    </details>
  </div>`;
}
