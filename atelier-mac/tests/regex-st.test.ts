import assert from "node:assert/strict";
import { test } from "node:test";
import { applyRegexChain, parseStRegexScript, type StRegexScript } from "../src/regex-engine.ts";

const mk = (over: Partial<StRegexScript> = {}): StRegexScript => ({
  scriptName: "测试规则",
  findRegex: "/foo/g",
  replaceString: "bar",
  trimStrings: [],
  placement: [2],
  disabled: false,
  markdownOnly: false,
  promptOnly: false,
  runOnEdit: true,
  substituteRegex: 0,
  minDepth: null,
  maxDepth: null,
  ...over,
});

test("正则脚本解析：ST findRegex 字符串 /pat/flags 与裸字符串（默认非全局）", () => {
  const a = parseStRegexScript(mk({ findRegex: "/foo/gi" }))!;
  assert.equal(a.pattern, "foo");
  assert.equal(a.flags, "gi");
  const b = parseStRegexScript(mk({ findRegex: "/foo/" }))!;
  assert.equal(b.flags, "", "无 flags 的 /foo/ 与 ST 一致不带 g，只替换第一处");
  assert.equal(applyRegexChain([b], "foo foo", { placement: 2, isPrompt: true }).text, "bar foo");
  const c = parseStRegexScript(mk({ findRegex: "foo" }))!;
  assert.equal(c.flags, "");
});

test("提示词与显示作用域：promptOnly 只进模型、markdownOnly 只上屏、普通规则两边生效且各自独立", () => {
  const both = mk({ promptOnly: false, markdownOnly: false, replaceString: "ALL" });
  const pOnly = mk({ promptOnly: true, markdownOnly: false, replaceString: "P" });
  const mOnly = mk({ promptOnly: false, markdownOnly: true, replaceString: "M" });
  // 分别测试三个规则各自在 prompt / display 下的行为
  for (const [rule, expectedPrompt, expectedDisplay] of [[both, "ALL", "ALL"], [pOnly, "P", "foo"], [mOnly, "foo", "M"]] as const) {
    assert.equal(applyRegexChain([rule], "foo", { placement: 2, isPrompt: true, isMarkdown: false }).text, expectedPrompt);
    assert.equal(applyRegexChain([rule], "foo", { placement: 2, isPrompt: false, isMarkdown: true }).text, expectedDisplay);
  }
  assert.equal(applyRegexChain([both, pOnly, mOnly], "foo", { placement: 2, isPrompt: true }).text, "ALL");
  assert.equal(applyRegexChain([both, pOnly, mOnly], "foo", { placement: 2, isMarkdown: true }).text, "ALL");
});

test("placement 过滤与 disabled", () => {
  const rule = mk({ placement: [1] });
  assert.equal(applyRegexChain([rule], "foo", { placement: 2, isPrompt: true }).text, "foo");
  assert.equal(applyRegexChain([rule], "foo", { placement: 1, isPrompt: true }).text, "bar");
  assert.equal(applyRegexChain([mk({ disabled: true })], "foo", { placement: 2, isPrompt: true }).text, "foo");
});

test("minDepth / maxDepth 按从末尾数的消息深度过滤（最后一条 depth=0）", () => {
  const min2 = mk({ minDepth: 2 });
  // 历史 4 条：depth 分别为 3,2,1,0；minDepth=2 作用于 depth>=2 的消息（旧的两条）
  assert.equal(applyRegexChain([min2], "foo", { placement: 2, isPrompt: true, depth: 1 }).text, "foo");
  assert.equal(applyRegexChain([min2], "foo", { placement: 2, isPrompt: true, depth: 2 }).text, "bar");

  const max2 = mk({ maxDepth: 2 });
  assert.equal(applyRegexChain([max2], "foo", { placement: 2, isPrompt: true, depth: 2 }).text, "bar");
  assert.equal(applyRegexChain([max2], "foo", { placement: 2, isPrompt: true, depth: 3 }).text, "foo");

  // ST 规则：minDepth 为 -1 或 null 不启用；maxDepth 为负不启用
  assert.equal(applyRegexChain([mk({ minDepth: -1 })], "foo", { placement: 2, isPrompt: true, depth: -1 }).text, "bar");
  assert.equal(applyRegexChain([mk({ maxDepth: -1 })], "foo", { placement: 2, isPrompt: true, depth: 0 }).text, "bar");
});

test("runOnEdit=false 在编辑后重应用时跳过", () => {
  assert.equal(applyRegexChain([mk({ runOnEdit: false })], "foo", { placement: 2, isPrompt: false, isMarkdown: true, isEdit: true }).text, "foo");
});

test("替换语法：{{match}}、$0、$1、命名捕获组 $<name> 与 trimStrings 行为", () => {
  // ST 源码：每个 $num（含 $0）与 $<name> 分支都过 filterString(trimStrings)，$<不存在> 返回空串
  const script = parseStRegexScript(mk({
    findRegex: "/<b>(.*?)(TAIL)<\\/b>/g",
    replaceString: "[$1|$<noSuchGroup>] + {{match}}",
    trimStrings: ["TAIL"],
  }))!;
  const out = applyRegexChain([script], "<b>内容TAIL</b>", { placement: 2, isPrompt: true }).text;
  assert.equal(out, "[内容|] + <b>内容</b>");

  // 命名捕获组
  const named = mk({ findRegex: "/(?<word>\\w+)/g", replaceString: "<$<word>>" });
  assert.equal(applyRegexChain([named], "ab", { placement: 2, isPrompt: true }).text, "<ab>");

  // {{match}} 替换整个匹配
  const simple = mk({ findRegex: "/foo/g", replaceString: "<{{match}}>" });
  assert.equal(applyRegexChain([simple], "a foo b", { placement: 2, isPrompt: true }).text, "a <foo> b");
});

test("substituteRegex 0/1/2：不展开 / 原样展开 / 转义展开", () => {
  // 宏展开用 characterName="A.B"
  const expand = (s: string) => s.replace(/\{\{user\}\}/g, "A.B");
  const r0 = mk({ findRegex: "/{{user}}/g", replaceString: "X", substituteRegex: 0 });
  const r1 = mk({ findRegex: "/{{user}}/g", replaceString: "X", substituteRegex: 1 });
  const r2 = mk({ findRegex: "/{{user}}/g", replaceString: "X", substituteRegex: 2 });
  const opts = { placement: 2, isPrompt: true, expandMacro: expand } as const;
  assert.equal(applyRegexChain([r0], "A_B A.B", opts).text, "A_B A.B", "substituteRegex=0 时把 {{user}} 当字面文本匹配");
  assert.equal(applyRegexChain([r1], "A_B A.B", opts).text, "X X", "原样展开时 . 是正则任意字符");
  assert.equal(applyRegexChain([r2], "A_B A.B", opts).text, "A_B X", "转义展开时 . 变成字面点");
});

test("优先级顺序：数组顺序依次应用（调用方按 全局→角色→预设 传入）", () => {
  const first = mk({ findRegex: "/a/g", replaceString: "b" });
  const second = mk({ findRegex: "/b/g", replaceString: "c" });
  assert.equal(applyRegexChain([first, second], "a", { placement: 2, isPrompt: true }).text, "c");
  assert.equal(applyRegexChain([second, first], "a", { placement: 2, isPrompt: true }).text, "b");
});

test("非法正则跳过而不中断整条链", () => {
  const bad = mk({ findRegex: "/(/g" });
  assert.equal(applyRegexChain([bad, mk()], "foo", { placement: 2, isPrompt: true }).text, "bar");
});
