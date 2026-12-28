/** 叙事阻尼器（#11）：生成前由后台决策模型预审玩家行动与设定/状态冲突，产出约束指引注入正文提示词（纯函数）。 */

export type DamperMode = "loose" | "standard" | "strict";

export interface DamperVerdict {
  verdict: "pass" | "soften" | "rewrite";
  severity: number;
  conflicts: string[];
  guidance: string;
}

export interface DamperOutcome {
  action: "pass" | "apply";
  promptBlock?: string;
  summary: string;
  verdict: DamperVerdict;
}

export const DAMPER_MODE_LABEL: Record<DamperMode, string> = {
  loose: "宽松（只拦严重越界）",
  standard: "标准（拦截明显冲突）",
  strict: "严格（细纠状态/OOC）",
};

export function normalizeDamperMode(raw: unknown): DamperMode {
  return raw === "loose" || raw === "strict" ? raw : "standard";
}

function clampSeverity(value: unknown): number {
  const n = Number(value);
  if (!Number.isFinite(n)) return 0;
  return Math.max(0, Math.min(100, Math.round(n)));
}

function cleanStr(value: unknown, max: number): string {
  return typeof value === "string" ? value.replace(/\s+/g, " ").trim().slice(0, max) : "";
}

export function parseDamperOutput(raw: string): DamperVerdict {
  const cleaned = raw.replace(/<think(?:ing)?\b[^>]*>[\s\S]*?<\/think(?:ing)?>/gi, "").replace(/```(?:json)?/gi, "");
  const start = cleaned.indexOf("{");
  const end = cleaned.lastIndexOf("}");
  if (start < 0 || end <= start) throw new Error("叙事阻尼器未返回有效 JSON");
  let parsed: unknown;
  try {
    parsed = JSON.parse(cleaned.slice(start, end + 1));
  } catch {
    throw new Error("叙事阻尼器 JSON 解析失败");
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error("叙事阻尼器返回格式不正确");
  const obj = parsed as Record<string, unknown>;
  const severity = clampSeverity(obj.severity ?? obj.risk ?? obj.score);
  const rawVerdict = String(obj.verdict ?? obj.action ?? obj.decision ?? "").toLowerCase();
  const verdict: DamperVerdict["verdict"] =
    rawVerdict === "pass" || rawVerdict === "allow" || rawVerdict === "ok" ? "pass"
      : rawVerdict === "rewrite" || rawVerdict === "block" || rawVerdict === "rewrite_input" ? "rewrite"
        : rawVerdict === "soften" || rawVerdict === "guide" || rawVerdict === "constrain" ? "soften"
          : severity >= 70 ? "rewrite" : severity >= 35 ? "soften" : "pass";
  const conflictsRaw = Array.isArray(obj.conflicts) ? obj.conflicts : (obj.conflict ? [obj.conflict] : []);
  const conflicts = conflictsRaw.map(c => cleanStr(c, 120)).filter(Boolean).slice(0, 5);
  const guidance = cleanStr(obj.guidance ?? obj.constraint ?? obj.hint ?? obj.directive, 600);
  return { verdict, severity, conflicts, guidance };
}

/** 根据严格度把模型裁定映射为是否注入阻尼约束。 */
export function evaluateDamperVerdict(verdict: DamperVerdict, modeInput: unknown): DamperOutcome {
  const mode = normalizeDamperMode(modeInput);
  const shouldApply = mode === "loose"
    ? verdict.verdict === "rewrite"
    : mode === "strict"
      ? (verdict.verdict !== "pass" || verdict.severity >= 25)
      : verdict.verdict !== "pass";
  if (!shouldApply) {
    return {
      action: "pass",
      summary: `阻尼放行 · 风险度 ${verdict.severity}`,
      verdict,
    };
  }
  const guidance = verdict.guidance || (verdict.conflicts.length
    ? `避免以下设定冲突自然产生逻辑跳跃：${verdict.conflicts.join("；")}。让玩家行动遇到合理阻力或部分奏效，而非无条件成功。`
    : "保持角色能力与世界规则一致，夸张或越界的行动应产生符合设定的现实阻力、代价或有限结果。");
  const conflictsLine = verdict.conflicts.length ? `\n需要规避的冲突点：${verdict.conflicts.map(c => `「${c}」`).join("、")}` : "";
  const levelLabel = verdict.verdict === "rewrite" ? "强约束" : "修正约束";
  const promptBlock = [
    "<narrative_damper>",
    `【叙事阻尼裁定 · ${levelLabel} · 风险度 ${verdict.severity}】`,
    "以下为生成前的设定一致性裁定。请在不向读者提及本裁定存在的前提下，让正文自然符合这些边界：玩家行动可以遇到现实阻力、失败、部分奏效或产生代价，不要生硬拒绝扮演，也不要无条件满足违背设定的结果。",
    guidance,
    conflictsLine,
    "</narrative_damper>",
  ].filter(Boolean).join("\n");
  return {
    action: "apply",
    promptBlock,
    summary: `已阻尼（${verdict.severity}）${verdict.conflicts[0] ? `：${verdict.conflicts[0].slice(0, 24)}` : ""}`,
    verdict,
  };
}

export function buildDamperPrompt(input: {
  mode: DamperMode;
  userInput: string;
  characterName: string;
  userName: string;
  cardDescription?: string;
  cardPersonality?: string;
  recentStory: Array<{ role: string; content: string }>;
  mvuSummary?: string;
  activeGuide?: string;
}): Array<{ role: "system" | "user"; content: string }> {
  const strictRule = input.mode === "loose"
    ? "严格度【宽松】：日常夸张、戏剧化夸张或喜剧桥段一律放行（pass）；只有彻底无视物理/魔法规则、直接跳过所有困难瞬间达成终极目标、严重违背核心数值能力的行动才判 rewrite。"
    : input.mode === "strict"
      ? "严格度【严格】：除严重冲突外，轻微的状态不符（如重伤却健步如飞、已离开场景却隔空互动、性格明显 OOC 的极端反差）也判 soften 并给出衔接约束。"
      : "严格度【标准】：合理的智斗、有代价的冒险、符合角色底牌的能力表现均放行（pass）；明显违背当前数值状态/场景位置/已确立事实的行动判 soften 或 rewrite。";
  const system = [
    "你是互动叙事游戏的「叙事阻尼器」决策模型，负责在正文生成前做设定一致性裁定（像跑团主持人审查玩家宣言是否合法/合理）。",
    "你的职责不是替玩家决定想做什么，而是判断该行动在当前世界规则、角色能力数值和既有剧情事实下能否无条件实现，并给正文模型一条让剧情既尊重玩家意图又合乎设定的执行约束。",
    strictRule,
    "verdict 取值：pass=可直接照玩家意图写；soften=玩家行动可尝试但需受现实约束/部分奏效/有阻力；rewrite=严重违背设定或状态，需按设定修正实际产生的效果。",
    "只输出一个 JSON 对象（不要 markdown 围栏、不要解释）：",
    '{"verdict":"pass|soften|rewrite","severity":0,"conflicts":["冲突点简述"],"guidance":"给正文模型的具体执行约束（100字内；verdict 为 pass 时留空字符串）"}',
    "severity 为 0-100 整数风险度。",
  ].join("\n");
  const storyLines = input.recentStory.slice(-4).map(m => `${m.role === "user" ? input.userName : m.role === "assistant" ? input.characterName : "旁白"}：${m.content.slice(0, 800)}`);
  const user = [
    `玩家角色：${input.userName}，故事角色：${input.characterName}`,
    input.cardDescription ? `角色卡摘要：${input.cardDescription.slice(0, 900)}` : "",
    input.cardPersonality ? `角色性格：${input.cardPersonality.slice(0, 400)}` : "",
    input.mvuSummary ? `当前 MVU 状态变量：\n${input.mvuSummary.slice(0, 1000)}` : "",
    input.activeGuide ? `当前剧情阶段目标：${input.activeGuide.slice(0, 200)}` : "",
    storyLines.length ? `最近剧情：\n${storyLines.join("\n")}` : "",
    `\n【玩家本轮行动宣言】\n${input.userInput.slice(0, 1500)}\n\n请输出裁定 JSON。`,
  ].filter(Boolean).join("\n");
  return [{ role: "system", content: system }, { role: "user", content: user }];
}
