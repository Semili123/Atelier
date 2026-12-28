# Atelier 自动化版本迭代、打包与清理机制

目标：**不管之后换用哪家 AI 模型、哪个 Agent 工具，每次写完代码后都不会忘记“升版本 → 测试 → 打包放进主文件夹 → 清理旧版本”**。

当前默认发布目标是 **方案 B 纯原生 macOS 版**（`native-macos/`，AppKit/SwiftUI，无 WKWebView）。旧 Tauri 版源码保留作参考与回退，显式 `--target tauri` 可走旧发布链路（需 Node/Rust 全量门禁与 WKWebView 沙盒验证）。

## 1. 为什么不用单一手段

只在提示词里说“记得打包”对任何模型都不保证 100% 执行；不同 Agent 读取的规则文件和钩子机制也不同。因此本项目采用多层冗余：

| 层级 | 机制 | 覆盖对象 | 触发效果 |
|---|---|---|---|
| 统一入口 | `scripts/iterate_release.py`（默认 `--target native`） | 所有手动/Agent 调用 | 版本同步 → Swift release 编译与 22 项自检 → ad-hoc 签名 → zip 解压后 codesign/二进制哈希复验 → 清理旧版 |
| 规则文件 | `AGENTS.md`、`CLAUDE.md`、`GEMINI.md`、`.github/copilot-instructions.md`、`.cursor/rules/release.mdc`、`.windsurfrules` | 绝大多数主流编码 Agent | 在内外两层目录都能读到“结束前必须跑统一脚本”的项目约定 |
| Git 钩子 | `.githooks/post-commit` 与 `pre-push`（`core.hooksPath=.githooks`） | **任何会执行 `git commit`/`git push` 的工具，与模型完全无关** | 代码已提交但未打包 → 钩子强制打包并生成独立 release 提交；未打包状态禁止 push |
| Agent Stop 钩子 | `.claude/settings.json`（外层与 `source/` 各一份） | Claude Code | Agent 准备结束回复时自动检查并执行打包清理，完成后让其向用户汇报新版本号；连续失败有防死循环上限 |
| 文件轮询兜底（可选） | `scripts/watch_and_release.py` | 既不提交 git、也不读规则、又无 Stop 钩子的 Agent | 代码连续两个采样周期稳定后自动迭代打包；**不默认后台常驻**，需手动启动 |

## 2. 产物与清理规则

默认输出目录是外层主文件夹 `Atelier/`（可用 `--output-dir` 覆盖，测试时指向临时目录）：

- 当前版本文件：`Atelier.app`、`Atelier-<version>-macos-<arch>.zip`、`README.md`、`SHA256SUMS`。
- **先验证、后清理**：先运行 `native-macos/scripts/build_app.sh`（`swift build -c release`、22 项数据/提示词/SSE 及流式/非流式请求体自检、组装并用 ad-hoc 签名校验 `AtelierNative.app`），再对复制成 `Atelier.app` 的包跑 `codesign --verify --deep --strict`，再 zip 打包、解压、复验 zip 内 App 的 codesign 与主二进制 SHA-256 一致。任何一步失败都回滚 `native-macos/VERSION` 与 `RELEASE.json`，**顶层旧软件保持原样不动**。
- 验证全过后才替换顶层 `Atelier.app`，旧顶层 zip 移入 `archive/`，`archive/` 默认只保留最近 1 个 `Atelier-*.zip`（`--keep-archives 0` 表示不保留旧包，`--keep-archives 2` 可放宽），清理 `native-macos/build/` 开发副本与 `source/releases/Atelier-*` 旧中间目录。
- 脚本绝不触碰 `~/Library/Application Support/com.atelier.mac`（聊天与配置数据）或钥匙串，也不删除 `archive/` 中非 `Atelier-*.zip` 的文件。

## 3. 版本号同步与防循环

- 原生版版本号唯一来源：`native-macos/VERSION`；打包脚本读取后写入 `Info.plist` 的 `CFBundleShortVersionString` / `CFBundleVersion`。
- `RELEASE.json` 记录发布目标（`target: native`）、版本号、归一化（忽略 `VERSION` 文件）后的 `sourceSha256` 源码指纹与产物信息。`check_release_needed.py` 和钩子共用它做毫秒级判断。原生源码指纹范围：`native-macos/Sources/`、`Package.swift`、`scripts/build_app.sh` 与品牌图标 `atelier-mac/src-tauri/icons/icon.icns`。
- 默认 `--bump auto`：源码指纹变化才自动升 `patch`；首次从旧 Tauri 发布目标切换到原生目标时自动升 `minor`；只有旧包没清干净时保持当前版本重新同步，不会无限升版本。显式 `--bump minor` / `--bump major` / `--version X.Y.Z` 表示明确要升对应版本段。
- 手动跑 `iterate_release.py` 默认**不自动 git commit**，留给开发者正常审查提交；提交后 `post-commit` 看到已同步会秒退。直接提交代码时，`post-commit` 自动跑脚本并传 `--commit`，通过 `git commit --only` 只提交 `native-macos/VERSION` 与 `RELEASE.json`，并用环境变量 `ATELIER_RELEASE_HOOK_DISABLE=1` 防止嵌套提交递归。
- 非阻塞文件锁 `.git/atelier-release.lock` 防止两个 Agent 同时跑构建互相覆盖。

## 4. 常用命令

```bash
# 在 source/ 目录下：
python3 scripts/iterate_release.py                 # 原生版：代码变了自动 patch（从 Tauri 切换目标时 minor），已最新秒退
python3 scripts/iterate_release.py --bump minor    # 明确升次版本
python3 scripts/iterate_release.py --version 0.8.1 # 指定版本号
python3 scripts/iterate_release.py --keep-archives 0 --bump none --force  # 重打当前版本且一个旧 zip 都不留
python3 scripts/check_release_needed.py            # 自检（退出码 0=已同步）
python3 scripts/test_iterate_release.py            # 发布工具自身单测

# 旧 Tauri 版（遗留链路，需要 Node/Rust 依赖）：
python3 scripts/iterate_release.py --target tauri

# 可选：对不读规则、从不提交的 Agent 开启后台文件监视（前台运行，Ctrl+C 停止）
python3 scripts/watch_and_release.py --interval 20
```

## 5. 诚实的边界

- 没有任何仓库内机制能阻止一个**完全无视规则、从不运行 git、从不在本机项目目录留下钩子配置的外部黑盒工具**写代码；但只要能触发以下任一点就会被兜住：读规则、运行 git 提交/推送、Claude Code 的 Stop 钩子、或开启了 `watch_and_release.py`。
- Git 钩子的 `core.hooksPath` 配置存于本地 `.git/config` 不随 git clone 传输；脚本每次执行会自动设置（若未配置），规则文件也注明了手动设置命令。
- 连续多次真实打包失败时，Claude Stop hook 有失败次数上限（防无限循环），失败信息会如实报告，不会谎报打包成功。
