# MacDeck 1.0.0 · 安装说明

适用于 Apple Silicon Mac，最低 macOS 14。安装包为 `MacDeck-1.0.0-arm64.pkg`，内含构建 10 的 MacDeck。安装后位于 `/Applications/MacDeck.app`。

**本地试用版**　PKG 未签名、未公证，内含应用保留原有的本地临时签名。macOS 可能拦截从网络下载的安装包。请仅使用来源可信且校验一致的文件。如果被系统拦截，请使用可信源码在本机构建，或等待签名与公证后的版本。请保留系统安全保护。参阅 [Apple 的安全提示说明](https://support.apple.com/zh-cn/102445)。

## 安装与首次启动

1. 若已运行 MacDeck，先保存仍需使用的临时剪贴板内容和计时信息，从菜单栏退出旧版。旧版若安装在其他位置且已接入 AI 工具，请先按[接入与移除说明](Integrations.md)移除指向原位置的钩子。
2. 双击 `MacDeck-1.0.0-arm64.pkg`。核对安装器中显示的产品名和版本，按提示继续。安装到系统「应用程序」目录时可能需要管理员授权。
3. 安装完成后，打开 Finder 的「应用程序」，双击 MacDeck。应用常驻菜单栏和屏幕顶部。安装器不会代为启动应用、开启登录项或接入账号。
4. 按 **⌃⌥D** 展开面板，按 **⌘4** 进入设置，在「关于」确认 1.0.0、构建 10。「功能」可查看各项功能的运行状态，也可在「设置」开启演示模式。

## 升级与移除

安装包要求退出正在运行的 MacDeck，检查应用标识和版本，对固定位置的旧应用执行整体替换。不会查找并替换你移到其他文件夹中的副本。若有多份应用，请从「应用程序」打开本次安装的副本，在新路径重新确认登录项与工具接入。

移除前先按需关闭登录项，用安装时的路径移除工具钩子，再退出 MacDeck。将「应用程序」中的 MacDeck 移至废纸篓即可移除应用本体。个人偏好设置、已授权权限和系统安装收据可能保留。文件中转里的原文件不受影响。

## 校验与重新打包

在交付目录保留安装包、配套源码压缩包和校验文件，执行 `shasum -a 256 -c MacDeck-1.0.0-pkg-SHA256.txt`。两个结果都应为 OK。仅有安装包时，可以执行 `shasum -a 256 MacDeck-1.0.0-arm64.pkg` 与校验文件中的第一行比对。校验值只用于检查文件是否改变。

重新打包请使用 `MacDeck-1.0.0-installer-source.zip`，其中包含项目源码、打包配置、中文资源和验收脚本。解压到新目录并进入该目录。具备 Apple 命令行开发工具和 Swift 6 工具链后，可执行以下命令。

```bash
./scripts/build-app.sh
./scripts/build-pkg.sh dist/MacDeck.app dist/MacDeck-1.0.0-arm64.pkg
./scripts/verify-pkg.sh dist/MacDeck-1.0.0-arm64.pkg dist/MacDeck.app
```

已有经过验证的本地应用时，可以跳过第一条，后两条命令中的应用路径都指向该副本，输出目录须存在。构建脚本会拒绝覆盖已有的同名 PKG。验证脚本针对本项目生成的安装包，离线解包并对照参考应用，不进行安装。

## 本次安装包验收

在 Apple M5、macOS 26.6.2 上使用系统安装器的只读查询，识别到 MacDeck 1.0.0、系统卷及默认选中的 MacDeck 组件。已验证 `app.macdeck.island.pkg` 只包含一个应用组件，要求退出正在运行的应用，启用严格标识检查、版本检查和整体升级，停用迁移，无安装前后脚本。核对了中文欢迎与完成页面。

从 PKG 展开的应用与原先 V1.0 ZIP 中的应用逐文件一致，签名完整性检查、权限与文件清单比对、应用离线自测均通过。另用 14 个异常样本验证了检查脚本的拒绝行为。未向系统写入应用，未实测图形安装、覆盖升级或跨机启动。

安装包归档目录已清除本机的构建账户和组名。为了保留验收过的二进制，应用可执行文件中原有的本机构建路径仍在，其中可能含本机用户名。若准备外发，应从源码重新构建并处理路径映射，复核产物和签名。

## 分发边界

正式独立分发应先用 Developer ID Application 签署应用，再用 Developer ID Installer 签署安装包，完成公证并验证票据。公开发布前还需验证实际安装、升级、卸载和不同系统版本上的表现。参阅 Apple 的[软件打包说明](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)和[公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)，以及项目的[发布清单](Release.md)。
