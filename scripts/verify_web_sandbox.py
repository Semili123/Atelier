#!/usr/bin/env python3
"""Verify the production-built extension Worker + QuickJS WASM under the exact Tauri CSP in real macOS WebKit.

Build `atelier-mac` first (`npm run build:web`), then run:
  python3 scripts/verify_web_sandbox.py

Uses a temporary local HTTP server (CSP response header on HTML) and an offscreen WKWebView.
It never touches user data or Keychain.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

ROOT = Path(__file__).resolve().parents[1]
MAC_DIR = ROOT / "atelier-mac"
DIST = MAC_DIR / "dist"
CONFIG = MAC_DIR / "src-tauri" / "tauri.conf.json"

SWIFT_SOURCE = r'''
import Cocoa
import WebKit

final class ResultHandler: NSObject, WKScriptMessageHandler {
    let path: String
    init(_ path: String) { self.path = path; super.init() }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body as? String ?? "{}"
        do { try body.write(toFile: path, atomically: true, encoding: .utf8) }
        catch { FileHandle.standardError.write("write failed: \(error)\n".data(using: .utf8)!) }
        DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
    }
}

let args = CommandLine.arguments
guard args.count >= 3, let url = URL(string: args[1]) else { exit(2) }
let outPath = args[2]
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
var window: NSWindow!
var webView: WKWebView!
let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
let webConfig = WKWebViewConfiguration()
let handler = ResultHandler(outPath)
webConfig.userContentController.add(handler, name: "cspDone")
webView = WKWebView(frame: rect, configuration: webConfig)
window.contentView = webView
window.orderFront(nil)
webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
DispatchQueue.main.asyncAfter(deadline: .now() + 40.0) {
    try? "{\"error\":\"WKWebView timed out after 40s\"}".write(toFile: outPath, atomically: true, encoding: .utf8)
    exit(3)
}
app.run()
'''


def main() -> int:
    if sys.platform != "darwin":
        print("该验证脚本仅支持 macOS WebKit（WKWebView）。")
        return 2
    workers = sorted((DIST / "assets").glob("extension-sandbox-worker-*.js"))
    if not workers:
        print("找不到 dist/assets/extension-sandbox-worker-*.js，请先执行 npm run build:web。", file=sys.stderr)
        return 2

    csp_obj = json.loads(CONFIG.read_text(encoding="utf-8"))["app"]["security"]["csp"]
    csp_header = "; ".join(f"{k} {v}" for k, v in csp_obj.items())
    worker_rel = f"/assets/{workers[-1].name}"

    with tempfile.TemporaryDirectory(prefix="atelier-csp-check-") as tmp:
        tmp_path = Path(tmp)
        # Symlink the real Vite production assets; keep the harness separate.
        os.symlink(DIST / "assets", tmp_path / "assets")
        (tmp_path / "csp-check.html").write_text(
            "<!doctype html><html><head><meta charset='utf-8'></head><body>"
            "<script>window.__inlineExecuted = true;</script>"
            "<script src='/csp-check.js'></script></body></html>",
            encoding="utf-8",
        )
        (tmp_path / "csp-check.js").write_text(
            f"""
const WORKER_URL = {json.dumps(worker_rel)};
function runWorker(script, timeoutMs) {{
  return new Promise((resolve) => {{
    let settled = false;
    const w = new Worker(WORKER_URL, {{ type: "module" }});
    const done = (value) => {{ if (settled) return; settled = true; clearTimeout(timer); w.terminate(); resolve(value); }};
    const timer = setTimeout(() => done({{ harnessTimeout: true }}), 15000);
    w.onmessage = (e) => done(e.data);
    w.onerror = (e) => done({{ workerError: String(e.message || "worker error") }});
    w.postMessage({{ script, context: {{ hook: "beforePrompt", text: "OK", messages: [] }}, timeoutMs }});
  }});
}}
(async () => {{
  const report = {{}};
  try {{ new Function("return 1")(); report.mainEvalAllowed = true; }} catch (e) {{ report.mainEvalAllowed = false; report.mainEvalError = e.name; }}
  report.inlineScriptExecuted = Boolean(window.__inlineExecuted);
  report.normal = await runWorker("return context.text + '-from-quickjs'", 2500);
  report.hostGlobals = await runWorker("return [typeof fetch, typeof XMLHttpRequest, typeof WebSocket, typeof document, typeof process].join(',')", 2500);
  const t0 = performance.now();
  report.loop = await runWorker("while (true) {{}}", 200);
  report.loopMs = Math.round(performance.now() - t0);
  report.afterLoop = await runWorker("return 6 * 7", 2500);
  window.webkit.messageHandlers.cspDone.postMessage(JSON.stringify(report));
}})().catch((error) => window.webkit.messageHandlers.cspDone.postMessage(JSON.stringify({{ fatal: String(error) }})));
""",
            encoding="utf-8",
        )

        class Handler(SimpleHTTPRequestHandler):
            def __init__(self, *args, **kwargs):
                super().__init__(*args, directory=str(tmp_path), **kwargs)

            def end_headers(self):
                if self.path.endswith(".html"):
                    self.send_header("Content-Security-Policy", csp_header)
                self.send_header("Cache-Control", "no-store")
                super().end_headers()

            def log_message(self, format, *args):
                pass

        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        port = server.server_address[1]
        url = f"http://127.0.0.1:{port}/csp-check.html"
        out_file = tmp_path / "result.json"
        swift_file = tmp_path / "check.swift"
        bin_file = tmp_path / "check"
        swift_file.write_text(SWIFT_SOURCE, encoding="utf-8")
        comp = subprocess.run(["swiftc", str(swift_file), "-o", str(bin_file)], capture_output=True, text=True, timeout=90)
        if comp.returncode != 0:
            print("Swift 验证器编译失败：\n" + comp.stderr[-3000:], file=sys.stderr)
            server.shutdown()
            server.server_close()
            return 1

        try:
            proc = subprocess.run([str(bin_file), url, str(out_file)], capture_output=True, text=True, timeout=60)
        finally:
            server.shutdown()
            server.server_close()

        if not out_file.exists():
            print(f"WKWebView 未产出结果（rc={proc.returncode}）。stdout:\n" + proc.stdout[-1500:] + "\nstderr:\n" + proc.stderr[-2500:], file=sys.stderr)
            return 1
        report = json.loads(out_file.read_text(encoding="utf-8"))
        print(json.dumps(report, ensure_ascii=False, indent=2))

    checks = {
        "main new Function() blocked by CSP": report.get("mainEvalAllowed") is False,
        "inline script without hash blocked by CSP": report.get("inlineScriptExecuted") is False,
        "QuickJS WASM runs inside module Worker under CSP": report.get("normal", {}).get("raw") == "OK-from-quickjs",
        "Worker VM has no host network/DOM globals": report.get("hostGlobals", {}).get("raw") == "undefined,undefined,undefined,undefined,undefined",
        "Worker infinite loop interrupted": isinstance(report.get("loop", {}).get("error"), str) and report.get("loopMs", 99999) < 6000,
        "Worker healthy after interrupted script": report.get("afterLoop", {}).get("raw") == 42,
    }
    failed = [name for name, ok in checks.items() if not ok]
    if failed:
        print("失败检查项：" + "; ".join(failed), file=sys.stderr)
        return 1
    print(f"WKWebView CSP + Worker + QuickJS WASM 全部通过（死循环中断耗时 {report['loopMs']} ms）。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
