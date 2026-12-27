import { resolveWorldInfo } from "./world-info.ts";
import { selectHistory } from "./history-memory.ts";
import { expandMacros, type MacroVariableStore } from "./macros.ts";
import { orderedPromptItems } from "./prompt-presets.ts";
import { countTokens as countModelTokens, tokenizerLabel, truncateTokens as truncateModelTokens, type TokenizerEncoding } from "./tokenizer.ts";
import type {
  AssembledPrompt, CharacterCard, ChatMessage, ModelSpec, Preset, PromptItem, PromptLayer,
  PromptMacroDiagnostic, PromptTrace, Role, WorldInfoEntry, WorldEffect,
} from "./types.ts";

export { expandChatMacros, expandMacros } from "./macros.ts";
export { countTokens, truncateTokens, tokenizerLabel } from "./tokenizer.ts";

/** Real BPE tokenization. Kept under the old name for gateway compatibility. */
export function estimateTokens(text: string): number { return countModelTokens(text); }

export { worldInfoMatches, resolveWorldInfo } from "./world-info.ts";
export interface AssembleInput {
  card: CharacterCard;
  preset: Preset;
  model: ModelSpec;
  persona?: string;
  personaName?: string;
  personaPlacement?: "story" | "depth" | "none";
  personaDepth?: number;
  messages: ChatMessage[];
  memorySummary?: string;
  memoryBudgetRatio?: number;
  memoryEnhancement?: boolean;
  retrievedMemories?: string;
  macroVariables?: MacroVariableStore;
  worldEffects?: Record<string, WorldEffect>;
  generationType?: string;
  attempt?: number;
  vectorScores?: Record<string, number>;
  personaId?: string;
  /** 会话级常驻指导（独立于作者注，可用于 M1 绑定）。 */
  guide?: { enabled?: boolean; content: string };
  now?: Date;
}

/** 世界书默认占用提示词上下文预算的比例；角色卡可在 promptConfig.worldBudgetRatio 中覆盖。 */
export const DEFAULT_WORLD_BUDGET_RATIO = 0.6;

interface Block { id: string; name: string; content: string; role: Role; item?: PromptItem; history?: boolean }

/** 提示词总预算（与 assemblePrompt 保持一致，供预览/诊断复用）。 */
export function promptBudgetTokens(model: Pick<ModelSpec, "contextWindow">,
  preset: Pick<Preset, "contextBudgetRatio" | "maxContextTokens">): number {
  const ratio = Math.min(Math.max(preset.contextBudgetRatio, 0.05), 0.9);
  return Math.max(1, Math.min(preset.maxContextTokens ?? Math.floor(model.contextWindow * ratio), Math.floor(model.contextWindow * 0.85)));
}

/** 世界书可用预算（总预算 × 世界书占比，默认 0.6）。 */
export function worldBudgetTokens(model: Pick<ModelSpec, "contextWindow">,
  preset: Pick<Preset, "contextBudgetRatio" | "maxContextTokens" | "worldBudgetRatio">): number {
  return Math.floor(promptBudgetTokens(model, preset) * Math.min(0.8, Math.max(0.05, preset.worldBudgetRatio ?? DEFAULT_WORLD_BUDGET_RATIO)));
}

/** Ordered prompt assembly with ST-compatible static blocks, markers and in-chat injection. */
export function assemblePrompt(input: AssembleInput): AssembledPrompt {
  const { card, preset, model, persona, messages, memorySummary } = input;
  const budgetTokens = promptBudgetTokens(model, preset);
  const modelName = model.id;
  const countTokens = (text: string, name = modelName) => countModelTokens(text, name, preset.tokenizer);
  const truncateTokens = (text: string, limit: number, name = modelName) => truncateModelTokens(text, limit, name, preset.tokenizer);
  const diagnostics: PromptMacroDiagnostic[] = [], trace: PromptTrace[] = [];
  let randomState = 2166136261;
  for (const char of messages.at(-1)?.id ?? "empty") randomState = Math.imul(randomState ^ (char.codePointAt(0) ?? 0), 16777619);
  const random = () => { randomState = Math.imul(randomState ^ (randomState >>> 15), 2246822519); return (randomState >>> 0) / 4294967296; };
  const cardChar = {
    ...card,
    alternateGreetings: card.alternateGreetings,
    version: String(card.sourceData?.character_version ?? ""),
    charPrompt: (card.systemPromptOverride || card.promptConfig?.systemPrompt || preset.systemPrompt),
    charInstruction: (card.promptConfig?.postHistoryInstructions ?? card.postHistoryInstructions ?? ""),
    charDepthPrompt: card.depthPrompt?.prompt ?? "",
    creatorNotes: typeof card.sourceData?.creator_notes === "string" ? card.sourceData.creator_notes : "",
    mesExamplesRaw: typeof card.sourceData?.mes_example === "string" ? card.sourceData.mes_example : undefined,
  };
  const macroBase = { character: cardChar, userName: input.personaName, persona, model: modelName, messages,
    maxContextTokens: budgetTokens, systemPrompt: preset.systemPrompt, postHistoryInstructions: preset.authorNote?.content,
    now: input.now, variables: input.macroVariables, random };
  const outlets = new Map<string, string>();
  const expandImpl = (text: string, original?: string): string => {
    text = text.replace(/\{\{outlet::([^{}]+)\}\}/gi, (_, name: string) => outlets.get(name.trim()) ?? "");
    const result = expandMacros(text, original !== undefined ? { ...macroBase, original } : macroBase);
    diagnostics.push(...result.diagnostics);
    return result.text;
  };
  const expand = (text: string): string => expandImpl(text);
  const layers: PromptLayer[] = [];
  const pushLayer = (name: string, content: string, item?: PromptItem) => {
    if (!content.trim()) return;
    layers.push({ name, tokens: countTokens(content, modelName), content, itemId: item?.id, role: item?.role, enabled: item?.enabled });
  };
  const expandedMessages = messages.map(m => ({ ...m, content: expand(m.content), promptInstruction: m.promptInstruction ? expand(m.promptInstruction) : undefined }));
  const worldBudget = worldBudgetTokens(model, preset);
  const world = resolveWorldInfo(preset.worldInfo.map(e => ({ ...e, keys: e.keys.map(expand), secondaryKeys: e.secondaryKeys?.map(expand), content: expand(e.content) })), card, expandedMessages, persona ?? "", worldBudget, modelName, preset.tokenizer,
    { effects: input.worldEffects, generationType: input.generationType, personaName: input.personaName, personaId: input.personaId, attempt: input.attempt, vectorScores: input.vectorScores });
  for (const entry of world.selected.filter(e => e.position === "outlet" && e.outletName?.trim())) {
    const name = entry.outletName!.trim();
    outlets.set(name, [outlets.get(name), entry.content].filter(Boolean).join("\n"));
  }
  const worldText = (position: WorldInfoEntry["position"]) => world.selected.filter(e => (e.position ?? "afterCharacter") === position).map(e => e.content).join("\n");
  const depthWorld = world.selected.filter(e => e.position === "depth");
  const personaContent = [input.personaName?.trim() ? `名称：${input.personaName.trim()}` : "", expand(persona ?? "").trim()].filter(Boolean).join("\n");
  const personaText = personaContent ? `用户设定：${personaContent}` : "";
  const depthPersona = input.personaPlacement === "depth" ? personaText : "";
  const systemOverride = (card.promptConfig?.systemPrompt || card.systemPromptOverride || "").trim();
  const phi = (card.promptConfig?.postHistoryInstructions ?? card.postHistoryInstructions ?? "").trim();
  const mainContent = systemOverride || preset.systemPrompt;
  const cardBlock = [`角色名：${card.name}`, card.description ? `设定：${expand(card.description)}` : "",
    card.personality ? `性格：${expand(card.personality)}` : "", card.scenario ? `场景：${expand(card.scenario)}` : ""].filter(Boolean).join("\n");
  const examples = [worldText("beforeExamples"), ...card.exampleDialogues.map(expand), worldText("afterExamples")].filter(Boolean);
  const exampleText = examples.length ? "示例对话：\n" + examples.join("\n") : "";
  const noteContent = (content: string) => [worldText("authorNoteTop"), content, worldText("authorNoteBottom")].filter(Boolean).join("\n");
  const memoryText = input.retrievedMemories?.trim() ? `相关记忆：\n${expand(input.retrievedMemories).trim()}` : "";
  let summary = memorySummary?.trim() ? `长期记忆：${expand(memorySummary).trim()}` : "";
  if (summary) summary = truncateTokens(summary, Math.floor(budgetTokens * Math.min(0.4, Math.max(0.1, input.memoryBudgetRatio ?? 0.2))), modelName);

  const blocks: Block[] = [];
  const orderedItems = preset.items?.length ? orderedPromptItems(preset, card.id) : [];
  if (preset.items?.length) {
    for (const item of orderedItems) {
      if (!item.enabled || item.position === "depth") continue;
      const id = item.identifier ?? item.id;
      const content = item.kind === "history" || id === "chatHistory" ? "" :
        item.kind === "character" ? (id === "charPersonality" ? expand(card.personality) : id === "scenario" ? expand(card.scenario) :
          id === "charDescription" ? expand(card.description) : cardBlock) :
          item.kind === "worldInfo" ? worldText(id === "worldInfoBefore" ? "beforeCharacter" : "afterCharacter") :
            item.kind === "examples" ? exampleText : item.kind === "persona" ? (input.personaPlacement === "none" || input.personaPlacement === "depth" ? "" : personaText) :
            id === "main" ? (!item.forbidOverrides && systemOverride ? expandImpl(mainContent, item.content) : expand(item.content)) :
            id === "jailbreak" ? expand(item.forbidOverrides || !phi ? item.content : phi) : expand(item.content);
      blocks.push({ id, name: id === "main" ? "system" : item.name, content, role: item.role ?? "system", item, history: item.kind === "history" || id === "chatHistory" });
    }
    if (memoryText) blocks.push({ id: "retrieved-memory", name: "retrieved_memory", content: memoryText, role: "system" });
    if (summary) blocks.push({ id: "memory", name: "memory", content: summary, role: "system" });
    // 预设显式声明了条目列表时严格遵循其顺序；未启用或省略的 chatHistory 不再强行补回。
  } else {
    blocks.push({ id: "main", name: "system", content: expand(mainContent), role: "system" });
    blocks.push({ id: "worldInfoBefore", name: "world_before", content: worldText("beforeCharacter"), role: "system" });
    blocks.push({ id: "charDescription", name: "character_card", content: cardBlock, role: "system" });
    blocks.push({ id: "worldInfoAfter", name: "world_info", content: worldText("afterCharacter"), role: "system" });
    if (exampleText) blocks.push({ id: "examples", name: "示例对话", content: exampleText, role: "system" });
    if (personaText && (!input.personaPlacement || input.personaPlacement === "story")) blocks.push({ id: "persona", name: "persona", content: personaText, role: "system" });
    if (memoryText) blocks.push({ id: "retrieved-memory", name: "retrieved_memory", content: memoryText, role: "system" });
    if (summary) blocks.push({ id: "memory", name: "memory", content: summary, role: "system" });
    blocks.push({ id: "chatHistory", name: "对话历史", content: "", role: "system", history: true });
  }
  const guideText = input.guide && input.guide.enabled !== false && input.guide.content.trim()
    ? expand(input.guide.content).trim() : "";
  if (guideText) {
    const guideBlock: Block = { id: "guide", name: "guide", content: `【常驻指导】\n${guideText}`, role: "system" };
    const marker = blocks.findIndex(b => b.history);
    if (marker >= 0) blocks.splice(marker, 0, guideBlock);
    else blocks.push(guideBlock);
  }
  const note = !preset.items?.length && preset.authorNote
    ? { ...preset.authorNote, content: noteContent(preset.authorNote.content) } : undefined;
  // Bottom is a relative block position, distinct from depth-based injection.
  const orderedBlocks = [...blocks.filter(b => b.item?.position !== "bottom"), ...blocks.filter(b => b.item?.position === "bottom")];
  blocks.splice(0, blocks.length, ...orderedBlocks);
  const depthItems: PromptItem[] = preset.items?.length ? orderedPromptItems(preset, card.id).filter(item => item.enabled && item.position === "depth") : [];
  const hasActiveJailbreak = preset.items?.length
    ? orderedPromptItems(preset, card.id).some(item => item.enabled && (item.identifier ?? item.id) === "jailbreak")
    : false;
  const phiFallbackDepth = phi && !hasActiveJailbreak;
  const fixedCost = (list: Block[]) => list.filter(b => !b.history).reduce((n, b) => n + (b.content.trim() ? countTokens(b.content, modelName) + 4 : 0), 0);
  const historyIndex = blocks.findIndex(b => b.history);
  const beforeHistory = blocks.filter((b, i) => !b.history && i < historyIndex);
  const afterHistory = blocks.filter((b, i) => !b.history && i > historyIndex);
  const depthCost = depthWorld.reduce((n, e) => n + countTokens(e.content, modelName) + 4, 0) +
    depthItems.reduce((n, item) => n + countTokens(expand(item.content), modelName) + 4, 0) +
    (note?.content.trim() ? countTokens(expand(note.content), modelName) + 4 : 0) + (depthPersona ? countTokens(depthPersona, modelName) + 4 : 0);
  const history = historyIndex < 0 ? { messages: [], droppedHistoryCount: 0 } :
    selectHistory(expandedMessages, budgetTokens - fixedCost(blocks) - depthCost,
      input.memoryEnhancement === true, text => countTokens(text, modelName),
      [card.name, persona ?? "", memorySummary ?? "", ...messages.filter(m => m.role === "user").slice(-2).map(m => m.content)].join(" "));
  const kept = history.messages;
  if (history.droppedHistoryCount) trace.push({ stage: "history", message: `上下文预算裁去 ${history.droppedHistoryCount} 条历史` });
  const result: Array<{ role: Role; content: string }> = [];
  const emit = (block: Block) => {
    if (!block.content.trim()) return;
    const joins = "\n".repeat(block.item?.joins ?? 0);
    result.push({ role: block.role, content: block.content + joins });
    pushLayer(block.name, block.content + joins, block.item);
  };
  for (const block of beforeHistory) emit(block);
  const depthEntries: Array<{ depth: number; role: Role; content: string; name: string; order: number; injectionOrder?: number; mergeable?: boolean }> = [
    ...depthWorld.map((e, i) => ({ depth: Math.max(0, Math.floor(e.depth ?? 4)), role: e.role ?? "system", content: e.content, name: "world_depth", order: e.order + i / 1000, injectionOrder: 100, mergeable: true })),
    ...depthItems.map((item, i) => {
      const isJailbreak = (item.identifier ?? item.id) === "jailbreak";
      const rawContent = isJailbreak && phi && !item.forbidOverrides ? phi :
        /^(authorNote|authorsNote)$/i.test(item.identifier ?? item.id) ? noteContent(item.content) : item.content;
      return { depth: Math.max(0, Math.floor(item.depth ?? 4)), role: item.role ?? "system", content: expand(rawContent), name: item.name, order: item.order + i / 1000, injectionOrder: item.injectionOrder ?? 100, mergeable: true };
    }),
  ];
  const extDp = (card.extensions?.depth_prompt && typeof card.extensions.depth_prompt === "object" ? card.extensions.depth_prompt : {}) as { prompt?: unknown; depth?: unknown; role?: unknown };
  const dpPrompt = card.depthPrompt?.prompt ?? (typeof extDp.prompt === "string" ? extDp.prompt : "");
  if (dpPrompt.trim()) {
    const dpDepth = card.depthPrompt?.depth ?? (typeof extDp.depth === "number" ? extDp.depth : 4);
    const dpRole = card.depthPrompt?.role ?? (extDp.role === "user" || extDp.role === "assistant" || extDp.role === "system" ? extDp.role : "system");
    depthEntries.push({ depth: Math.max(0, Math.floor(dpDepth)), role: dpRole, content: expand(dpPrompt), name: "depth_prompt", order: 5000 });
  }
  if (phiFallbackDepth) {
    depthEntries.push({ depth: 0, role: "system", content: expand(phi), name: "jailbreak", order: 20000 });
  }
  if (note?.content.trim()) depthEntries.push({ depth: Math.max(0, note.depth), role: "system", content: expand(note.content), name: "author_note", order: 10000 });
  if (depthPersona) depthEntries.push({ depth: Math.max(0, input.personaDepth ?? 4), role: "system", content: depthPersona, name: "persona", order: 10001 });
  const roleRank: Record<Role, number> = { system: 0, user: 1, assistant: 2 };
  const insertDepth = (index: number) => {
    const batch = depthEntries
      .filter(e => Math.max(0, kept.length - e.depth) === index && e.content.trim())
      .sort((a, b) =>
        (b.injectionOrder ?? 100) - (a.injectionOrder ?? 100) ||
        roleRank[a.role] - roleRank[b.role] ||
        a.depth - b.depth || a.order - b.order);
    const emitted: Array<{ entry: (typeof batch)[number] }> = [];
    for (const entry of batch) {
      const last = emitted.at(-1);
      if (entry.mergeable && last && last.entry.mergeable && last.entry.role === entry.role &&
        (last.entry.injectionOrder ?? 100) === (entry.injectionOrder ?? 100)) {
        const lastIndex = emitted.length - 1;
        result.slice(-emitted.length)[lastIndex].content += "\n" + entry.content;
      } else {
        result.push({ role: entry.role, content: entry.content });
        emitted.push({ entry });
      }
      pushLayer(entry.name, entry.content);
    }
  };
  for (let i = 0; i < kept.length && historyIndex >= 0; i++) {
    insertDepth(i);
    if (kept[i].promptInstruction?.trim()) result.push({ role: "system", content: kept[i].promptInstruction! });
    result.push({ role: kept[i].role, content: kept[i].content });
  }
  if (historyIndex >= 0) insertDepth(kept.length);
  for (const block of afterHistory) emit(block);
  if (historyIndex < 0) insertDepth(0);
  const totalTokens = result.reduce((n, m) => n + countTokens(m.content, modelName) + 4, 0);
  if (totalTokens > budgetTokens) trace.push({ stage: "budget", message: `固定提示词超出预算 ${totalTokens - budgetTokens} tokens` });
  trace.push({ stage: "ordering", message: `按 ${preset.items?.length ? "预设条目顺序" : "兼容预设顺序"} 组装 ${result.length} 条消息` });
  return { messages: result, layers, totalTokens, budgetTokens, droppedHistoryCount: history.droppedHistoryCount,
    tokenizer: tokenizerLabel(modelName, preset.tokenizer), diagnostics, trace, worldEffects: world.effects,
    worldDiagnostics: preset.worldInfo.map(e => ({ id: e.id, title: e.title || e.keys.join(", ") || e.id, selected: world.selected.some(s => s.id === e.id), reason: world.reasons.get(e.id) ?? (world.selected.some(s => s.id === e.id) ? "已注入" : "未命中"), tokens: countTokens(expand(e.content), modelName), position: e.position ?? "afterCharacter", constant: e.constant === true, enabled: e.enabled !== false })) };
}
