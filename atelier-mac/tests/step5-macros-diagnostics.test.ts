import assert from "node:assert/strict";
import { test } from "node:test";
import { expandMacros } from "../../atelier-core/src/macros.ts";
import { assemblePrompt } from "../../atelier-core/src/prompt.ts";
import { defaultCharacters, defaultPresets } from "../src/state.ts";

const character = { name: "林岚", description: "修复师", personality: "", scenario: "雨夜", firstMessage: "hi", exampleDialogues: [] };

test("{{if}} 条件块：真值/假值、else 分支、! 取反与空白裁剪", () => {
  const run = (s: string, vars: any = {}) => expandMacros(s, { character, userName: "U", variables: vars }).text;
  assert.equal(run("{{if description}}有设定{{else}}无设定{{/if}}"), "有设定");
  assert.equal(run("{{if personality}}有性格{{else}}无性格{{/if}}"), "无性格");
  assert.equal(run("{{if !personality}}  无性格  {{/if}}"), "无性格");
  for (const falsy of ["", "false", "FALSE", "off", "0"]) {
    const vars = { chat: { flag: falsy } };
    assert.equal(run("{{if .flag}}Y{{else}}N{{/if}}", vars), "N", `"${falsy}" 应为 falsy`);
  }
  assert.equal(run("{{if 1}}Y{{else}}N{{/if}}"), "Y");
});

test("{{if}} 惰性分支求值：未选中分支中的副作用宏（setvar）不得执行", () => {
  const vars: any = {};
  const out = expandMacros("{{if 0}}{{setvar::leak::bad}}可见{{else}}安全{{/if}}{{getvar::leak}}", {
    character, variables: vars,
  });
  assert.equal(out.text, "安全", "else 分支内容 + 空 getvar");
  assert.equal(vars.chat?.leak, undefined, "false 分支里的 setvar 不应执行");
});

test("{{if}} 嵌套条件块：内层先配对，外层 else 顶层识别", () => {
  const vars: any = {};
  const s = "{{if .a}}A{{if .b}}B{{else}}b{{/if}}{{else}}A0{{/if}}";
  assert.equal(expandMacros(s, { character, variables: { chat: { a: "1", b: "1" } } }).text, "AB");
  assert.equal(expandMacros(s, { character, variables: { chat: { a: "1", b: "0" } } }).text, "Ab");
  assert.equal(expandMacros(s, { character, variables: { chat: { a: "0", b: "1" } } }).text, "A0");
});

test("变量简写 {{.var}} 与 {{$var}} 及条件内宏名直写", () => {
  const vars: any = { chat: { hp: "90" }, global: { g: "hi" } };
  assert.equal(expandMacros("{{.hp}}/{{$g}}", { character, variables: vars }).text, "90/hi");
  assert.equal(expandMacros("{{.missing}}", { character, variables: vars }).text, "");
  assert.equal(expandMacros("{{if .hp}}ok{{/if}}", { character, variables: vars }).text, "ok");
  assert.equal(expandMacros("{{if {{getvar::hp}}}}ok{{/if}}", { character, variables: vars }).text, "ok");
});

test("世界书诊断：assemblePrompt 输出每个世界书条目的注入状态与原因", () => {
  const preset = {
    ...defaultPresets()[0],
    items: [],
    worldInfo: [
      { id: "w-on", title: "命中条目", keys: ["镇纸"], content: "镇纸设定内容", order: 1, enabled: true },
      { id: "w-off", title: "停用条目", keys: ["雨"], content: "停用内容", order: 2, enabled: false },
      { id: "w-miss", title: "未命中条目", keys: ["不存在的关键词xyz"], content: "未命中内容", order: 3, enabled: true },
    ],
  };
  const out = assemblePrompt({
    card: defaultCharacters()[0], preset,
    model: { id: "gpt-4o-mini", contextWindow: 16384 },
    messages: [{ id: "m1", role: "user", content: "镇纸在哪", createdAt: "" }],
  });
  assert.ok(Array.isArray(out.worldDiagnostics));
  const on = out.worldDiagnostics!.find(d => d.title === "命中条目")!;
  const off = out.worldDiagnostics!.find(d => d.title === "停用条目")!;
  const miss = out.worldDiagnostics!.find(d => d.title === "未命中条目")!;
  assert.equal(on.selected, true);
  assert.ok(on.tokens > 0);
  assert.equal(off.selected, false);
  assert.equal(off.reason, "已停用");
  assert.equal(miss.selected, false);
  assert.equal(miss.reason, "未命中");
});
