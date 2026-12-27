/** MVU 变量结算事务、解析与状态面板视图模型（纯函数）。 */
import type { ChatMessage, MvuChange, MvuPatchOperation, MvuReceipt } from "./types.ts";

const FORBIDDEN_KEYS = new Set(["__proto__", "prototype", "constructor"]);
const MAX_OPS = 100;
const MAX_JSON_BYTES = 64 * 1024;
const MAX_DEPTH = 12;

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

export function escapePointerSegment(segment: string): string {
  return segment.replace(/~/g, "~0").replace(/\//g, "~1");
}

function decodeSegment(segment: string): string {
  return segment.replace(/~1/g, "/").replace(/~0/g, "~");
}

/** 归一化模型给的路径：统一补上 /stat_data 前缀并解码 ~0/~1。 */
export function normalizeMvuPointer(rawPath: string): { pointer: string; segments: string[] } {
  const raw = rawPath.trim();
  if (!raw.startsWith("/")) throw new Error(`变量路径必须以 / 开头：${rawPath}`);
  if (raw.length > 300) throw new Error(`变量路径过长：${raw.slice(0, 40)}…`);
  let segments = raw.split("/").slice(1).filter(s => s.length > 0).map(decodeSegment);
  if (segments.some(s => FORBIDDEN_KEYS.has(s))) throw new Error(`路径包含保留字段名：${raw}`);
  if (segments[0] !== "stat_data") segments = ["stat_data", ...segments];
  if (segments.length < 2) throw new Error("不能直接删除整个 stat_data 根对象");
  if (segments.length - 1 > MAX_DEPTH) throw new Error(`变量嵌套过深：${raw}`);
  return { pointer: "/" + segments.map(escapePointerSegment).join("/"), segments };
}

function isIndexKey(key: string, arr: unknown[]): boolean {
  if (!/^\d+$/.test(key)) return false;
  const n = Number(key);
  return Number.isInteger(n) && n >= 0 && n <= arr.length + 10;
}

function cloneValue(v: unknown): unknown {
  return v === undefined ? undefined : structuredClone(v);
}

function shallowEqualJson(a: unknown, b: unknown): boolean {
  if (a === b) return true;
  try { return JSON.stringify(a) === JSON.stringify(b); } catch { return false; }
}

export type MvuApplyResult =
  | { ok: true; next: Record<string, unknown>; changes: MvuChange[] }
  | { ok: false; error: string };

/** 原子事务：全部 operation 在副本上通过校验后才返回新对象；任何一步出错则原状态不变。 */
export function applyMvuPatches(currentStatData: Record<string, unknown>, inputOps: unknown, maxJsonBytes = MAX_JSON_BYTES): MvuApplyResult {
  if (!Array.isArray(inputOps)) return { ok: false, error: "结算结果不是 operation 数组" };
  if (inputOps.length > MAX_OPS) return { ok: false, error: `单轮变量操作过多（${inputOps.length} > ${MAX_OPS}）` };
  try {
    const root: Record<string, unknown> = { stat_data: structuredClone(isPlainObject(currentStatData) ? currentStatData : {}) };
    const changes: MvuChange[] = [];
    for (let i = 0; i < inputOps.length; i++) {
      const raw = inputOps[i];
      if (!isPlainObject(raw) || typeof raw.op !== "string" || typeof raw.path !== "string") {
        throw new Error(`第 ${i + 1} 条操作缺少合法的 op/path`);
      }
      const op = raw.op.trim().toLowerCase();
      if (!["add", "replace", "remove", "delta"].includes(op)) {
        throw new Error(`不支持的操作类型：${raw.op}`);
      }
      const { segments } = normalizeMvuPointer(raw.path);
      const statSegments = segments.slice(1);
      const value = raw.value;
      if (op !== "remove" && value === undefined) throw new Error(`${segments.join("/")} 缺少 value`);

      const last = statSegments[statSegments.length - 1];
      let container: Record<string, unknown> | unknown[] = root.stat_data as Record<string, unknown>;
      let missingParent = false;
      for (const key of statSegments.slice(0, -1)) {
        if (!isPlainObject(container) && !Array.isArray(container)) { missingParent = true; break; }
        const child: unknown = Array.isArray(container)
          ? (isIndexKey(key, container) ? container[Number(key)] : undefined)
          : (container as Record<string, unknown>)[key];
        if (child === undefined) {
          if (op === "remove") { missingParent = true; break; }
          const created: Record<string, unknown> = {};
          if (Array.isArray(container)) {
            if (!isIndexKey(key, container)) throw new Error(`数组下标非法：${key}`);
            container[Number(key)] = created;
          } else {
            (container as Record<string, unknown>)[key] = created;
          }
          container = created;
        } else {
          if (!isPlainObject(child) && !Array.isArray(child)) throw new Error(`父路径存在非对象值，无法写入：${raw.path}`);
          container = child;
        }
      }
      if (missingParent) continue;

      const readBefore = () => Array.isArray(container)
        ? container[Number(last)]
        : (container as Record<string, unknown>)[last];
      const before = cloneValue(readBefore());

      if (op === "remove") {
        if (Array.isArray(container)) {
          if (!isIndexKey(last, container) || Number(last) >= container.length) continue;
          container.splice(Number(last), 1);
        } else {
          if (!(last in container)) continue;
          delete (container as Record<string, unknown>)[last];
        }
        changes.push({ path: normalizeMvuPointer(raw.path).pointer, op: "remove", before, after: undefined });
        continue;
      }

      if (op === "delta") {
        if (typeof value !== "number" || !Number.isFinite(value)) throw new Error(`delta 增量必须是数字：${raw.path}`);
        const baseNum = before === undefined ? 0 : Number(before);
        if (!Number.isFinite(baseNum)) throw new Error(`delta 目标当前值不是数字：${raw.path}`);
        const after = Math.round((baseNum + value) * 1e6) / 1e6;
        if (Array.isArray(container)) container[Number(last)] = after;
        else (container as Record<string, unknown>)[last] = after;
        if (!shallowEqualJson(before, after)) changes.push({ path: normalizeMvuPointer(raw.path).pointer, op: "delta", before, after });
        continue;
      }

      if (Array.isArray(container)) {
        if (last === "-" && op === "add") {
          container.push(cloneValue(value));
        } else {
          if (!isIndexKey(last, container)) throw new Error(`数组下标非法：${last}`);
          const idx = Number(last);
          if (op === "add" || idx >= container.length) container.splice(Math.min(idx, container.length), 0, cloneValue(value));
          else container[idx] = cloneValue(value);
        }
      } else {
        (container as Record<string, unknown>)[last] = cloneValue(value);
      }
      const after = cloneValue(readBefore());
      if (!shallowEqualJson(before, after)) {
        changes.push({ path: normalizeMvuPointer(raw.path).pointer, op: before === undefined ? "add" : "replace", before, after });
      }
    }
    const json = JSON.stringify(root.stat_data);
    if (new TextEncoder().encode(json).length > maxJsonBytes) {
      return { ok: false, error: `变量总量超过上限（${Math.round(maxJsonBytes / 1024)} KB），已拒绝本次写入` };
    }
    return { ok: true, next: root.stat_data as Record<string, unknown>, changes };
  } catch (error) {
    return { ok: false, error: error instanceof Error ? error.message : String(error) };
  }
}

/** 解析后台模型输出的 <UpdateVariable><analysis>…</analysis><JSONPatch>[…]</JSONPatch></UpdateVariable> 或纯 JSON。 */
export function parseMvuModelOutput(raw: string): { analysis?: string; operations: MvuPatchOperation[] } {
  const text = raw.replace(/<think>[\s\S]*?<\/think>/gi, "").trim();
  const analysisMatch = text.match(/<analysis>([\s\S]*?)<\/analysis>/i);
  const analysis = analysisMatch ? analysisMatch[1].replace(/\s+/g, " ").trim().slice(0, 240) : undefined;

  const candidates: string[] = [];
  const tagMatch = text.match(/<JSONPatch>([\s\S]*?)<\/JSONPatch>/i);
  if (tagMatch) candidates.push(tagMatch[1]);
  for (const fence of text.matchAll(/```(?:json|JSON)?\s*([\s\S]*?)```/g)) candidates.push(fence[1]);
  candidates.push(text);

  let parsed: unknown = null;
  let found = false;
  for (const candidate of candidates) {
    const c = candidate.trim();
    const starts = [c.indexOf("["), c.indexOf("{")].filter(i => i >= 0).sort((a, b) => a - b);
    if (!starts.length) continue;
    const first = starts[0];
    const closer = c[first] === "[" ? "]" : "}";
    const last = c.lastIndexOf(closer);
    if (last <= first) continue;
    try {
      parsed = JSON.parse(c.slice(first, last + 1));
      found = true;
      break;
    } catch { /* try next candidate */ }
  }
  if (!found) throw new Error("结算模型未返回可解析的 JSON Patch，请检查后台模型或重试。");

  const list: unknown[] = Array.isArray(parsed)
    ? parsed
    : isPlainObject(parsed) && Array.isArray(parsed.operations)
      ? parsed.operations
      : isPlainObject(parsed) && Array.isArray(parsed.ops)
        ? parsed.ops
        : isPlainObject(parsed) && typeof parsed.op === "string"
          ? [parsed]
          : [];
  if (!Array.isArray(parsed) && !list.length && !(isPlainObject(parsed) && ("operations" in parsed || "ops" in parsed))) {
    throw new Error("结算模型返回的 JSON 不是 Patch 操作数组。");
  }
  const operations: MvuPatchOperation[] = list.map((item, idx) => {
    if (!isPlainObject(item) || typeof item.op !== "string" || typeof item.path !== "string") {
      throw new Error(`第 ${idx + 1} 条 Patch 缺少 op 或 path 字段`);
    }
    return { op: item.op.toLowerCase() as MvuPatchOperation["op"], path: item.path, ...(item.value !== undefined ? { value: item.value } : {}) };
  });
  return { ...(analysis ? { analysis } : {}), operations };
}

/** 从开场白/角色卡文本中提取 <initvar> 或状态 JSON 作为初始 stat_data。 */
export function parseMvuInitFromText(text: string): Record<string, unknown> | null {
  const blocks: string[] = [];
  for (const re of [/<initvar[^>]*>([\s\S]*?)<\/initvar>/gi, /<status_current_variables>([\s\S]*?)<\/status_current_variables>/gi]) {
    for (const m of text.matchAll(re)) blocks.push(m[1]);
  }
  for (const m of text.matchAll(/```(?:json|JSON)?\s*([\s\S]*?)```/g)) blocks.push(m[1]);
  blocks.push(text);
  for (const block of blocks) {
    const c = block.trim();
    const s = c.indexOf("{");
    const e = c.lastIndexOf("}");
    if (s < 0 || e <= s) continue;
    try {
      const obj = JSON.parse(c.slice(s, e + 1));
      if (!isPlainObject(obj)) continue;
      const candidate = isPlainObject(obj.stat_data) ? obj.stat_data : obj;
      if (typeof candidate.op === "string" && typeof candidate.path === "string") continue;
      if (!Object.keys(candidate).length) continue;
      if (new TextEncoder().encode(JSON.stringify(candidate)).length > MAX_JSON_BYTES) continue;
      return candidate as Record<string, unknown>;
    } catch { /* next block */ }
  }
  return null;
}

/** 移除模型误输出的 MVU 机器标签，避免污染正文显示或下一轮上下文。 */
/** 注入前台叙事模型的精简变量快照，让正文与最新结算数值保持一致。 */
export function buildMvuContextPrompt(statData: Record<string, unknown>): string {
  const json = JSON.stringify(statData);
  const clipped = json.length > 1400 ? `${json.slice(0, 1400)}…（已截断）` : json;
  return `<current_variables>\n当前状态变量（JSON，供你了解角色与现场状态；变量本身由后台自动结算，不要在正文里复述或修改）：\n${clipped}\n</current_variables>`;
}

export function stripMvuBlocks(text: string): string {  if (!/<\s*(UpdateVariable|JSONPatch|initvar)\b/i.test(text)) return text;
  return text
    .replace(/<(UpdateVariable|JSONPatch|initvar)\b[^>]*?(?:\/\s*>|>[\s\S]*?<\/\1\s*>)/gi, "")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

export function buildMvuSettlementPrompt(input: {
  statData: Record<string, unknown>;
  messages: ChatMessage[];
  userName: string;
  characterName: string;
  customRules?: string;
  worldHints?: string;
}): Array<{ role: "system" | "user"; content: string }> {
  const system = `你是 MVU 后台变量结算器，不参与小说创作。根据最新剧情事实，更新当前游戏变量树 stat_data。
严格按以下格式输出（不要加 Markdown 代码块）：
<UpdateVariable>
<analysis>用一两句话概括本轮实际改变了哪些事实状态</analysis>
<JSONPatch>[{"op":"replace","path":"/stat_data/...","value":新值}]</JSONPatch>
</UpdateVariable>

结算规则：
1. path 必须是完整绝对路径并以 /stat_data/ 开头（例如 /stat_data/角色/好感度），使用 JSON Pointer 转义（~0、~1）。字段名含 / 或 ~ 时正确转义，不要省略 stat_data 前缀。
2. 支持的 op：replace（覆盖已有值）、add（新增字段）、remove（删除字段，无 value）、delta（数值增减，value 为增量数字，如 -2 或 +5）。数值计算优先用 delta，避免算错。
3. 只更新本轮剧情确实引起变化的事实变量；没有变化就输出 {"operations":[]} 或空数组 <JSONPatch>[]</JSONPatch>。不要为了显得有工作而硬改无关数值。
4. 优先沿用当前快照里已有的字段名与结构；只有剧情确实引入了新的状态对象时才用 add 创建新字段。不要凭空发明人物好感度或剧情不存在的属性。
5. 变量值保持简洁（数字、布尔、短字符串、紧凑数组或小对象），不要塞入长篇剧情原文。敏感信息、涂黑标记不要写进变量名。`;
  const extra = [
    input.customRules?.trim() ? `【本局结算补充规则】\n${input.customRules.trim()}` : "",
    input.worldHints?.trim() ? `【角色卡变量更新说明】\n${input.worldHints.trim()}` : "",
  ].filter(Boolean).join("\n\n");
  const history = input.messages
    .filter(m => (m.role === "user" || m.role === "assistant") && !m.excludeFromContext && !m.isSystem && m.content.trim())
    .slice(-8)
    .map(m => `${m.role === "user" ? input.userName : m.role === "assistant" ? (m.speakerName || input.characterName) : "系统"}：${stripMvuBlocks(m.content).slice(0, 1600)}`)
    .join("\n\n");
  const user = `【当前变量快照】\n${JSON.stringify({ stat_data: input.statData })}\n\n${extra ? extra + "\n\n" : ""}【最近剧情（重点看最后两轮）】\n${history || "（尚无新剧情）"}\n\n请输出本轮变量更新。`;
  return [{ role: "system", content: system + (extra ? `\n\n${extra}` : "") }, { role: "user", content: user }];
}

export function computeManualMvuChanges(before: Record<string, unknown>, after: Record<string, unknown>, basePath = "/stat_data"): MvuChange[] {
  const out: MvuChange[] = [];
  const walk = (a: unknown, b: unknown, path: string) => {
    if (shallowEqualJson(a, b)) return;
    if (isPlainObject(a) && isPlainObject(b)) {
      for (const key of Object.keys(a)) {
        const childPath = `${path}/${escapePointerSegment(key)}`;
        if (!(key in b)) out.push({ path: childPath, op: "remove", before: cloneValue(a[key]) });
        else walk(a[key], b[key], childPath);
      }
      for (const key of Object.keys(b)) {
        if (!(key in a)) out.push({ path: `${path}/${escapePointerSegment(key)}`, op: "add", after: cloneValue(b[key]) });
      }
      return;
    }
    out.push({ path, op: a === undefined ? "add" : b === undefined ? "remove" : "replace", before: cloneValue(a), after: cloneValue(b) });
  };
  walk(before, after, basePath);
  return out.slice(0, 50);
}

export interface MvuRow {
  label: string;
  valueText: string;
  tags?: string[];
  pointer: string;
  delta?: string;
  deltaTone?: "pos" | "neg" | "neutral";
}

export interface MvuGroupCard {
  key: string;
  title: string;
  icon: string;
  rows: MvuRow[];
  subgroups: Array<{ title: string; rows: MvuRow[] }>;
}

export interface MvuStatusViewModel {
  timeSummary: string;
  tags: string[];
  groups: MvuGroupCard[];
  changedCount: number;
}

function formatMvuValue(value: unknown): string {
  if (value === undefined || value === null) return "无";
  if (typeof value === "boolean") return value ? "是" : "否";
  if (typeof value === "number") return Number.isInteger(value) ? String(value) : String(Math.round(value * 100) / 100);
  if (typeof value === "string") return value.trim() || "—";
  if (Array.isArray(value)) {
    if (value.every(v => typeof v === "string" || typeof v === "number")) return value.join("、") || "—";
    return `${value.length} 项`;
  }
  if (isPlainObject(value)) {
    const entries = Object.entries(value).slice(0, 3).map(([k, v]) => `${k}:${formatMvuValue(v)}`).join("，");
    return entries + (Object.keys(value).length > 3 ? "…" : "");
  }
  return String(value).slice(0, 60);
}

function deltaMapFromReceipt(receipt?: MvuReceipt): Map<string, { label: string; tone: "pos" | "neg" | "neutral" }> {
  const map = new Map<string, { label: string; tone: "pos" | "neg" | "neutral" }>();
  for (const c of receipt?.changes ?? []) {
    let label = "改";
    let tone: "pos" | "neg" | "neutral" = "neutral";
    if (typeof c.before === "number" && typeof c.after === "number") {
      const diff = Math.round((c.after - c.before) * 100) / 100;
      label = diff > 0 ? `+${diff}` : `${diff}`;
      tone = diff > 0 ? "pos" : diff < 0 ? "neg" : "neutral";
    } else if (c.op === "add") {
      label = "新增"; tone = "pos";
    } else if (c.op === "remove") {
      label = "移除"; tone = "neg";
    }
    map.set(c.path, { label, tone });
  }
  return map;
}

export function buildMvuStatusViewModel(statData: Record<string, unknown>, receipts?: MvuReceipt[]): MvuStatusViewModel {
  const root = isPlainObject(statData) ? statData : {};
  const latest = receipts?.length ? receipts[receipts.length - 1] : undefined;
  const deltas = deltaMapFromReceipt(latest);
  const timeParts: string[] = [];
  const tags: string[] = [];
  const addTag = (t: string) => {
    const clean = t.trim();
    if (clean && clean.length <= 12 && !tags.includes(clean) && tags.length < 12) tags.push(clean);
  };
  const scanMeta = (obj: Record<string, unknown>, depth: number) => {
    for (const [key, val] of Object.entries(obj)) {
      if (/^(当前时间|时间|时间段|时段|星期|time)$/i.test(key) && (typeof val === "string" || typeof val === "number") && timeParts.length < 2) {
        timeParts.push(String(val));
      }
      if (/^(当前日期|日期|date)$/i.test(key) && typeof val === "string" && timeParts.length < 3 && !timeParts.includes(val)) {
        timeParts.push(val);
      }
      if (/标签|tags?$/i.test(key) && Array.isArray(val)) val.forEach(v => { if (typeof v === "string") addTag(v); });
      if (depth > 0 && isPlainObject(val)) scanMeta(val, depth - 1);
    }
  };
  scanMeta(root, 1);

  const makeRow = (key: string, val: unknown, pathPrefix: string): MvuRow => {
    const pointer = `${pathPrefix}/${escapePointerSegment(key)}`;
    const row: MvuRow = { label: key, valueText: formatMvuValue(val), pointer };
    if (Array.isArray(val) && val.length > 0 && val.every(v => typeof v === "string")) {
      row.tags = val.slice(0, 8).map(String);
    }
    const d = deltas.get(pointer);
    if (d) { row.delta = d.label; row.deltaTone = d.tone; }
    return row;
  };

  const groups: MvuGroupCard[] = [];
  const looseRows: MvuRow[] = [];
  const icons = ["🏠", "👤", "💫", "📦", "🧭", "⚡", "🌙", "📌"];
  for (const [key, val] of Object.entries(root)) {
    if (groups.length >= 16) break;
    const isTagField = /标签|tags?$/i.test(key) && Array.isArray(val);
    if (isTagField && Object.keys(root).length > 1) continue;
    const basePath = `/stat_data/${escapePointerSegment(key)}`;
    if (isPlainObject(val)) {
      const rows: MvuRow[] = [];
      const subgroups: MvuGroupCard["subgroups"] = [];
      for (const [subKey, subVal] of Object.entries(val)) {
        if (rows.length + subgroups.length >= 30) break;
        if (isPlainObject(subVal)) {
          const subRows = Object.entries(subVal).slice(0, 15).map(([k, v]) => makeRow(k, v, `${basePath}/${escapePointerSegment(subKey)}`));
          subgroups.push({ title: subKey, rows: subRows });
        } else {
          rows.push(makeRow(subKey, subVal, basePath));
        }
      }
      groups.push({ key, title: key, icon: icons[groups.length % icons.length], rows, subgroups });
    } else if (Array.isArray(val) && val.every(v => typeof v === "string") && val.length) {
      const row = makeRow(key, val, "");
      row.pointer = basePath;
      groups.push({ key, title: key, icon: icons[groups.length % icons.length], rows: [row], subgroups: [] });
    } else {
      looseRows.push(makeRow(key, val, ""));
    }
  }
  if (looseRows.length) {
    groups.unshift({ key: "__overview", title: "状态概览", icon: "📋", rows: looseRows.slice(0, 20), subgroups: [] });
  }
  const lastChanges = latest?.changes.length ?? 0;
  return { timeSummary: timeParts.join(" · ") || "未设定时间", tags, groups, changedCount: lastChanges };
}
