/**
 * 交互动效编排。
 *
 * Atelier 每次重绘都会替换整棵 DOM，若把进场动画直接绑在 `.modal` / `.msg`
 * 上，任何一次状态更新都会让已经打开的弹窗或已有消息重新播放入场动画。
 * 这里在每次渲染前对比上一帧快照，只在界面状态真正切换时给出一次性类名。
 */

export interface MotionSnapshot {
  login: boolean;
  /** 当前打开的弹窗组合（不含弹窗内部页签）。 */
  modal: string;
  /** 弹窗内部页签，例如 character:world / experience:memory。 */
  editorPanel: string;
  settingsTab: string;
  inspectorOpen: boolean;
  /** 当前对话身份：角色/群聊 + 会话 id。 */
  sessionKey: string;
  /** 当前会话的消息 id 列表，用于只给新增消息播放进场。 */
  messageIds: string[];
  /** 当前可见流式气泡的标识；无气泡为空串。 */
  streamingKey: string;
  /** 重生成/重写时被替换的目标消息 id。 */
  streamingReplaceId: string;
  quickOpen: boolean;
  /** 快捷面板的页签或编辑态；用于面板内切换时播放内容过渡。 */
  quickView: string;
}

export interface MotionFrame {
  appEnter: boolean;
  modalEnter: boolean;
  inspectorEnter: boolean;
  settingsPanelEnter: boolean;
  editorPanelEnter: boolean;
  sessionEnter: boolean;
  messageEnterIds: string[];
  updatedMessageId: string | null;
  streamEnter: boolean;
  quickPanelEnter: boolean;
  quickViewEnter: boolean;
}

export function normalizeMotion(input: MotionSnapshot): MotionSnapshot {
  return {
    ...input,
    messageIds: [...input.messageIds],
  };
}

export function diffMotion(prev: MotionSnapshot | null, nextInput: MotionSnapshot): MotionFrame {
  const next = normalizeMotion(nextInput);
  const inApp = !next.login;
  const wasInApp = prev !== null && !prev.login;

  const sameSession = wasInApp && next.sessionKey !== "" && prev!.sessionKey === next.sessionKey;
  const previousIds = prev ? new Set(prev.messageIds) : new Set<string>();
  const previousModals = new Set((prev?.modal ?? "").split("|").filter(Boolean));
  const modalOpened = next.modal.split("|").filter(Boolean).some((key) => !previousModals.has(key));

  return {
    appEnter: inApp && (prev === null || prev.login),
    modalEnter: inApp && modalOpened,
    inspectorEnter: inApp && next.inspectorOpen && !(prev?.inspectorOpen ?? false),
    settingsPanelEnter: inApp && prev !== null && prev.inspectorOpen && next.inspectorOpen && prev.settingsTab !== next.settingsTab,
    editorPanelEnter: prev !== null && prev.login === next.login && next.modal !== "" &&
      prev.modal === next.modal && next.editorPanel !== "" && prev.editorPanel !== next.editorPanel,
    sessionEnter: wasInApp && next.sessionKey !== "" && prev!.sessionKey !== next.sessionKey,
    messageEnterIds: sameSession ? next.messageIds.filter((id) => !previousIds.has(id)) : [],
    updatedMessageId: sameSession && prev!.streamingKey !== "" && next.streamingKey === "" &&
      prev!.streamingReplaceId !== "" && next.messageIds.includes(prev!.streamingReplaceId)
      ? prev!.streamingReplaceId
      : null,
    streamEnter: inApp && next.streamingKey !== "" && prev?.streamingKey !== next.streamingKey,
    quickPanelEnter: inApp && next.quickOpen && !(prev?.quickOpen ?? false),
    quickViewEnter: inApp && prev !== null && prev.quickOpen && next.quickOpen && prev.quickView !== next.quickView,
  };
}

let lastSnapshot: MotionSnapshot | null = null;

export function beginMotionFrame(input: MotionSnapshot): MotionFrame {
  const next = normalizeMotion(input);
  const frame = diffMotion(lastSnapshot, next);
  lastSnapshot = next;
  return frame;
}

export function resetMotionFrame(): void {
  lastSnapshot = null;
}

/** 快捷面板点击空白处关闭时只改 DOM 不整树重绘，需要同步快照避免下次打开漏掉进场动画。 */
export function markQuickPanelClosed(): void {
  if (lastSnapshot) lastSnapshot = { ...lastSnapshot, quickOpen: false, quickView: "" };
}

function addClass(element: Element | null | undefined, name: string): void {
  element?.classList.add(name);
}

/** 把一次性动效类名挂到刚渲染出的 DOM 上；类名不会出现在后续重绘里。 */
export function applyMotion(root: ParentNode, frame: MotionFrame): void {
  if (frame.appEnter) addClass(root.querySelector(".app"), "motion-app-enter");

  if (frame.modalEnter) {
    const backdrops = root.querySelectorAll<HTMLElement>(".modal-backdrop");
    addClass(backdrops[backdrops.length - 1], "motion-enter");
  }

  if (frame.inspectorEnter) addClass(root.querySelector(".inspector"), "motion-inspector-enter");
  if (frame.settingsPanelEnter) addClass(root.querySelector(".inspector-scroll"), "motion-panel-enter");
  if (frame.editorPanelEnter) addClass(root.querySelector(".editor-content"), "motion-panel-enter");
  if (frame.sessionEnter) addClass(root.querySelector("#messages"), "motion-session-enter");

  if (frame.messageEnterIds.length || frame.updatedMessageId) {
    const nodes = new Map<string, Element>();
    root.querySelectorAll<HTMLElement>(".msg[data-msg-id]").forEach((node) => {
      if (node.dataset.msgId) nodes.set(node.dataset.msgId, node);
    });
    for (const id of frame.messageEnterIds) addClass(nodes.get(id), "motion-message-enter");
    if (frame.updatedMessageId) addClass(nodes.get(frame.updatedMessageId), "motion-message-update");
  }

  if (frame.streamEnter) addClass(root.querySelector("#stream-msg"), "motion-message-enter");
  if (frame.quickPanelEnter) addClass(root.querySelector(".quick-panel"), "motion-popover-enter");
  if (frame.quickViewEnter) addClass(root.querySelector(".quick-list, .quick-editor"), "motion-panel-enter");
}
