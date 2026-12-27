import assert from "node:assert/strict";
import { test } from "node:test";
import { expandMacros } from "../../atelier-core/src/macros.ts";

const character = {
  name: "林岚",
  description: "修复师",
  personality: "沉静",
  scenario: "雨夜",
  firstMessage: "主开场白",
  exampleDialogues: ["{{user}}：你好\n{{char}}：你好"],
  alternateGreetings: ["备选开场1", "备选开场2"],
  version: "2.1",
  charPrompt: "主提示覆盖",
  charInstruction: "PHI 覆盖",
  charDepthPrompt: "深层设定",
  creatorNotes: "作者的话",
} as any;

const run = (input: string, extra: Record<string, unknown> = {}, vars: any = {}) =>
  expandMacros(input, { character, userName: "阿宁", random: () => 0.5, now: new Date("2026-12-26T08:00:00Z"), ...extra, variables: vars });

test("环境宏：官方名称与别名全部对齐 ST 1.20.1", () => {
  assert.equal(run("{{charDescription}}/{{charPersonality}}/{{charScenario}}").text, "修复师/沉静/雨夜");
  assert.equal(run("{{charPrompt}}/{{charInstruction}}").text, "主提示覆盖/PHI 覆盖");
  assert.equal(run("{{charDepthPrompt}}/{{charCreatorNotes}}/{{creatorNotes}}").text, "深层设定/作者的话/作者的话");
  assert.equal(run("{{charVersion}}/{{version}}/{{char_version}}").text, "2.1/2.1/2.1");
  assert.equal(run("{{greeting}}/{{greeting::1}}/{{greeting::2}}").text, "主开场白/备选开场1/备选开场2");
  assert.equal(run("{{charFirstMessage::99}}").text, "");
  assert.equal(run("{{group}}/{{charIfNotGroup}}/{{notChar}}").text, "林岚/林岚/阿宁");
  assert.equal(run("<CHAR>/<CHARIFNOTGROUP>/<USER>/<BOT>").text, "林岚/林岚/阿宁/林岚");
  assert.equal(run("{{mesExamplesRaw}}").text, "阿宁：你好\n林岚：你好");
  assert.ok(run("{{mesExamples}}").text.includes("<START>\n"));
  assert.equal(run("{{noop}}X").text, "X");
});

test("trim：对齐 ST legacy 语义（删除相邻换行、两侧 trim 拼接）", () => {
  assert.equal(run("foo\n\n{{trim}}\n\nbar").text, "foobar");
  assert.equal(run("A\n\n{{trim}}\n\nB\n\n{{trim}}\n\nC").text, "ABC");
  assert.equal(run("A\n\n{{trim}}\n\nB\n\n{{trim}}\n\nC").text, "ABC");
});

test("注释：支持单行注释与 {{//}}...{{///}} 块注释（内部宏不执行）", () => {
  assert.equal(run("X{{// line1\nline2}}Y").text, "XY");
  assert.equal(run("Before{{//}}忽略 {{user}} {{getvar::x}}{{///}}After").text, "BeforeAfter");
  assert.equal(run("A{{// just a comment}}B").text, "AB");
});

test("时间与状态宏：time::UTC±N、datetimeformat、maxResponse、allChatRange、lastMessageId、reverse", () => {
  assert.match(run("{{time}}").text, /^\d{2}:\d{2}$/);
  assert.equal(run("{{time_UTC+8}}").text, "16:00"); // 08:00 UTC + 8
  assert.equal(run("{{datetimeformat YYYY/MM/DD HH:mm}}").text, "2026/12/26 16:00"); // 本地时区为 Asia/Shanghai (+8)
  assert.equal(run("{{reverse::fed cba!}}").text, "!abc def");
  assert.equal(run("{{maxPromptTokens}}/{{maxResponse}}", { maxContextTokens: 16384, maxResponseTokens: 2048 }).text, "16384/2048");
  const ctx = { messages: [{ role: "user", content: "u1" }, { role: "assistant", content: "a1", alternatives: ["x", "y"], alternativeIndex: 1 }] as any };
  assert.equal(run("{{allChatRange}}|{{lastMessageId}}|{{lastSwipeId}}|{{currentSwipeId}}", ctx).text, "0-1|1|2|2");
});

test("骰子与随机列表：roll 纯数字、加减法公式、random/pick 双分隔符与转义逗号", () => {
  assert.equal(run("{{roll 6}}", { random: () => 0.5 }).text, "4"); // 1d6，random 0.5 -> floor(0.5*6)+1 = 4
  assert.equal(run("{{roll 1d6+2}}", { random: () => 0 }).text, "3");
  assert.equal(run("{{roll::2d6}}", { random: () => 0 }).text, "2");
  assert.equal(run("{{roll::badformula}}").text, "");
  assert.equal(run("{{random::a::b::c}}", { random: () => 0.4 }).text, "b");
  assert.equal(run("{{random:a, b\\,c, d}}", { random: () => 0.34 }).text, "b,c");
  assert.equal(run("{{pick::x::y}}", { random: () => 0.9 }).text, "y");
});

test("变量宏：incvar/decvar 返回新值，addvar 数字加/字符串拼接/数组追加，hasvar/deletevar/globalvar 系列", () => {
  const vars: any = {};
  assert.equal(run("{{setvar::count::10}}{{incvar::count}}", {}, vars).text, "11");
  assert.equal(run("{{decvar::count}}", {}, vars).text, "10");
  assert.equal(run("{{addvar::count::5}}{{getvar::count}}", {}, vars).text, "15");
  assert.equal(run("{{setvar::s::hello}}{{addvar::s:: world}}{{getvar::s}}", {}, vars).text, "hello world");
  assert.equal(run("{{hasvar::count}}/{{varexists::count}}", {}, vars).text, "true/true");
  assert.equal(run("{{hasvar::missing}}", {}, vars).text, "false");
  run("{{deletevar::count}}", {}, vars);
  assert.equal(run("{{hasvar::count}}", {}, vars).text, "false");

  run("{{setglobalvar::g::5}}{{addglobalvar::g::2}}{{incglobalvar::g}}", {}, vars);
  assert.equal(run("{{getglobalvar::g}}", {}, vars).text, "8");
  assert.equal(run("{{decglobalvar::g}}", {}, vars).text, "7");
  assert.equal(run("{{globalvarexists::g}}", {}, vars).text, "true");
  run("{{deleteglobalvar::g}}", {}, vars);
  assert.equal(run("{{getglobalvar::g}}", {}, vars).text, "");
});

test("嵌套宏与未知宏：内层先展开，未知宏保留但内部宏已展开", () => {
  assert.equal(run("{{reverse::{{noop}}{{char}}}}").text, "岚林");
  assert.equal(run("Test: {{unknown::{{newline}}}}").text, "Test: {{unknown::\n}}");
});

test("setvarkey / getvarkey 支持对象和数组读写", () => {
  const vars: any = {};
  run("{{setvar::obj::[1,2]}}", {}, vars);
  run("{{setvarkey::obj::1::99}}", {}, vars);
  assert.equal(run("{{getvarkey::obj::1}}", {}, vars).text, "99");
});
