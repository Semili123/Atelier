import type { CharacterCard, ChatMessage, PromptMacroDiagnostic } from "./types.ts";

export interface MacroVariableStore {
  local?: Record<string, unknown>;
  chat?: Record<string, unknown>;
  global?: Record<string, unknown>;
}

type MacroCharacter = Pick<CharacterCard, "name" | "description" | "personality" | "scenario" | "firstMessage" | "exampleDialogues"> & {
  alternateGreetings?: string[];
  version?: string;
  charPrompt?: string;
  charInstruction?: string;
  charDepthPrompt?: string;
  creatorNotes?: string;
  charVersion?: string;
  mesExamplesRaw?: string;
};

export interface MacroContext {
  character: MacroCharacter;
  userName?: string;
  persona?: string;
  model?: string;
  messages?: Array<Pick<ChatMessage, "role" | "content" | "personaName"> & Partial<Pick<ChatMessage, "alternatives" | "alternativeIndex" | "createdAt">>>;
  input?: string;
  chatName?: string;
  systemPrompt?: string;
  postHistoryInstructions?: string;
  maxContextTokens?: number;
  maxResponseTokens?: number;
  original?: string;
  lastGenerationType?: string;
  now?: Date;
  variables?: MacroVariableStore;
  random?: () => number;
}

export interface MacroExpansion {
  text: string;
  diagnostics: PromptMacroDiagnostic[];
}

const supported = new Set([
  "char", "bot", "user", "persona", "description", "chardescription", "personality", "charpersonality",
  "scenario", "charscenario", "firstmessage", "charfirstmessage", "greeting", "mes_example", "mesexample", "mesexamples", "mesexamplesraw", "dialogue_examples",
  "personadescription", "userpersona", "input", "model", "maxcontext", "maxcontexttokens", "maxprompt", "maxprompttokens",
  "maxresponse", "maxresponsetokens", "chatname", "lastmessage", "lastusermessage", "lastcharmessage",
  "lastmessageid", "firstincludedmessageid", "firstdisplayedmessageid", "lastswipeid", "currentswipeid", "allchatrange",
  "system_prompt", "charprompt", "posthistoryinstructions", "charinstruction", "charjailbreak",
  "chardepthprompt", "charcreatornotes", "creatornotes", "charversion", "version", "char_version",
  "group", "charifnotgroup", "groupnotmuted", "notchar", "original", "isMobile".toLowerCase(), "lastgenerationtype", "hasextension",
  "newline", "space", "trim", "noop", "reverse", "banned", "outlet",
  "date", "time", "isodate", "isotime", "weekday", "datetime", "datetimeformat", "idleduration", "idle_duration", "timediff",
  "random", "roll", "dice", "pick", "randomlist",
  "getvar", "getglobalvar", "setvar", "setglobalvar", "addvar", "addglobalvar", "incvar", "incglobalvar", "decvar", "decglobalvar",
  "hasvar", "varexists", "globalvarexists", "deletevar", "flushvar", "deleteglobalvar", "flushglobalvar",
  "setvarkey", "getvarkey", "setvarindex", "getvarindex", "setglobalvarkey", "getglobalvarkey",
]);

const pad = (n: number, width = 2) => String(n).padStart(width, "0");
const timeZone = /^(.*)_UTC([+-]\d+(?:\.\d+)?)$/i;

function formattedTime(date: Date, macro: string): string {
  const utc = macro.match(timeZone);
  if (utc) {
    const shifted = new Date(date.getTime() + Number(utc[2] ?? 0) * 3600_000);
    const lower = utc[1].toLowerCase();
    if (lower === "date") return `${shifted.getUTCFullYear()}-${pad(shifted.getUTCMonth() + 1)}-${pad(shifted.getUTCDate())}`;
    if (lower === "time") return `${pad(shifted.getUTCHours())}:${pad(shifted.getUTCMinutes())}`;
    if (lower === "isodate") return shifted.toISOString().slice(0, 10);
    if (lower === "isotime") return shifted.toISOString().slice(11, 19);
    if (lower === "weekday") return ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][shifted.getUTCDay()];
  }
  if (macro.toLowerCase() === "date") return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
  if (macro.toLowerCase() === "time") return `${pad(date.getHours())}:${pad(date.getMinutes())}`;
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

const WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];

/** moment.js 风格日期格式（支持 datetimeformat 的常用 token）。 */
function formatMomentPattern(date: Date, pattern: string): string {
  const hour12 = date.getHours() % 12 || 12;
  const tokens: Record<string, string> = {
    YYYY: String(date.getFullYear()), YY: String(date.getFullYear()).slice(-2),
    MMMM: ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][date.getMonth()],
    MMM: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][date.getMonth()],
    MM: pad(date.getMonth() + 1), M: String(date.getMonth() + 1),
    DD: pad(date.getDate()), D: String(date.getDate()),
    dddd: WEEKDAYS[date.getDay()], ddd: WEEKDAYS[date.getDay()].slice(0, 3), dd: WEEKDAYS[date.getDay()].slice(0, 2),
    HH: pad(date.getHours()), H: String(date.getHours()), hh: pad(hour12), h: String(hour12),
    mm: pad(date.getMinutes()), m: String(date.getMinutes()), ss: pad(date.getSeconds()), s: String(date.getSeconds()),
    A: date.getHours() < 12 ? "AM" : "PM", a: date.getHours() < 12 ? "am" : "pm",
  };
  return pattern.replace(/YYYY|MMMM|dddd|MMM|ddd|YY|MM|M|DD|D|HH|H|hh|h|mm|m|ss|s|A|a|\[[^\]]*\]/g, token => {
    if (token.startsWith("[") && token.endsWith("]")) return token.slice(1, -1);
    return tokens[token] ?? token;
  });
}

/** 近似 moment.duration().humanize() 的简短描述。 */
function humanizeDuration(ms: number): string {
  const abs = Math.abs(ms);
  const seconds = Math.round(abs / 1000);
  const minutes = Math.round(seconds / 60);
  const hours = Math.round(minutes / 60);
  const days = Math.round(hours / 24);
  let text: string;
  if (seconds < 45) text = "a few seconds";
  else if (seconds < 90) text = "a minute";
  else if (minutes < 45) text = `${minutes} minutes`;
  else if (minutes < 90) text = "an hour";
  else if (hours < 22) text = `${hours} hours`;
  else if (hours < 36) text = "a day";
  else text = `${days} days`;
  return ms < 0 ? `${text} ago` : `in ${text}`;
}

function splitArguments(value: string): string[] {
  const result: string[] = [];
  let current = "", quoted = false, quote = "";
  for (let i = 0; i < value.length; i++) {
    const char = value[i];
    if (quoted) {
      if (char === quote) { quoted = false; continue; }
      current += char;
    } else if (char === '"' || char === "'") { quoted = true; quote = char; }
    else if (char === " " || char === "\n" || char === "\t") {
      if (current) { result.push(current); current = ""; }
    } else current += char;
  }
  if (current) result.push(current);
  return result;
}

/** ST readSingleArgsRandomList：:: 优先于 ,，逗号支持 \, 转义。 */
function randomListItems(raw: string): string[] {
  if (raw.includes("::")) return raw.split("::").map(item => item.trim());
  return raw.replace(/\\,/g, "##COMMA##").split(",").map(item => item.trim().replace(/##COMMA##/g, ","));
}

function rollDice(formulaRaw: string, random: () => number): number | null {
  const formula = formulaRaw.trim();
  const normalized = /^\d+$/.test(formula) ? `1d${formula}` : formula;
  // 支持 N*XdY 组合与末尾 +/- 修正项（覆盖 droll 常用格式）。
  const simple = normalized.match(/^(\d*)d(\d+)([+-]\d+)?$/i);
  if (simple) {
    const count = Number(simple[1] || 1), sides = Number(simple[2]);
    if (count < 1 || count > 1000 || sides < 1 || sides > 1_000_000) return null;
    let total = Number(simple[3] ?? 0);
    for (let i = 0; i < count; i++) total += Math.floor(random() * sides) + 1;
    return total;
  }
  const numeric = normalized.match(/^\d+(?:[+-]\d+)*$/);
  if (numeric) {
    try { return Function(`"use strict"; return (${normalized});`)(); } catch { return null; }
  }
  return null;
}

/** 解析宏文本为 {name, argsText, params}：params 按 :: 拆分（多参数宏用），argsText 为原始参数段。 */
function parseMacroCall(raw: string): { name: string; argsText: string; params: string[] } | null {
  const body = raw.trim().replace(/^\/+/, "");
  if (raw.trim().startsWith("//") || !body) return null;
  const match = body.match(/^([^\s:]+)\s*([\s\S]*)$/);
  if (!match) return null;
  const name = match[1].toLowerCase();
  const tail = match[2];
  if (tail.startsWith("::")) {
    const rest = tail.slice(2);
    return { name, argsText: rest, params: rest.split("::") };
  }
  if (tail.startsWith(":")) {
    const rest = tail.slice(1);
    return { name, argsText: rest, params: rest.split("::") };
  }
  const trimmed = tail.trim();
  return { name, argsText: trimmed, params: trimmed ? trimmed.split(/\s+/) : [] };
}

function expandLegacyTags(text: string, context: MacroContext): string {
  const char = context.character.name || "";
  const user = context.userName || "用户";
  return text
    .replace(/<(USER|BOT|CHAR)>/gi, (_m, tag: string) => tag.toUpperCase() === "USER" ? user : char)
    .replace(/<(CHARIFNOTGROUP|GROUP)>/gi, char);
}

/** SillyTavern 宏展开（兼容官方 1.20.1 宏定义）。 */
export function expandMacros(content: string, context: MacroContext): MacroExpansion {
  if (!content) return { text: "", diagnostics: [] };
  const diagnostics: PromptMacroDiagnostic[] = [];
  const seenUnknown = new Set<string>();
  const now = context.now ?? new Date();
  const random = context.random ?? Math.random;
  let originalUsed = false;

  let text = content
    // 作用域注释 {{//}} ... {{///}}：整块移除且不执行内部宏
    .replace(/\{\{\/\/\}\}[\s\S]*?\{\{\/{3,}\}\}/g, "")
    .replace(/\{\{\/\/[\s\S]*?\}\}/g, (whole) => whole.includes("\n") ? "" : whole);

  // 先处理非嵌套花括号的块注释
  text = text.replace(/\{\{\/\/[^\{}]*\}\}/g, "");
  text = expandLegacyTags(text, context);

  const value = (raw: string): string | undefined => {
    const shorthand = raw.trim();
    if (shorthand.startsWith(".") && shorthand.length > 1 && !shorthand.includes(" ")) {
      const v = context.variables?.chat?.[shorthand.slice(1)];
      return v === undefined || v === null ? "" : typeof v === "string" ? v : JSON.stringify(v);
    }
    if (shorthand.startsWith("$") && shorthand.length > 1 && !shorthand.includes(" ")) {
      const v = context.variables?.global?.[shorthand.slice(1)];
      return v === undefined || v === null ? "" : typeof v === "string" ? v : JSON.stringify(v);
    }
    const call = parseMacroCall(raw);
    if (!call) return "";
    const { name, argsText } = call;
    const params = call.params;
    if (timeZone.test(name)) return formattedTime(now, name);
    if (!supported.has(name)) return undefined;

    const vars = context.variables ?? {};
    const storeFor = (scope: "chat" | "global") => {
      const store = (vars[scope] ??= {});
      if (context.variables) context.variables[scope] = store;
      return store;
    };
    const readVar = (scope: "chat" | "global", key: string): unknown => (vars[scope] ?? {})[key.trim()];
    const fmtValue = (v: unknown): string => v === undefined || v === null ? "" : typeof v === "string" ? v : JSON.stringify(v);
    const addNumericOrString = (scope: "chat" | "global", key: string, valueRaw: string): string => {
      const store = storeFor(scope);
      const currentRaw = store[key.trim()];
      const current = currentRaw === undefined || currentRaw === null ? "0" : String(currentRaw);
      try {
        const parsed = JSON.parse(current);
        if (Array.isArray(parsed)) {
          parsed.push(valueRaw);
          store[key.trim()] = JSON.stringify(parsed);
          return fmtValue(parsed);
        }
      } catch { /* 非 JSON 数组 */ }
      const inc = Number(valueRaw), cur = Number(current);
      if (Number.isNaN(inc) || Number.isNaN(cur)) {
        const next = (currentRaw ? current : "") + valueRaw;
        store[key.trim()] = next;
        return next;
      }
      const next = cur + inc;
      store[key.trim()] = next;
      return String(next);
    };

    switch (name) {
      case "char": case "bot": return context.character.name;
      case "user": return context.userName || "用户";
      case "group": case "charifnotgroup": case "groupnotmuted": return context.character.name;
      case "notchar": return context.userName || "用户";
      case "persona": case "personadescription": case "userpersona": return context.persona ?? "";
      case "description": case "chardescription": return context.character.description;
      case "personality": case "charpersonality": return context.character.personality;
      case "scenario": case "charscenario": return context.character.scenario;
      case "firstmessage": case "charfirstmessage": case "greeting": {
        const index = Number(params[0] ?? 0);
        if (!Number.isFinite(index) || index < 0) return "";
        if (index === 0) return context.character.firstMessage ?? "";
        return context.character.alternateGreetings?.[Math.floor(index) - 1] ?? "";
      }
      case "mes_example": case "mesexample": case "dialogue_examples":
        return (context.character.exampleDialogues ?? []).join("\n");
      case "mesexamples":
        return (context.character.exampleDialogues ?? []).map(b => `<START>\n${b}`).join("\n");
      case "mesexamplesraw":
        return context.character.mesExamplesRaw ?? (context.character.exampleDialogues ?? []).join("\n");
      case "charprompt": case "system_prompt": return context.character.charPrompt ?? context.systemPrompt ?? "";
      case "charinstruction": case "charjailbreak": return context.character.charInstruction ?? context.postHistoryInstructions ?? "";
      case "posthistoryinstructions": return context.postHistoryInstructions ?? "";
      case "chardepthprompt": return context.character.charDepthPrompt ?? "";
      case "charcreatornotes": case "creatornotes": return context.character.creatorNotes ?? "";
      case "charversion": case "version": case "char_version": return context.character.charVersion ?? context.character.version ?? "";
      case "input": return context.input ?? "";
      case "model": return context.model ?? "";
      case "maxcontext": case "maxcontexttokens": case "maxprompt": case "maxprompttokens":
        return context.maxContextTokens === undefined ? "" : String(context.maxContextTokens);
      case "maxresponse": case "maxresponsetokens":
        return context.maxResponseTokens === undefined ? "" : String(context.maxResponseTokens);
      case "chatname": return context.chatName ?? "";
      case "lastmessage": {
        const msgs = context.messages ?? [];
        return msgs.length ? msgs[msgs.length - 1].content : "";
      }
      case "lastusermessage": return lastMsg("user");
      case "lastcharmessage": return lastMsg("assistant");
      case "lastmessageid": {
        const msgs = context.messages ?? [];
        return msgs.length ? String(msgs.length - 1) : "";
      }
      case "firstincludedmessageid": case "firstdisplayedmessageid":
        return context.messages?.length ? "0" : "";
      case "lastswipeid": case "currentswipeid": {
        const msgs = context.messages ?? [];
        const lastAssistant = [...msgs].reverse().find(m => m.role === "assistant") as ChatMessage | undefined;
        if (!lastAssistant) return "";
        if (name === "lastswipeid") return String(lastAssistant.alternatives?.length ?? 1);
        return String((lastAssistant.alternativeIndex ?? 0) + 1);
      }
      case "allchatrange": {
        const len = context.messages?.length ?? 0;
        return len ? `0-${len - 1}` : "";
      }
      case "lastgenerationtype": return context.lastGenerationType ?? "";
      case "hasextension": return "false";
      case "original": {
        if (originalUsed) return "";
        originalUsed = true;
        return context.original ?? "";
      }
      case "ismobile": return "false";
      case "newline": {
        const count = Math.max(1, Math.min(100, Number(params[0] ?? 1) || 1));
        return "\n".repeat(count);
      }
      case "space": {
        const count = Math.max(1, Math.min(200, Number(params[0] ?? 1) || 1));
        return " ".repeat(count);
      }
      case "trim": return "{{trim}}";
      case "noop": return "";
      case "reverse": return Array.from(argsText).reverse().join("");
      case "banned": return "";
      case "outlet": return "";
      case "random": {
        const values = randomListItems(argsText);
        if (!values.length || values.length === 1 && !values[0]) return "";
        return values[Math.min(values.length - 1, Math.floor(random() * values.length))];
      }
      case "pick": {
        const separator = argsText.match(/\bseparator\s*=\s*("[^"]*"|'[^']*')/i);
        const listText = argsText.match(/\blist\s*=\s*("[^"]*"|'[^']*')/i)?.[1]?.slice(1, -1);
        let values: string[];
        if (listText !== undefined || separator) {
          const sep = separator?.[1]?.slice(1, -1) ?? ",";
          values = (listText ?? argsText.replace(/\bseparator\s*=\s*("[^"]*"|'[^']*')/ig, "").trim()).split(sep);
        } else {
          values = randomListItems(argsText);
        }
        return values.length && values[0] !== undefined ? values[Math.min(values.length - 1, Math.floor(random() * values.length))] : "";
      }
      case "randomlist": {
        const values = argsText.split(/[\n,]/).map(s => s.trim()).filter(Boolean);
        return values.length ? values[Math.min(values.length - 1, Math.floor(random() * values.length))] : "";
      }
      case "roll": case "dice": {
        const result = rollDice(argsText, random);
        if (result === null) { diagnostics.push({ macro: `{{${raw}}}`, status: "invalid", message: "骰子格式无效，例如 2d6 或 3d6+4" }); return ""; }
        return String(result);
      }
      case "getvar": case "getglobalvar": {
        const scope = name === "getglobalvar" ? "global" : "chat";
        const rawValue = readVar(scope, params[0] ?? argsText);
        return rawValue === undefined ? (params.length > 1 ? params.slice(1).join("::") : "") : fmtValue(rawValue);
      }
      case "hasvar": case "varexists": case "globalvarexists": {
        const scope = name === "globalvarexists" ? "global" : "chat";
        return String((params[0] ?? argsText.trim()) in (vars[scope] ?? {}));
      }
      case "deletevar": case "flushvar": case "deleteglobalvar": case "flushglobalvar": {
        const scope = name.includes("global") ? "global" : "chat";
        const key = (params[0] ?? argsText).trim();
        if (vars[scope]) delete vars[scope]![key];
        return "";
      }
      case "setvarkey": case "setvarindex": case "setglobalvarkey": {
        const scope = name.startsWith("setglobal") ? "global" : "chat";
        const varName = (params[0] ?? "").trim();
        const key = (params[1] ?? "").trim();
        const val = params.slice(2).join("::");
        if (!varName || !key) return "";
        let obj: any = {};
        try { obj = JSON.parse(String(readVar(scope, varName) ?? "{}")); } catch { obj = {}; }
        if (Array.isArray(obj)) obj[Number(key)] = val; else if (obj && typeof obj === "object") obj[key] = val; else obj = { [key]: val };
        storeFor(scope)[varName] = JSON.stringify(obj);
        return "";
      }
      case "getvarkey": case "getvarindex": case "getglobalvarkey": {
        const scope = name.startsWith("getglobal") ? "global" : "chat";
        const varName = (params[0] ?? "").trim();
        const key = (params[1] ?? "").trim();
        try {
          const obj = JSON.parse(String(readVar(scope, varName) ?? "null"));
          if (obj !== null && typeof obj === "object" && key in obj) return fmtValue(obj[key]);
        } catch { /* 非 JSON */ }
        return "";
      }
      case "setvar": case "setglobalvar": {
        const scope = name === "setglobalvar" ? "global" : "chat";
        const key = (params.length > 1 ? params[0] : (argsText.split(/\s+/)[0] ?? "")).trim();
        if (!key) return "";
        const value = params.length > 1 ? params.slice(1).join("::") : argsText.slice(key.length).trim();
        storeFor(scope)[key] = value;
        return "";
      }
      case "addvar": case "addglobalvar": {
        const scope = name === "addglobalvar" ? "global" : "chat";
        const key = (params.length > 1 ? params[0] : (argsText.split(/\s+/)[0] ?? "")).trim();
        if (!key) return "";
        const value = params.length > 1 ? params.slice(1).join("::") : argsText.slice(key.length).trim();
        addNumericOrString(scope, key, value);
        return "";
      }
      case "incvar": case "decvar": case "incglobalvar": case "decglobalvar": {
        const scope = name.includes("global") ? "global" : "chat";
        const key = (params[0] ?? argsText).trim();
        if (!key) return "";
        const current = Number(readVar(scope, key) ?? 0);
        const base = Number.isFinite(current) ? current : 0;
        const next = name.startsWith("inc") ? base + 1 : base - 1;
        storeFor(scope)[key] = next;
        return String(next);
      }
      case "date": case "time": case "isodate": case "isotime": case "weekday": {
        if (name === "time" && /^UTC[+-]\d+$/i.test(argsText)) {
          const offset = Number(argsText.match(/^UTC([+-]\d+)$/i)![1]);
          const d = new Date(now.getTime() + now.getTimezoneOffset() * 60_000 + offset * 3600_000);
          return `${pad(d.getHours())}:${pad(d.getMinutes())}`;
        }
        if (argsText && (name === "time" || name === "date")) return formatMomentPattern(now, argsText);
        return formattedTime(now, name);
      }
      case "datetime": case "datetimeformat": {
        if (!argsText) return formattedTime(now, name);
        return formatMomentPattern(now, argsText);
      }
      case "idleduration": case "idle_duration": {
        const msgs = (context.messages ?? []).filter(m => m.role !== "system");
        const last = msgs.length > 1 ? msgs[msgs.length - 2] : undefined;
        if (last?.createdAt) {
          const then = new Date(last.createdAt).getTime();
          if (!Number.isNaN(then)) return humanizeDuration(then - now.getTime());
        }
        return "a few seconds ago";
      }
      case "timediff": {
        const left = Date.parse(params[0] ?? argsText), right = Date.parse(params[1] ?? "");
        if (Number.isNaN(left) || Number.isNaN(right)) return "";
        return humanizeDuration(left - right);
      }
      default: return undefined;
    }
  };

  function lastMsg(role: "user" | "assistant"): string {
    const msgs = context.messages ?? [];
    for (let i = msgs.length - 1; i >= 0; i--) if (msgs[i].role === role) return msgs[i].content;
    return "";
  }

  const falsy = (v: string) => v === "" || /^(false|off|0)$/i.test(v.trim());
  const evalCondition = (condRaw: string): boolean => {
    let cond = condRaw.trim();
    let inverted = false;
    if (cond.startsWith("!")) { inverted = true; cond = cond.slice(1).trim(); }
    let val = cond;
    if (/^[.$]\S+$/.test(cond)) {
      val = value(cond) ?? "";
    } else if (/^[A-Za-z_][\w]*$/.test(cond) && supported.has(cond.toLowerCase())) {
      val = value(cond) ?? "";
    } else if (cond.includes("{{")) {
      val = expandMacros(cond, { ...context, variables: context.variables }).text;
    }
    const f = falsy(val);
    return inverted ? f : !f;
  };
  // 找出文本中最外层完整 {{if}}...{{/if}} 区间（支持标签内嵌套宏如 {{if {{getvar::x}}}}）
  const findBalancedTag = (src: string, from: number): { start: number; end: number; inner: string } | null => {
    const start = src.indexOf("{{", from);
    if (start < 0) return null;
    let depth = 1, p = start + 2;
    while (p < src.length && depth > 0) {
      if (src[p] === "{" && src[p + 1] === "{") { depth++; p += 2; continue; }
      if (src[p] === "}" && src[p + 1] === "}") { depth--; p += 2; continue; }
      p++;
    }
    if (depth !== 0) return null;
    return { start, end: p, inner: src.slice(start + 2, p - 2) };
  };
  const isIfOpen = (inner: string) => /^\s*if(?:\s|:|$)/i.test(inner.trim()) && inner.trim() !== "if";
  const isIfOpenAny = (inner: string) => /^\s*if\b/i.test(inner.trim());
  const isIfClose = (inner: string) => /^\s*\/if\s*$/i.test(inner);
  const isElseTag = (inner: string) => /^\s*else\s*$/i.test(inner);
  const resolveIfBlocks = (input: string, depth: number): string => {
    if (depth > 32) return input;
    let out = "", i = 0;
    while (i < input.length) {
      // 找下一个 {{if ...}} 起点（跳过普通 {{...}}）
      let scan = i, open: ReturnType<typeof findBalancedTag> = null;
      while (scan < input.length) {
        const candidate = findBalancedTag(input, scan);
        if (!candidate) { scan = input.length; break; }
        if (isIfOpen(candidate.inner) || (isIfOpenAny(candidate.inner) && candidate.inner.trim().length > 2)) { open = candidate; break; }
        scan = candidate.end;
      }
      if (!open) { out += input.slice(i); break; }
      out += input.slice(i, open.start);
      let cursor = open.end, nest = 1;
      let elseStart = -1, elseEnd = -1, closeStart = -1, closeEnd = -1;
      while (cursor < input.length && nest > 0) {
        const tag = findBalancedTag(input, cursor);
        if (!tag) break;
        if (isIfOpen(tag.inner)) nest++;
        else if (isIfClose(tag.inner)) {
          nest--;
          if (nest === 0) { closeStart = tag.start; closeEnd = tag.end; break; }
        } else if (nest === 1 && isElseTag(tag.inner)) {
          elseStart = tag.start; elseEnd = tag.end;
        }
        cursor = tag.end;
      }
      if (closeStart < 0) { out += input.slice(open.start); return out; }
      const thenPart = elseStart >= 0 ? input.slice(open.end, elseStart) : input.slice(open.end, closeStart);
      const elsePart = elseStart >= 0 ? input.slice(elseEnd, closeStart) : "";
      const condText = open.inner.trim().replace(/^if\s*[:\s]\s*/i, "");
      const chosen = evalCondition(condText) ? thenPart : elsePart;
      out += expandMacros(resolveIfBlocks(chosen, depth + 1), context).text.trim();
      i = closeEnd;
    }
    return out;
  };

  let result = resolveIfBlocks(text, 0);
  // 由内向外展开剩余嵌套宏（允许参数内含换行）
  const macroPattern = /\{\{([^{}]{0,8192})\}\}/;
  for (let pass = 0; pass < 64; pass++) {
    const match = macroPattern.exec(result);
    if (!match) break;
    // 单次替换当前最内层所有宏
    result = result.replace(/\{\{([^{}]{0,8192})\}\}/g, (whole, raw: string) => {
      const replacement = value(raw);
      if (replacement === undefined) {
        const key = raw.trim().toLowerCase();
        if (!seenUnknown.has(key)) {
          seenUnknown.add(key);
          diagnostics.push({ macro: whole, status: "unsupported", message: "宏未展开，已保留原文" });
        }
        return whole;
      }
      return replacement;
    });
  }
  result = result.replace(/(?:\r?\n)*\{\{\s*trim\s*\}\}(?:\r?\n)*/gi, "");
  return { text: result, diagnostics };
}

/** Backward-compatible shorthand for character-card rendering. */
export function expandChatMacros(content: string, characterName: string, userName = "用户"): string {
  return expandMacros(content, {
    character: { name: characterName, description: "", personality: "", scenario: "", firstMessage: "", exampleDialogues: [] }, userName,
  }).text;
}
