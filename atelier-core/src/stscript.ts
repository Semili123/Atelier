/** STScript 常用子集解释器（零 eval）：支持变量读写/数值增减、/if 条件块、管道 | 与 {{pipe}}、常用宏与基础输出（纯函数）。 */
import { expandMacros } from "./macros.ts";
import type { MacroContext, MacroVariableStore } from "./macros.ts";
import type { CharacterCard, ChatMessage } from "./types.ts";

type MacroChar = MacroContext["character"];

export interface StScriptContext {
  character: MacroChar;
  userName?: string;
  variables?: MacroVariableStore;
  messages?: ChatMessage[];
  now?: Date;
  random?: () => number;
}

export interface StScriptResult {
  ok: boolean;
  output: string;
  pipe: string;
  errors: string[];
  executed: number;
  variables: MacroVariableStore;
}

type Stmt =
  | { kind: "cmd"; name: string; rawArgs: string }
  | { kind: "if"; condTokens: string[]; thenBlock: Stmt[]; elseBlock: Stmt[] };

type Token = { type: "word"; value: string } | { type: "sym"; value: "{" | "}" | ";" };

const KNOWN_COMMANDS = new Set([
  "/setvar", "/setlocalvar", "/setglobalvar", "/getvar", "/getlocalvar", "/getglobalvar",
  "/addvar", "/addlocalvar", "/addglobalvar", "/subvar", "/incvar", "/incglobalvar", "/decvar", "/decglobalvar",
  "/deletevar", "/deleteglobalvar", "/echo", "/if", "/else", "/pass", "/noop", "/return", "/comment",
]);

/** 判断输入框文本是否属于可本地执行的 STScript 命令（避免把普通 /笑 等聊天文本误吞）。 */
export function isStScriptInput(text: string): boolean {
  const trimmed = text.trimStart();
  if (!trimmed.startsWith("/")) return false;
  const first = trimmed.split(/[\s\n]/, 1)[0].toLowerCase();
  return KNOWN_COMMANDS.has(first);
}

function tokenize(source: string): Token[] {
  const tokens: Token[] = [];
  let i = 0;
  let buf = "";
  let quote: string | null = null;
  const flush = () => {
    if (buf) { tokens.push({ type: "word", value: buf }); buf = ""; }
  };
  while (i < source.length) {
    const ch = source[i];
    if (quote) {
      if (ch === "\\" && i + 1 < source.length) { buf += source[i + 1]; i += 2; continue; }
      if (ch === quote) { quote = null; i++; continue; }
      buf += ch; i++; continue;
    }
    if (ch === '"' || ch === "'") { quote = ch; i++; continue; }
    if (ch === "/" && source[i + 1] === "/" ) {
      while (i < source.length && source[i] !== "\n") i++;
      continue;
    }
    if (source.startsWith("{{", i)) {
      // 宏表达式 {{...}} 必须作为完整词内片段保留，不能被当成代码块 { } 拆开
      const closeIdx = source.indexOf("}}", i + 2);
      if (closeIdx >= 0) { buf += source.slice(i, closeIdx + 2); i = closeIdx + 2; continue; }
    }
    if (ch === "{") { flush(); tokens.push({ type: "sym", value: "{" }); i++; continue; }
    if (ch === "}") { flush(); tokens.push({ type: "sym", value: "}" }); i++; continue; }
    if (ch === "|" || ch === ";" || ch === "\n") {
      flush();
      const prev = tokens[tokens.length - 1];
      // 前一条语句结束（词元结束或右花括号结束）时才写入分号，避免连续分隔符或 { 后产生空语句
      if (prev && (prev.type === "word" || (prev.type === "sym" && prev.value === "}"))) {
        tokens.push({ type: "sym", value: ";" });
      }
      i++; continue;
    }
    if (/\s/.test(ch)) { flush(); i++; continue; }
    buf += ch;
    i++;
  }
  flush();
  return tokens;
}

function stripQuotes(s: string): string {
  const t = s.trim();
  if (t.length >= 2 && ((t[0] === '"' && t[t.length - 1] === '"') || (t[0] === "'" && t[t.length - 1] === "'"))) {
    return t.slice(1, -1);
  }
  return t;
}

function parseStatements(tokens: Token[], posRef: { pos: number }, inBrace: boolean): Stmt[] {
  const out: Stmt[] = [];
  while (posRef.pos < tokens.length) {
    const tok = tokens[posRef.pos];
    if (tok.type === "sym" && tok.value === ";") { posRef.pos++; continue; }
    if (tok.type === "sym" && tok.value === "}") {
      if (!inBrace) throw new Error("STScript 中有多余的 }");
      posRef.pos++;
      return out;
    }
    if (tok.type !== "word") throw new Error(`意外的符号 ${tok.value}`);
    const lower = tok.value.toLowerCase();
    if (lower === "/if") {
      posRef.pos++;
      const condTokens: string[] = [];
      while (posRef.pos < tokens.length) {
        const t = tokens[posRef.pos];
        if (t.type === "sym" && t.value === "{") break;
        if (t.type === "sym" && t.value === ";") throw new Error("/if 条件后缺少 { 代码块");
        condTokens.push(t.type === "word" ? t.value : t.value);
        posRef.pos++;
      }
      const open = tokens[posRef.pos];
      if (!open || open.type !== "sym" || open.value !== "{") throw new Error("/if 条件后需要 { ... } 代码块");
      posRef.pos++;
      const thenBlock = parseStatements(tokens, posRef, true);
      // 跳过 then 后的换行分隔符；若下一项为 /else 或 else 则解析 else 块
      let look = posRef.pos;
      while (look < tokens.length && tokens[look].type === "sym" && tokens[look].value === ";") look++;
      let elseBlock: Stmt[] = [];
      if (look < tokens.length && tokens[look].type === "word" && ["\/else", "else"].includes(tokens[look].value.toLowerCase())) {
        posRef.pos = look + 1;
        let braceLook = posRef.pos;
        while (braceLook < tokens.length && tokens[braceLook].type === "sym" && tokens[braceLook].value === ";") braceLook++;
        const openElse = tokens[braceLook];
        if (!openElse || openElse.type !== "sym" || openElse.value !== "{") throw new Error("/else 后需要 { ... } 代码块");
        posRef.pos = braceLook + 1;
        elseBlock = parseStatements(tokens, posRef, true);
      } else {
        posRef.pos = look;
      }
      out.push({ kind: "if", condTokens, thenBlock, elseBlock });
      continue;
    }
    if (!tok.value.startsWith("/")) {
      throw new Error(`无法识别的 STScript 语句「${tok.value}」（命令需以 / 开头）`);
    }
    posRef.pos++;
    const rawParts: string[] = [];
    while (posRef.pos < tokens.length) {
      const t = tokens[posRef.pos];
      if (t.type === "sym" && (t.value === ";" || t.value === "}")) break;
      rawParts.push(t.value);
      posRef.pos++;
    }
    if (lower !== "/else" || rawParts.length) out.push({ kind: "cmd", name: lower, rawArgs: rawParts.join(" ") });
  }
  if (inBrace) throw new Error("STScript 代码块缺少闭合的 }");
  return out;
}

function fmtVar(v: unknown): string {
  if (v === undefined || v === null) return "";
  if (typeof v === "string") return v;
  if (typeof v === "object") return JSON.stringify(v);
  return String(v);
}

function parseKeyValue(raw: string, pipe: string): { key: string; value: string } {
  const s = stripQuotes(raw.trim());
  const eq = s.indexOf("=");
  if (eq > 0) {
    return { key: s.slice(0, eq).trim().replace(/^['"]|['"]$/g, ""), value: stripQuotes(s.slice(eq + 1).trim()) };
  }
  const m = s.match(/^(\S+)\s+([\s\S]*)$/);
  if (m) return { key: m[1], value: stripQuotes(m[2].trim()) };
  return { key: s.trim(), value: stripQuotes(pipe) };
}

function truthy(v: string): boolean {
  const t = v.trim().toLowerCase();
  return t !== "" && t !== "0" && t !== "false" && t !== "null" && t !== "undefined";
}

function compareOperands(left: string, op: string, right: string): boolean {
  const ln = Number(left);
  const rn = Number(right);
  const bothNum = left.trim() !== "" && right.trim() !== "" && Number.isFinite(ln) && Number.isFinite(rn);
  switch (op) {
    case "==": case "=": return bothNum ? ln === rn : left.trim() === right.trim();
    case "!=": return bothNum ? ln !== rn : left.trim() !== right.trim();
    case ">": return bothNum ? ln > rn : left > right;
    case "<": return bothNum ? ln < rn : left < right;
    case ">=": return bothNum ? ln >= rn : left >= right;
    case "<=": return bothNum ? ln <= rn : left <= right;
    case "contains": case "includes": return left.includes(right);
    default: return false;
  }
}

/** 执行 STScript 子集；内部克隆变量表，解析或运行报错时返回的 variables 保留已执行部分供调用方决定是否落盘。 */
export function runStScript(source: string, ctx: StScriptContext): StScriptResult {
  const variables: MacroVariableStore = structuredClone(ctx.variables ?? {});
  variables.chat = { ...(variables.chat ?? {}) };
  variables.global = { ...(variables.global ?? {}) };
  const errors: string[] = [];
  const outputs: string[] = [];
  let pipe = "";
  let executed = 0;
  let halted = false;

  const macroCtx = (pipeVal: string): MacroContext => ({
    character: ctx.character,
    userName: ctx.userName,
    variables,
    ...(ctx.messages ? { messages: ctx.messages } : {}),
    ...(ctx.now ? { now: ctx.now } : {}),
    ...(ctx.random ? { random: ctx.random } : {}),
    lastGenerationType: "script",
    input: pipeVal,
  });

  const expand = (raw: string): string => {
    const withPipe = raw.replace(/\{\{\s*pipe\s*\}\}/gi, () => pipe);
    return expandMacros(withPipe, macroCtx(pipe)).text;
  };

  const storeForScope = (scope: "chat" | "global" | "local") => {
    if (scope === "global") return variables.global!;
    if (scope === "local") return (variables.local = variables.local ?? {});
    return variables.chat!;
  };

  const evalCondition = (condTokens: string[]): boolean => {
    const expanded = condTokens.map(t => expand(t).trim()).filter(Boolean);
    if (!expanded.length) return false;
    if (expanded.length >= 3) {
      const [left, opRaw, ...rest] = expanded;
      const op = opRaw.toLowerCase();
      return compareOperands(left, op, stripQuotes(rest.join(" ")));
    }
    if (expanded.length === 2) {
      const joined = `${expanded[0]} ${expanded[1]}`;
      const m = joined.match(/^(.+?)\s*(==|!=|>=|<=|=|>|<|contains)\s*([\s\S]+)$/i);
      if (m) return compareOperands(m[1].trim(), m[2].toLowerCase(), stripQuotes(m[3].trim()));
      return truthy(expand(expanded[0])) && truthy(expand(expanded[1]));
    }
    const single = expanded[0];
    const m = single.match(/^(.+?)\s*(==|!=|>=|<=|=|>|<|contains)\s*([\s\S]+)$/i);
    if (m) return compareOperands(m[1].trim(), m[2].toLowerCase(), stripQuotes(m[3].trim()));
    return truthy(single);
  };

  const runBlock = (stmts: Stmt[]) => {
    for (const st of stmts) {
      if (halted) return;
      if (executed >= 500) throw new Error("STScript 执行步数超过 500 上限，已安全中止");
      if (st.kind === "if") {
        const cond = evalCondition(st.condTokens);
        runBlock(cond ? st.thenBlock : st.elseBlock);
        continue;
      }
      executed++;
      const cmd = st.name;
      const raw = expand(st.rawArgs).trim();
      const readKey = (fallback = "") => stripQuotes((raw.split(/\s+/)[0] || fallback).trim());
      switch (cmd) {
        case "/setvar": case "/setlocalvar": case "/setglobalvar": {
          const scope = cmd === "/setglobalvar" ? "global" : cmd === "/setlocalvar" ? "local" : "chat";
          const { key, value } = parseKeyValue(raw, pipe);
          if (!key) throw new Error(`${cmd} 缺少变量名`);
          storeForScope(scope)[key] = value;
          pipe = value;
          break;
        }
        case "/getvar": case "/getlocalvar": case "/getglobalvar": {
          const scope = cmd === "/getglobalvar" ? "global" : cmd === "/getlocalvar" ? "local" : "chat";
          const store = storeForScope(scope);
          let v = store[readKey()];
          if (v === undefined && scope === "chat" && variables.local) v = variables.local[readKey()];
          pipe = fmtVar(v);
          outputs.push(pipe);
          break;
        }
        case "/addvar": case "/addlocalvar": case "/addglobalvar":
        case "/subvar": {
          const scope = cmd === "/addglobalvar" ? "global" : cmd === "/addlocalvar" ? "local" : "chat";
          const { key, value } = parseKeyValue(raw, pipe);
          if (!key) throw new Error(`${cmd} 缺少变量名`);
          const store = storeForScope(scope);
          const cur = store[key];
          const n1 = Number(cur ?? 0);
          const n2 = Number(value);
          const factor = cmd === "/subvar" ? -1 : 1;
          const next: unknown = (cur !== undefined && Number.isFinite(n1) && value !== "" && Number.isFinite(n2))
            ? n1 + factor * n2
            : `${fmtVar(cur)}${value}`;
          store[key] = next;
          pipe = fmtVar(next);
          break;
        }
        case "/incvar": case "/incglobalvar": case "/decvar": case "/decglobalvar": {
          const scope = cmd.endsWith("globalvar") ? "global" : "chat";
          const key = readKey();
          if (!key) throw new Error(`${cmd} 缺少变量名`);
          const store = storeForScope(scope);
          const cur = Number(store[key] ?? 0);
          const delta = raw.split(/\s+/)[1] !== undefined && Number.isFinite(Number(raw.split(/\s+/)[1])) ? Number(raw.split(/\s+/)[1]) : 1;
          const next = (Number.isFinite(cur) ? cur : 0) + (cmd.startsWith("/dec") ? -delta : delta);
          store[key] = next;
          pipe = String(next);
          break;
        }
        case "/deletevar": case "/deleteglobalvar": {
          const store = storeForScope(cmd === "/deleteglobalvar" ? "global" : "chat");
          delete store[readKey()];
          pipe = "";
          break;
        }
        case "/echo": {
          pipe = stripQuotes(raw);
          outputs.push(pipe);
          break;
        }
        case "/pass": case "/noop": case "/comment":
          break;
        case "/return":
          if (raw) outputs.push(stripQuotes(raw));
          pipe = raw ? stripQuotes(raw) : pipe;
          halted = true;
          break;
        default:
          throw new Error(`暂不支持该 STScript 命令：${cmd}（支持变量、加减、/if 条件块、/echo、/return 与管道）`);
      }
    }
  };

  try {
    const tokens = tokenize(source);
    const stmts = parseStatements(tokens, { pos: 0 }, false);
    runBlock(stmts);
  } catch (e) {
    errors.push(e instanceof Error ? e.message : String(e));
  }

  return {
    ok: errors.length === 0,
    output: outputs.join("\n"),
    pipe,
    errors,
    executed,
    variables,
  };
}

/** 从角色卡构造 STScript 最小宏上下文用的角色对象。 */
export function macroCharacterFromCard(card: Pick<CharacterCard, "name" | "description" | "personality" | "scenario" | "firstMessage" | "exampleDialogues" | "alternateGreetings">): MacroChar {
  return {
    name: card.name, description: card.description, personality: card.personality,
    scenario: card.scenario, firstMessage: card.firstMessage, exampleDialogues: card.exampleDialogues,
    ...(card.alternateGreetings ? { alternateGreetings: card.alternateGreetings } : {}),
  };
}
