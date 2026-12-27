/** AI 改卡工作台与卡片体检：确定性体检规则、受限局部 JSON Patch 事务（纯函数）。 */
import type { CardAuditIssue, CardAuditReport, CardPatchOperation, CharacterCard, WorldInfoEntry } from "./types.ts";

const VOID_HTML_TAGS = new Set(["br", "hr", "img", "input", "meta", "link", "area", "base", "col", "embed", "source", "track", "wbr"]);

function countUnclosedTags(text: string): string[] {
  const stack: string[] = [];
  const tagRe = /<\/?([a-zA-Z][\w-]*)(?:\s[^>]*)?>/g;
  for (const m of text.matchAll(tagRe)) {
    const tag = m[1].toLowerCase();
    if (VOID_HTML_TAGS.has(tag) || m[0].endsWith("/>")) continue;
    if (m[0].startsWith("</")) {
      const idx = stack.lastIndexOf(tag);
      if (idx >= 0) stack.splice(idx, 1);
    } else {
      stack.push(tag);
    }
  }
  return stack.slice(0, 4);
}

function hasUnclosedMacro(text: string): boolean {
  const opens = (text.match(/\{\{/g) ?? []).length;
  const closes = (text.match(/\}\}/g) ?? []).length;
  return opens !== closes;
}

/** 卡片体检报告：检查字段缺失、世界书绑定与死条目、MVU 缺初始化、标签/宏配对、超长提示与关键词冲突。 */
export function auditCharacterCard(card: CharacterCard, opts: { knownWorldBookIds?: string[] } = {}): CardAuditReport {
  const issues: CardAuditIssue[] = [];
  const push = (code: string, severity: CardAuditIssue["severity"], title: string, detail: string, path?: string) => {
    issues.push({ code, severity, title, detail, ...(path ? { path } : {}) });
  };

  const promptFields: Array<[string, string]> = [
    ["description", card.description || ""], ["personality", card.personality || ""],
    ["scenario", card.scenario || ""], ["systemPrompt", card.systemPromptOverride || card.promptConfig?.systemPrompt || ""],
  ];
  if (!card.name.trim()) push("missing-name", "error", "缺少角色名称", "角色卡 name 为空，发送与存档都可能出现空白角色。", "/name");
  if (!card.description.trim() && !card.personality.trim()) {
    push("missing-description", "error", "角色描述与性格均为空", "模型只能凭名字自由发挥，人物很容易失去辨识度。建议补充至少 300 字外观、经历或性格描述。", "/description");
  } else if (card.description.trim().length < 40) {
    push("short-description", "info", "角色描述偏短", `description 只有 ${card.description.trim().length} 字，细节较少时模型容易自行脑补设定。`, "/description");
  }
  if (!card.firstMessage.trim() && !(card.alternateGreetings ?? []).some(g => g.trim())) {
    push("missing-first-message", "warn", "缺少开场白", "主开场白和备选开场白都为空，新建对话时没有剧情起点。", "/firstMessage");
  }

  // 世界书检查（卡片内置 worldInfo + 绑定引用）
  const worldInfo: WorldInfoEntry[] = card.promptConfig?.worldInfo ?? [];
  if (opts.knownWorldBookIds && card.worldBookIds?.length) {
    const known = new Set(opts.knownWorldBookIds);
    const missing = card.worldBookIds.filter(id => !known.has(id));
    if (missing.length) push("dangling-worldbook", "error", "绑定了不存在的世界书", `有 ${missing.length} 个 worldBookId 在资料库中找不到，对应世界书不会生效。`, "/worldBookIds");
  }
  const seenKeys = new Map<string, string>();
  worldInfo.forEach((entry, i) => {
    if (entry.enabled === false) return;
    if (!entry.content?.trim()) push("empty-world-entry", "warn", `世界书第 ${i + 1} 条内容为空`, "已启用的世界书条目正文为空。", `/promptConfig/worldInfo/${i}`);
    if (!entry.keys?.length && !entry.constant) {
      push("world-entry-no-key", "warn", `世界书「${entry.title || i + 1}」没有触发关键词`, "既无 keys 又未设为 constant 常驻，这条世界书永远不会被激活。", `/promptConfig/worldInfo/${i}/keys`);
    }
    for (const k of entry.keys ?? []) {
      const key = k.trim().toLowerCase();
      if (key && seenKeys.has(key)) {
        push("duplicate-world-key", "info", `世界书触发词「${k}」重复`, `与另一条世界书（索引 ${seenKeys.get(key)}）共用触发词，可能造成竞争或重复注入。`, `/promptConfig/worldInfo/${i}/keys`);
      } else if (key) seenKeys.set(key, String(i));
    }
  });

  // MVU 引用检查：提示词用了 <UpdateVariable> 或要求变量栏，却找不到 <initvar>
  const greetings = [card.firstMessage, ...(card.alternateGreetings ?? [])].join("\n");
  const mentionsMvu = promptFields.some(([, t]) => /<UpdateVariable>|JSONPatch|mvu|状态栏变量/i.test(t)) || /<UpdateVariable>|<initvar>/i.test(greetings);
  const hasInitvar = /<initvar>/i.test(greetings) || promptFields.some(([, t]) => /<initvar>/.test(t));
  if (mentionsMvu && !hasInitvar) {
    push("mvu-missing-initvar", "warn", "卡片使用 MVU 变量但缺少初始变量 initvar", "正文或提示词涉及 <UpdateVariable>/MVU，但开场白与提示词里都没有 <initvar>。首次结算前变量为空，可在「酒馆状态」初始化或在开场白补 <initvar> 块。");
  }

  // 标签与宏配对检查
  for (const [field, text] of promptFields) {
    const unclosed = countUnclosedTags(text);
    if (unclosed.length) push("unclosed-tag", "warn", `${field} 存在未闭合的尖括号标签`, `疑似未闭合标签：${unclosed.map(t => `<${t}>`).join(" ")}，可能导致提示词结构或正则脚本异常。`, `/${field}`);
    if (hasUnclosedMacro(text)) push("unclosed-macro", "warn", `${field} 存在不匹配的 {{ }} 宏括号`, "ST 宏括号数量不一致，宏引擎可能原样保留或错误吞掉正文。", `/${field}`);
  }
  for (const [i, ex] of (card.exampleDialogues ?? []).entries()) {
    if (!ex.trim()) push("blank-example", "info", `第 ${i + 1} 条示例对话为空`, "空示例会被直接忽略，可删除保持整洁。", `/exampleDialogues/${i}`);
  }
  (card.alternateGreetings ?? []).forEach((g, i) => {
    if (!g.trim()) push("blank-alternate-greeting", "warn", `第 ${i + 1} 条备选开场白为空`, "切换该开场白会得到空白开局。", `/alternateGreetings/${i}`);
  });
  if (card.depthPrompt && (card.depthPrompt.depth < 0 || !Number.isFinite(card.depthPrompt.depth))) {
    push("negative-depth-prompt", "warn", "深度提示 depth 非法", "depth 应为不小于 0 的整数（0 表示最靠近最新回复）。", "/depthPrompt/depth");
  }

  // 冲突指令启发式检查
  const allPromptText = promptFields.map(([, t]) => t).join("\n");
  if (/不要.{0,8}替.{0,4}玩家|绝不.{0,6}决定.{0,4}行动/.test(allPromptText) && /替用户(?:说话|行动)|代替.{0,3}玩家.{0,3}(?:决定|行动)/.test(allPromptText)) {
    push("conflicting-agency-rule", "warn", "关于是否代替玩家行动的要求互相冲突", "提示词中同时出现「不要替玩家决定」与「代替玩家行动」的要求，模型行为容易摇摆。");
  }
  if (/简短|一两句话|不超过\s*\d+\s*字/.test(allPromptText) && /详细.{0,6}描写|长篇|不少于\s*\d+\s*字/.test(allPromptText)) {
    push("conflicting-length-rule", "info", "篇幅要求存在松紧冲突", "同时存在「简短/限制字数」与「详细长描写」指令，建议明确优先级。", "/description");
  }

  const totalChars = card.description.length + card.personality.length + card.scenario.length + card.firstMessage.length
    + card.exampleDialogues.join("").length + (card.alternateGreetings ?? []).join("").length
    + worldInfo.reduce((sum, w) => sum + (w.content?.length ?? 0), 0);
  if (totalChars > 24000) {
    push("huge-card-prompt", "warn", "卡片与世界书总字数过大", `静态文本约 ${totalChars} 字（估算 ${Math.round(totalChars * 0.75)}+ tokens），会挤压对话历史与剧情上下文预算。`);
  } else if (totalChars > 12000) {
    push("large-card-prompt", "info", "卡片文本体量偏大", `静态文本约 ${totalChars} 字，长对话中建议适当精简世界观常驻条目。`);
  }

  const penalty = issues.reduce((sum, i) => sum + (i.severity === "error" ? 22 : i.severity === "warn" ? 8 : 2), 0);
  return {
    score: Math.max(0, Math.min(100, 100 - penalty)),
    issues,
    stats: { totalChars, worldEntries: worldInfo.filter(w => w.enabled !== false).length, greetings: 1 + (card.alternateGreetings?.length ?? 0) },
  };
}

// ---------------- 受限局部 Patch 改卡 ----------------

const ALLOWED_ROOT_FIELDS = new Set([
  "description", "personality", "scenario", "firstMessage", "exampleDialogues", "alternateGreetings",
  "tags", "systemPromptOverride", "postHistoryInstructions", "depthPrompt", "promptConfig",
]);
const ALLOWED_PROMPT_CONFIG_KEYS = new Set(["systemPrompt", "worldInfo", "authorNote", "worldBudgetRatio", "postHistoryInstructions"]);
const FORBIDDEN_SEGMENTS = new Set(["__proto__", "prototype", "constructor"]);
const STRING_ROOT_FIELDS = new Set(["description", "personality", "scenario", "firstMessage", "systemPromptOverride", "postHistoryInstructions"]);
const ARRAY_ROOT_FIELDS = new Set(["exampleDialogues", "alternateGreetings", "tags"]);

function parseSafeCardPath(rawPath: unknown): string[] {
  if (typeof rawPath !== "string" || !rawPath.startsWith("/") || rawPath.length > 240) {
    throw new Error(`非法卡片路径：${String(rawPath)}`);
  }
  const segments = rawPath.split("/").slice(1).filter(Boolean).map(s => s.replace(/~1/g, "/").replace(/~0/g, "~"));
  if (!segments.length || !ALLOWED_ROOT_FIELDS.has(segments[0])) {
    throw new Error(`路径不在可修改字段白名单内：${rawPath}（为保护扩展正则与内部标识，仅允许改描述/性格/场景/开场白/世界书等文本字段）`);
  }
  if (segments.some(s => FORBIDDEN_SEGMENTS.has(s))) throw new Error(`路径包含保留字段名：${rawPath}`);
  if (segments[0] === "promptConfig" && segments.length > 1 && !ALLOWED_PROMPT_CONFIG_KEYS.has(segments[1])) {
    throw new Error(`promptConfig 下不允许修改 ${segments[1]}`);
  }
  if (segments.length > 7) throw new Error(`路径嵌套过深：${rawPath}`);
  return segments;
}

export type CardPatchResult =
  | { ok: true; card: CharacterCard; changes: Array<{ path: string; op: string; before?: unknown; after?: unknown }> }
  | { ok: false; error: string };

/** 在卡片副本上原子应用局部 Patch；全部校验通过后才返回新卡片，原卡片不变。 */
export function applyCardPatchOps(card: CharacterCard, inputOps: unknown): CardPatchResult {
  try {
    if (!Array.isArray(inputOps)) throw new Error("修改内容不是 operations 数组");
    if (!inputOps.length) throw new Error("本次没有产生任何修改操作");
    if (inputOps.length > 40) throw new Error(`单次最多 40 条修改操作（收到 ${inputOps.length}）`);
    if (new TextEncoder().encode(JSON.stringify(inputOps)).length > 160_000) throw new Error("单次修改内容超过 160 KB 上限");

    const next = structuredClone(card) as unknown as Record<string, unknown>;
    const changes: Array<{ path: string; op: string; before?: unknown; after?: unknown }> = [];
    for (let i = 0; i < inputOps.length; i++) {
      const raw = inputOps[i] as Partial<CardPatchOperation> & { op?: string };
      if (!raw || typeof raw !== "object" || !["add", "replace", "remove"].includes(String(raw.op))) {
        throw new Error(`第 ${i + 1} 条操作类型非法（仅支持 add / replace / remove）`);
      }
      const op = String(raw.op) as CardPatchOperation["op"];
      const path = raw.path as string;
      const segs = parseSafeCardPath(path);
      if (op !== "remove" && raw.value === undefined) throw new Error(`${raw.path} 缺少 value`);
      for (const val of [raw.value]) {
        if (typeof val === "string" && val.length > 40_000) throw new Error(`${raw.path} 单个文本值超过 40,000 字上限`);
      }

      let container: unknown = next;
      for (const seg of segs.slice(0, -1)) {
        if (Array.isArray(container)) {
          const idx = Number(seg);
          if (!Number.isInteger(idx) || idx < 0 || idx >= container.length) throw new Error(`数组下标越界：${raw.path}`);
          container = container[idx];
        } else if (container && typeof container === "object") {
          container = (container as Record<string, unknown>)[seg];
        } else {
          throw new Error(`父路径不存在：${raw.path}`);
        }
        if (container === undefined || container === null) throw new Error(`父路径不存在（请先创建上层对象）：${raw.path}`);
      }
      const last = segs[segs.length - 1];
      let before: unknown;
      if (Array.isArray(container)) {
        if (last === "-" && op === "add") {
          if (segs.length > 2 || !ARRAY_ROOT_FIELDS.has(segs[0])) throw new Error(`仅数组字段支持 /- 追加：${raw.path}`);
          before = undefined;
          container.push(structuredClone(raw.value));
        } else {
          const idx = last === "-" ? container.length : Number(last);
          if (!Number.isInteger(idx) || idx < 0 || idx >= container.length + (op === "add" ? 1 : 0)) throw new Error(`数组下标非法：${raw.path}`);
          before = structuredClone(container[idx]);
          if (op === "remove") {
            if (idx >= container.length) throw new Error(`删除下标不存在：${raw.path}`);
            container.splice(idx, 1);
          } else if (op === "add") {
            container.splice(Math.min(idx, container.length), 0, structuredClone(raw.value));
          } else container[idx] = structuredClone(raw.value);
        }
      } else {
        const obj = container as Record<string, unknown>;
        before = structuredClone(obj[last]);
        if (op === "remove") {
          if (segs.length !== 1 && segs[0] !== "promptConfig" && segs[0] !== "depthPrompt" && segs[0] !== "authorNote") {
            // 允许删除 promptConfig.authorNote 等子对象，但字符串主字段不允许删掉成 undefined
            if (STRING_ROOT_FIELDS.has(segs[0])) throw new Error(`主文本字段不可删除，请用 replace 设为空字符串：${raw.path}`);
          }
          if (STRING_ROOT_FIELDS.has(segs[0]) || ARRAY_ROOT_FIELDS.has(segs[0])) throw new Error(`主字段不可删除，请改为空数组或空字符串：${raw.path}`);
          delete obj[last];
        } else {
          obj[last] = structuredClone(raw.value);
        }
      }
      changes.push({ path, op, ...(before !== undefined ? { before } : {}), ...(op !== "remove" ? { after: structuredClone(raw.value) } : {}) });
    }

    // 写后结构完整性校验与温和归一化
    for (const f of STRING_ROOT_FIELDS) {
      if (next[f] === undefined) next[f] = "";
      if (typeof next[f] !== "string") throw new Error(`${f} 必须是字符串`);
    }
    for (const f of ARRAY_ROOT_FIELDS) {
      if (next[f] === undefined) next[f] = [];
      if (!Array.isArray(next[f]) || (next[f] as unknown[]).some(v => typeof v !== "string")) throw new Error(`${f} 必须是字符串数组`);
    }
    if ((next.alternateGreetings as string[]).length > 30 || (next.exampleDialogues as string[]).length > 30 || (next.tags as string[]).length > 30) {
      throw new Error("开场白、示例对话或标签数量超过 30 条上限");
    }
    const pc = next.promptConfig as Record<string, unknown> | undefined;
    if (pc) {
      if (pc.worldInfo !== undefined) {
        if (!Array.isArray(pc.worldInfo) || pc.worldInfo.length > 400) throw new Error("worldInfo 数量超过上限或格式错误");
        pc.worldInfo = (pc.worldInfo as unknown[]).map((item, idx) => {
          const o = (item && typeof item === "object" ? item : {}) as Record<string, unknown>;
          return {
            ...o,
            id: typeof o.id === "string" && o.id ? o.id : `wi-ai-${idx}-${Date.now().toString(36)}`,
            keys: Array.isArray(o.keys) ? o.keys.filter(k => typeof k === "string").map(String).slice(0, 30) : [],
            content: typeof o.content === "string" ? o.content.slice(0, 30_000) : "",
            order: typeof o.order === "number" && Number.isFinite(o.order) ? o.order : (idx + 1) * 10,
            enabled: o.enabled !== false,
          } satisfies WorldInfoEntry;
        });
      }
      if (pc.systemPrompt !== undefined && typeof pc.systemPrompt !== "string") throw new Error("promptConfig.systemPrompt 必须是字符串");
      if (pc.authorNote !== undefined && pc.authorNote !== null) {
        if (typeof pc.authorNote !== "object") throw new Error("promptConfig.authorNote 格式错误");
        const an = pc.authorNote as Record<string, unknown>;
        if (typeof an.content !== "string") throw new Error("authorNote.content 必须是字符串");
        an.depth = Math.max(0, Math.min(100, Number(an.depth) || 0));
      }
    }
    const dp = next.depthPrompt as Record<string, unknown> | undefined;
    if (dp !== undefined) {
      if (typeof dp.prompt !== "string") throw new Error("depthPrompt.prompt 必须是字符串");
      dp.depth = Math.max(0, Math.round(Number(dp.depth) || 0));
      if (!["system", "user", "assistant"].includes(String(dp.role))) dp.role = "system";
    }
    return { ok: true, card: next as unknown as CharacterCard, changes };
  } catch (error) {
    return { ok: false, error: error instanceof Error ? error.message : String(error) };
  }
}

/** 手动快捷字段追加（纯函数，返回新卡片）。 */
export function appendCardFieldQuick(card: CharacterCard, field: "description" | "personality" | "scenario" | "exampleDialogues" | "alternateGreetings", text: string): { ok: boolean; card?: CharacterCard; error?: string } {
  const clean = text.trim();
  if (!clean) return { ok: false, error: "追加内容不能为空" };
  const op: CardPatchOperation = field === "description" || field === "personality" || field === "scenario"
    ? { op: "replace", path: `/${field}`, value: card[field].trim() ? `${card[field].trim()}\n\n${clean}` : clean }
    : { op: "add", path: `/${field}/-`, value: clean };
  const res = applyCardPatchOps(card, [op]);
  return res.ok ? { ok: true, card: res.card } : { ok: false, error: res.error };
}

/** AI 改卡输出解析：兼容 <JSONPatch>、代码块、{summary, operations} 与裸数组。 */
export function parseCardPatchOutput(raw: string): { summary: string; operations: CardPatchOperation[] } {
  const cleaned = raw.replace(/<think>[\s\S]*?<\/think>/gi, "").replace(/```(?:json)?/gi, "").trim();
  let body = cleaned;
  const tagMatch = cleaned.match(/<JSONPatch>([\s\S]*?)<\/JSONPatch>/i);
  if (tagMatch) body = tagMatch[1].trim();
  const startObj = body.indexOf("{");
  const startArr = body.indexOf("[");
  let parsed: unknown;
  try {
    if (startObj >= 0 && (startArr < 0 || startObj < startArr)) parsed = JSON.parse(body.slice(startObj, body.lastIndexOf("}") + 1));
    else if (startArr >= 0) parsed = JSON.parse(body.slice(startArr, body.lastIndexOf("]") + 1));
    else throw new Error("no json");
  } catch {
    throw new Error("AI 返回的修改 JSON 解析失败，未做任何修改。");
  }
  const summary = parsed && !Array.isArray(parsed) && typeof (parsed as Record<string, unknown>).summary === "string"
    ? String((parsed as Record<string, unknown>).summary).trim().slice(0, 300) : "AI 局部修改建议";
  const rawOps = Array.isArray(parsed) ? parsed : (parsed as Record<string, unknown>)?.operations;
  if (!Array.isArray(rawOps)) throw new Error("AI 返回的 JSON 缺少 operations 数组。");
  const operations: CardPatchOperation[] = rawOps.map((o, i) => {
    const obj = o as Partial<CardPatchOperation>;
    if (!obj || !["add", "replace", "remove"].includes(String(obj.op)) || typeof obj.path !== "string") {
      throw new Error(`第 ${i + 1} 条操作缺少合法 op/path`);
    }
    if (!obj.path.startsWith("/")) obj.path = "/" + obj.path;
    return { op: obj.op as CardPatchOperation["op"], path: obj.path, ...(obj.value !== undefined ? { value: obj.value } : {}) };
  });
  return { summary, operations };
}

/** 给后台模型看的卡片字段快照与局部修改契约提示。 */
export function buildCardPatchPrompt(input: {
  card: CharacterCard;
  instruction: string;
  mode: "custom" | "polish-style" | "fix-audit";
  auditIssues?: CardAuditIssue[];
}): Array<{ role: "system" | "user"; content: string }> {
  const card = input.card;
  const slice = (s: string, n = 7000) => s.length > n ? `${s.slice(0, n)}\n…[截断，共 ${s.length} 字]` : s;
  const fieldDigest = {
    description: slice(card.description), personality: slice(card.personality), scenario: slice(card.scenario),
    firstMessage: slice(card.firstMessage), systemPromptOverride: slice(card.systemPromptOverride || ""),
    exampleDialogues: card.exampleDialogues.slice(0, 10),
    alternateGreetings: (card.alternateGreetings ?? []).map(g => slice(g, 1500)),
    tags: card.tags,
    promptConfig: card.promptConfig ? {
      systemPrompt: slice(card.promptConfig.systemPrompt ?? ""),
      postHistoryInstructions: card.promptConfig.postHistoryInstructions ?? "",
      authorNote: card.promptConfig.authorNote ?? null,
      worldInfo: (card.promptConfig.worldInfo ?? []).slice(0, 60).map((w, i) => ({ index: i, id: w.id, title: w.title ?? "", keys: w.keys, enabled: w.enabled !== false, content: slice(w.content, 1500) })),
    } : undefined,
    depthPrompt: card.depthPrompt ?? null,
  };
  const taskText = input.mode === "polish-style"
    ? "请对角色的 description / personality / firstMessage（可选 systemPromptOverride）做「文风去人机味精修」：去掉模板腔、AI 套话、空洞形容词堆叠和重复解释，改为具体、有画面感、符合角色身份的动作与细节描写。保持原有设定事实、人称、长度级别与世界观不变，不要整卡重写。"
    : input.mode === "fix-audit"
      ? `请根据下面的体检问题清单，只做安全、最小范围的局部修正（例如补世界书触发关键词、清理未闭合标签、去掉互相冲突的措辞）。不要大改角色原有设定。\n体检问题：\n${(input.auditIssues ?? []).slice(0, 12).map(i => `- [${i.code}] ${i.title}：${i.detail}${i.path ? ` (${i.path})` : ""}`).join("\n")}`
      : input.instruction;
  return [
    {
      role: "system",
      content: [
        "你是角色卡精修编辑器，只做精确的 JSON Patch 局部修改，绝不整卡重写、绝不修改角色 id 或头像或扩展正则。",
        "可修改路径仅限：/description、/personality、/scenario、/firstMessage、/systemPromptOverride、/postHistoryInstructions、/exampleDialogues/0（或 /- 追加）、/alternateGreetings/0（或 /- 追加）、/tags/0（或 /- 追加）、/depthPrompt/prompt、/depthPrompt/depth、/depthPrompt/role、/promptConfig/systemPrompt、/promptConfig/authorNote（对象 {content,depth}）、/promptConfig/worldInfo/索引/content（或 keys、enabled、title）以及 /promptConfig/worldInfo/-（追加完整条目对象）。",
        "新增世界书条目对象必须包含：{\"title\":\"简短标题\",\"keys\":[\"触发词1\",\"触发词2\"],\"content\":\"条目内容\",\"order\":50,\"enabled\":true}（除非确需常驻，否则务必给 keys，否则条目永远不会触发）。",
        "只输出 JSON：{\"summary\":\"用一两句话概括本次改了什么\",\"operations\":[{\"op\":\"replace\",\"path\":\"...\",\"value\":...}]}。不要输出解释文字或代码围栏。",
      ].join("\n"),
    },
    {
      role: "user",
      content: `角色名：${card.name}\n当前卡片内容快照：\n${JSON.stringify(fieldDigest, null, 1)}\n\n【本次任务】\n${taskText}`,
    },
  ];
}
