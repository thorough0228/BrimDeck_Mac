# MacDeck 1.4.1 · 发布与回退

本轮发布 [V1.4.1（构建 15）](https://github.com/thorough0228/BrimDeck_Mac/releases/tag/V1.4.1)。应用使用本地临时签名，PKG 未签名、未公证。详见[验收记录](V1.4.1-Acceptance.md)与[版本记录](../CHANGELOG.md)。

## 1. 核验下载文件与本地归档

仅下载 PKG 时，执行 `shasum -a 256 MacDeck-1.4.1-arm64.pkg`，与[本轮验收记录](V1.4.1-Acceptance.md)中的摘要比对。

本地完整归档在交付目录中保留 PKG、两份 ZIP 和校验文件，执行 `shasum -a 256 -c MacDeck-1.4.1-SHA256.txt`，三份都应显示 OK。摘要用于发现文件变化，发布者身份需另行确认。

将源码包解压到一个新的工作目录。在该目录中运行以下命令。需使用 Apple Silicon Mac、Swift 6 工具链与 Apple 命令行开发工具。

```bash
./scripts/build-app.sh
./scripts/verify-release.sh --local dist/MacDeck.app
dist/MacDeck.app/Contents/MacOS/MacDeck --self-test
Tests/Integration/run.sh
Tests/Integration/release-checks.sh
```

构建过程先在同一卷的独立目录生成应用、检查资源、自测与签名，成功后再整体替换项目中的 `dist/MacDeck.app`。拒绝非预期应用和输出符号链接。不要在运行旧包时直接更新用户使用的副本。系统若阻止打开临时签名包，请使用可信来源在本机构建，保留 Gatekeeper 保护。

## 2. 正式签名前逐项确认

| 项目 | 放行依据 | 本轮状态 |
| --- | --- | --- |
| 发布主体 | 核实产品名、图标、源码和素材的使用与再分发权，确定许可证、支持渠道、隐私联系信息和发布域名 | 待发布方确认。源码交付本身不授予第三方再分发许可 |
| 版本和身份 | 核实团队与 `app.macdeck.island` 的归属，确认版本、构建号、更新路径及登录项兼容性。保留可复现的源码、资源和工具链记录 | 本地版本一致。未验证团队归属 |
| 开发者凭据 | 有效 Developer ID Application 证书和相应私钥，已配好的公证钥匙串配置及联网条件 | 本轮未使用开发者签名身份或公证账号 |
| 数据与服务 | 复核下文的隐私和天气使用范围，提供面向用户的最终说明 | 已说明本机数据边界及非商业天气接入范围 |
| 系统和实机 | 签名包在最低版本 macOS 14 和当前系统上从真实下载路径验证，检查干净用户首次启动、升级、回退、休眠、多屏及各项权限 | 已做本机候选验证，待签名包与跨机复测 |
| 发布审批 | 记录实际团队、提交编号、公证结果、最终 ZIP 摘要、批准人和回退目标 | 按项目所有者要求发布 GitHub Release，保留未签名与未公证提示。回退目标为 V1.4.0 |

### 数据与隐私复核

- `Resources/PrivacyInfo.xcprivacy` 声明无追踪，并列出本应用偏好设置、用户选择的文件元数据、应用内计时和向用户显示磁盘容量的用途。当前原因代码分别为 `CA92.1`、`3B52.1`、`35F9.1`、`85F4.1`。检查器只验证清单结构和签名完整性。参考 Apple 的[隐私清单](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files)与[用途理由](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons?language=objc)。
- 发行前逐处复核用户所选文件以外的文件元数据校验，包括配置文件与本机 Unix 通道。复核运行时长展示所用的单调时钟接口与系统启动时间类别的适用范围。针对当前分发渠道和 SDK 确认是否需调整调用或声明，不用容器内访问、应用内计时等理由概括其他用途。核对天气请求和第三方工具的数据留存，复审空的采集类型数组。见[数据说明](Privacy.md)和 Apple 的[需要说明用途的 API 指引](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api)。
- 当前天气接口限符合条件的非商业使用。保留 Open-Meteo 和 GeoNames 署名及数据加工说明。商业发行前确认许可、配额和对应端点，或停用该服务并复验，切勿把服务端凭据打入应用包。见[服务条款](https://open-meteo.com/en/terms)、[商用许可](https://open-meteo.com/en/pricing)与[天气说明](Today.md)。

## 3. 获授权后签名与公证

以下是发布负责人后续的操作说明。本轮没有执行这些会使用真实开发者身份或上传应用的命令。应在独立发行工作目录中构建，保留本轮临时签名应用 ZIP，任何阶段失败均停止。用完整的证书显示名称设置 `SIGNING_IDENTITY`，用已配置的钥匙串项目名设置 `NOTARY_PROFILE`。不要在脚本或交付目录中保存凭据。

1. 确认签名身份对应预期团队，显式指定开发者签名。脚本要求加固运行时、安全时间戳和唯一的 Apple Events 自动化权限。核对签名输出中的团队、证书链、标识与权限。参考 Apple 的[公证要求](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。

```bash
./scripts/build-app.sh --developer-id "${SIGNING_IDENTITY:?}"
./scripts/verify-release.sh --local dist/MacDeck.app
codesign -dvvv --entitlements - dist/MacDeck.app
```

2. 获得提交授权后打包上传。等待公证服务明确返回 `Accepted`，记录提交编号并审阅日志。请求结束、命令返回或仅收到编号都不能代替接受结果。若被拒绝，使用提交编号和同一配置查询 `xcrun notarytool log`，修正后重新签名、复测并提交。

```bash
ditto -c -k --keepParent dist/MacDeck.app dist/MacDeck-notary.zip
xcrun notarytool submit dist/MacDeck-notary.zip --keychain-profile "${NOTARY_PROFILE:?}" --wait
```

3. 仅在结果获接受后，把票据附到原应用，重新打包供分发的 ZIP，解压并再次检查。公证提交用 ZIP 不能直接附票。参考 Apple 的[自定义公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)。详细验证范围见[发行检查](ReleaseChecks.md)。

```bash
xcrun stapler staple dist/MacDeck.app
xcrun stapler validate dist/MacDeck.app
./scripts/verify-release.sh --distribution dist/MacDeck.app
ditto -c -k --keepParent dist/MacDeck.app dist/MacDeck-1.4.1-arm64-release.zip
mkdir dist/verify-distribution
ditto -x -k dist/MacDeck-1.4.1-arm64-release.zip dist/verify-distribution
./scripts/verify-release.sh --distribution dist/verify-distribution/MacDeck.app
shasum -a 256 dist/MacDeck-1.4.1-arm64-release.zip
```

4. 以最终 ZIP 复核首次打开和离线启动、原位升级、菜单、全局热键冲突、刘海与外屏布局。用独立测试账号分别验证授权、拒绝和撤销日历、系统横幅、播放器自动化、音频和剪贴板权限。检查真实外设、账号接入与钩子卸载。复跑[音乐页验收](V1.4.1-Acceptance.md)、[中转和快捷键验收](V1.4-Acceptance.md)、[V1.3 十项优化验收](V1.3-Acceptance.md)、[计划和十页导航验收](V1.2-Acceptance.md)、[用量智能体验收](V1.1-Acceptance.md)及 [V1.0 性能与功能基线检查](V1.0-Acceptance.md)，核对最终发布说明与校验值，再经授权发布。

## 4. 升级与回退

升级前保存仍需使用的临时剪贴板条目和计时信息，正常退出旧版本。钩子绑定应用路径，路径或定义变化时，按[接入说明](Integrations.md)先在旧路径移除，再从新位置重新配置。不要覆盖其他工具的配置。

遇到严重回归时先暂停分发并保留失败版本及其摘要。退出应用，恢复上一个已验证、适用于相同渠道的版本。核对授权、偏好、登录项和接入命令后再恢复使用。项目保留 V1.4.0、V1.3.0、V1.2.0、V1.1.0 和 V1.0.0 本地归档。回退前备份本机计划，并记下剪贴板排除应用与保留时长。V1.3.0 及更早版本使用固定的 ⌃⌥D，无法使用中转直达键。V1.2.0 及更早版本不会恢复这两项偏好。V1.1.0 及更早版本没有本地计划。若首次公开发布没有上一份已公证版本，先撤回下载和发布公告，待修正版完成同样的审核再恢复。已公证的下载渠道应始终提供符合相同签名和公证要求的回退版本。
