#!/usr/bin/env python3
"""可选兜底：文件系统轮询监视器（针对既不提交 git、也不读规则文件的 Agent）。

原理：每隔 interval 秒检查一次源码指纹；只有源码连续两次采样保持不变（编辑已停手）且
存在未发布改动/旧版残留时，才调用统一 iterate_release.py --commit。
默认不常驻后台、不安装 launchd；需要时手动运行：
  python3 scripts/watch_and_release.py --interval 20
退出用 Ctrl+C。
"""
from __future__ import annotations

import argparse
import subprocess
import sys
import time

from iterate_release import REPO_ROOT, compute_source_sha256, release_status


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--interval", type=float, default=20.0, help="轮询间隔秒数（默认 20）")
    parser.add_argument("--once", action="store_true", help="只检查一次并打印当前状态后退出")
    args = parser.parse_args()

    last_fp = None
    stable_rounds = 0
    while True:
        fp = compute_source_sha256(REPO_ROOT)
        reasons = release_status()
        if args.once:
            print(f"fingerprint={fp[:12]}... reasons={reasons or 'none'}")
            return 0
        if not reasons:
            last_fp = fp
            stable_rounds = 0
        elif fp == last_fp:
            stable_rounds += 1
            # 连续约 2 个周期源码未再变动，才认为一次代码迭代结束。
            if stable_rounds >= 2:
                print(f"[watch] 检测到代码迭代已稳定且未打包，开始自动迭代发布：{'; '.join(reasons)}", flush=True)
                subprocess.run([sys.executable, str(REPO_ROOT / "scripts" / "iterate_release.py"), "--commit"], cwd=str(REPO_ROOT))
                last_fp = compute_source_sha256(REPO_ROOT)
                stable_rounds = 0
        else:
            last_fp = fp
            stable_rounds = 0
        time.sleep(max(5.0, args.interval))


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(0)
