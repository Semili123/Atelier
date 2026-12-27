import assert from "node:assert/strict";
import { test } from "node:test";
import { defaultState } from "../src/state.ts";
import { parseBackup, serializeBackup } from "../src/backup-panel.ts";

test("备份文件包含完整状态且可往返", () => {
  const state = defaultState();
  state.characters[0].avatarUrl = "data:image/png;base64,AAEC";
  const text = serializeBackup(state);
  const restored = parseBackup(text) as typeof state;
  assert.equal(restored.characters[0].avatarUrl, state.characters[0].avatarUrl);
  assert.equal(restored.characters.length, state.characters.length);
  assert.deepEqual(Object.keys(restored.sessions), Object.keys(state.sessions));
});

test("拒绝非 Atelier 备份与损坏文件", () => {
  assert.throws(() => parseBackup("{ 不是 json"), /无法解析/);
  assert.throws(() => parseBackup(JSON.stringify({ hello: "world" })), /不是 Atelier 备份/);
  assert.throws(() => parseBackup(JSON.stringify({ format: "atelier-backup", version: 99, state: {} })), /版本/);
});

test("导出内容包含格式与版本标识", () => {
  const parsed = JSON.parse(serializeBackup(defaultState()));
  assert.equal(parsed.format, "atelier-backup");
  assert.equal(parsed.version, 1);
  assert.ok(parsed.exportedAt);
});
