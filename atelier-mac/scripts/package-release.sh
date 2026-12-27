#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
APP_DIR="$ROOT_DIR/src-tauri/target/release/bundle/macos/Atelier.app"
VERSION=$(node -p 'JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).version' "$ROOT_DIR/package.json")
ITERATION=${1:-test}
ARCH=$(uname -m)
RELEASE_DIR="$ROOT_DIR/../releases/Atelier-$VERSION-macos-$ARCH-$ITERATION"

# 发布前先跑全量校验；build:tauri 会经 beforeBuildCommand 执行 build:web。
sh "$ROOT_DIR/../scripts/verify.sh"

if [ ! -x "$APP_DIR/Contents/MacOS/atelier-mac" ]; then
  echo "Missing or incomplete built app: $APP_DIR" >&2
  exit 1
fi
codesign --verify --deep --strict "$APP_DIR" || {
  echo "codesign 校验失败，拒绝打包。请重新执行 npm run build:tauri（bundle.macOS.signingIdentity='-'）。" >&2
  exit 1
}
if [ -e "$RELEASE_DIR" ]; then
  echo "Release already exists; refusing to overwrite: $RELEASE_DIR" >&2
  exit 1
fi
mkdir -p "$RELEASE_DIR"
cp -R "$APP_DIR" "$RELEASE_DIR/Atelier.app"
ditto -c -k --sequesterRsrc --keepParent "$RELEASE_DIR/Atelier.app" "$RELEASE_DIR/Atelier-$VERSION-macos-$ARCH-$ITERATION.zip"
cat > "$RELEASE_DIR/README.md" <<'README'
# Atelier $VERSION macOS $ARCH

本地优先的 macOS 角色聊天客户端样品。

- Apple Silicon (arm64)
- Tauri 2
- 角色卡 V2/V3 无损导入导出、世界书（关键词 + 向量召回 + 触发诊断）、分支对话树、记忆与本地 RAG
- SillyTavern 正则与聊天记录导入导出、跨角色移动会话、全局消息搜索跳转
- 多角色群聊（轮流/点名/指定发言、成员管理、发言归属）、安全 HTML 渲染
- 条件宏与变量宏（{{if}}、{{.var}}、{{time::格式}} 等）、可排序提示词预设与请求诊断
- OpenAI 兼容、Anthropic、Ollama、KoboldAI/KoboldCpp；QuickJS WASM 隔离扩展沙盒（默认最小权限，含世界书权限勾选）
- 安全加固：严格 CSP（禁止 JS eval 与远程脚本）+ 原生 SecItem API 钥匙串读写（API Key 不进入命令行参数或配置分片）
- 角色卡前端脚本安全降级：远程 JS / `StatusPlaceHolderImpl` / Tavern Helper 等不再作为代码块展示，改为占位提示与导入警告
- 世界书默认预算占比提升至 60%，编辑器与提示词预览统一预算公式并提示被预算跳过的常驻条目
- 旧分片世界书元数据回填（position/depth/role/scanDepth 等），保留用户已有编辑与删除结果
- 备选开场白支持：新会话可选开场白，首条消息下可切换；编辑器改用 `<START>` 分隔并保留段内空行

## 使用

解压后将 Atelier.app 拖入“应用程序”。这是未签名的开发测试版，首次打开请按 macOS 提示处理安全确认（或右键打开）。仅在信任此构建来源时使用。若首次读取旧版测试包（CLI 写入）的 API Key 时弹出钥匙串访问授权，请选择“始终允许”。

## 迭代验证重点

重点验证角色卡导入（含旧版世界书与前端脚本卡）、开场白显示与备选开场切换/切换下拉、世界书预算与诊断提示、群聊创建与成员管理、ST 聊天与正则导入导出、跨角色会话移动、向量检索设置，以及各模型平台的流式输出。
README
sed -e "s/\$VERSION/$VERSION/g" -e "s/\$ARCH/$ARCH/g" "$RELEASE_DIR/README.md" > "$RELEASE_DIR/README.md.tmp"
mv "$RELEASE_DIR/README.md.tmp" "$RELEASE_DIR/README.md"
(
  cd "$RELEASE_DIR"
  shasum -a 256 "Atelier-$VERSION-macos-$ARCH-$ITERATION.zip" > SHA256SUMS
)
printf '%s\n' "$RELEASE_DIR"
