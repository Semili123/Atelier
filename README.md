# 灯下 Fablewick（Atelier）

开源、仅面向 macOS、永久免费的本地角色扮演聊天软件。当前主开发线是 `native-macos/` 下的纯原生 AppKit / SwiftUI 版本（无网页壳主界面）。

- **定位**：开源（MIT），只做 macOS，永久免费，不设付费档，也不做 Windows / Linux / 移动端。
- **特色**：本地角色卡 / 世界书 / 提示词预设、酒馆生态兼容（角色卡 V2/V3、正则、STScript、酒馆助手脚本沙盒）、插件 SDK、MVU 状态变量、群聊、语音与原生 macOS 体验。
- **许可证**：见仓库根目录 [`LICENSE`](LICENSE)；第三方来源与许可边界见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。

## 从源码构建

需要 macOS 14+ 与 Xcode Command Line Tools（Swift 5.9+）。

```bash
# 在仓库根目录（即本 README 所在目录）
cd native-macos
swift build -c release

# 运行隔离自检（使用临时数据目录，不读写你的真实数据）
TMP=$(mktemp -d)
ATELIER_SELF_TEST_HERMETIC=1 ATELIER_DATA_DIR="$TMP" .build/release/AtelierNative --self-test

# 标准 Swift 单元测试
swift test

# 组装并 ad-hoc 签名 App（编译 + 隔离自检 + 打包）
./scripts/build_app.sh
```

发布包由仓库根脚本统一生成（升版本、编译、自检、签名校验、zip 打包与清理旧版本）：

```bash
cd ..            # 回到仓库根目录
python3 scripts/iterate_release.py
python3 scripts/check_release_needed.py
```

## 数据与隐私

- 所有角色卡、会话、插件与配置默认保存在本机 `~/Library/Application Support/com.atelier.mac`。
- 应用不内置远端账号系统；只有你配置的模型端点会收到提示词请求，API Key 存于本机钥匙串 / 本地存储。
- 插件运行在 JavaScriptCore 沙盒内，清单未声明的权限默认关闭；酒馆助手脚本运行在隔离且带 CSP 的 WKWebView 沙盒。

## 参与贡献

见 [`CONTRIBUTING.md`](CONTRIBUTING.md) 与 [`SECURITY.md`](SECURITY.md)。
