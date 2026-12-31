# MacDeck 1.4.1 · 安装说明

适用于 Apple Silicon Mac，最低 macOS 14。V1.4.1（构建 15）的[安装包 MacDeck-1.4.1-arm64.pkg](https://github.com/thorough0228/BrimDeck_Mac/releases/download/V1.4.1/MacDeck-1.4.1-arm64.pkg) 默认安装在 `/Applications/MacDeck.app`。也可以在 [GitHub Release](https://github.com/thorough0228/BrimDeck_Mac/releases/tag/V1.4.1) 查看发布说明。

**签名与公证**　PKG 未签名、未公证，内含应用保留原有的本地临时签名。macOS 可能拦截从网络下载的安装包。请仅使用来源可信且校验一致的文件。如果被系统拦截，请使用可信源码在本机构建，或等待签名与公证后的版本。请保留系统安全保护。参阅 [Apple 的安全提示说明](https://support.apple.com/zh-cn/102445)。

## 安装与首次启动

1. 若已运行 MacDeck，先保存仍需使用的临时剪贴板内容和计时信息。V1.2 及更早版本的排除列表和保留时长仅在当次运行可用，如有需要请先记下这些设置。再从菜单栏退出旧版。旧版若安装在其他位置且已接入 AI 工具，请先按[接入与移除说明](Integrations.md)移除指向原位置的钩子。
2. 双击 `MacDeck-1.4.1-arm64.pkg`。核对安装器中显示的产品名和版本，按提示继续。安装到系统「应用程序」目录时可能需要管理员授权。
3. 安装完成后，打开 Finder 的「应用程序」，双击 MacDeck。应用常驻菜单栏和屏幕顶部。安装器不会代为启动应用、开启登录项或接入账号。
4. 用菜单栏或开合快捷键（默认 **⌃⌥D**）展开面板，按 **⌘4** 进入设置，在「关于」确认 1.4.1、构建 15。将指针移到顶部图标即可查看名称。按 **⌘7** 可创建本地日程、待办和便签，**⌘8** 打开天气，**⌘9** 打开通知，**⌘0** 查看设备电量。详见[使用指南](Guide.md)。

网易云音乐需要辅助功能权限。由于应用使用临时签名，升级后系统可能需要你重新确认「应用程序」中的 MacDeck。音频分析和迷你窗口识别需要分别开启，普通播放控制不依赖这两项。详见[音乐说明](Music.md)。

## 升级与移除

安装包要求退出正在运行的 MacDeck，检查应用标识和版本，对固定位置的旧应用执行整体替换。不会查找并替换你移到其他文件夹中的副本。若有多份应用，请从「应用程序」打开本次安装的副本，在新路径重新确认登录项与工具接入。

移除前先按需关闭登录项，用安装时的路径移除工具钩子，再退出 MacDeck。将「应用程序」中的 MacDeck 移至废纸篓即可移除应用本体。个人偏好、保存在本机的计划、已授权权限和系统安装收据可能保留。文件中转里的原文件不受影响。

## 校验与重新打包

在交付目录保留安装包、应用 ZIP、源码 ZIP 和校验文件，执行 `shasum -a 256 -c MacDeck-1.4.1-SHA256.txt`。三个结果都应为 OK。仅有安装包时，可以执行 `shasum -a 256 MacDeck-1.4.1-arm64.pkg` 与同一批交付的 SHA256 清单或[验收记录](V1.4.1-Acceptance.md)中的摘要比对。校验值只用于检查文件是否改变。

重新打包可使用 [V1.4.1 标签源码](https://github.com/thorough0228/BrimDeck_Mac/tree/V1.4.1) 或本地归档 `MacDeck-1.4.1-source.zip`，其中包含项目源码、打包配置、中文资源和验收脚本。解压到新目录并进入该目录。具备 Apple 命令行开发工具和 Swift 6 工具链后，可执行以下命令。

```bash
./scripts/build-app.sh
./scripts/build-pkg.sh dist/MacDeck.app dist/MacDeck-1.4.1-arm64.pkg
./scripts/verify-pkg.sh dist/MacDeck-1.4.1-arm64.pkg dist/MacDeck.app
```

已有经过验证的本地应用时，可以跳过第一条，后两条命令中的应用路径都指向该副本，输出目录须存在。构建脚本会拒绝覆盖已有的同名 PKG。验证脚本针对本项目生成的安装包，离线解包并对照参考应用，不进行安装。

## 安装包验证范围

参见[本次验收记录](V1.4.1-Acceptance.md)。安装包验证脚本会检查组件、版本、资源与应用内容。该检查不覆盖管理员授权、实际安装、覆盖升级和跨机启动。

## 分发边界

正式独立分发应先用 Developer ID Application 签署应用，再用 Developer ID Installer 签署安装包，完成公证并验证票据。公开发布前还需验证实际安装、升级、卸载和不同系统版本上的表现。参阅 Apple 的[软件打包说明](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)和[公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)，以及项目的[发布清单](Release.md)。
