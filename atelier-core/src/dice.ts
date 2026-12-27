/** AI 检定与命运之骰：确定性骰子/公式/属性检定引擎（纯函数，支持注入 rng 复现）。 */
import type { DiceRollRecord } from "./types.ts";

export interface DiceFormulaEval {
  formula: string;
  total: number;
  rolls: number[];
  breakdown: string;
}

type Token = { kind: "num"; value: number } | { kind: "op"; value: string };

type AstNode =
  | { type: "num"; value: number }
  | { type: "unary"; sign: 1 | -1; child: AstNode }
  | { type: "bin"; op: "+" | "-" | "*" | "/"; left: AstNode; right: AstNode }
  | { type: "dice"; count: number; sides: number; keepMode?: "kh" | "kl"; keepCount: number };

function tokenizeFormula(input: string): Token[] {
  const raw = input.trim().toLowerCase().replace(/\s+/g, "");
  if (!raw || raw.length > 80) throw new Error("骰子公式为空或超过 80 字符");
  const tokens: Token[] = [];
  let i = 0;
  while (i < raw.length) {
    const ch = raw[i];
    if (/[0-9]/.test(ch)) {
      let j = i;
      while (j < raw.length && /[0-9.]/.test(raw[j])) j++;
      const n = Number(raw.slice(i, j));
      if (!Number.isFinite(n)) throw new Error(`无效数字：${raw.slice(i, j)}`);
      tokens.push({ kind: "num", value: n });
      i = j;
    } else if (raw.startsWith("kh", i)) {
      tokens.push({ kind: "op", value: "kh" }); i += 2;
    } else if (raw.startsWith("kl", i)) {
      tokens.push({ kind: "op", value: "kl" }); i += 2;
    } else if (ch === "d") {
      tokens.push({ kind: "op", value: "d" }); i += 1;
    } else if ("+-*/()".includes(ch)) {
      tokens.push({ kind: "op", value: ch }); i += 1;
    } else {
      throw new Error(`公式包含无法识别的字符「${ch}」`);
    }
  }
  return tokens;
}

function parseAst(tokens: Token[]): AstNode {
  let pos = 0;
  let diceBudget = 0;
  let depth = 0;

  const peek = () => tokens[pos];
  const eatOp = (v: string) => {
    const t = tokens[pos];
    if (t?.kind === "op" && t.value === v) { pos++; return true; }
    return false;
  };

  function parseExpr(): AstNode {
    if (++depth > 20) throw new Error("公式嵌套过深");
    let left = parseTerm();
    while (peek()?.kind === "op" && (peek() as { value: string }).value.match(/^[+-]$/)) {
      const op = (tokens[pos++] as { value: "+" | "-" }).value;
      left = { type: "bin", op, left, right: parseTerm() };
    }
    depth--;
    return left;
  }

  function parseTerm(): AstNode {
    let left = parseFactor();
    while (peek()?.kind === "op" && (peek() as { value: string }).value.match(/^[*\/]$/)) {
      const op = (tokens[pos++] as { value: "*" | "/" }).value;
      left = { type: "bin", op, left, right: parseFactor() };
    }
    return left;
  }

  function parseFactor(): AstNode {
    if (eatOp("-")) return { type: "unary", sign: -1, child: parseFactor() };
    if (eatOp("+")) return { type: "unary", sign: 1, child: parseFactor() };
    return parsePrimary();
  }

  function parsePrimary(): AstNode {
    if (eatOp("(")) {
      const inner = parseExpr();
      if (!eatOp(")")) throw new Error("公式缺少右括号 )");
      return inner;
    }
    let countNode: number | undefined;
    if (peek()?.kind === "num") {
      countNode = (tokens[pos++] as { value: number }).value;
    }
    if (eatOp("d")) {
      const count = countNode ?? 1;
      const sideTok = tokens[pos++];
      if (!sideTok || sideTok.kind !== "num") throw new Error("字母 d 后必须写骰子面数，如 1d20");
      const sides = sideTok.value;
      if (!Number.isInteger(count) || count < 1 || count > 50) throw new Error(`骰子颗数须为 1–50 的整数（当前 ${count}）`);
      if (!Number.isInteger(sides) || sides < 2 || sides > 10000) throw new Error(`骰子面数须为 2–10000 的整数（当前 ${sides}）`);
      diceBudget += count;
      if (diceBudget > 200) throw new Error("单条公式掷骰总数不能超过 200 颗");
      let keepMode: "kh" | "kl" | undefined;
      let keepCount = count;
      if (eatOp("kh")) {
        keepMode = "kh";
        keepCount = parseKeepCount();
      } else if (eatOp("kl")) {
        keepMode = "kl";
        keepCount = parseKeepCount();
      }
      return { type: "dice", count, sides, ...(keepMode ? { keepMode, keepCount } : { keepCount: count }) };
    }
    if (countNode !== undefined) return { type: "num", value: countNode };
    throw new Error("公式结构不完整，示例：1d20+5 或 2d20kh1+3");
  }

  function parseKeepCount(): number {
    const t = tokens[pos++];
    if (!t || t.kind !== "num" || !Number.isInteger(t.value) || t.value < 1 || t.value > 50) {
      throw new Error("kh/kl 后需跟 1–50 的保留颗数");
    }
    return t.value;
  }

  const ast = parseExpr();
  if (pos !== tokens.length) throw new Error("公式末尾有多余内容");
  return ast;
}

function evalAst(node: AstNode, rng: () => number, allRolls: number[], budget: { ops: number }): number {
  if (++budget.ops > 1000) throw new Error("公式运算步骤过多");
  switch (node.type) {
    case "num": return node.value;
    case "unary": return node.sign * evalAst(node.child, rng, allRolls, budget);
    case "bin": {
      const l = evalAst(node.left, rng, allRolls, budget);
      const r = evalAst(node.right, rng, allRolls, budget);
      const v = node.op === "+" ? l + r : node.op === "-" ? l - r : node.op === "*" ? l * r : l / r;
      if (!Number.isFinite(v)) throw new Error("公式运算结果超出有效数值范围");
      return v;
    }
    case "dice": {
      const values: number[] = [];
      for (let i = 0; i < node.count; i++) {
        const u = rng();
        const clamped = Math.min(0.999999999999, Math.max(0, Number.isFinite(u) ? u : 0));
        const face = Math.floor(clamped * node.sides) + 1;
        values.push(face);
        allRolls.push(face);
      }
      if (node.keepMode === "kh") {
        return [...values].sort((a, b) => b - a).slice(0, node.keepCount).reduce((a, b) => a + b, 0);
      }
      if (node.keepMode === "kl") {
        return [...values].sort((a, b) => a - b).slice(0, node.keepCount).reduce((a, b) => a + b, 0);
      }
      return values.reduce((a, b) => a + b, 0);
    }
  }
}

/** 解析并掷一次公式（支持 NdM、kh/kl 保留高低、四则运算与括号），纯函数可注入 rng。 */
export function rollDiceFormula(formula: string, rng: () => number = Math.random): DiceFormulaEval {
  const ast = parseAst(tokenizeFormula(formula));
  const rolls: number[] = [];
  const rawTotal = evalAst(ast, rng, rolls, { ops: 0 });
  const total = Math.round(rawTotal * 1e6) / 1e6;
  const cleanFormula = formula.trim().replace(/\s+/g, "");
  const hasKeep = cleanFormula.includes("kh") || cleanFormula.includes("kl");
  const breakdown = rolls.length ? `${cleanFormula} → [${rolls.join(", ")}]${hasKeep ? "（取保留骰之和）" : ""} = ${total}` : `${cleanFormula} = ${total}`;
  return { formula: cleanFormula, total, rolls, breakdown };
}

/** 在 MVU 变量树中按属性名递归查找数值（优先精确键名，其次包含键名）。 */
export function findNumericStatInMvu(statData: Record<string, unknown> | undefined, attrName: string): { value: number; path: string } | null {
  if (!statData || !attrName.trim()) return null;
  const target = attrName.trim().toLowerCase();
  let exact: { value: number; path: string } | undefined;
  let partial: { value: number; path: string } | undefined;
  const walk = (obj: Record<string, unknown>, prefix: string, depth: number) => {
    if (depth > 4 || (exact && partial)) return;
    for (const [k, v] of Object.entries(obj)) {
      const path = `${prefix}/${k}`;
      const kl = k.toLowerCase();
      if (typeof v === "number" && Number.isFinite(v)) {
        if (kl === target && !exact) exact = { value: v, path };
        else if (kl.includes(target) && !partial) partial = { value: v, path };
      } else if (v && typeof v === "object" && !Array.isArray(v)) {
        walk(v as Record<string, unknown>, path, depth + 1);
      }
    }
  };
  walk(statData, "", 0);
  return exact ?? partial ?? null;
}

export interface DiceCheckInput {
  label?: string;
  formula?: string;
  attributeName?: string;
  attributeValue?: number;
  dc?: number;
  bonus?: number;
  advantage?: "normal" | "adv" | "dis";
  rng?: () => number;
  id?: string;
  now?: string;
}

/** 执行一次属性/公式检定：属性值按 D20 调整值 floor((属性-10)/2) 计算，DC 判定成败，自然 20 大成功、自然 1 大失败。 */
export function rollDiceCheck(input: DiceCheckInput): DiceRollRecord {
  const adv = input.advantage ?? "normal";
  let formula = input.formula?.trim() || "1d20";
  let detail = "";
  let isD20Check = false;
  if (input.attributeValue !== undefined && Number.isFinite(input.attributeValue)) {
    const mod = Math.floor((input.attributeValue - 10) / 2) + Math.round(input.bonus ?? 0);
    const base = adv === "adv" ? "2d20kh1" : adv === "dis" ? "2d20kl1" : "1d20";
    formula = `${base}${mod !== 0 ? `${mod > 0 ? "+" : ""}${mod}` : ""}`;
    isD20Check = true;
    detail = `${input.attributeName || "属性"} ${input.attributeValue} → 调整值 ${mod >= 0 ? "+" : ""}${mod}${input.dc !== undefined ? `，难度 DC ${input.dc}` : ""}`;
  } else if (/^(\d*)d20/i.test(formula)) {
    isD20Check = true;
    if (input.dc !== undefined) detail = `难度 DC ${input.dc}`;
  }
  const result = rollDiceFormula(formula, input.rng);
  let nat: number | undefined;
  if (isD20Check && result.rolls.length) {
    nat = adv === "adv" ? Math.max(...result.rolls) : adv === "dis" ? Math.min(...result.rolls) : result.rolls[0];
  }
  let outcome: DiceRollRecord["outcome"];
  if (isD20Check && nat === 20) outcome = "critical";
  else if (isD20Check && nat === 1) outcome = "fumble";
  else if (input.dc !== undefined && Number.isFinite(input.dc)) outcome = result.total >= input.dc ? "success" : "failure";
  const label = input.label?.trim() || input.attributeName?.trim() || (input.dc !== undefined ? `属性检定 DC ${input.dc}` : "骰子检定");
  return {
    id: input.id || `dice-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 7)}`,
    label,
    formula: result.formula,
    rolls: result.rolls,
    total: result.total,
    breakdown: result.breakdown,
    ...(input.attributeName ? { attributeName: input.attributeName } : {}),
    ...(input.attributeValue !== undefined ? { attributeValue: input.attributeValue } : {}),
    ...(input.dc !== undefined && Number.isFinite(input.dc) ? { dc: input.dc } : {}),
    ...(outcome ? { outcome } : {}),
    ...(detail ? { detail } : {}),
    createdAt: input.now || new Date().toISOString(),
  };
}

export const DICE_OUTCOME_LABEL: Record<NonNullable<DiceRollRecord["outcome"]>, string> = {
  critical: "大成功",
  success: "检定成功",
  failure: "检定失败",
  fumble: "大失败",
};

/** 写入模型上下文的权威检定结果文本。 */
export function formatDiceForContext(record: DiceRollRecord): string {
  const outcome = record.outcome ? `，判定结果：${DICE_OUTCOME_LABEL[record.outcome]}` : "";
  return `【命运检定结果】${record.label}：掷骰 ${record.breakdown}${record.dc !== undefined ? `（DC ${record.dc}）` : ""}${outcome}。请在接下来的叙事中真实遵循这一检定结果，不要改写或重骰。`;
}

function escapeHtmlLocal(text: string): string {
  return text.replace(/[&<>"']/g, ch => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[ch]!);
}

/** 聊天消息内的检定结果卡 HTML。 */
export function renderDiceCardHtml(record: DiceRollRecord): string {
  const badge = record.outcome ? `<span class="dice-outcome ${record.outcome}">${DICE_OUTCOME_LABEL[record.outcome]}</span>` : "";
  const dc = record.dc !== undefined ? `<span class="dice-dc">DC ${record.dc}</span>` : "";
  return `<div class="dice-card outcome-${escapeHtmlLocal(record.outcome ?? "plain")}">
    <div class="dice-card-head"><span class="dice-icon">🎲</span><strong>${escapeHtmlLocal(record.label)}</strong>${badge}${dc}</div>
    <div class="dice-card-body"><span class="dice-total">${record.total}</span><div class="dice-detail">
      <div class="dice-formula">${escapeHtmlLocal(record.breakdown)}</div>
      ${record.detail ? `<div class="dice-sub">${escapeHtmlLocal(record.detail)}</div>` : ""}
    </div></div>
  </div>`;
}
