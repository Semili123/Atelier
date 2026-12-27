/**
 * SillyTavern 正则脚本引擎（对齐 1.20.1 extensions/regex/engine.js）。
 * 纯函数实现，不依赖 DOM/Worker，可在主线程、Worker 与 Node 测试中直接运行。
 */

export interface StRegexScript {
  id?: string;
  scriptName: string;
  /** ST 格式：/pattern/flags 或裸 pattern 字符串 */
  findRegex: string;
  replaceString: string;
  trimStrings?: string[];
  /** 1=用户输入 2=AI输出 3=斜杠命令 5=世界书 6=思考内容 */
  placement: number[];
  disabled?: boolean;
  markdownOnly?: boolean;
  promptOnly?: boolean;
  runOnEdit?: boolean;
  /** 0=不替换 1=展开宏 2=展开宏并转义正则特殊字符 */
  substituteRegex?: number;
  minDepth?: number | null;
  maxDepth?: number | null;
}

export interface ParsedRegexRule {
  script: StRegexScript;
  pattern: string;
  flags: string;
}

export interface RegexApplyOptions {
  placement: number;
  isPrompt: boolean;
  isMarkdown?: boolean;
  isEdit?: boolean;
  depth?: number;
  expandMacro?: (text: string) => string;
}

const FLAGS_ALLOWED = /^[dgimsuvy]*$/;

export function regexFromString(input: string): { pattern: string; flags: string } | null {
  const raw = input.trim();
  if (!raw) return null;
  const match = raw.match(/^\/([\s\S]+)\/([a-z]*)$/);
  if (match) {
    const flags = [...new Set(match[2].split(""))].join("");
    if (!FLAGS_ALLOWED.test(flags)) return null;
    return { pattern: match[1], flags };
  }
  return { pattern: input, flags: "" };
}

export interface ParsedStRegex extends StRegexScript { pattern: string; flags: string }

export function parseStRegexScript(value: unknown): ParsedStRegex | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const raw = value as Record<string, unknown>;
  const scriptName = String(raw.scriptName ?? raw.name ?? "正则规则");
  const findRaw = raw.findRegex ?? raw.pattern ?? "";
  if (typeof findRaw !== "string" || !findRaw.trim()) return null;
  const placementRaw = Array.isArray(raw.placement)
    ? raw.placement.map(Number).filter(n => Number.isFinite(n))
    : typeof raw.placement === "number" ? [raw.placement] : [2];
  const enabled = typeof raw.enabled === "boolean" ? raw.enabled : undefined;
  const disabled = raw.disabled === true || enabled === false;
  const numOrNull = (v: unknown): number | null =>
    typeof v === "number" && Number.isFinite(v) ? v : typeof v === "string" && v.trim() !== "" && Number.isFinite(Number(v)) ? Number(v) : null;
  const substitute = Number(raw.substituteRegex ?? 0);
  const compiled = regexFromString(findRaw);
  if (!compiled) return null;
  return {
    pattern: compiled.pattern,
    flags: compiled.flags,
    ...(typeof raw.id === "string" ? { id: raw.id } : {}),
    scriptName,
    findRegex: findRaw,
    replaceString: typeof raw.replaceString === "string" ? raw.replaceString : typeof raw.replacement === "string" ? raw.replacement : "",
    trimStrings: Array.isArray(raw.trimStrings) ? raw.trimStrings.filter((s): s is string => typeof s === "string") : [],
    placement: placementRaw,
    disabled,
    markdownOnly: raw.markdownOnly === true,
    promptOnly: raw.promptOnly === true,
    runOnEdit: typeof raw.runOnEdit === "boolean" ? raw.runOnEdit : true,
    substituteRegex: substitute === 1 || substitute === 2 ? substitute : 0,
    minDepth: numOrNull(raw.minDepth),
    maxDepth: numOrNull(raw.maxDepth),
  };
}

export function readStRegexScripts(value: unknown): ParsedStRegex[] {
  if (!Array.isArray(value)) return [];
  return value.map(parseStRegexScript).filter((s): s is ParsedStRegex => s !== null);
}

function escapeRegexText(text: string): string {
  return text.replace(/[\n\r\t\v\f\0.^$*+?{}[\]\\/|()]/gs, (ch) => {
    switch (ch) {
      case "\n": return "\\n";
      case "\r": return "\\r";
      case "\t": return "\\t";
      case "\v": return "\\v";
      case "\f": return "\\f";
      case "\0": return "\\0";
      default: return "\\" + ch;
    }
  });
}

export function runOneRegexScript(script: StRegexScript, rawString: string, expandMacro?: (text: string) => string): string {
  if (!script || script.disabled || !script.findRegex || !rawString) return rawString;
  const initial = regexFromString(script.findRegex);
  if (!initial) return rawString;
  let pattern = initial.pattern;
  if (script.substituteRegex === 1 && expandMacro) pattern = expandMacro(pattern);
  else if (script.substituteRegex === 2 && expandMacro) pattern = expandMacro(pattern).replace(/[\n\r\t\v\f\0.^$*+?{}[\]\\/|()]/gs, sanitizeCh);
  let regex: RegExp;
  try { regex = new RegExp(pattern, initial.flags); } catch { return rawString; }

  const expand = expandMacro ?? ((x: string) => x);
  const trims = script.trimStrings ?? [];
  return rawString.replace(regex, (...args: unknown[]) => {
    const matchValue = String(args[0]);
    let replaceTemplate = script.replaceString.replace(/\{\{match\}\}/gi, "$0");
    replaceTemplate = replaceTemplate.replace(/\$(\d+)|\$<([^>]+)>/g, (_m, num, groupName) => {
      let captured: string | undefined;
      if (num !== undefined) {
        const idx = Number(num);
        captured = idx === 0 ? matchValue : args[idx] !== undefined ? String(args[idx]) : undefined;
      } else if (groupName) {
        const last = args[args.length - 1];
        if (last && typeof last === "object") {
          const val = (last as Record<string, unknown>)[groupName];
          captured = val !== undefined && val !== null ? String(val) : undefined;
        }
      }
      if (captured === undefined || captured === "") return "";
      let filtered = captured;
      for (const trim of trims) {
        const target = expand(trim);
        if (target) filtered = filtered.split(target).join("");
      }
      return filtered;
    });
    return expand(replaceTemplate);
  });
}

function sanitizeCh(ch: string): string {
  switch (ch) {
    case "\n": return "\\n";
    case "\r": return "\\r";
    case "\t": return "\\t";
    case "\v": return "\\v";
    case "\f": return "\\f";
    case "\0": return "\\0";
    default: return "\\" + ch;
  }
}

/** ST getRegexedString 的核心过滤与执行链。 */
export function applyRegexChain(rules: StRegexScript[], rawString: string, options: RegexApplyOptions): { text: string; errors: string[] } {
  if (typeof rawString !== "string" || !rawString) return { text: rawString ?? "", errors: [] };
  const isMarkdown = options.isMarkdown === true;
  const isPrompt = options.isPrompt === true;
  let result = rawString;
  const errors: string[] = [];
  for (const script of rules) {
    if (!script || script.disabled) continue;
    // Atelier 不改写存储的消息原文，而是在发送/显示时过滤。
    // 对齐 ST：promptOnly 作用于提示词，markdownOnly 作用于显示；两者同时为 true 时
    // ST 会在提示词与显示两端都应用（例如角色卡里“去除变量更新”的脚本）。
    // 普通规则在 ST 中会直接改写存储消息；Atelier 不改写原文，因此在两端都应用。
    const applicable = isPrompt
      ? script.promptOnly === true || script.markdownOnly !== true
      : isMarkdown
        ? script.markdownOnly === true || script.promptOnly !== true
        : (!script.markdownOnly && !script.promptOnly);
    if (!applicable) continue;
    if (options.isEdit && !script.runOnEdit) continue;
    if (typeof options.depth === "number") {
      if (script.minDepth !== null && script.minDepth !== undefined && !Number.isNaN(script.minDepth) && script.minDepth >= -1 && options.depth < script.minDepth) continue;
      if (script.maxDepth !== null && script.maxDepth !== undefined && !Number.isNaN(script.maxDepth) && script.maxDepth >= 0 && options.depth > script.maxDepth) continue;
    }
    if (!script.placement.includes(options.placement)) continue;
    try {
      result = runOneRegexScript(script, result, options.expandMacro);
    } catch {
      errors.push(script.scriptName);
    }
  }
  return { text: result, errors };
}

export function textRuleStages(rule: { promptOnly?: boolean; runOnDisplay?: boolean; runOnPrompt?: boolean }): { runOnPrompt: boolean; runOnDisplay: boolean } {
  return {
    runOnPrompt: rule.runOnPrompt ?? Boolean(rule.promptOnly),
    runOnDisplay: rule.runOnDisplay !== false,
  };
}

/** 把 Atelier 全局 TextRule 转为引擎规则（markdownOnly 仅排除提示词，promptOnly 仅排除显示）。 */
export function fromLegacyTextRule(rule: { pattern: string; flags: string; replacement: string; scope: "assistant" | "user" | "both"; promptOnly?: boolean; runOnPrompt?: boolean; runOnDisplay?: boolean }): StRegexScript {
  const placement = rule.scope === "assistant" ? [2] : rule.scope === "user" ? [1] : [1, 2];
  const stages = textRuleStages(rule);
  return {
    scriptName: "rule",
    findRegex: `/${rule.pattern.replace(/\//g, "\\/")}/${rule.flags}`,
    replaceString: rule.replacement,
    trimStrings: [],
    placement,
    disabled: false,
    markdownOnly: !stages.runOnPrompt,
    promptOnly: !stages.runOnDisplay,
    runOnEdit: true,
    substituteRegex: 0,
  };
}
