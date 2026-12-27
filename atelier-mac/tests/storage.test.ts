import assert from "node:assert/strict";
import { test } from "node:test";
import { defaultState, newId, type AppState } from "../src/state.ts";
import {
  decodeMedia,
  rehydrateMedia,
  shardFiles,
  splitIntoShards,
  StateSaver,
  type StorageWriter,
} from "../src/storage.ts";

const PNG_1PX =
  "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
const JPEG_HEAD = "data:image/jpeg;base64," + Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 4]).toString("base64");

class FakeWriter implements StorageWriter {
  shards = new Map<string, string>();
  media = new Map<string, Uint8Array>();
  shardWrites: string[] = [];
  deleted: string[] = [];
  async writeShard(path: string, json: string) {
    this.shardWrites.push(path);
    this.shards.set(path, json);
    return true;
  }
  async deleteShard(path: string) {
    this.deleted.push(path);
    this.shards.delete(path);
  }
  async writeMedia(reference: string, bytes: Uint8Array) {
    this.media.set(reference, bytes);
  }
}

function stateWithAvatar(): AppState {
  const state = defaultState();
  state.characters[0].avatarUrl = PNG_1PX;
  return state;
}

function encodeHex(id: string): string {
  return Array.from(new TextEncoder().encode(id), b => b.toString(16).padStart(2, "0")).join("");
}

function cardPath(state: AppState, index: number): string {
  return `characters/${encodeHex(state.characters[index].id)}`;
}

test("媒体数据从分片中剥离为内容寻址的资源", () => {
  const state = stateWithAvatar();
  const { shards, media } = splitIntoShards(state);
  assert.equal(media.length, 1);
  assert.ok(media[0].reference.startsWith("media://"));
  assert.ok(media[0].reference.endsWith(".png"));
  assert.ok(media[0].bytes.length > 0);
  assert.equal(JSON.stringify(shards).includes("base64"), false);
  assert.equal(shards.characters.cards[state.characters[0].id].avatarUrl, media[0].reference);
});

test("相同图片得到相同引用，不同图片引用不同", () => {
  const a = decodeMedia(PNG_1PX);
  const b = decodeMedia(PNG_1PX);
  const c = decodeMedia(JPEG_HEAD);
  assert.ok(a && b && c);
  assert.equal(a.reference, b.reference);
  assert.notEqual(a.reference, c.reference);
  assert.ok(c.reference.endsWith(".jpg"));
  assert.equal(decodeMedia("https://example.com/a.png"), null);
});

test("每个角色单独成片，并保留角色顺序", () => {
  const state = defaultState();
  const { shards } = splitIntoShards(state);
  assert.deepEqual(shards.characters.order, state.characters.map(c => c.id));
  assert.deepEqual(Object.keys(shards.characters.cards).sort(), state.characters.map(c => c.id).sort());
  assert.deepEqual(Object.keys(shards.sessions).sort(), state.characters.map(c => c.id).sort());
  assert.equal(shards.sessions[state.characters[0].id].characterId, state.characters[0].id);
  assert.equal(shards.meta.settings.activeModel, state.settings.activeModel);
  assert.ok(Array.isArray(shards.library.presets));
});

test("分片文件名安全且只允许固定前缀", () => {
  const files = Object.keys(shardFiles(splitIntoShards(defaultState()).shards));
  assert.ok(files.includes("meta") && files.includes("library") && files.includes("characters/index"));
  for (const file of files) {
    assert.match(file, /^(meta|library|characters\/(index|[0-9a-f]{1,128})|sessions\/[0-9a-f]{1,128})$/);
    assert.equal(file.includes(".."), false);
    assert.equal(file.includes("/" + "char-"), false, "原始角色 id 不应出现在路径中");
  }
});

test("首次保存写全部分片，未变更的重复保存不写任何分片", async () => {
  const writer = new FakeWriter();
  const saver = new StateSaver(writer);
  const state = stateWithAvatar();
  const first = await saver.save(state);
  assert.equal(first.written.length, 3 + state.characters.length * 2);
  assert.ok(first.written.includes("meta"));
  assert.ok(first.written.includes("library"));
  assert.ok(first.written.includes("characters/index"));
  assert.equal(first.media, 1);
  const second = await saver.save(state);
  assert.deepEqual(second.written, []);
  assert.equal(writer.shardWrites.length, 3 + state.characters.length * 2);
});

test("修改一条消息只重写该角色的会话分片", async () => {
  const writer = new FakeWriter();
  const saver = new StateSaver(writer);
  const state = defaultState();
  await saver.save(state);
  const target = state.characters[1].id;
  state.sessions[target].messages.push({ id: newId("msg"), role: "user", content: "新消息", createdAt: new Date().toISOString() });
  const report = await saver.save(state);
  assert.equal(report.written.length, 1);
  assert.ok(report.written[0].startsWith("sessions/"));
});

test("只改第一个角色的设定只重写它自己的卡片分片", async () => {
  const writer = new FakeWriter();
  const saver = new StateSaver(writer);
  const state = defaultState();
  await saver.save(state);
  const before = cardPath(state, 0);
  const other = cardPath(state, 1);
  state.characters[0].description += "追加一句设定。";
  const report = await saver.save(state);
  assert.deepEqual(report.written, [before]);
  assert.ok(before.startsWith("characters/"));
  assert.equal(report.written.includes(other), false);
});

test("只改头像时写入媒体与该角色卡片分片", async () => {
  const writer = new FakeWriter();
  const saver = new StateSaver(writer);
  const state = defaultState();
  await saver.save(state);
  const path = cardPath(state, 0);
  state.characters[0].avatarUrl = PNG_1PX;
  const report = await saver.save(state);
  assert.deepEqual(report.written, [path]);
  assert.equal(report.media, 1);
  await saver.save(state);
  assert.equal(writer.media.size, 1);
});

test("调整角色顺序只重写索引分片", async () => {
  const writer = new FakeWriter();
  const saver = new StateSaver(writer);
  const state = defaultState();
  await saver.save(state);
  state.characters.reverse();
  const report = await saver.save(state);
  assert.deepEqual(report.written, ["characters/index"]);
});

test("删除角色会清理其卡片与会话分片并更新索引", async () => {
  const writer = new FakeWriter();
  const saver = new StateSaver(writer);
  const state = defaultState();
  await saver.save(state);
  const removedCard = cardPath(state, 2);
  const removed = state.characters[2].id;
  state.characters.pop();
  delete state.sessions[removed];
  delete state.chatArchives?.[removed];
  const report = await saver.save(state);
  assert.ok(writer.deleted.includes(removedCard), `应删除 ${removedCard}，实际 ${writer.deleted.join(",")}`);
  assert.ok(writer.deleted.includes(`sessions/${encodeHex(removed)}`));
  assert.ok(report.written.includes("characters/index"));
});

test("读取时把媒体引用还原为 data URL，缺失引用被丢弃", async () => {
  const state = stateWithAvatar();
  const { shards, media } = splitIntoShards(state);
  const card = shards.characters.cards[state.characters[0].id] as Record<string, unknown>;
  const restored = await rehydrateMedia(card, async reference =>
    reference === media[0].reference ? PNG_1PX : null);
  assert.equal(restored.avatarUrl, PNG_1PX);

  const missing = await rehydrateMedia({ avatarUrl: "media://deadbeef.png", name: "x" }, async () => null);
  assert.equal(missing.avatarUrl, undefined);
  assert.equal(missing.name, "x");
});
