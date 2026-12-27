import assert from "node:assert/strict";
import { test } from "node:test";
import { belongsToSession } from "../src/app-state.ts";
import { streamCharacterName } from "../src/app-domain.ts";
import { defaultCharacters } from "../src/state.ts";

test("流式气泡只属于发起它的那个会话：同角色不同会话不会串台显示", () => {
  const stream = { charId: "char-a", sessionId: "sess-1" };
  assert.equal(belongsToSession(stream, "char-a", "sess-1"), true);
  assert.equal(belongsToSession(stream, "char-a", "sess-2"), false, "同角色不同会话不应显示该流式气泡");
  assert.equal(belongsToSession(stream, "char-b", "sess-1"), false);
});

test("afterResponse 扩展取流式发起时的角色名，而非当前界面上选中的角色", () => {
  const [a, b] = defaultCharacters();
  assert.equal(streamCharacterName(a.id, [a, b]), a.name);
  assert.equal(streamCharacterName("missing", [a, b]), "");
});
