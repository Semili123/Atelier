import test from "node:test";
import assert from "node:assert/strict";
import { parseResponseOptions as parse } from "../src/response-options.ts";
import { expandChatMacros } from "../../atelier-core/src/prompt.ts";

test("extracts pipe-separated choices and preserves narration", () => {
  assert.deepEqual(parse("正文。\n<options>走过去|先问问|沉默</options>"), {
    text: "正文。", options: ["走过去", "先问问", "沉默"],
  });
});

test("accepts numbered, tagged and escaped choices", () => {
  assert.deepEqual(parse("正文<options>\n1. 走\n2. 等\n</options>").options, ["走", "等"]);
  assert.deepEqual(parse("正文<options><option>走</option><option>等</option></options>").options, ["走", "等"]);
  assert.deepEqual(parse("正文&lt;options&gt;走｜等&lt;/options&gt;").options, ["走", "等"]);
});

test("hides partial tags and choices during streaming", () => {
  assert.equal(parse("正文<opt", true).text, "正文");
  assert.deepEqual(parse("正文<options>走|等", true), { text: "正文", options: [] });
  assert.deepEqual(parse("正文<options>走|等</options>", true).options, ["走", "等"]);
});

test("recovers an unclosed block and preserves code examples", () => {
  assert.deepEqual(parse("正文<options>走|等"), { text: "正文", options: ["走", "等"] });
  const example = "示例 `<options>甲|乙</options>`";
  assert.deepEqual(parse(example), { text: example, options: [] });
  assert.equal(parse("正文</options>").text, "正文");
});

test("expands common card placeholders without changing other text", () => {
  assert.equal(expandChatMacros("{{char}}看向{{user}}，{{other}}", "白露", "龙飞"), "白露看向龙飞，{{other}}");
  assert.equal(expandChatMacros("{{ USER }}", "白露"), "用户");
});
