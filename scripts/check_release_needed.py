#!/usr/bin/env python3
"""检查是否存在“代码已改但未迭代打包”或“过时版本未清理”。

用途：
  - `python3 scripts/check_release_needed.py`：干净返回 0，否则打印原因并返回 1（用于 pre-push / 手动自检）。
  - `python3 scripts/check_release_needed.py --claude-hook`：Claude Code Stop hook。
    发现未打包改动时直接自动调用 iterate_release.py 打包并清理；成功一次后让 Agent 多一轮汇报新版本号，
    连续失败达到 3 次后放行停止并输出警告，避免把会话卡死在死循环里。
"""
from __future__ import annotations

import json
import platform
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from iterate_release import DEFAULT_OUTPUT_DIR, REPO_ROOT, artifact_name, current_version, release_status  # noqa: E402


def claude_hook() -> int:
    raw = sys.stdin.read().strip()
    payload = {}
    if raw:
        try:
            payload = json.loads(raw)
        except Exception:
            payload = {}

    reasons = release_status()
    fail_marker = REPO_ROOT / ".git" / "atelier-stop-failures"
    if not reasons:
        if fail_marker.exists():
            fail_marker.unlink()
        return 0

    log_hint = "\n".join(f"- {r}" for r in reasons)
    proc = subprocess.run(
        [sys.executable, str(REPO_ROOT / "scripts" / "iterate_release.py"), "--commit"],
        cwd=str(REPO_ROOT), capture_output=True, text=True, timeout=600,
    )
    if proc.returncode == 0 and not release_status():
        # 清理失败计数，并请求 Agent 补一轮简短汇报（下一轮 stop_hook_active 时 status 已干净会直接通过）。
        if fail_marker.exists():
            fail_marker.unlink()
        new_ver = current_version()
        print(
            f"已自动完成迭代打包与旧版清理：v{new_ver}。请在最终回复里向用户说明最新版本号与产物位置（"
            f"{DEFAULT_OUTPUT_DIR / 'Atelier.app'} 和 {artifact_name(new_ver, platform.machine())}）。",
            file=sys.stderr,
        )
        return 2

    count = 0
    if fail_marker.exists():
        try:
            count = int(fail_marker.read_text().strip() or "0")
        except Exception:
            count = 0
    count += 1
    fail_marker.write_text(str(count))

    tail = (proc.stderr or proc.stdout)[-2500:]
    if count >= 3 or payload.get("stop_hook_active") and count >= 5:
        print(f"Atelier 自动打包连续失败 {count} 次，放行结束以免死循环。仍有未发布原因：\n{log_hint}\n错误尾部：\n{tail}", file=sys.stderr)
        return 0
    print(f"Atelier 有未打包的代码迭代或过时版本，已尝试自动打包但失败（第 {count} 次）。请修复构建错误后运行 python3 scripts/iterate_release.py：\n{log_hint}\n错误尾部：\n{tail}", file=sys.stderr)
    return 2


def main() -> int:
    if "--claude-hook" in sys.argv[1:]:
        return claude_hook()
    reasons = release_status()
    if not reasons:
        print("Atelier 发布状态已同步：代码指纹、版本号、顶层 App/zip 与旧版清理均已完成。")
        return 0
    print("存在未完成的迭代打包或旧版清理：", file=sys.stderr)
    for reason in reasons:
        print(f"  - {reason}", file=sys.stderr)
    print("请执行：cd source && python3 scripts/iterate_release.py（或 git commit 触发 post-commit 自动打包）", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
