#!/bin/sh
# 全量校验：两个包的类型检查、前端测试、Rust 单测。
# 用法：sh scripts/verify.sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CORE="$ROOT/atelier-core"
MAC="$ROOT/atelier-mac"
TSC="$MAC/node_modules/.bin/tsc"

if [ ! -x "$TSC" ]; then
  echo "缺少前端依赖，请先在 atelier-mac 运行 npm install" >&2
  exit 1
fi

echo "== atelier-core: tsc --noEmit =="
(cd "$CORE" && "$TSC" --noEmit -p .)

echo "== atelier-mac: tsc --noEmit =="
(cd "$MAC" && "$TSC" --noEmit)

echo "== atelier-mac: node --test =="
(cd "$MAC" && node --experimental-strip-types --test tests/*.test.ts)

echo "== atelier-mac: cargo test --lib =="
(cd "$MAC/src-tauri" && cargo test --lib)

echo "全部校验通过"
