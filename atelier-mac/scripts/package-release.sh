#!/bin/sh
# 兼容旧路径：委托到仓库根 scripts/ 的统一入口，避免生成散乱的旧版本目录。
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec sh "$SCRIPT_DIR/../../scripts/package-release.sh"
