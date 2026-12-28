# Atelier 工程规则（AGENTS.md）

> 适用于所有在本仓库工作的 AI 模型与 Agent 工具（Claude Code、Codex、Gemini CLI、Cursor、OpenCode、Qoder、Kimi 等）。代码位于 `source/`（Git 根目录），外层目录是发布产物目录。

## 每次代码迭代后必须迭代打包并清理旧版本

当前对外发布目标是 **方案 B 纯原生 macOS 版（`native-macos/`，AppKit/SwiftUI，无 WKWebView）**。只要改动了以下原生运行时范围：`native-macos/Sources/`、`native-macos/Package.swift`、`native-macos/scripts/build_app.sh`、图标 `atelier-mac/src-tauri/icons/icon.icns`，在**向用户宣布完成之前**必须保证已经用统一脚本完成新版本打包和旧版本清理。（`native-macos/VERSION` 由脚本写入，指纹会忽略纯版本号变化。）

旧 Tauri 版源码（`atelier-core/src/`、`atelier-mac/src/`、`atelier-mac/src-tauri/src/` 等）保留作参考与回退，不再默认打包；如需发布旧版，显式运行 `iterate_release.py --target tauri`。

唯一标准命令（在 `source/` 下执行）：

```bash
# 原生版自动模式：源码变了自动升 patch；首次从 Tauri 切换目标自动升 minor；代码没变只补齐缺失包/清理残留；已最新则秒退
python3 scripts/iterate_release.py

# 里程碑或用户要求升次/主版本时：
python3 scripts/iterate_release.py --bump minor
python3 scripts/iterate_release.py --bump major

# 减少/清空历史归档回滚包（默认保留 1 个）：
python3 scripts/iterate_release.py --keep-archives 0 --force

# 旧 Tauri 遗留打包链路：
python3 scripts/iterate_release.py --target tauri
```

执行规则：

1. **不要手动复制 `.app`、不要手写压缩包或手动删旧版本**。脚本统一把最新原生版打完自检、签名并复验后的 `Atelier.app` 和 `Atelier-<version>-macos-arm64.zip`（外加 README 与 SHA256SUMS）放进外层主文件夹 `Atelier/`，自动把旧 zip 归档到 `archive/`（默认最多保留 1 个，可通过 `--keep-archives 0` 关闭保留），清理 `native-macos/build/` 开发产物与 `source/releases/` 旧中间目录。
2. **Git 钩子已作为强制兜底**（`git config core.hooksPath .githooks`）：
   - 如果你先执行了统一脚本（默认不带 `--commit`），再把源码、`native-macos/VERSION` 与 `RELEASE.json` 一起正常提交，`post-commit` 检测到状态已同步会秒退，不会二次构建。
   - 如果你直接 `git commit` 代码还没打包，`post-commit` 会自动运行 `iterate_release.py --commit`，打完包后单独生成一个 `chore(release): vX.Y.Z` 提交（绝不 `git add -A`，不会卷入你其它已暂存的文件）。看到该钩子的构建报错时，必须修复后再结束任务。
   - `pre-push` 会拦截未打包源码或残留旧版软件的状态。不要为了省事绕过钩子或手动设置 `ATELIER_RELEASE_HOOK_DISABLE`（除非用户明确要求）。
3. **Claude Code 用户**：`.claude/settings.json` 已配置 Stop hook。若结束时发现未打包代码或未清理旧版，Stop hook 会自动执行打包清理并让你再汇报一次新版本号；打包连续失败会放行并报告错误，此时必须如实告诉用户失败原因，不能谎报已打包。
4. **自检命令**：`python3 scripts/check_release_needed.py`（退出码 0 代表源码指纹、版本号、顶层 App/zip、SHA256 与旧版清理全部一致）。你也可以用 `git status --short` 检查是否把正常代码改动忘了提交。
5. **不可触碰的安全边界**：清理范围仅限产物文件（`Atelier.app`、`Atelier-*.zip`、README/SHA256SUMS、`source/native-macos/build` 与 `source/releases/Atelier-*`）。绝不要删除用户应用数据目录（`~/Library/Application Support/com.atelier.mac`）、macOS 钥匙串条目、`.git` 目录或 `archive/` 中非 `Atelier-*.zip` 的文件。不要把 API Key 写入仓库或脚本。
6. **单测与脚本测试**：改动发布脚本后先运行 `python3 scripts/test_iterate_release.py`。
