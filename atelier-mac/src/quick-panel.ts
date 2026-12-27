import type { QuickCommand } from "./command-market.ts";

export interface QuickPhrase { id: string; name: string; text: string }
export interface QuickPanel {
  tab: "phrases" | "commands";
  editing: QuickPhrase | null;
  isNew: boolean;
}

export function defaultPhrases(): QuickPhrase[] {
  return [
    { id: "phrase-continue", name: "继续", text: "（继续）" },
    { id: "phrase-brackets", name: "括号", text: "（）" },
    { id: "phrase-narration", name: "旁白", text: "（旁白，角色听不到：）" },
    { id: "phrase-ooc", name: "OOC", text: "（OOC，戏外指令，不属于剧情：）" },
    { id: "phrase-thought", name: "内心", text: "（内心，没说出口，别人听不到：）" },
    { id: "phrase-camera", name: "摄像机视角", text: "（摄像机视角，仅作描述：）" },
    { id: "phrase-heart", name: "♡", text: "♡" },
    { id: "phrase-music", name: "♪", text: "♪" },
  ];
}

export function renderQuickPanel(
  panel: QuickPanel, phrases: QuickPhrase[], commands: QuickCommand[], esc: (s: string) => string,
): string {
  const edit = panel.editing;
  return `<div class="quick-panel" role="region" aria-label="快捷短语与指令">
    <nav class="quick-tabs">
      <button class="${panel.tab === "phrases" ? "selected" : ""}" data-action="quick-tab" data-tab="phrases">快捷短语</button>
      <button class="${panel.tab === "commands" ? "selected" : ""}" data-action="quick-tab" data-tab="commands">我的指令</button>
    </nav>
    ${edit ? `<div class="quick-editor">
      <label>短语名称<input data-phrase-field="name" value="${esc(edit.name)}" maxlength="80" /></label>
      <label>插入文字<textarea data-phrase-field="text" maxlength="4000">${esc(edit.text)}</textarea></label>
      <div class="quick-footer">
        ${!panel.isNew ? '<button class="link-btn danger" data-action="quick-delete">删除</button>' : ""}
        <span class="footer-spacer"></span>
        <button class="ghost-btn" data-action="quick-cancel">取消</button>
        <button class="primary-btn" data-action="quick-save">保存</button>
      </div>
      ${!panel.isNew ? '<button class="link-btn danger" data-action="quick-confirm-delete" hidden>确认删除此短语</button>' : ""}
    </div>` : panel.tab === "phrases" ? `<div class="quick-list">
      ${phrases.map((p) => `<div class="quick-row">
        <button class="quick-use" data-action="quick-insert" data-id="${esc(p.id)}"><strong>${esc(p.name)}</strong><span>${esc(p.text)}</span></button>
        <button class="quick-edit" data-action="quick-edit" data-id="${esc(p.id)}" aria-label="编辑 ${esc(p.name)}">编辑</button>
      </div>`).join("") || '<p class="hint">暂无快捷短语。</p>'}
    </div>
    <div class="quick-footer"><button class="ghost-btn" data-action="quick-new">＋ 添加短语</button></div>` :
    `<div class="quick-list">
      ${commands.map((c) => `<div class="quick-row">
        <button class="quick-use" data-action="quick-run" data-id="${esc(c.id)}"><strong>${esc(c.name)}</strong><span>${esc(c.text || "使用 AI 提示")}</span></button>
        <button class="quick-edit" data-action="quick-edit-command" data-id="${esc(c.id)}">编辑</button>
      </div>`).join("") || '<p class="hint">暂无指令。</p>'}
    </div>
    <div class="quick-footer"><button class="ghost-btn" data-action="open-command-market">管理指令</button>
      <button class="primary-btn" data-action="quick-new-command">＋ 新建指令</button></div>`}
  </div>`;
}
