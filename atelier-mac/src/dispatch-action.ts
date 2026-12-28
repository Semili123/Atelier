/**
 * 同源 DOM 动作派发器：构造携带完整 dataset 的临时按钮并同步触发真实 document 委托点击。
 * 与侧边栏/列表当前是否渲染出该条目无关，且多个同步动作在同一帧内完成（浏览器不会绘制中间态弹窗）。
 */
export function dispatchDomAction(action: string, dataset: Record<string, string> = {}): void {
  if (typeof document === "undefined") return;
  const button = document.createElement("button");
  button.type = "button";
  button.dataset.action = action;
  for (const [key, value] of Object.entries(dataset)) {
    if (value !== undefined) button.dataset[key] = value;
  }
  button.style.display = "none";
  button.setAttribute("aria-hidden", "true");
  button.tabIndex = -1;
  document.body.appendChild(button);
  try {
    button.click();
  } finally {
    button.remove();
  }
}
