import assert from "node:assert/strict";
import { test } from "node:test";
import { exportCharacterCard } from "../src/character-card.ts";
import { defaultPresets, defaultCharacters } from "../src/state.ts";

const worldEntry = (id: string, content: string) => ({
  id, keys: [content], content, order: 10, enabled: true,
});

test("导出角色卡只写该角色自身的世界书，不混入预设世界书", () => {
  const card = {
    ...defaultCharacters()[0],
    promptConfig: {
      systemPrompt: "角色自己的系统提示",
      worldInfo: [worldEntry("own", "角色专属设定")],
    },
  };
  const preset = {
    ...defaultPresets()[0],
    worldInfo: [worldEntry("preset", "预设公共设定")],
  };
  const exported = exportCharacterCard(card, preset) as any;
  const contents = exported.data.character_book.entries.map((e: any) => e.content);
  assert.deepEqual(contents, ["角色专属设定"], "导出角色卡不得混入预设世界书条目");
  assert.equal(exported.data.system_prompt, "角色自己的系统提示", "导出角色卡应使用角色覆盖后的系统提示词");
});

test("角色没有自身世界书覆盖时，导出不混入预设世界书", () => {
  const card = defaultCharacters()[0];
  const preset = { ...defaultPresets()[0], worldInfo: [worldEntry("preset", "预设公共设定")] };
  const exported = exportCharacterCard(card, preset) as any;
  assert.deepEqual(exported.data.character_book.entries, []);
});
