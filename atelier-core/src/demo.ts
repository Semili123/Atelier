import { Gateway } from "./gateway.ts";
import { assemblePrompt } from "./prompt.ts";
import { MemoryStore } from "./store.ts";
import type { Account, CharacterCard, ModelAdapter, ModelSpec, Preset } from "./types.ts";

const now = new Date().toISOString();

const card: CharacterCard = {
  id: "char-lin",
  name: "林岚",
  description: "在旧城经营古籍修复室的修复师，说话克制，习惯用书页与纸张作比喻。",
  personality: "沉静、细致、略带疏离，遇到真正在意的话题才会多说两句。",
  scenario: "雨夜的修复室，台灯下摊开一册受潮的清刻本。",
  firstMessage: "雨下得久了，纸边会起毛。你来得正好，帮我把镇纸递过来。",
  exampleDialogues: ["用户：这页还能救吗？", "林岚：能，只是得慢一点，急不得。"],
  tags: ["现实", "治愈"],
  specVersion: 3,
  extensions: {},
  visibility: "private",
  createdAt: now,
  updatedAt: now,
};

const preset: Preset = {
  id: "preset-rain",
  name: "雨夜叙事",
  systemPrompt: "以第二人称叙述环境细节，保持克制，不替用户决定行动。",
  worldInfo: [
    {
      id: "wi-rain",
      keys: ["雨", "潮湿", "镇纸"],
      content: "【世界书】持续降雨让修复室空气湿度升高，需频繁更换吸潮纸。",
      order: 1,
      enabled: true,
    },
    {
      id: "wi-book",
      keys: ["清刻本", "古籍"],
      content: "【世界书】这册清刻本夹着前任主人留下的干花，尚未被清理。",
      order: 2,
      enabled: true,
    },
  ],
  authorNote: { content: "【作者注】保持低声、缓慢的节奏。", depth: 1 },
  contextBudgetRatio: 0.25,
  temperature: 0.85,
  topP: 0.95,
};

const model: ModelSpec = {
  id: "atelier-medium-16k",
  label: "Atelier Medium 16k",
  family: "medium",
  contextWindow: 16384,
  pricePer1kInput: 0.004,
  pricePer1kOutput: 0.012,
  dailyFreeReplies: 2,
  supportsDeepThink: false,
};

const account: Account = {
  id: "user-local",
  vipLevel: 0,
  credits: 100,
  dailyUsage: {},
  lastResetUtcDay: new Date().toISOString().slice(0, 10),
};

class EchoAdapter implements ModelAdapter {
  async complete(input: {
    model: ModelSpec;
    messages: Array<{ role: string; content: string }>;
  }): Promise<string> {
    const last = input.messages.filter((m) => m.role === "user").at(-1)?.content ?? "";
    return `（${input.model.label}）林岚把镇纸压稳，抬眼看你：「${last.slice(0, 24)}……慢一点，纸才不会皱。」`;
  }
}

const store = new MemoryStore();
store.putCharacter(card);
store.putPreset(preset);
store.putModel(model);
store.putAccount(account);

const demoMessages = [
  { id: "m1", role: "user" as const, content: "雨下了一整晚，这册清刻本还能救吗？", createdAt: now },
  { id: "m2", role: "assistant" as const, content: "能，只是得慢一点。先让潮气一点点退掉。", createdAt: now },
  { id: "m3", role: "user" as const, content: "书页里好像夹着什么东西。", createdAt: now },
];

const assembled = assemblePrompt({ card, preset, model, persona: "用户：阿澈", messages: demoMessages });
console.log("=== Prompt 分层 ===");
for (const layer of assembled.layers) {
  console.log(`  ${layer.name.padEnd(16)} ${String(layer.tokens).padStart(4)} tokens`);
}
console.log(`  合计 ${assembled.totalTokens} / 预算 ${assembled.budgetTokens} tokens，裁剪历史 ${assembled.droppedHistoryCount} 条`);

const gateway = new Gateway({ store, adapter: new EchoAdapter() });

console.log("\n=== v1 OpenAI 兼容端点（SillyTavern 直连）===");
for (let i = 1; i <= 3; i += 1) {
  const res = await gateway.handleV1(
    {
      model: model.id,
      messages: [
        { role: "system", content: "你是林岚。" },
        { role: "user", content: `第 ${i} 次对话：雨还在下吗？` },
      ],
    },
    "user-local",
  );
  console.log(
    `  #${i} free=${res.usage.free_reply_applied} charged=${res.usage.credits_charged} ` +
      `tokens=${res.usage.total_tokens} reply=${res.choices[0].message.content.slice(0, 36)}...`,
  );
}

console.log("\n=== v2 角色卡端点 ===");
const v2 = await gateway.handleV2(
  {
    model: model.id,
    character: card,
    user_name: "阿澈",
    user_persona: "来修书的人，不急不躁。",
    context: ["雨夜，台灯亮着。"],
    messages: [{ role: "user", content: "我能翻开这一页吗？" }],
  },
  "user-local",
);
console.log(`  free=${v2.usage.free_reply_applied} charged=${v2.usage.credits_charged} reply=${v2.choices[0].message.content}`);
console.log(`  剩余积分：${store.getAccount("user-local")?.credits}`);

console.log("\n=== SSE 流首帧 ===");
const stream = gateway.streamV1(
  { model: model.id, messages: [{ role: "user", content: "镇纸在哪？" }] },
  "user-local",
);
const first = await stream.next();
console.log(" ", first.value?.trim().slice(0, 160));
await stream.return?.(undefined);
