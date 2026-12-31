<div align="center">

<a href="README.md"><img src="https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-087F69?style=for-the-badge" alt="简体中文"></a>
<a href="README.en.md"><img src="https://img.shields.io/badge/English-353941?style=for-the-badge" alt="English"></a>

<img src="docs/images/icon.png" width="96" alt="MacDeck 应用图标">

# MacDeck · macOS 灵动岛

在屏幕顶部看一眼 Codex 和 Claude Code 还剩多少额度、哪个会话正等你处理。<br>
悬停展开，移开收起。想多看一会儿，按 <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd> 固定面板。

**灵感来源**　[MoFeng2223 / BrimDeck](https://github.com/MoFeng2223/BrimDeck) · 使用 SwiftUI 和 AppKit 独立实现的 macOS 项目

[![下载安装包](https://img.shields.io/badge/PKG-Apple%20Silicon-67E3C2?style=flat-square)](https://github.com/thorough0228/BrimDeck_Mac/releases/download/V1.4.1/MacDeck-1.4.1-arm64.pkg)
[![版本 V1.4.1](https://img.shields.io/badge/Release-V1.4.1-9CB9FF?style=flat-square)](https://github.com/thorough0228/BrimDeck_Mac/releases/tag/V1.4.1)
![macOS 14 及以上](https://img.shields.io/badge/macOS-14%2B-BCABFF?style=flat-square)
![简体中文界面](https://img.shields.io/badge/UI-%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-FFA678?style=flat-square)

[**下载与安装**](#安装) · [功能](#功能) · [快速开始](#快速开始) · [隐私](#隐私) · [常见问题](#常见问题) · [参与开发](#开发与验收) · [致谢](#致谢)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/usage.png">
  <img src="docs/images/hero.webp" width="100%" alt="MacDeck V1.2.0 从胶囊展开。指针悬停时显示图标名称与快捷键，依次切换用量、会话、系统监控、设置、音乐、中转、计划、天气、通知、设备电量，最后移出面板，灵动岛收起。">
</picture>

<sub>动态演示 V1.2.0 · 音乐截图 V1.4.1 · 中转截图 V1.4.0 · 其他截图 V1.3 · 悬停查看名称与快捷键，点击切换十个页面 · 截图使用隔离样本 · <a href="docs/images/usage.png">查看静态图</a></sub>

</div>

> **V1.4.1**　音乐页新增封面与歌词双栏、网易云音乐控制和频谱。点歌词可跳到对应位置，具体能力取决于播放器。[版本记录](CHANGELOG.md) · [验收报告](docs/V1.4.1-Acceptance.md) · [使用指南](docs/Guide.md)

## 为什么用 MacDeck

- **写代码时**，把指针移到屏幕顶部，查看哪些任务还在运行。悬停预览时，键盘焦点留在编辑器。
- **跨窗口找文件时**，先把文件拖到顶部暂存，切到目标窗口后再拖出。清空中转区，原件仍在原处。
- **开会前**，看一眼日程和天气，暂停音乐，再设一个 5 分钟提醒。所有操作都能在同一个面板里完成。

## 功能

### 收起形态与多屏

<p align="center">
  <img src="docs/images/compact.png" width="156" alt="胶囊样式，显示额度环和待处理提醒">
  &nbsp;&nbsp;
  <img src="docs/images/notch.png" width="352" alt="跟随屏幕时，额度环和提醒分列 MacBook 刘海两侧">
</p>

从菜单栏的 **MacDeck → 收起样式** 选择「跟随屏幕」「胶囊」或「细线」。跟随屏幕时，面板会给摄像头留出空间。连接多块屏幕时，可以让面板留在主屏、跟随指针或显示在全部屏幕上。

在「胶囊右侧内容」选择计划、天气、中转文件数或未读数。有待处理的会话或到点提醒时，胶囊会优先提示。默认开启「跟随胶囊内容打开」，指向左侧查看用量，指向右侧打开摘要对应的页面。临时隐藏时用开合快捷键（默认 ⌃⌥D）可以唤出面板，收起后自动恢复隐藏。

### AI 用量与会话

按 <kbd>⌘</kbd> <kbd>4</kbd>，进入「数据源 → 添加智能体」。只启用一个时，额度卡占满用量页。两个并排，更多可翻页。除了 Codex 和 Claude Code，其他智能体可[手动填写剩余额度或关联 JSON 文件](docs/Integrations.md)。

| 会话进度 | 通知与计时 |
| :---: | :---: |
| ![按待处理、运行中和已结束筛选 Codex 与 Claude Code 会话](docs/images/sessions.png) | ![会话动态、未读标记和倒计时提醒](docs/images/today-notifications.png) |

- **用量**　圆环显示剩余额度。点选 Codex 七日图中的一天查看 Token 数，Claude Code 的当前上下文单独显示。
- **会话**　筛出待处理任务，点「打开来源」返回对应应用或终端。审批和答复在原工具里完成。[接入 Codex 和 Claude Code](docs/Integrations.md)
- **通知**　按 ⌘9 进入通知页，按 ⌘F 搜索标题和详情。按来源、关键词和未读状态组合筛选，批量操作只处理所有匹配页中的消息。可以设置 1、5 或 15 分钟计时，或将单次日程提醒延后 5、10、15 或 30 分钟。

| 组合筛选 | 日程稍后提醒 |
| :---: | :---: |
| ![筛选未读的 Codex 会话消息](docs/images/notifications-filtered.png) | ![单次日程提醒可选的延后时间](docs/images/notifications-snooze.png) |

### 音乐与中转

| 播放控制与同步歌词 | 剪贴板与文件中转 |
| :---: | :---: |
| ![网易云音乐、封面、估算进度和歌词高亮的模拟预览](docs/images/music.png) | ![演示中的文字和图片记录、搜索框与收藏按钮](docs/images/transfer.png) |

<sub>音乐截图使用合成数据。网易云迷你窗口识别需单独开启。进度仅供查看，导入含 `[length:mm:ss]` 总时长的 LRC 后，可以根据识别到的进度比例估算高亮位置。♥ 仅标记 MacDeck 本地喜欢。</sub>

- **音乐**　播放本地音频，或连接网易云音乐、「音乐」和 Spotify。导入自己的 LRC 或 TXT 文件，有时间信息时高亮当前行。可固定来源、调整律动条长度与颜色、分别设置展开和收起时的背景。外部音频分析需单独开启，要求 macOS 14.2 及以上。[播放器支持范围](docs/Music.md)
- **中转**　输入关键词可同时查找剪贴板和文件。按文字、链接、代码、颜色或图片筛选，点详情可查看完整内容。文件可按扩展名查找，全选和移除只处理当前匹配项。[中转操作与保留时间](docs/Transfer.md)

### 系统监控与设备电量

| 最近 60 次采样 | Mac 与蓝牙设备 |
| :---: | :---: |
| ![CPU、内存、下载和上传速率的趋势](docs/images/system.png) | ![内置电池、耳机、键盘和鼠标的电量](docs/images/system-devices.png) |

查看 CPU、内存和网速趋势，切到「详情」查看 GPU、热状态与磁盘容量。在「设备电量」点「读取设备」查询蓝牙外设。耳机能否分别显示左右耳和充电盒电量，取决于设备上报的数据。[设备支持说明](docs/Power.md)

### 计划与天气

| 月历与当日安排 | 当前天气与五天预报 |
| :---: | :---: |
| ![在月历中选择日期并查看当天的日程](docs/images/today.png) | ![所选城市的体感温度、风速、降水概率和高低温](docs/images/today-weather.png) |

在「计划」左侧月历选一天，右侧可添加日程、[勾选待办](docs/images/planner-todos.png)、[写下当天的便签](docs/images/planner-note.png)。布局和操作参考 [BrimDeck 的计划页](https://github.com/MoFeng2223/BrimDeck/blob/main/docs/zh-CN/planner.md)。可单独连接系统日历查看日程。手动搜索城市，就能查看当地天气和含当天在内的五天预报，无需设备定位。[计划、天气和通知说明](docs/Today.md)

## 安装

**Apple Silicon Mac · macOS 14 或更高版本**　[下载 MacDeck-1.4.1-arm64.pkg](https://github.com/thorough0228/BrimDeck_Mac/releases/download/V1.4.1/MacDeck-1.4.1-arm64.pkg) · [查看发布说明](https://github.com/thorough0228/BrimDeck_Mac/releases/tag/V1.4.1)

> [!IMPORTANT]
> V1.4.1 的安装包未签名、未公证，应用使用本地临时签名。若 macOS 拦截安装，请保留系统安全保护，选择[从可信源码构建](#开发与验收)或等待签名和公证后的版本。

1. 先保存仍需使用的临时内容，再退出旧版 MacDeck。若之前移动过应用并接入 AI 工具，先[移除指向旧位置的钩子](docs/Integrations.md)。
2. 双击下载的 `.pkg`，按照安装器提示完成安装。
3. 在 Finder 的「应用程序」中打开 **MacDeck**，屏幕顶部会出现收起的面板。

<details>
<summary>核对 V1.4.1 安装包的 SHA-256</summary>

在下载目录运行以下命令，核对输出与下方校验值。

```sh
shasum -a 256 MacDeck-1.4.1-arm64.pkg
```

```text
d0f365daab1964ae12a1f97fc578d14644f1b340fac18cd26dc92ba736c3c539
```

</details>

## 快速开始

1. 按 <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd> 固定面板，再按 <kbd>⌘</kbd> <kbd>4</kbd> 打开设置。
2. 在「设置 → 数据源」连接需要的工具，在「功能」查看各项服务状态。
3. 按 <kbd>⌘</kbd> <kbd>5</kbd> 进入音乐页。先在网易云 Mac 客户端选好曲目，再从 MacDeck 连接。基础控制需要辅助功能权限。若要识别歌名和封面，在网易云菜单「窗口」中切到迷你模式，再点「识别网易云窗口」，通过系统选择器选中迷你播放器。这项可选功能需要 macOS 15.2 或更高版本，离开最后一个音乐页后停止。

<p align="center"><img src="docs/images/music-sources.png" width="580" alt="可选本地音频、网易云音乐、音乐 App 或 Spotify"></p>

**V1.4.1 快捷键**

在菜单栏的 **MacDeck → 全局快捷键** 中，可更改或关闭面板开合键，并分别开启「直达剪贴板」和「直达文件中转」。两个直达键默认关闭。

| ⌘1 | ⌘2 | ⌘3 | ⌘4 | ⌘5 | ⌘6 | ⌘7 | ⌘8 | ⌘9 | ⌘0 |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| 用量 | 会话 | 系统监控 | 设置 | 音乐 | 中转 | 计划 | 天气 | 通知 | 设备电量 |

在顶部图标栏滚动即可切页。固定面板后，按 ⌃Tab 或 ⌃⇧Tab 沿图标顺序前进或后退。数字快捷键在面板获得焦点后生效。也可以从菜单栏的 **MacDeck → 打开页面** 直接跳转。[完整使用指南](docs/Guide.md)

## 隐私

- AI 接入和剪贴板自动记录默认关闭。会话面板接收状态信息，不接收对话正文。
- 剪贴板只记住排除应用和保留时长。每次启动均关闭自动记录，历史和文件引用只保存在内存里，退出即清空。收藏也会过期，复制敏感信息前请暂停记录。
- 日程、待办、每日便签保存在本机。另行连接系统日历时 macOS 会要求完全访问，MacDeck 只读取日程。外部播放器的音量分析单独授权，音频不会保存。
- 天气查询会把搜索词或所选城市的坐标和时区发送给 [Open-Meteo](https://open-meteo.com/)。地名数据来自 [GeoNames](https://www.geonames.org/)，当前接入供[非商业使用](https://open-meteo.com/en/terms)。

[查看各项权限、数据保留方式与停用步骤](docs/Privacy.md)

## 常见问题

**没有刘海的 Mac 或外接屏能用吗？**<br>
可以。选「跟随屏幕」时，普通屏幕会显示胶囊。想减少遮挡，可以改用「细线」。

**为什么能看到 Codex 额度，却看不到会话？**<br>
账号查询和会话上报分开工作。请按[接入指南](docs/Integrations.md)启用「接收会话」、安装并审阅钩子，再发起一次新请求。

**通知页会汇总其他应用的消息吗？**<br>
当前只显示 MacDeck 的会话动态、日程和定时提醒。它不会读取其他应用的通知。

**怎样卸载？**<br>
先关闭「登录时启动」，移除已安装的 AI 工具钩子。退出 MacDeck 后，将「应用程序」中的 MacDeck 移到废纸篓。[升级与移除说明](docs/Installer.md)

## 开发与验收

准备 Swift 6 工具链和 Apple 命令行开发工具，在项目根目录执行以下命令。

```sh
./scripts/build-app.sh
./scripts/verify-release.sh --local dist/MacDeck.app
```

生成的应用位于 `dist/MacDeck.app`。欢迎通过 [Issues](https://github.com/thorough0228/BrimDeck_Mac/issues) 反馈问题或提交 Pull Request。反馈时请注明系统版本、芯片型号和复现步骤，隐去账号、会话内容和私人日程。

[测试命令](docs/Guide.md#开发与验收) · [验收报告](docs/V1.4.1-Acceptance.md) · [版本记录](CHANGELOG.md) · [路线图](docs/Roadmap.md) · [协作规范](AGENTS.md)

## 致谢

感谢 [MoFeng2223](https://github.com/MoFeng2223) 的 [BrimDeck](https://github.com/MoFeng2223/BrimDeck)。将 AI 工具状态和日常操作放在屏幕顶部、悬停时展开面板的设计启发了 MacDeck。本页的图文布局也参考了它的 [中文 README](https://github.com/MoFeng2223/BrimDeck/blob/main/README.zh-CN.md)。MacDeck 是独立开发的 macOS 项目，图标和截图均来自本项目。
