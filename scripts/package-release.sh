#!/bin/sh
# 统一委托给 iterate_release.py（旧迭代标签参数不再生成子目录，产物统一放外层 Atelier/ 主文件夹）。
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec python3 "$SCRIPT_DIR/iterate_release.py" --bump none --no-commit
