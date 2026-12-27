import { assemblePrompt, estimateTokens } from "./prompt.ts";
import type {
  Account,
  CardChatV2Request,
  CharacterCard,
  CompletionResult,
  ModelAdapter,
  ModelSpec,
  OpenAIChatRequest,
  Preset,
  Role,
  Store,
} from "./types.ts";

export class GatewayError extends Error {
  readonly code: string;
  readonly status: number;

  constructor(code: string, message: string, status = 400) {
    super(message);
    this.name = "GatewayError";
    this.code = code;
    this.status = status;
  }
}

export function utcDay(): string {
  return new Date().toISOString().slice(0, 10);
}

function normalizeAccount(account: Account): Account {
  const today = utcDay();
  if (account.lastResetUtcDay !== today) {
    return { ...account, lastResetUtcDay: today, dailyUsage: {} };
  }
  return account;
}

export function defaultPreset(): Preset {
  return {
    id: "preset-default",
    name: "默认预设",
    systemPrompt: "你是一位沉浸式角色扮演的叙事者，保持角色口吻与设定一致，不要跳出角色。",
    worldInfo: [],
    contextBudgetRatio: 0.25,
    temperature: 0.85,
    topP: 0.95,
  };
}

export interface GatewayOptions {
  store: Store;
  adapter: ModelAdapter;
  /** Optional deterministic id generator for tests */
  makeId?: () => string;
}

export class Gateway {
  private readonly store: Store;
  private readonly adapter: ModelAdapter;
  private readonly makeId: () => string;

  constructor(options: GatewayOptions) {
    this.store = options.store;
    this.adapter = options.adapter;
    this.makeId = options.makeId ?? (() => `chatcmpl-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`);
  }

  private resolveModel(modelId: string): ModelSpec {
    const spec = this.store.getModel(modelId);
    if (!spec) throw new GatewayError("model_not_found", `未知模型：${modelId}`, 404);
    return spec;
  }

  private resolveAccount(accountId: string): Account {
    const raw = this.store.getAccount(accountId);
    if (!raw) throw new GatewayError("account_not_found", "账号不存在", 401);
    const normalized = normalizeAccount(raw);
    this.store.putAccount(normalized);
    return normalized;
  }

  private charge(
    account: Account,
    model: ModelSpec,
    promptTokens: number,
    completionTokens: number,
  ): { credits: number; freeReply: boolean } {
    const usedToday = account.dailyUsage[model.family] ?? 0;
    const freeReply = model.dailyFreeReplies > usedToday;
    if (freeReply) {
      account.dailyUsage = { ...account.dailyUsage, [model.family]: usedToday + 1 };
      this.store.putAccount(account);
      return { credits: 0, freeReply: true };
    }
    const inputCost = (promptTokens / 1000) * model.pricePer1kInput;
    const outputCost = (completionTokens / 1000) * model.pricePer1kOutput;
    const credits = Math.max(1, Math.round(inputCost + outputCost));
    if (account.credits < credits) {
      throw new GatewayError("insufficient_credits", "积分不足，请充值后继续", 402);
    }
    account.credits -= credits;
    this.store.putAccount(account);
    return { credits, freeReply: false };
  }

  /**
   * v1 OpenAI-compatible endpoint for SillyTavern / generic Chat Completions
   * clients. Messages are passed through verbatim so the client keeps full
   * control over prompt assembly; character_id opts into server-side assembly.
   */
  async handleV1(req: OpenAIChatRequest, accountId: string): Promise<CompletionResult> {
    const model = this.resolveModel(req.model);
    const account = this.resolveAccount(accountId);
    let messages = req.messages.map((m) => ({ role: m.role, content: m.content }));

    if (req.character_id) {
      const card = this.store.getCharacter(req.character_id);
      if (!card) throw new GatewayError("character_not_found", "角色卡不存在", 404);
      const preset = (req.preset_id && this.store.getPreset(req.preset_id)) || defaultPreset();
      const assembled = assemblePrompt({
        card,
        preset,
        model,
        persona: req.user_persona,
        messages: req.messages
          .filter((m) => m.role !== "system")
          .map((m, i) => ({
            id: `m-${i}`,
            role: m.role,
            content: m.content,
            createdAt: new Date().toISOString(),
          })),
      });
      messages = assembled.messages;
    }

    const promptTokens = messages.reduce((sum, m) => sum + estimateTokens(m.content) + 4, 0);
    const output = await this.adapter.complete({
      model,
      messages,
      temperature: req.temperature,
      topP: req.top_p,
    });
    const completionTokens = estimateTokens(output);
    const payment = this.charge(account, model, promptTokens, completionTokens);

    return {
      id: this.makeId(),
      object: "chat.completion",
      created: Math.floor(Date.now() / 1000),
      model: model.id,
      choices: [{ index: 0, message: { role: "assistant", content: output }, finish_reason: "stop" }],
      usage: {
        prompt_tokens: promptTokens,
        completion_tokens: completionTokens,
        total_tokens: promptTokens + completionTokens,
        credits_charged: payment.credits,
        free_reply_applied: payment.freeReply,
      },
    };
  }

  /**
   * v2 character-card endpoint: caller sends character settings, user name,
   * context and multi-turn messages in the request body.
   */
  async handleV2(req: CardChatV2Request, accountId: string): Promise<CompletionResult> {
    const model = this.resolveModel(req.model);
    const account = this.resolveAccount(accountId);
    const card: CharacterCard = {
      id: "ephemeral-card",
      ...req.character,
      tags: [],
      specVersion: 3,
      extensions: {},
      visibility: "private",
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString(),
    };
    const preset = (req.preset_id && this.store.getPreset(req.preset_id)) || defaultPreset();
    const persona = [req.user_name ? `用户称呼：${req.user_name}` : "", req.user_persona ?? ""]
      .filter(Boolean)
      .join("\n");

    const history = [
      ...(req.context ?? []).map((content, i) => ({
        id: `ctx-${i}`,
        role: "system" as Role,
        content,
        createdAt: new Date().toISOString(),
      })),
      ...req.messages.map((m, i) => ({
        id: `msg-${i}`,
        role: m.role,
        content: m.content,
        createdAt: new Date().toISOString(),
      })),
    ];

    const assembled = assemblePrompt({ card, preset, model, persona, messages: history });
    const promptTokens = assembled.messages.reduce((sum, m) => sum + estimateTokens(m.content) + 4, 0);
    const output = await this.adapter.complete({
      model,
      messages: assembled.messages,
      temperature: preset.temperature,
      topP: preset.topP,
    });
    const completionTokens = estimateTokens(output);
    const payment = this.charge(account, model, promptTokens, completionTokens);

    return {
      id: this.makeId(),
      object: "chat.completion",
      created: Math.floor(Date.now() / 1000),
      model: model.id,
      choices: [{ index: 0, message: { role: "assistant", content: output }, finish_reason: "stop" }],
      usage: {
        prompt_tokens: promptTokens,
        completion_tokens: completionTokens,
        total_tokens: promptTokens + completionTokens,
        credits_charged: payment.credits,
        free_reply_applied: payment.freeReply,
      },
    };
  }

  /** SSE generator compatible with OpenAI streaming clients. */
  async *streamV1(req: OpenAIChatRequest, accountId: string): AsyncGenerator<string> {
    const result = await this.handleV1({ ...req, stream: false }, accountId);
    const id = result.id;
    const created = result.created;
    const model = result.model;
    const content = result.choices[0].message.content;
    const chunkSize = 8;
    for (let i = 0; i < content.length; i += chunkSize) {
      const frame = {
        id,
        object: "chat.completion.chunk",
        created,
        model,
        choices: [{ index: 0, delta: { content: content.slice(i, i + chunkSize) }, finish_reason: null }],
      };
      yield `data: ${JSON.stringify(frame)}\n\n`;
    }
    yield `data: ${JSON.stringify({
      id,
      object: "chat.completion.chunk",
      created,
      model,
      choices: [{ index: 0, delta: {}, finish_reason: "stop" }],
      usage: result.usage,
    })}\n\n`;
    yield "data: [DONE]\n\n";
  }
}
