/** 自动检定闭环：解析正文模型输出的 <Check> 请求标记，本地真骰并构造权威结果续写（纯函数）。 */
import type { DiceRollRecord } from "./types.ts";
import { DICE_OUTCOME_LABEL, findNumericStatInMvu, formatDiceForContext, rollDiceCheck } from "./dice.ts";

export interface InlineCheckRequest {
  label: string;
  formula?: string;
  attributeName?: string;
  dc?: number;
  bonus?: number;
  advantage: "normal" | "adv" | "dis";
  reason?: string;
}

export const AUTO_CHECK_PROMPT_BLOCK = [
  "<auto_check_rule>",
  "本局已开启「自动检定」：当剧情遇到结果不确定、需要角色能力判定的关键行动（战斗命中、闪避、潜行、说服、探索机关、力量对抗等），不要自己在正文里编造成败结果。",
  "请在该行动即将见分晓的位置插入检定标签：<Check skill=\"属性名\" dc=\"15\" reason=\"动作简述\"/>（若需指定公式可用 <Check formula=\"1d20+4\" dc=\"15\" label=\"检定名\"/>，优势/劣势加 adv=\"adv\" 或 adv=\"dis\"）。",
  "插入标签后先停下不要写死最终成败（可以写到出手瞬间即收尾），系统会用真实骰子掷骰并自动接着把检定结果交给你续写。每轮最多插入 2 个检定，日常无风险行动不要检定。",
  "</auto_check_rule>",
].join("\n");

function attrString(attrs: string): Record<string, string> {
  const out: Record<string, string> = {};
  const re = /([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s/>]+))/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(attrs)) !== null) {
    out[m[1].toLowerCase()] = (m[2] ?? m[3] ?? m[4] ?? "").trim();
  }
  return out;
}

function toDc(v: unknown): number | undefined {
  const n = Number(v);
  return Number.isFinite(n) ? Math.max(-50, Math.min(100, Math.round(n))) : undefined;
}

function toBonus(v: unknown): number | undefined {
  const n = Number(v);
  return Number.isFinite(n) ? Math.max(-100, Math.min(100, Math.round(n))) : undefined;
}

function parseAdv(raw: unknown): "normal" | "adv" | "dis" {
  const s = String(raw ?? "").toLowerCase();
  if (s === "adv" || s === "advantage" || s === "优势") return "adv";
  if (s === "dis" || s === "disadv" || s === "disadvantage" || s === "劣势") return "dis";
  return "normal";
}

function buildRequestFromParts(raw: Record<string, unknown>, fallbackLabel = "属性检定"): InlineCheckRequest {
  const attributeName = String(raw.skill ?? raw.attr ?? raw.attribute ?? raw.attributeName ?? "").trim() || undefined;
  const label = String(raw.label ?? raw.name ?? raw.title ?? "").trim() || attributeName || fallbackLabel;
  const formula = String(raw.formula ?? raw.expr ?? raw.dice ?? "").trim() || undefined;
  const dc = toDc(raw.dc ?? raw.difficulty);
  const bonus = toBonus(raw.bonus);
  const reason = String(raw.reason ?? raw.note ?? "").trim() || undefined;
  return {
    label,
    ...(formula ? { formula } : {}),
    ...(attributeName ? { attributeName } : {}),
    ...(dc !== undefined ? { dc } : {}),
    ...(bonus !== undefined ? { bonus } : {}),
    advantage: parseAdv(raw.advantage ?? raw.adv ?? raw.mode),
    ...(reason ? { reason } : {}),
  };
}

/** 解析正文里的 <Check .../> 或 <Check>{...}</Check>，返回剥离标签后的干净正文与最多 3 个检定请求。 */
export function parseInlineChecks(text: string): { cleanedText: string; requests: InlineCheckRequest[] } {
  if (!text || !/<(?:check|检定)\b/i.test(text)) return { cleanedText: text, requests: [] };
  const requests: InlineCheckRequest[] = [];
  const cleaned = text.replace(/<(check|检定)\b([^>]*?)(?:\/>|>([\s\S]*?)<\/(?:check|检定)\s*>)/gi, (full, _tag: string, attrs: string, body?: string) => {
    if (requests.length >= 3) return "";
    const attrMap = attrString(attrs || "");
    const trimmedBody = (body ?? "").trim();
    let fromBody: Record<string, unknown> = {};
    if (trimmedBody) {
      const jsonStart = trimmedBody.indexOf("{");
      const jsonEnd = trimmedBody.lastIndexOf("}");
      if (jsonStart >= 0 && jsonEnd > jsonStart) {
        try {
          const j = JSON.parse(trimmedBody.slice(jsonStart, jsonEnd + 1));
          if (j && typeof j === "object" && !Array.isArray(j)) fromBody = j as Record<string, unknown>;
        } catch { /* 非 JSON 正文按文本处理 */ }
      }
      if (!Object.keys(fromBody).length) {
        if (/\d*d\d+/i.test(trimmedBody)) fromBody = { formula: trimmedBody };
        else fromBody = { reason: trimmedBody };
      }
    }
    const merged: Record<string, unknown> = { ...attrMap, ...fromBody };
    // 属性写法 <Check formula="..." dc="..."/> 与 <Check>1d20+3</Check> 统一入口。
    if (!merged.label && !merged.skill && !merged.attr && !merged.attribute) merged.label = "能力检定";
    requests.push(buildRequestFromParts(merged, "能力检定"));
    return "";
  });
  const cleanedText = cleaned.replace(/\n{3,}/g, "\n\n").trim();
  return { cleanedText, requests };
}

/** 对解析出的检定请求执行本地真实骰子（优先读 MVU statData 属性值算调整值）。 */
export function rollInlineChecks(
  statData: Record<string, unknown> | undefined,
  requests: InlineCheckRequest[],
  opts: { rng?: () => number } = {},
): Array<{ record: DiceRollRecord; reason?: string }> {
  const out: Array<{ record: DiceRollRecord; reason?: string }> = [];
  for (const req of requests.slice(0, 3)) {
    const found = !req.formula && req.attributeName ? findNumericStatInMvu(statData, req.attributeName) : null;
    const record = rollDiceCheck({
      label: req.label,
      ...(req.formula ? { formula: req.formula } : {}),
      ...(req.attributeName ? { attributeName: req.attributeName } : {}),
      ...(found ? { attributeValue: found.value } : {}),
      ...(req.dc !== undefined ? { dc: req.dc } : {}),
      ...(req.bonus !== undefined && !found ? { bonus: req.bonus } : {}),
      advantage: req.advantage,
      ...(opts.rng ? { rng: opts.rng } : {}),
    });
    out.push({ record, ...(req.reason ? { reason: req.reason } : {}) });
  }
  return out;
}

/** 自动检定完成后交给正文模型续写结果的上下文说明（通过 pendingGuidance 注入）。 */
export function buildAutoCheckContinuationGuidance(
  results: Array<{ record: DiceRollRecord; reason?: string }>,
): string {
  const lines = results.map(({ record, reason }) => {
    const outcomeText = record.outcome ? DICE_OUTCOME_LABEL[record.outcome] : (record.dc !== undefined ? (record.total >= record.dc ? "成功" : "失败") : `总点数 ${record.total}`);
    return `- ${reason ? `${reason}：` : ""}${record.label}，骰点 ${record.breakdown}${record.dc !== undefined ? ` 对 DC ${record.dc}` : ""} → ${outcomeText}`;
  });
  return [
    "【自动检定结果已出，请据此续写正文】",
    ...lines,
    "请紧接上段正文的悬念节点，严格根据以上真实检定成败写出行动造成的后果、角色反应与剧情推进（成功就写出成功的实际收益，失败就写出失败带来的阻力/代价/转折，不要重复刚才的出手描写，也不要再插入新的 <Check> 标签）。",
  ].join("\n");
}

/** 手动写入一条检定结果消息用的标准文本（与 formatDiceForContext 对齐并附检定缘由）。 */
export function formatAutoCheckCardContent(record: DiceRollRecord, reason?: string): string {
  return reason ? `（检定缘由：${reason}）\n${formatDiceForContext(record)}` : formatDiceForContext(record);
}
