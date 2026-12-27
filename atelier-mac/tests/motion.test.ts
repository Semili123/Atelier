import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { diffMotion, type MotionSnapshot } from "../src/motion.ts";

const base: MotionSnapshot = {
  login: false,
  modal: "",
  editorPanel: "",
  settingsTab: "api",
  inspectorOpen: false,
  sessionKey: "char-a:session-1",
  messageIds: ["m1"],
  streamingKey: "",
  streamingReplaceId: "",
  quickOpen: false,
  quickView: "",
};

const css = readFileSync(new URL("../src/styles.css", import.meta.url), "utf8");
const promptCss = readFileSync(new URL("../src/prompt-manager.css", import.meta.url), "utf8");
const mainSource = readFileSync(new URL("../src/main.ts", import.meta.url), "utf8");
const renderSource = readFileSync(new URL("../src/app-render.ts", import.meta.url), "utf8");

test("动效时间线：整树重绘不重播已有的进场动画", () => {
  const first = diffMotion(null, base);
  assert.equal(first.appEnter, true);
  assert.equal(first.modalEnter, false);
  assert.equal(first.messageEnterIds.length, 0);

  const rerender = diffMotion(base, { ...base, messageIds: [...base.messageIds] });
  assert.deepEqual(rerender, {
    appEnter: false,
    modalEnter: false,
    inspectorEnter: false,
    settingsPanelEnter: false,
    editorPanelEnter: false,
    sessionEnter: false,
    messageEnterIds: [],
    updatedMessageId: null,
    streamEnter: false,
    quickPanelEnter: false,
    quickViewEnter: false,
  });

  const loginFrame = diffMotion({ ...base, login: true, sessionKey: "", messageIds: [] }, base);
  assert.equal(loginFrame.appEnter, true);
  assert.equal(loginFrame.sessionEnter, false);
});

test("动效时间线：弹窗只在首次打开或叠加新弹窗时进场，页签切换只动内容区", () => {
  const open: MotionSnapshot = { ...base, modal: "character-editor:char-a" };
  assert.equal(diffMotion(base, open).modalEnter, true);

  const sameModal = diffMotion(open, { ...open, inspectorOpen: true });
  assert.equal(sameModal.modalEnter, false);

  const tab = diffMotion(
    { ...open, editorPanel: "character:card" },
    { ...open, editorPanel: "character:world" },
  );
  assert.equal(tab.modalEnter, false);
  assert.equal(tab.editorPanelEnter, true);

  const stacked: MotionSnapshot = { ...base, modal: "chat:manage|delete-doc:doc-1" };
  assert.equal(diffMotion({ ...base, modal: "chat:manage" }, stacked).modalEnter, true);
  // 关闭上层弹窗、保留底层弹窗时不应把底层重新播一遍。
  assert.equal(diffMotion(stacked, { ...base, modal: "chat:manage" }).modalEnter, false);
});

test("动效时间线：检查器打开与设置页签切换分别触发", () => {
  const opened = diffMotion(base, { ...base, inspectorOpen: true });
  assert.equal(opened.inspectorEnter, true);
  assert.equal(opened.settingsPanelEnter, false);

  const switched = diffMotion(
    { ...base, inspectorOpen: true, settingsTab: "api" },
    { ...base, inspectorOpen: true, settingsTab: "appearance" },
  );
  assert.equal(switched.inspectorEnter, false);
  assert.equal(switched.settingsPanelEnter, true);
});

test("动效时间线：会话切换整屏淡入，同会话新增消息单独进场，流式替换闪烁更新", () => {
  const append = diffMotion(base, { ...base, messageIds: ["m1", "m2"] });
  assert.equal(append.sessionEnter, false);
  assert.deepEqual(append.messageEnterIds, ["m2"]);

  const switched = diffMotion(base, { ...base, sessionKey: "char-b:session-9", messageIds: ["x1", "x2"] });
  assert.equal(switched.sessionEnter, true);
  assert.deepEqual(switched.messageEnterIds, []);

  const streaming: MotionSnapshot = {
    ...base, messageIds: ["m1", "m2"], streamingKey: "char-a:session-1:stream-1", streamingReplaceId: "m2",
  };
  assert.equal(diffMotion(base, streaming).streamEnter, true);
  assert.equal(diffMotion(streaming, { ...streaming }).streamEnter, false);

  const finished = diffMotion(streaming, { ...base, messageIds: ["m1", "m2"] });
  assert.equal(finished.updatedMessageId, "m2");
  assert.deepEqual(finished.messageEnterIds, []);

  const appended = diffMotion(
    { ...streaming, streamingReplaceId: "" },
    { ...base, messageIds: ["m1", "m2", "m3"], streamingKey: "" },
  );
  assert.deepEqual(appended.messageEnterIds, ["m3"]);
  assert.equal(appended.updatedMessageId, null);
});

test("动效时间线：快捷面板打开与页签切换", () => {
  const opened = diffMotion(base, { ...base, quickOpen: true, quickView: "phrases:list" });
  assert.equal(opened.quickPanelEnter, true);
  assert.equal(opened.quickViewEnter, false);

  const tabbed = diffMotion(
    { ...base, quickOpen: true, quickView: "phrases:list" },
    { ...base, quickOpen: true, quickView: "commands:list" },
  );
  assert.equal(tabbed.quickPanelEnter, false);
  assert.equal(tabbed.quickViewEnter, true);
});

test("动效样式：统一令牌、一次性类名、磨砂遮罩与减弱动态降级", () => {
  for (const token of [
    "--motion-dur-instant: 120ms",
    "--motion-dur-fast: 160ms",
    "--motion-dur-normal: 240ms",
    "--motion-ease-out: cubic-bezier(0.22, 1, 0.36, 1)",
    "--motion-ease-in: cubic-bezier(0.4, 0, 1, 1)",
    "--motion-ease-spring: cubic-bezier(0.2, 0.9, 0.3, 1.1)",
  ]) {
    assert.ok(css.includes(token), `缺少动效令牌 ${token}`);
  }

  for (const keyframe of [
    "motion-overlay-in", "motion-dialog-in", "motion-inspector-in", "motion-panel-in",
    "motion-session-in", "motion-message-in", "motion-message-update", "motion-popover-in",
    "motion-toast-in", "motion-toast-out", "motion-highlight",
  ]) {
    assert.ok(css.includes(`@keyframes ${keyframe}`), `缺少关键帧 ${keyframe}`);
  }

  assert.ok(css.includes(".modal-backdrop.motion-enter::before"));
  assert.ok(css.includes(".modal-backdrop.motion-enter > .modal"));
  assert.ok(css.includes("backdrop-filter: blur(4px) saturate(115%)"));
  assert.ok(css.includes(".msg.motion-message-enter"));
  assert.ok(css.includes(".msg.motion-message-update"));
  assert.ok(css.includes(".toast.is-leaving"));
  assert.ok(!css.includes("atelier-enter"), "旧的常驻进场动画会让弹窗在每次重绘时重播");
  assert.ok(css.includes("@media (prefers-reduced-motion: reduce)"));
  assert.ok(css.includes("animation-duration: .01ms !important"));
  assert.ok(css.includes("transition-duration: .01ms !important"));
  assert.ok(css.includes(':root[data-motion="reduced"]'));
  assert.ok(promptCss.includes("--motion-ease-out"));
  assert.ok(mainSource.includes("beginMotionFrame") && mainSource.includes("applyMotion"));
  assert.ok(renderSource.includes("is-leaving"));
});
