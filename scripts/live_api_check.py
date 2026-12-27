#!/usr/bin/env python3
"""Run Atelier's real Tauri chat commands against a configured provider.

Reads the selected provider from Atelier's local meta.json (unless overridden)
and fetches its API key from macOS Keychain without printing or persisting it,
then runs the ignored Rust test `live_api_tests::live_provider_smoke`.

Examples:
  python3 scripts/live_api_check.py --model DeepSeek-V4.1-Flash
  python3 scripts/live_api_check.py --protocol ollama --base-url http://127.0.0.1:11434 --model qwen2.5:7b --no-key
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
TAURI_DIR = ROOT / "atelier-mac" / "src-tauri"
DEFAULT_META = Path.home() / "Library" / "Application Support" / "com.atelier.mac" / "shards" / "meta.json"
KEYCHAIN_SERVICE = "com.atelier.mac"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--provider-id", help="Provider id from meta.json (defaults to activeProviderId)")
    parser.add_argument("--protocol", choices=["openai", "anthropic", "ollama", "kobold"])
    parser.add_argument("--base-url", help="Override base URL")
    parser.add_argument("--model", help="Model id to test (defaults to activeModel)")
    parser.add_argument("--keychain-account", help="Override Keychain account (defaults to provider:<id>)")
    parser.add_argument("--no-key", action="store_true", help="Send no API key (for local Ollama/Kobold)")
    parser.add_argument("--keychain-service", default=os.environ.get("ATELIER_KEYCHAIN_SERVICE", KEYCHAIN_SERVICE))
    args = parser.parse_args()

    meta: dict = {}
    if DEFAULT_META.is_file():
        try:
            meta = json.loads(DEFAULT_META.read_text(encoding="utf-8"))
        except Exception as exc:
            print(f"警告：无法解析 {DEFAULT_META}（{exc}），改用命令行参数。", file=sys.stderr)
    providers = meta.get("providers") or []
    settings = meta.get("settings") or {}
    active_id = args.provider_id or settings.get("activeProviderId")
    provider = next((p for p in providers if p.get("id") == active_id), providers[0] if providers else {})

    base_url = args.base_url or os.environ.get("ATELIER_LIVE_BASE_URL") or provider.get("baseUrl") or ""
    protocol = args.protocol or provider.get("protocol") or "openai"
    models = provider.get("models") or []
    model = args.model or os.environ.get("ATELIER_LIVE_MODEL") or settings.get("activeModel") or (models[0] if models else "")
    account = args.keychain_account or f"provider:{provider.get('id', '')}"

    api_key = ""
    if not args.no_key and account and account != "provider:":
        found = subprocess.run(
            ["security", "find-generic-password", "-s", args.keychain_service, "-a", account, "-w"],
            capture_output=True, text=True, check=False,
        )
        if found.returncode == 0:
            api_key = found.stdout.strip()

    if not base_url or not model:
        parser.error("缺少 baseUrl 或 model：请在已配置 provider 的环境中运行，或用 --base-url/--model 指定。")

    print(f"[live-api] protocol={protocol} base={base_url} model={model}")
    print(f"[live-api] keychain={args.keychain_service}/{account} key_found={'yes' if api_key else 'no'}")

    env = os.environ.copy()
    env.update({
        "ATELIER_LIVE_PROTOCOL": protocol,
        "ATELIER_LIVE_BASE_URL": base_url,
        "ATELIER_LIVE_MODEL": model,
        "ATELIER_LIVE_API_KEY": api_key,
        "ATELIER_LIVE_KEYCHAIN_ACCOUNT": "" if args.no_key else account,
        "ATELIER_LIVE_KEYCHAIN_SERVICE": args.keychain_service,
    })
    cmd = [
        "cargo", "test", "--lib",
        "live_api_tests::live_provider_smoke", "--",
        "--ignored", "--exact", "--nocapture",
    ]
    return subprocess.run(cmd, cwd=TAURI_DIR, env=env, check=False).returncode


if __name__ == "__main__":
    raise SystemExit(main())
