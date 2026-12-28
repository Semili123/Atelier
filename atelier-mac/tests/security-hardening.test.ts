import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { parseExtension } from "../src/extensions.ts";
import { sanitizeSandboxResult, validateExtensionScript } from "../src/extension-sandbox.ts";
import { executeExtensionScript } from "../src/extension-sandbox-executor.ts";

const context = { hook: "beforePrompt", text: "原文", messages: [{ role: "user", content: "秘密上下文" }] };

test("CSP：禁止 JS eval 与远程脚本，限制 iframe/object/base/form，并保留 WASM 与 IPC 必需项", () => {
  const config = JSON.parse(readFileSync(new URL("../src-tauri/tauri.conf.json", import.meta.url), "utf8"));
  assert.equal(config.bundle.macOS.signingIdentity, "-", "开发测试包应使用 ad-hoc 整包签名，避免二进制先签后放资源导致签名校验失败");
  const csp = config.app.security.csp as Record<string, string>;
  assert.ok(csp && typeof csp === "object");
  const scriptTokens = csp["script-src"].split(/\s+/);
  assert.ok(scriptTokens.includes("'self'"));
  assert.ok(scriptTokens.includes("'wasm-unsafe-eval'"));
  assert.ok(!scriptTokens.includes("'unsafe-eval'"));
  assert.ok(!scriptTokens.includes("'unsafe-inline'"));
  assert.ok(!scriptTokens.includes("https:") && !scriptTokens.includes("http:"));
  assert.equal(csp["object-src"], "'none'");
  // 仅放行本应用独立源 statusbar:// 沙盒 iframe（CSP meta 为 'self' 与 Windows/Android http://statusbar.localhost），不放行任何 https/http 外部 frame
  assert.equal(csp["frame-src"], "'self' statusbar: http://statusbar.localhost");
  assert.ok(!csp["frame-src"].includes("https:") && !csp["frame-src"].split(/\s+/).includes("http:"));
  assert.equal(csp["child-src"], undefined);
  assert.equal(csp["base-uri"], "'none'");
  const connectTokens = csp["connect-src"].split(/\s+/);
  assert.ok(connectTokens.includes("ipc:") && connectTokens.includes("http://ipc.localhost"));
  assert.ok(!connectTokens.includes("http:") && !connectTokens.includes("ws:"), "不允许任意明文 HTTP/WebSocket 连接");
  const html = readFileSync(new URL("../index.html", import.meta.url), "utf8");
  assert.match(html, /name="referrer"\s+content="no-referrer"/);
});

test("扩展权限：默认最小权限仅 text，未授权时拒绝正文/消息/世界书改写并校验角色白名单", () => {
  const imported = parseExtension({ version: 1, id: "least-priv", name: "最小权限", script: "return context.text;" });
  assert.deepEqual(imported.permissions, ["text"]);

  const textOnly = sanitizeSandboxResult({ text: "新正文", messages: context.messages, worldEntries: [] }, ["text"], "原文");
  assert.deepEqual(textOnly, { text: "新正文" });

  const noText = sanitizeSandboxResult("试图改写", [], "原文");
  assert.deepEqual(noText, { text: "原文" });

  const dirty = sanitizeSandboxResult({
    text: "x".repeat(120_000),
    messages: [
      { role: "tool", content: "非法 role" },
      { role: "assistant", content: "合法" },
      { role: "developer", content: "不在白名单" },
    ],
    worldEntries: [{ id: "w", content: "设定", order: Number.POSITIVE_INFINITY, enabled: false }],
  }, ["text", "messages", "world"], "原文");
  assert.equal(dirty.text?.length, 100_000);
  assert.deepEqual(dirty.messages, [{ role: "assistant", content: "合法" }]);
  assert.equal(dirty.worldEntries?.[0].order, 0);
});

test("QuickJS 隔离 VM：网络/DOM/宿主 API 均不存在，绕过式代码也无法触网", async () => {
  const probe = await executeExtensionScript(
    'return [typeof fetch, typeof XMLHttpRequest, typeof WebSocket, typeof document, typeof window, typeof process, typeof require, typeof importScripts, typeof postMessage].join("|")',
    context,
    1000,
  );
  assert.equal(probe.error, undefined);
  assert.equal(probe.raw, "undefined|undefined|undefined|undefined|undefined|undefined|undefined|undefined|undefined");

  for (const attack of [
    'return fetch("http://127.0.0.1:9/steal");',
    'const g = Object.getPrototypeOf(async function(){}).constructor; return g("return typeof fetch")();',
  ]) {
    const result = await executeExtensionScript(attack, context, 800);
    const safe = sanitizeSandboxResult(result.raw, ["text"], context.text);
    assert.equal(safe.text, "原文");
  }
});

test("QuickJS 资源限制：死循环按 CPU 预算中断、内存超限安全失败、Promise/循环引用被拒绝", async () => {
  const started = Date.now();
  const loop = await executeExtensionScript("while (true) {}", context, 150);
  assert.match(loop.error ?? "", /CPU|预算/);
  assert.ok(Date.now() - started < 2000, "死循环必须在约 150ms 预算附近被中断");

  const memStart = Date.now();
  const memory = await executeExtensionScript("const a = []; for (let i = 0; i < 100000; i++) a.push(new Uint8Array(65536)); return a.length;", context, 2000);
  assert.ok(memory.error && !memory.raw, "内存超限应返回错误而非宿主内存增长");
  assert.ok(Date.now() - memStart < 1500, "内存上限应在 CPU 预算前快速触发");

  const promiseResult = await executeExtensionScript("return Promise.resolve('async');", context, 500);
  assert.match(promiseResult.error ?? "", /同步/);

  const circular = await executeExtensionScript("const a = {}; a.self = a; return a;", context, 500);
  assert.ok(circular.error);

  const after = await executeExtensionScript("return context.text + '✓'", context, 500);
  assert.deepEqual(after, { raw: "原文✓" }, "异常运行后沙盒仍可正常执行后续脚本");
});

test("密钥源码防回归：Rust 不再调用 security CLI，浏览器回退不写 localStorage", () => {
  const rustSource = readFileSync(new URL("../src-tauri/src/lib.rs", import.meta.url), "utf8");
  assert.ok(!rustSource.includes('Command::new("security")'), "禁止再通过命令行参数传递 API Key");
  assert.match(rustSource, /security_framework::passwords/);
  const bridgeSource = readFileSync(new URL("../src/bridge.ts", import.meta.url), "utf8");
  const secretFns = (bridgeSource.match(/export async function (?:saveSecret|readSecret|deleteSecret)[\s\S]*?\n}/g) ?? []).join("\n");
  assert.equal(secretFns.length > 0 && (secretFns.match(/export async function/g) ?? []).length, 3);
  assert.ok(!secretFns.includes("localStorage"), "三个密钥函数均不得写入 localStorage");
  assert.ok(!bridgeSource.includes("SECRET_PREFIX"));
  assert.equal(validateExtensionScript("return 1;"), undefined);
  assert.match(validateExtensionScript("x".repeat(20_001)) ?? "", /20 KB/);
});
