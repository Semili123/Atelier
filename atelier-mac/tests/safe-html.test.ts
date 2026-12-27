import assert from "node:assert/strict";
import { test } from "node:test";
import { sanitizeHtml, renderRichText } from "../src/format.ts";

test("sanitizeHtml 保留白名单标签与文本样式 style", () => {
  const out = sanitizeHtml('<span style="color: #f43f6b; font-weight: bold">好感度 +5</span><details open><summary>详情</summary><p>内容</p></details>');
  assert.ok(out.includes('style="color:#f43f6b;font-weight:bold"') || out.includes('color:#f43f6b'));
  assert.ok(!out.includes("font-weight:bold\"") || out.includes("font-weight"));
  assert.ok(out.includes("<details open>") && out.includes("<summary>详情</summary>"));
});

test("sanitizeHtml 剥离 script/style 及其内容、on* 事件与 javascript: 链接", () => {
  assert.equal(sanitizeHtml("前<script>alert(1)</script>后").trim(), "前后");
  assert.ok(!sanitizeHtml("<p onclick=\"alert(1)\" onload='x()'>hi</p>").includes("onclick"));
  assert.ok(!sanitizeHtml("<p onload='x()'>hi</p>").includes("onload"));
  const link = sanitizeHtml('<a href="javascript:alert(1)">点我</a><a href="https://example.com" target="_blank">安全</a>');
  assert.ok(!link.includes("javascript:"), "javascript: href 被移除");
  assert.ok(link.includes('href="https://example.com"'));
});

test("sanitizeHtml 过滤危险 style 值（url()、expression、position）并保留安全声明", () => {
  const out = sanitizeHtml('<div style="color: red; background-image: url(https://evil); position: fixed; z-index: 9999; text-align: center">文字</div>');
  assert.ok(!out.includes("url("));
  assert.ok(!out.includes("position"));
  assert.ok(!out.includes("z-index"));
  assert.ok(out.includes("color:red") || out.includes("color: red"));
  assert.ok(out.includes("text-align:center") || out.includes("text-align: center"));
});

test("sanitizeHtml 自动闭合未闭合标签且不破坏外层页面结构；未知标签转义显示", () => {
  assert.equal(sanitizeHtml("<div><b>加粗</div>"), "<div><b>加粗</b></div>");
  assert.equal(sanitizeHtml("1 < 2 与 3 > 1"), "1 &lt; 2 与 3 &gt; 1");
  assert.ok(sanitizeHtml("<UnknownTag>x</UnknownTag>").includes("&lt;UnknownTag&gt;"));
});

test("renderRichText 内嵌白名单 HTML 与 Markdown 混排不被二次转义", () => {
  const out = renderRichText('普通**加粗** <span style="color: red">红字</span>\n\n<div><i>斜体</i></div>');
  assert.ok(out.includes("<strong>加粗</strong>"));
  assert.ok(out.includes("<span style=\"color:red\">红字</span>"));
  assert.ok(out.includes("<div><i>斜体</i></div>"));
});
