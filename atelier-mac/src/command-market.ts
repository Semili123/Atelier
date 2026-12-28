export type CommandMode = "direct" | "input" | "fill" | "script";

export interface QuickCommand {
  id: string;
  name: string;
  text: string;
  prompt: string;
  mode: CommandMode;
  rewrite: boolean;
  temporary: boolean;
  keepText: boolean;
  keepPrompt: boolean;
}

export interface CommandMarket {
  commands: QuickCommand[];
  editing: QuickCommand | null;
  runId: string | null;
  deleting: boolean;
  query: string;
}

export function blankCommand(id: string): QuickCommand {
  return { id, name: "", text: "", prompt: "", mode: "direct", rewrite: false,
    temporary: false, keepText: true, keepPrompt: false };
}

export function defaultCommands(): QuickCommand[] {
  return [
    { ...blankCommand("command-continue"), name: "继续剧情", text: "（继续）",
      prompt: "自然推进剧情，加入新的动作、信息或关系变化，保持角色设定一致，避免重复。" },
    { ...blankCommand("command-scene"), name: "快进到关键场面", text: "（跳过过渡，快进到关键场面）",
      prompt: "简洁带过过渡，展开下一个关键场面，在需要用户回应时停下。" },
    { ...blankCommand("command-rewrite"), name: "重写上一条回复", text: "（重写上一条回复）",
      prompt: "保留剧情事实，用不同的表达和细节重写上一条回复。", rewrite: true },
  ];
}

export function renderCommandMarket(market: CommandMarket, esc: (s: string) => string): string {
  const editor = market.editing;
  let title = "指令市场";
  let body = "";
  let footer = "";
  if (editor) {
    title = "编辑我的指令";
    const field = (label: string, key: "name" | "text" | "prompt", multiline = false) =>
      `<div class="field"><label>${label}</label>${multiline
        ? `<textarea data-command-field="${key}" maxlength="8000">${esc(editor[key])}</textarea>`
        : `<input data-command-field="${key}" maxlength="80" value="${esc(editor[key])}" />`}</div>`;
    const toggle = (label: string, key: "rewrite" | "temporary" | "keepText" | "keepPrompt", hint: string) =>
      `<label class="command-toggle"><span>${label}<small>${hint}</small></span>
        <input type="checkbox" data-command-toggle="${key}" ${editor[key] ? "checked" : ""} /></label>`;
    body = `${field("指令名", "name")}${field("显示并发送的文字", "text", true)}
      ${field("给 AI 的提示", "prompt", true)}
      <div class="field"><label>执行方式</label><div class="command-modes">
        ${([["direct", "直接发送"], ["input", "带输入发送"], ["fill", "填入输入框"], ["script", "STScript 脚本"]] as const).map(([id, label]) =>
          `<button class="settings-tab ${editor.mode === id ? "selected" : ""}" data-action="command-mode" data-mode="${id}">${label}</button>`).join("")}
      </div></div>
      ${toggle("重说上一条回复", "rewrite", "用提示重新生成最近一条角色回复。")}
      ${toggle("不影响后续剧情", "temporary", "本轮显示在聊天中，后续请求不引用本轮。")}
      ${toggle("之后保留发送文字", "keepText", "关闭后，后续请求不引用这条用户消息。")}
      ${toggle("之后保留 AI 提示", "keepPrompt", "让提示继续随此条消息进入后续上下文。")}`;
    footer = `<button class="ghost-btn" data-action="cancel-command-edit">返回</button>
      <button class="primary-btn" data-action="save-command">保存指令</button>`;
  } else if (market.runId) {
    const command = market.commands.find((c) => c.id === market.runId);
    title = command?.name ?? "执行指令";
    body = `<p class="settings-description">补充本次指令的输入。</p>
      <div class="field"><label>补充文字</label><textarea id="command-input" placeholder="输入本次要求"></textarea></div>`;
    footer = `<button class="ghost-btn" data-action="cancel-command-run">返回</button>
      <button class="primary-btn" data-action="confirm-command-run">执行</button>`;
  } else {
    body = `<div class="command-market-heading"><p class="settings-description">选择快捷指令，或创建自己的指令。</p>
      <button class="primary-btn" data-action="new-command">＋ 新建指令</button></div>
      <input class="command-search" id="command-search" placeholder="搜索指令" value="${esc(market.query)}" />
      <div class="command-list">
      ${market.commands.map((c) => `<div class="command-item" data-command-search="${esc((c.name + " " + c.text).toLowerCase())}">
        <div class="command-item-text"><strong>${esc(c.name)}</strong>
          <small>${esc(c.text || "仅使用 AI 提示")} · ${c.rewrite ? "重写" : c.mode === "direct" ? "直接发送" : c.mode === "input" ? "带输入" : "填入输入框"}</small></div>
        <button class="ghost-btn" data-action="edit-command" data-id="${esc(c.id)}">编辑</button>
        <button class="ghost-btn" data-action="run-command" data-id="${esc(c.id)}">使用</button>
      </div>`).join("") || '<p class="hint">还没有指令。</p>'}
      </div>`;
    footer = `<button class="ghost-btn" data-action="close-command-market">关闭</button>`;
  }
  return `<div class="modal-backdrop" data-action="close-command-market">
    <div class="modal character-editor command-dialog" role="dialog" aria-modal="true" aria-label="${esc(title)}">
      <h2>${esc(title)}</h2><div class="editor-content">${body}</div>
      ${market.deleting && editor ? '<p class="editor-error">确认删除此指令？</p><button class="link-btn danger" data-action="confirm-delete-command">确认删除</button>' : ""}
      <div class="modal-actions">${editor ? '<button class="link-btn danger" data-action="delete-command">删除</button><span class="footer-spacer"></span>' : ""}${footer}</div>
    </div></div>`;
}
