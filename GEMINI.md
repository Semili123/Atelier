# 必读项目规则：每次代码迭代后必须完成新版本打包与旧版本清理

所有原生运行时源码或配置改动（`native-macos/Sources/`、`Resources/`、`Package.swift`、构建配置等）完成后，在向用户汇报完成前，必须执行统一发布脚本：

`python3 scripts/iterate_release.py`（或 `python3 source/scripts/iterate_release.py`，取决于当前目录是 `source/` 还是外层 `Atelier/`）。

完整细节与兼容约定请阅读并遵守同目录下的 `AGENTS.md`。不要手动复制 `.app` 或手动删除版本包；统一脚本会完成版本号升级、隔离自检、原生 Swift 打包、codesign 与 zip 校验、放置最新产物到主文件夹、归档/清理旧版本。