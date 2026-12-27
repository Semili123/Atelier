# Atelier 自动化版本迭代、打包与清理机制

目标：**不管之后换用哪家 AI 模型、哪个 Agent 工具，每次写完代码后都不会忘记“升版本 → 测试 → 打包放进主文件夹 → 清理旧版本”**。

## 1. 为什么不用单一手段

只在提示词里说“记得打包”对任何模型都不保证 100% 执行；不同 Agent 读取的规则文件和钩子机制也不同。因此本项目采用多层冗余：

| 层级 | 机制 | 覆盖对象 | 触发效果 |
|---|---|---|---|
| 统一入口 | `scripts/iterate_release.py` | 所有手动/Agent 调用 | 版本同步 → 全量测试 → 干净 Tauri 打包 → 真 WebKit 验证 → 产物校验 → 清理旧版 |
| 规则文件 | `AGENTS.md`、`CLAUDE.md`（`@AGENTS.md`）、`GEMINI.md`、`.github/copilot-instructions.md`、`.cursor/rules/release.mdc`、`.windsurfrules` | 绝大多数主流编码 Agent | 在内外两层目录都能读到“结束前必须跑统一脚本”的项目约定 |
| Git 钩子 | `.githooks/post-commit` 与 `pre-push`（`core.hooksPath=.githooks`） | **任何会执行 `git commit`/`git push` 的工具，与模型完全无关** | 代码已提交但未打包 → 钩子强制打包并生成独立 release 提交；未打包状态禁止 push |
| Agent Stop 钩子 | `.claude/settings.json`（外层与 `source/` 各一份） | Claude Code | Agent 准备结束回复时自动检查并执行打包清理，完成后让其向用户汇报新版本号；连续失败有防死循环上限 |
| 文件轮询兜底（可选） | `scripts/watch_and_release.py` | 既不提交 git、也不读规则、又无 Stop 钩子的 Agent | 代码连续两个采样周期稳定后自动迭代打包；**不默认后台常驻**，需手动启动 |

## 2. 产物与清理规则

默认输出目录是外层主文件夹 `Atelier/`（可用 `--output-dir` 覆盖，测试时指向临时目录）：

- 当前版本文件：`Atelier.app`、`Atelier-<version>-macos-<arch>.zip`、`README.md`、`SHA256SUMS`。
- **先验证、后清理**：先跑完 `sh scripts/verify.sh`（双端 tsc + 前端测试 + Rust 测试）、清空 `dist` 后 `npm run build:tauri`、WKWebView 真实 CSP 验证，再对 App 跑 `codesign --verify --deep --strict`，再 zip 打包、解压、复验 zip 内 App 的 codesign 和主二进制 SHA-256 一致。任何一步失败都回滚源码中的版本号与 `RELEASE.json`，**顶层旧软件保持原样不动**。
- 验证全过后才替换顶层 `Atelier.app`，旧顶层 zip 移入 `archive/`，`archive/` 默认只保留最近 2 个 `Atelier-*.zip`（超出的自动删除；`--keep-archives 0` 表示完全不保留旧包），并删除 `source/releases/Atelier-*` 旧中间发布目录。
- 脚本绝不触碰 `~/Library/Application Support/com.atelier.mac`（聊天与配置数据）或钥匙串。

## 3. 版本号同步与防循环

- 脚本一次同步 5 处：`atelier-mac/package.json`、`package-lock.json`、`src-tauri/tauri.conf.json`、`src-tauri/Cargo.toml` 和 `Cargo.lock` 中的 `atelier-mac` 包版本。
- `RELEASE.json` 记录版本号、归一化（忽略版本字段）后的 `sourceSha256` 源码指纹与产物信息。`check_release_needed.py` 和钩子共用它做毫秒级判断。
- 默认 `--bump auto`：代码指纹变化才自动升 `patch`；只有旧包没清干净时保持当前版本重新同步，不会无限升版本。显式 `--bump minor` / `--bump major` / `--version X.Y.Z` 表示明确要升对应版本段。
- 手动跑 `iterate_release.py` 默认**不自动 git commit**，留给开发者正常审查提交；提交后 `post-commit` 看到已同步会秒退。直接提交代码时，`post-commit` 自动跑脚本并传 `--commit`，通过 `git commit --only` 只提交 6 个版本/状态文件，并用环境变量 `ATELIER_RELEASE_HOOK_DISABLE=1` 防止嵌套提交递归。
- 非阻塞文件锁 `.git/atelier-release.lock` 防止两个 Agent 同时跑构建互相覆盖。

## 4. 常用命令

```bash
# 在 source/ 目录下：
python3 scripts/iterate_release.py                 # 代码变了自动 patch，已最新秒退
python3 scripts/iterate_release.py --bump minor    # 明确升次版本（如本次 0.1.0 -> 0.2.0）
python3 scripts/iterate_release.py --version 0.3.0 # 指定版本号
python3 scripts/iterate_release.py --keep-archives 0 --bump none  # 重打当前版本且一个旧 zip 都不留
python3 scripts/check_release_needed.py            # 自检（退出码 0=已同步）
python3 scripts/test_iterate_release.py            # 发布工具自身单测

# 可选：对不读规则、从不提交的 Agent 开启后台文件监视（前台运行，Ctrl+C 停止）
python3 scripts/watch_and_release.py --interval 20

# 新克隆仓库首次启用 Git 钩子（本机当前仓库已配置并会在脚本运行时自愈）：
git config core.hooksPath .githooks
```

## 5. 诚实的边界

- 没有任何仓库内机制能阻止一个**完全无视规则、从不运行 git、从不在本机项目目录留下钩子配置的外部黑盒工具**写代码；但只要能触发以下任一点就会被兜住：读规则、运行 git 提交/推送、Claude Code 的 Stop 钩子、或开启了 `watch_and_release.py`。
- Git 钩子的 `core.hooksPath` 配置存于本地 `.git/config` 不随 git clone 传输；脚本每次执行会自动设置（若未配置），规则文件也注明了手动设置命令。
- 连续多次真实打包失败时，Claude Stop hook 有失败次数上限（防无限循环），失败信息会如实报告，不会谎报打包成功。
