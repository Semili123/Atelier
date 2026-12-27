import assert from "node:assert/strict";
import { test } from "node:test";
import { exportCharacterCard, importCharacterCard, embedCharacterPng } from "../src/character-card.ts";
import { assemblePrompt } from "../../atelier-core/src/prompt.ts";
import { parseSillyPreset } from "../../atelier-core/src/prompt-presets.ts";
import { defaultCharacters, defaultPresets } from "../src/state.ts";

const PNG_1PX = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==",
  "base64",
);

test("depth_prompt：导入后按卡片 depth/role 注入历史，导出写回 extensions.depth_prompt", async () => {
  const raw = {
    spec: "chara_card_v3",
    data: {
      name: "林岚",
      description: "修复师",
      first_mes: "你好",
      extensions: {
        depth_prompt: { prompt: "{{char}}的专属深层设定", depth: 1, role: "user" },
      },
    },
  };
  const card = await importCharacterCard(new File([JSON.stringify(raw)], "card.json"), defaultPresets()[0]);
  assert.equal(card.depthPrompt?.prompt, "{{char}}的专属深层设定");
  assert.equal(card.depthPrompt?.depth, 1);
  assert.equal(card.depthPrompt?.role, "user");

  const preset = { ...defaultPresets()[0], items: [] };
  const out = assemblePrompt({
    card,
    preset,
    model: { id: "gpt-4o-mini", contextWindow: 16384 },
    messages: [
      { id: "m1", role: "user", content: "早", createdAt: "" },
      { id: "m2", role: "assistant", content: "早啊", createdAt: "" },
    ],
  });
  const idx = out.messages.findIndex(m => m.content.includes("林岚的专属深层设定"));
  assert.ok(idx >= 0, "depth_prompt 应被宏展开并注入");
  assert.equal(out.messages[idx].role, "user");
  assert.equal(out.messages.at(-1)?.content, "早啊", "depth=1 时注入位于最后一条历史之前");

  const exported = exportCharacterCard(card, preset) as any;
  assert.equal(exported.data.extensions.depth_prompt.prompt, "{{char}}的专属深层设定");
  assert.equal(exported.data.extensions.depth_prompt.depth, 1);
  assert.equal(exported.data.extensions.depth_prompt.role, "user");
});

test("depth_prompt：未指定 depth/role 时默认 depth=4、role=system（与 ST 一致）", async () => {
  const raw = { name: "卡", description: "d", extensions: { depth_prompt: { prompt: "深层内容" } } };
  const card = await importCharacterCard(new File([JSON.stringify(raw)], "card.json"), defaultPresets()[0]);
  assert.equal(card.depthPrompt?.depth, 4);
  assert.equal(card.depthPrompt?.role, "system");
});

test("post_history_instructions 覆盖预设 jailbreak（forbid_overrides 时不覆盖），不再当作者注", async () => {
  const raw = {
    name: "卡",
    description: "d",
    post_history_instructions: "卡片专属 PHI：用简短口语。",
  };
  const card = await importCharacterCard(new File([JSON.stringify(raw)], "card.json"), defaultPresets()[0]);
  assert.equal(card.postHistoryInstructions, "卡片专属 PHI：用简短口语。");
  assert.equal(card.promptConfig?.authorNote, undefined, "PHI 不得再被当成 authorNote");

  const parsed = parseSillyPreset({
    name: "p",
    prompts: [
      { identifier: "main", content: "预设主词", forbid_overrides: false },
      { identifier: "chatHistory", marker: true },
      { identifier: "jailbreak", content: "预设 PHI", forbid_overrides: false, injection_position: 1, injection_depth: 0 },
    ],
    prompt_order: [{
      character_id: 100001,
      order: [{ identifier: "main", enabled: true }, { identifier: "chatHistory", enabled: true }, { identifier: "jailbreak", enabled: true }],
    }],
  });
  const preset = { ...defaultPresets()[0], items: parsed.items, promptOrder: parsed.promptOrder };
  const out = assemblePrompt({
    card,
    preset,
    model: { id: "gpt-4o-mini", contextWindow: 16384 },
    messages: [{ id: "m1", role: "user", content: "正文", createdAt: "" }],
  });
  const texts = out.messages.map(m => m.content).join("\n");
  assert.ok(texts.includes("卡片专属 PHI：用简短口语。"));
  assert.ok(!texts.includes("预设 PHI"), "forbid_overrides=false 时角色 PHI 应替换预设 jailbreak");

  // forbid_overrides: true 时保持预设自己的 jailbreak
  const strictPreset = structuredClone(preset);
  const jb = strictPreset.items?.find(i => i.identifier === "jailbreak");
  if (jb) jb.forbidOverrides = true;
  const out2 = assemblePrompt({
    card, preset: strictPreset, model: { id: "gpt-4o-mini", contextWindow: 16384 },
    messages: [{ id: "m1", role: "user", content: "正文", createdAt: "" }],
  });
  assert.ok(out2.messages.some(m => m.content.includes("预设 PHI")));
});

test("卡片 system_prompt 覆盖预设 main（尊重 forbid_overrides）；未写 system_prompt 的卡不覆盖", async () => {
  const withSys = await importCharacterCard(
    new File([JSON.stringify({ name: "A", description: "d", system_prompt: "卡自带系统词" })], "a.json"),
    defaultPresets()[0],
  );
  const preset = { ...defaultPresets()[0], items: [
    { id: "main", identifier: "main", name: "main", content: "预设 MAIN", enabled: true, order: 1, kind: "static" as const },
    { id: "chatHistory", identifier: "chatHistory", name: "history", content: "", enabled: true, order: 2, kind: "history" as const },
  ] };
  const out = assemblePrompt({ card: withSys, preset, model: { id: "gpt-4o-mini", contextWindow: 16384 }, messages: [] });
  assert.equal(out.messages[0]?.content, "卡自带系统词");

  const noSys = await importCharacterCard(
    new File([JSON.stringify({ name: "B", description: "d" })], "b.json"),
    defaultPresets()[0],
  );
  const outNoSys = assemblePrompt({ card: noSys, preset, model: { id: "gpt-4o-mini", contextWindow: 16384 }, messages: [] });
  assert.equal(outNoSys.messages[0]?.content, "预设 MAIN", "未写 system_prompt 的卡不得用默认词覆盖预设 main");

  const forbid = structuredClone(preset);
  forbid.items![0].forbidOverrides = true;
  const outForbid = assemblePrompt({ card: withSys, preset: forbid, model: { id: "gpt-4o-mini", contextWindow: 16384 }, messages: [] });
  assert.equal(outForbid.messages[0]?.content, "预设 MAIN");
});

test("mes_example 按 <START> 切分为完整块，未修改时导出原始 mes_example 逐字节一致", async () => {
  const originalMesExample = "<START>\n{{user}}: 第一块第一句\n{{char}}: 第一块第二句\n\n<START>\n{{user}}: 第二块只有一句";
  const card = await importCharacterCard(
    new File([JSON.stringify({ name: "示例卡", description: "d", mes_example: originalMesExample })], "m.json"),
    defaultPresets()[0],
  );
  assert.equal(card.exampleDialogues.length, 2, "两个 <START> 块应解析为两个示例块");
  assert.ok(card.exampleDialogues[0].includes("第一块第一句") && card.exampleDialogues[0].includes("第一块第二句"));

  const exported = exportCharacterCard(card, defaultPresets()[0]) as any;
  assert.equal(exported.data.mes_example, originalMesExample, "未编辑示例时导出应保持原始字符串");

  const modified = { ...card, exampleDialogues: [...card.exampleDialogues, "用户：新增的块"] };
  const exported2 = exportCharacterCard(modified, defaultPresets()[0]) as any;
  assert.ok(exported2.data.mes_example.includes("<START>"));
  assert.ok(exported2.data.mes_example.includes("新增的块"));
});

test("未改世界书的角色导出时保留原卡自带 character_book 而非清空", async () => {
  const raw = {
    name: "带书卡", description: "d",
    character_book: { name: "内嵌书", entries: [{ uid: 0, key: ["雨"], content: "雨设定", insertion_order: 10 }] },
  };
  const card = await importCharacterCard(new File([JSON.stringify(raw)], "c.json"), defaultPresets()[0]);
  // 模拟角色没有 promptConfig.worldInfo 覆盖的场景
  const bareCard = { ...card, promptConfig: undefined };
  const out = exportCharacterCard(bareCard, { ...defaultPresets()[0], worldInfo: [{ id: "global", keys: ["天"], content: "全局书", order: 1, enabled: true }] }) as any;
  assert.deepEqual(out.data.character_book.entries.map((e: any) => e.content), ["雨设定"]);
});

test("PNG 导入保存原图字节；导出嵌块 chara 为扁平 V2、ccv3 为 V3；底图优先原图不重绘", async () => {
  const cardData = { spec: "chara_card_v3", spec_version: "3.0", data: { name: "原图卡", description: "d", first_mes: "hi" } };
  const sourcePng = embedCharacterPng(Uint8Array.from(PNG_1PX), cardData);
  const card = await importCharacterCard(new File([sourcePng], "pic.png", { type: "image/png" }), defaultPresets()[0]);
  assert.ok(card.sourceImageUrl?.startsWith("data:image/png;base64,"), "PNG 导入应保存原图引用");

  const { baseImageBytes } = await import("../src/character-card.ts");
  const baseBytes = baseImageBytes(card);
  assert.ok(baseBytes, "有原图引用时应直接返回原始 PNG 字节而无需 canvas");
  assert.deepEqual(Array.from(baseBytes!), Array.from(sourcePng), "底图字节必须与导入的原始 PNG 完全一致（零重编码）");

  const json = exportCharacterCard(card, defaultPresets()[0]);
  const embedded = embedCharacterPng(Uint8Array.from(PNG_1PX), json);
  const textChunks = readPngTextChunks(embedded);
  const charaJson = JSON.parse(Buffer.from(textChunks.chara, "base64").toString("utf8"));
  const ccv3Json = JSON.parse(Buffer.from(textChunks.ccv3, "base64").toString("utf8"));
  assert.equal(charaJson.spec, "chara_card_v2");
  assert.equal(charaJson.data, undefined, "chara 块必须是扁平 V2 结构");
  assert.equal(charaJson.name, "原图卡");
  assert.equal(ccv3Json.spec, "chara_card_v3");
  assert.equal(ccv3Json.data.name, "原图卡");
});

function readPngTextChunks(bytes: Uint8Array): Record<string, string> {
  const out: Record<string, string> = {};
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  for (let offset = 8; offset + 12 <= bytes.length;) {
    const length = view.getUint32(offset);
    const type = String.fromCharCode(bytes[offset + 4], bytes[offset + 5], bytes[offset + 6], bytes[offset + 7]);
    if (type === "tEXt") {
      const data = bytes.subarray(offset + 8, offset + 8 + length);
      const zero = data.indexOf(0);
      out[Buffer.from(data.subarray(0, zero)).toString("utf8")] = Buffer.from(data.subarray(zero + 1)).toString("utf8");
    }
    offset += 12 + length;
  }
  return out;
}

test("extensions.world 具名全局世界书：导入同名世界书后自动关联到角色卡且不重复", async () => {
  const { linkWorldBooksByName } = await import("../src/state.ts");
  const raw = { name: "带书引用卡", description: "d", extensions: { world: "M-测试世界书" } };
  const card = await importCharacterCard(new File([JSON.stringify(raw)], "w.json"), defaultPresets()[0]);
  const books = [{ id: "wb-1", name: "M-测试世界书", entries: [] }];
  linkWorldBooksByName([card], books);
  assert.deepEqual(card.worldBookIds, ["wb-1"]);
  linkWorldBooksByName([card], books);
  assert.deepEqual(card.worldBookIds, ["wb-1"], "重复执行不会重复添加");
});
