# 贡献指南

感谢愿意为灯下 Fablewick（Atelier）做贡献！开始前请先了解项目定位：**开源、仅 macOS、永久免费**，不添加 Windows/Linux/移动端或付费档。

## 开发环境

- macOS 14+，Xcode Command Line Tools（Swift 5.9+）。
- 原生源码在 `native-macos/`，无第三方 Swift 依赖。

## 提交流程

1. Fork 并创建分支，不要直接向 `main` 推送。
2. 修改后至少通过：
   ```bash
   cd native-macos
   swift build -c release
   swift test
   TMP=$(mktemp -d)
   ATELIER_SELF_TEST_HERMETIC=1 ATELIER_DATA_DIR="$TMP" .build/release/AtelierNative --self-test
   ```
3. 涉及界面或交互的改动请附截图/录屏。
4. 提交 PR 时说明改动点、验证方式与是否涉及兼容性/数据迁移。
5. 不要提交真实用户数据、API Key、钥匙串导出或未获授权的第三方代码。

## 代码与许可

- 本项目以 MIT 许可发布。
- 参考或移植其他项目（如 SillyTavern/AGPL-3.0、RisuAI/GPL-3.0）时，请独立重写实现，不要逐段翻译或复制其源码/文本资源；新增第三方来源请同步登记到 `THIRD_PARTY_NOTICES.md`。
- 使用 AI 辅助生成的代码请自行审阅并对正确性、安全性与许可合规负责。

## 报告问题

- 普通缺陷与功能建议使用 Issue 模板。
- 安全漏洞请不要公开提交 Issue，按 `SECURITY.md` 私下上报。
