/** 原生 NSMenu 上下文菜单的数据模型（纯函数，可在 Node 中直接测试）。 */

export interface MenuItemSpec {
  id?: string;
  label?: string;
  enabled?: boolean;
  checked?: boolean;
  accelerator?: string;
  separator?: boolean;
  predefined?: string;
  items?: MenuItemSpec[];
}

const SEP: MenuItemSpec = { separator: true };

export function predefinedEditMenu(): MenuItemSpec[] {
  return [
    { predefined: "undo" },
    { predefined: "redo" },
    SEP,
    { predefined: "cut" },
    { predefined: "copy" },
    { predefined: "paste" },
    SEP,
    { predefined: "select-all" },
  ];
}

export interface CharacterMenuContext {
  id: string;
  isGroup?: boolean;
  isSelected?: boolean;
}

export function buildCharacterContextMenu(ctx: CharacterMenuContext): MenuItemSpec[] {
  if (ctx.isGroup) {
    return [
      { id: `ctx:group-open:${ctx.id}`, label: "进入群聊" },
      SEP,
      { id: `ctx:group-settings:${ctx.id}`, label: "群聊与本局设置", enabled: true },
    ];
  }
  return [
    { id: `ctx:char-open:${ctx.id}`, label: "选择角色", enabled: true },
    { id: `ctx:char-edit:${ctx.id}`, label: "编辑角色卡…", enabled: true },
    SEP,
    { id: `ctx:char-avatar:${ctx.id}`, label: "更换头像…", enabled: true },
    SEP,
    { id: `ctx:char-delete:${ctx.id}`, label: "删除角色…", enabled: true },
  ];
}

export function buildSessionContextMenu(sessionId: string, characterId?: string): MenuItemSpec[] {
  const items: MenuItemSpec[] = [
    { id: `ctx:session-jump:${sessionId}`, label: "跳转到此游玩记录", enabled: true },
  ];
  if (characterId) {
    items.push(SEP, { id: `ctx:char-edit:${characterId}`, label: "编辑所属角色卡…", enabled: true });
  } else {
    items.push(SEP, { id: `ctx:session-status:${sessionId}`, label: "在右栏查看酒馆状态", enabled: true });
  }
  return items;
}

export interface MessageMenuContext {
  messageId: string;
  canRegenerate: boolean;
  canSpeak: boolean;
  canIllustrate: boolean;
}

export function buildMessageContextMenu(ctx: MessageMenuContext): MenuItemSpec[] {
  const id = ctx.messageId;
  const items: MenuItemSpec[] = [
    { id: `ctx:msg-copy:${id}`, label: "拷贝正文", enabled: true },
    { id: `ctx:msg-edit:${id}`, label: "编辑消息…", enabled: true },
  ];
  if (ctx.canSpeak || ctx.canIllustrate) {
    items.push(SEP);
    if (ctx.canSpeak) items.push({ id: `ctx:msg-tts:${id}`, label: "朗读 / 停止朗读", enabled: true });
    if (ctx.canIllustrate) items.push({ id: `ctx:msg-illustrate:${id}`, label: "AI 配图", enabled: true });
  }
  items.push(SEP);
  if (ctx.canRegenerate) items.push({ id: `ctx:msg-regenerate:${id}`, label: "重新生成此回复", enabled: true });
  items.push({ id: `ctx:msg-fork:${id}`, label: "从此处创建分支", enabled: true });
  items.push(SEP, { id: `ctx:msg-delete:${id}`, label: "删除消息…", enabled: true });
  return items;
}

/** 解析 `ctx:<kind>:<targetId>`，targetId 中可包含冒号或连字符。 */
export function parseContextMenuId(id: string): { kind: string; targetId: string } | null {
  if (!id.startsWith("ctx:")) return null;
  const rest = id.slice(4);
  const sep = rest.indexOf(":");
  if (sep <= 0 || sep === rest.length - 1) return null;
  return { kind: rest.slice(0, sep), targetId: rest.slice(sep + 1) };
}
