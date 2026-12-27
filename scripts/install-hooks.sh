#!/bin/sh
# 把版本库内的钩子安装到 .git/hooks，避免依赖每个人的本地配置。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
HOOKS="$ROOT/.git/hooks"

if [ ! -d "$ROOT/.git" ]; then
  echo "未找到 git 仓库，请先运行 git init" >&2
  exit 1
fi

mkdir -p "$HOOKS"
cp "$ROOT/scripts/pre-commit.sh" "$HOOKS/pre-commit"
chmod +x "$HOOKS/pre-commit"
echo "已安装 pre-commit 钩子：$HOOKS/pre-commit"
