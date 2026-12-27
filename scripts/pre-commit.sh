#!/bin/sh
# 提交前执行全量校验，任何一步失败都会阻止提交。
# 本地安装：sh scripts/install-hooks.sh
set -eu

ROOT=$(git rev-parse --show-toplevel)
exec sh "$ROOT/scripts/verify.sh"
