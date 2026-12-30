# Atelier Native（灯下 / Fablewick）

> **项目定位：开源（MIT，见仓库根 `LICENSE`）、仅支持 macOS（不跨平台）、永久免费（无付费档）。**

这是 Atelier 的纯原生 macOS 版：主界面和业务逻辑使用 AppKit / SwiftUI / Foundation，无第三方 Swift 依赖。主界面不使用网页壳；`JavaScriptCore` 用于插件 SDK、SillyTavern 扩展与酒馆助手脚本自动运行器（事件驱动、无界面；`getContext()` 对齐 SillyTavern 1.20.1 全部 152 个顶层键，变量、消息、设置/聊天保存、本地存储与斜杠命令桥接真实宿主，未桥接 API 显式记录 `unsupported`，依赖真实 DOM 的界面扩展不会渲染）、EJS 提示词模板等兼容层。只有「设置 → 插件 → 酒馆扩展」里手动开启的「酒馆助手前端脚本沙盒」才会创建隔离的非持久 `WKWebView`（带 CSP、不加载远程网页）。

旧 Tauri / TypeScript / Rust 版本已从仓库移除，本目录是唯一维护的应用源码。

## 目录结构

- `Sources/AtelierNative/`：原生应用源码。
- `Resources/`：应用图标与图标资源。
- `scripts/build_app.sh`：release 编译、隔离自检、组装并签名 `build/AtelierNative.app`。
- `scripts/make_icon.swift`：重新生成品牌图标。
- `VERSION`：版本号唯一来源。
- `Package.swift`：Swift Package 配置（macOS 14+，Apple Silicon）。

## 构建与测试

```bash
cd native-macos

# 开发构建：swift build + 隔离自检 + 组装并 ad-hoc 签名 build/AtelierNative.app
./scripts/build_app.sh

# 跳过自检只构建 App
SKIP_SELF_TEST=1 ./scripts/build_app.sh

# 直接跑 release 构建
swift build -c release
```

自检在临时数据副本中运行，不会改写真实用户数据。联调时可设置：

- `ATELIER_DATA_DIR=/tmp/.../data`：临时 `shards/` + `media/` 数据目录；
- `ATELIER_API_KEY=...`：临时覆盖本机 API Key，仅用于联调或自建网关。

## 发布

统一发布入口位于仓库根目录：

```bash
cd source
python3 scripts/iterate_release.py
python3 scripts/check_release_needed.py
```

发布脚本会自动升版本、执行上述编译与自检、校验 codesign 与 zip 解压后的二进制哈希，然后把 `Atelier.app`、`Atelier-<版本>-macos-arm64.zip`、`README.md` 与 `SHA256SUMS` 放到外层 `Atelier/` 目录，并归档/清理旧版本。详见 `docs/release-automation.md`。

## 数据安全

- 会话与配置存放在 `~/Library/Application Support/com.atelier.mac`，发布脚本不会触碰该目录。
- API Key 存放在数据目录的 `native-api-keys.json`（权限 `0600`），不写入 `shards/`，不写入仓库。
- 原生版仅支持原生备份包；不再支持旧 Tauri state 备份格式直接导入。