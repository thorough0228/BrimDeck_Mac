# MacDeck 1.4.1 · 本机发行检查

从项目根目录对已生成的应用执行检查。适用于 macOS 14 及以上，需安装 Apple 命令行开发工具。脚本要求显式指定模式和本地应用路径。没有参数、模式拼错或漏写路径时返回 2，不会进入联网检查。检查失败返回非零，通过返回 0。

## 本地候选

```bash
./scripts/verify-release.sh --local dist/MacDeck.app
```

补丁版交付使用 `outputs/MacDeck-V1.4.1/`，保留原 `outputs/MacDeck-V1.4/`。本轮使用此离线模式。可再次指定 ZIP 解压后的应用路径核对交付包。脚本只读指定的应用，不执行其二进制，不修改包、签名、上传、提交公证或读取签名密钥。临时签名可以通过本地检查。此结果只适用于本机候选验收。

- 固定检查 `app.macdeck.island`、MacDeck 名称与可执行文件、版本 1.4.1、构建 15、菜单栏应用标记。Info.plist 与 Mach-O 部署目标都应为 macOS 14.0，只接收单一 arm64 可执行文件。
- 核对 ICNS 文件头及长度、日历完全访问、Apple Events、音频捕获用途说明。核对 `Contents/Resources/PrivacyInfo.xcprivacy` 存在、plist 语法、跟踪标记及数据类型数组。
- 按本版单可执行文件的目录清单拒绝额外文件、隐藏文件、符号链接、硬链接和空文件。新增资源、框架或帮助程序前需相应更新清单。
- 通过 `codesign --verify --deep --strict --all-architectures` 验证签名和已封装资源。权限仅允许空集合或单独启用 `com.apple.security.automation.apple-events`。调试权限、放宽库验证等额外权限会失败。

## 正式分发

只有准备好已签名、已公证并附上票据的包，且获准执行系统分发检查时才使用以下模式。此命令可能让 Apple 系统工具联网。

```bash
./scripts/verify-release.sh --distribution /path/to/MacDeck.app
```

先执行本地检查，另允许包内票据文件。正式包必须仅含值为真的 Apple Events 自动化权限，与 `Resources/MacDeck.entitlements` 一致。要求 Developer ID Application 签名、团队标识、Apple 证书链与开发者证书要求、加固运行时和安全时间戳。任一离线条件不符即停止。

离线前置通过才会依次执行 `stapler validate` 和 `syspolicy_check distribution`。票据缺失、系统策略拒绝、工具缺失或执行出错均不会报告通过。脚本不使用公证账号或凭据，不替代签名及公证流程。参考 Apple 的[公证流程](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)与[常见公证问题](https://developer.apple.com/documentation/security/resolving-common-notarization-issues)。

## 离线回归和检查边界

```bash
Tests/Integration/release-checks.sh
```

回归只在 `.build/agent-141-C/` 下创建并清理临时样本。使用项目元数据、隐私清单、图标生成器和合成的最小 Mach-O，以临时签名构造正反用例。测试前后比较包内文件摘要，检查未执行样本。覆盖附加文件、链接、构建号、用途文案、隐私清单、图标、签名损坏、错误架构、部署目标及调试权限。两个正式模式反例分别因缺少自动化权限及缺少 Developer ID 签名在本地失败，均不会执行票据或系统分发检查。

检查器不验证证书是否属于预期发布机构，不审定用途文案、隐私理由或授权条款的准确性，不验证图标视觉质量，不测试 GUI、性能和跨机启动。发行前仍需由负责人核对开发团队、原始构建输入、包与 ZIP 校验值、解压完整性及目标系统上的运行结果。

安装包可用 `scripts/verify-pkg.sh <安装包.pkg> <已验证的MacDeck.app路径>` 只读解包检查。核对 1.4.1、构建 15、安装目标与参考应用，脚本不执行安装。离线发行检查无法验证真实播放器的菜单、音频权限或 macOS 15.2 起的网易云单窗口共享与识别效果。
