import test from "node:test";
import assert from "node:assert/strict";
import { defaultState, normalizeState } from "../src/state.ts";
import { loginPersona, logInWithName, syncLoginPersona } from "../src/onboarding.ts";
import { buildChatTree } from "../src/chat-tree.ts";
import { commitWorldEntry, updateWorldEntryField } from "../src/world-entry-form.ts";
import type { WorldInfoEntry } from "../../atelier-core/src/types.ts";

test("first name is required once and becomes the default without replacing existing identities", () => {
  const state = defaultState();
  const first = Object.values(state.sessions)[0];
  const second = Object.values(state.sessions)[1];
  second.persona = "已有设定";
  assert.equal(loginPersona(state), undefined);
  assert.equal(logInWithName(state, "  ", "p"), false);
  assert.equal(logInWithName(state, "  小林  ", "p"), true);
  assert.equal(first.personaName, "小林");
  assert.equal(second.persona, "已有设定");
  assert.equal(second.personaId, undefined);
  const restored = normalizeState(state);
  assert.equal(loginPersona(restored)?.name, "小林");
  assert.equal(restored.defaultPersonaId, "p");
});

test("upgrades adopt an existing persona and preserve a completed setup", () => {
  const state = defaultState();
  state.userPersonas = [{ id: "old", name: "旧名字", description: "", placement: "story", depth: 4 }];
  assert.equal(loginPersona(state)?.id, "old");
  assert.equal(state.loginPersonaId, "old");
  state.userPersonas![0].name = "新名字";
  syncLoginPersona(state);
  assert.equal(Object.values(state.sessions)[0].personaName, "新名字");
});

test("tree preserves branches, orphaned sessions and cyclic data", () => {
  const template = Object.values(defaultState().sessions)[0];
  const session = (id: string, parent?: string) => ({ ...template, id,
    branchFrom: parent ? { sessionId: parent, messageId: "m" } : undefined });
  const roots = buildChatTree([session("child", "root"), session("root"), session("grand", "child"),
    session("orphan", "missing"), session("x", "y"), session("y", "x")]);
  const root = roots.find(n => n.session.id === "root");
  assert.equal(root?.children[0].session.id, "child");
  assert.equal(root?.children[0].children[0].session.id, "grand");
  assert.deepEqual(roots.map(n => n.session.id).sort(), ["orphan", "root", "x", "y"]);
});

test("new character entries can be added, edited and validated in local and shared books", () => {
  const local: WorldInfoEntry[] = [];
  const shared: WorldInfoEntry[] = [];
  const draft: WorldInfoEntry = { id: "w", keys: [], content: "", enabled: true, order: 1 };
  assert.equal(commitWorldEntry(local, draft), false);
  updateWorldEntryField(draft, "keys", "雨，书店");
  updateWorldEntryField(draft, "content", "书店在街角。");
  updateWorldEntryField(draft, "position", "depth");
  updateWorldEntryField(draft, "depth", "3");
  assert.equal(commitWorldEntry(local, draft), true);
  assert.deepEqual(local[0].keys, ["雨", "书店"]);
  updateWorldEntryField(draft, "content", "书店在河边。");
  assert.equal(local[0].content, "书店在街角。");
  assert.equal(commitWorldEntry(local, draft), true);
  assert.equal(local.length, 1);
  assert.equal(local[0].content, "书店在河边。");
  assert.equal(commitWorldEntry(shared, draft), true);
  assert.equal(shared[0].depth, 3);
});

test("login rename and user settings share the same identity", () => {
  const state = defaultState();
  logInWithName(state, "小林", "login");
  const persona = loginPersona(state)!;
  persona.description = "保留身份描述";
  persona.name = "林青";
  syncLoginPersona(state);
  assert.equal(loginPersona(state)?.name, "林青");
  logInWithName(state, "林白", "unused");
  assert.equal(state.userPersonas?.length, 1);
  assert.equal(persona.description, "保留身份描述");
  assert.equal(Object.values(state.sessions)[0].personaName, "林白");
});
