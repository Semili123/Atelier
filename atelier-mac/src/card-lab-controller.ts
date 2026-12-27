/** AI 改卡工作台与卡片体检控制器：体检缓存、后台 Patch 生成预览、确认写回（自动存卡版本快照）。 */
import type { CardAuditReport, CardPatchOperation, CharacterCard } from "../../atelier-core/src/types.ts";
import {
  applyCardPatchOps, appendCardFieldQuick, auditCharacterCard, buildCardPatchPrompt, parseCardPatchOutput,
} from "../../atelier-core/src/card-lab.ts";
import type { CompleteRequestFn } from "./background-llm.ts";
import { completeWithModel } from "./background-llm.ts";
import { state, scheduleSave } from "./app-state.ts";
import { render, showToast } from "./app-render.ts";
import { recordCardVersion } from "./card-versions.ts";
import { nowIso } from "./state.ts";

export interface PendingCardPatch {
  cardId: string;
  cardName: string;
  summary: string;
  operations: CardPatchOperation[];
  preview: Array<{ path: string; op: string; beforePreview: string; afterPreview: string }>;
  mode: "custom" | "polish-style" | "fix-audit";
}

const pendingByChar = new Map<string, PendingCardPatch>();
const patchTokens = new Map<string, symbol>();

export function getPendingCardPatch(cardId: string): PendingCardPatch | undefined {
  return pendingByChar.get(cardId);
}

export function discardPendingCardPatch(cardId: string): void {
  pendingByChar.delete(cardId);
  render();
}

function shortVal(v: unknown): string {
  if (v === undefined) return "（不存在）";
  const s = typeof v === "string" ? v : JSON.stringify(v);
  return s.length > 140 ? `${s.slice(0, 140)}…` : s;
}

export function runCardAuditForCard(card: CharacterCard): CardAuditReport {
  return auditCharacterCard(card, { knownWorldBookIds: (state.worldBooks ?? []).map(b => b.id) });
}

export async function generateCardPatchPreview(
  card: CharacterCard,
  instruction: string,
  mode: PendingCardPatch["mode"] = "custom",
  opts: { request?: CompleteRequestFn } = {},
): Promise<boolean> {
  if (patchTokens.has(card.id)) { showToast("正在生成该卡的修改方案，请稍候…"); return false; }
  if (mode === "custom" && !instruction.trim()) { showToast("请先输入想改的内容，例如「把性格改得更外冷内热，并加一条她怕打雷的世界书」"); return false; }
  const token = Symbol("cardpatch");
  patchTokens.set(card.id, token);
  render();
  const route = resolveCardLabRoute();
  const request = opts.request ?? completeWithModel;
  try {
    const audit = mode === "fix-audit" ? runCardAuditForCard(card) : undefined;
    const raw = await request({
      ...route,
      messages: buildCardPatchPrompt({ card, instruction, mode, ...(audit ? { auditIssues: audit.issues } : {}) }),
      temperature: mode === "polish-style" ? 0.7 : 0.4,
      maxTokens: 5000,
      timeoutMs: 120_000,
    });
    if (patchTokens.get(card.id) !== token) return false;
    const parsed = parseCardPatchOutput(raw);
    // 用预演应用校验 Patch 合法并生成 before/after 预览（不写入真实卡片）
    const trial = applyCardPatchOps(card, parsed.operations);
    if (!trial.ok) throw new Error(`AI 给出的修改未通过安全校验：${trial.error}`);
    const preview = trial.changes.map(ch => ({
      path: ch.path, op: ch.op, beforePreview: shortVal(ch.before), afterPreview: shortVal(ch.after),
    }));
    pendingByChar.set(card.id, {
      cardId: card.id, cardName: card.name, summary: parsed.summary, operations: parsed.operations, preview, mode,
    });
    showToast(`已生成 ${preview.length} 处局部修改预览，确认无误后点击「写入角色卡」`);
    return true;
  } catch (error) {
    if (patchTokens.get(card.id) === token) showToast(error instanceof Error ? error.message : "生成改卡方案失败");
    return false;
  } finally {
    if (patchTokens.get(card.id) === token) patchTokens.delete(card.id);
    render();
  }
}

export function isCardPatchBusy(cardId: string): boolean {
  return patchTokens.has(cardId);
}

function resolveCardLabRoute() {
  // 后台模型（可在本局设置中独立指定）
  const session = Object.values(state.sessions ?? {}).find(s => s.characterId === state.activeCharacterId);
  const token = session?.play?.backgroundModelId?.trim() || "";
  if (token.includes("::")) {
    const [providerId, model] = token.split("::");
    return { providerId, model };
  }
  return { providerId: state.settings.activeProviderId, model: token || state.settings.activeModel };
}

function syncSourceDataForExport(next: CharacterCard): CharacterCard {
  const source = { ...(next.sourceData ?? {}) } as Record<string, unknown>;
  source.description = next.description;
  source.personality = next.personality;
  source.scenario = next.scenario;
  source.first_mes = next.firstMessage;
  source.mes_example = next.exampleDialogues.map(ex => `<START>\n${ex.trim()}\n`).join("\n");
  source.alternate_greetings = next.alternateGreetings ?? [];
  source.tags = next.tags;
  source.system_prompt = next.systemPromptOverride ?? next.promptConfig?.systemPrompt ?? "";
  source.post_history_instructions = next.postHistoryInstructions ?? next.promptConfig?.postHistoryInstructions ?? "";
  return { ...next, sourceData: source, updatedAt: nowIso() };
}

/** 确认写入：先为旧卡留档快照，再替换角色对象并记录新版本。 */
export function applyPendingCardPatch(cardId: string): { ok: boolean; error?: string } {
  const pending = pendingByChar.get(cardId);
  if (!pending) return { ok: false, error: "没有待确认的修改预览" };
  const index = state.characters.findIndex(c => c.id === cardId);
  if (index < 0) return { ok: false, error: "角色卡已不存在" };
  const original = state.characters[index];
  // 先记录旧版本（若与当前版本一致则复用），保证可一键回滚
  recordCardVersion(state, original, "ai-before", "AI 改卡前快照");
  const applied = applyCardPatchOps(original, pending.operations);
  if (!applied.ok) return { ok: false, error: applied.error };
  const next = syncSourceDataForExport(applied.card);
  state.characters[index] = next;
  recordCardVersion(state, next, "ai", pending.summary.slice(0, 24) || "AI 局部修改");
  pendingByChar.delete(cardId);
  scheduleSave();
  render();
  showToast(`已写入 ${applied.changes.length} 处修改并保存版本快照（可在角色编辑器版本记录中回滚）`);
  return { ok: true };
}

export function quickAppendToCard(cardId: string, field: "description" | "personality" | "scenario" | "exampleDialogues" | "alternateGreetings", text: string): boolean {
  const index = state.characters.findIndex(c => c.id === cardId);
  if (index < 0) return false;
  const res = appendCardFieldQuick(state.characters[index], field, text);
  if (!res.ok || !res.card) { showToast(res.error || "追加失败"); return false; }
  const next = syncSourceDataForExport(res.card);
  state.characters[index] = next;
  recordCardVersion(state, next, "quick-append", `快捷追加 ${field}`);
  scheduleSave();
  render();
  showToast("已追加到角色卡");
  return true;
}
