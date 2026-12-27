# Atelier 仓库 Agent 指令

每次修改运行时源码（`atelier-core/src/`、`atelier-mac/src/`、`src-tauri/src/` 等）后，在向用户汇报完成前必须运行 `python3 scripts/iterate_release.py` 完成版本升级、测试、Tauri 打包与旧版本清理，并运行 `python3 scripts/check_release_needed.py` 确认通过。不得手动复制 `.app` 或随意删除发布产物。详细规则见仓库根目录 `AGENTS.md`。
