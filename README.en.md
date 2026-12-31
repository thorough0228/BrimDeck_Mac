<div align="center">

<a href="README.md"><img src="https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-353941?style=for-the-badge" alt="简体中文"></a>
<a href="README.en.md"><img src="https://img.shields.io/badge/English-087F69?style=for-the-badge" alt="English"></a>

<img src="docs/images/icon.png" width="96" alt="MacDeck app icon">

# MacDeck · A Dynamic Island for macOS

Check how much Codex and Claude Code quota you have left and see which sessions need you.<br>
Hover at the top of the screen to peek. Move away to close, or press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd> to pin the panel.

**Inspired by [MoFeng2223 / BrimDeck](https://github.com/MoFeng2223/BrimDeck)** · Built independently for macOS with SwiftUI and AppKit

[![Download the installer](https://img.shields.io/badge/PKG-Apple%20Silicon-67E3C2?style=flat-square)](https://github.com/thorough0228/BrimDeck_Mac/releases/download/V1.4.1/MacDeck-1.4.1-arm64.pkg)
[![Release V1.4.1](https://img.shields.io/badge/Release-V1.4.1-9CB9FF?style=flat-square)](https://github.com/thorough0228/BrimDeck_Mac/releases/tag/V1.4.1)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-BCABFF?style=flat-square)
![Simplified Chinese interface](https://img.shields.io/badge/UI-Simplified%20Chinese-FFA678?style=flat-square)

[**Download and install**](#install) · [Features](#features) · [Quick start](#quick-start) · [Privacy](#privacy) · [FAQ](#faq) · [Contribute](#build-and-test) · [Credits](#credits)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/usage.png">
  <img src="docs/images/hero.webp" width="100%" alt="MacDeck V1.2.0 expands from a capsule. Hovering reveals each icon’s name and shortcut. The pointer selects Usage, Sessions, System Monitor, Settings, Music, Transfers, Planner, Weather, Notifications, and Batteries, then moves away to collapse the panel.">
</picture>

<sub>Animation V1.2.0 · Music V1.4.1 · Transfers V1.4.0 · Other screenshots V1.3 · Hover for names and shortcuts, click to switch between ten pages · Sample data for previews · <a href="docs/images/usage.png">View still image</a></sub>

</div>

> **V1.4.1** · Follow lyrics alongside the cover, scrub through a track, or switch to NetEase Cloud Music. [Changelog](CHANGELOG.md) · [Test report](docs/V1.4.1-Acceptance.md) · [Guide in Chinese](docs/Guide.md)

## Why MacDeck

- **While coding**, check on a running task without taking keyboard focus away from your editor.
- **Between windows**, drop files on the panel and drag them out when you reach the destination. Clearing the shelf leaves the originals in place.
- **Before a meeting**, check your calendar and the weather, pause your music and start a five-minute timer from the same panel.

## Features

### Compact styles and displays

<p align="center">
  <img src="docs/images/compact.png" width="156" alt="Capsule with quota rings and an alert">
  &nbsp;&nbsp;
  <img src="docs/images/notch.png" width="352" alt="Quota rings and an alert on either side of a MacBook camera cutout">
</p>

Choose **MacDeck → 收起样式** in the menu bar. Automatic mode adapts to the camera cutout. You can also choose a capsule or a thin line. Keep the panel on your main display, have it follow the pointer or show it on all displays.

Use **胶囊右侧内容** to show your schedule, the weather, a file count or an unread count. Waiting sessions and due reminders take priority. Hover on the left for usage or on the right to open the page for the current summary. Turn off **跟随胶囊内容打开** to keep your previous page. When the capsule is hidden, use the toggle shortcut (⌃⌥D by default) to open the panel temporarily.

### AI usage and sessions

Press <kbd>⌘</kbd> <kbd>4</kbd> and choose 数据源 → 添加智能体 (Data Sources → Add Agent). One agent fills the panel. Two appear side by side, with pagination for additional agents. Alongside Codex and Claude Code, you can [enter a remaining percentage manually or link a local JSON file](docs/Integrations.md).

| Session status | Notifications and timers |
| :---: | :---: |
| ![Codex and Claude Code sessions filtered by state](docs/images/sessions.png) | ![Session updates, unread items and a countdown](docs/images/today-notifications.png) |

- **Usage** shows remaining quota and reset times. Select a day in the Codex chart for its token count. The Claude Code card reports the current context separately.
- **Sessions** lists tasks by status. Filter for tasks waiting on you, then choose “打开来源” to return to the original app or terminal for approvals and replies. [Connect Codex and Claude Code](docs/Integrations.md)
- **Notifications** opens with ⌘9. Press ⌘F to search by title or detail. Combine keywords, source and unread status to apply actions across matching pages. Set a 1, 5 or 15 minute timer, or snooze one event reminder for 5, 10, 15 or 30 minutes.

| Filter notifications | Snooze a reminder |
| :---: | :---: |
| ![Unread session updates matching Codex](docs/images/notifications-filtered.png) | ![Available snooze options for one event](docs/images/notifications-snooze.png) |

### Music and transfers

| Playback and synced lyrics | Clipboard and file shelf |
| :---: | :---: |
| ![Simulated NetEase player with cover art, estimated progress and lyric highlighting](docs/images/music.png) | ![Demo clipboard entries, search and favorites](docs/images/transfer.png) |

<sub>Music preview with sample data. NetEase mini player recognition is optional. The progress bar is read-only. A `[length:mm:ss]` tag in your LRC file lets MacDeck estimate the current line from a detected progress ratio. ♥ saves a local favorite.</sub>

- **Music** · Play local files or connect NetEase Cloud Music, Apple Music or Spotify. Import your own LRC or TXT file. Timed lyrics follow playback when timing is available. Pin a player, choose colors and bar length, and set separate backdrops for each panel size. External audio analysis requires macOS 14.2 or later and separate consent. [Player support](docs/Music.md)
- **Transfers** lets you search both tabs at once. Filter text, links, code, colors and images, or find files by extension. Select all and removal apply only to matching items. [Transfers and retention](docs/Transfer.md)

### System monitor and batteries

| Last 60 samples | Mac and Bluetooth devices |
| :---: | :---: |
| ![CPU, memory and network trends](docs/images/system.png) | ![Battery levels for a Mac, earbuds, keyboard and mouse](docs/images/system-devices.png) |

Check CPU, memory and network activity, then open Details for GPU usage, thermal state and disk space. On the Batteries page, click “读取设备” to query connected accessories. Individual earbud and charging case levels depend on what the device reports. [Device support](docs/Power.md)

### Planner and weather

| Monthly calendar and schedule | Current conditions and five-day forecast |
| :---: | :---: |
| ![A day selected in the monthly calendar with its schedule](docs/images/today.png) | ![Temperature, wind, rain probability and daily highs and lows](docs/images/today-weather.png) |

Select a date in Planner to schedule events, [track tasks](docs/images/planner-todos.png), or [write a daily note](docs/images/planner-note.png). The layout draws on [BrimDeck’s planner](https://github.com/MoFeng2223/BrimDeck/blob/main/docs/zh-CN/planner.md). Connecting the system calendar is optional. Search for a city to check conditions and a five-day forecast starting today in that city. Device location is never required. [Planner, weather, and notifications](docs/Today.md)

## Install

**Apple Silicon Mac · macOS 14 or later**　[Download MacDeck-1.4.1-arm64.pkg](https://github.com/thorough0228/BrimDeck_Mac/releases/download/V1.4.1/MacDeck-1.4.1-arm64.pkg) · [Release notes](https://github.com/thorough0228/BrimDeck_Mac/releases/tag/V1.4.1)

> [!IMPORTANT]
> The V1.4.1 installer is unsigned and has not been notarized. The app has an ad hoc signature. If macOS blocks installation, keep its protections enabled and [build from trusted source](#build-and-test) or wait for a signed and notarized release.

1. Quit any older copy of MacDeck. If you moved the app after connecting AI tools, [remove hooks pointing to the old path](docs/Integrations.md).
2. Double-click the downloaded `.pkg` and follow the installer.
3. Open **MacDeck** in Applications. Look for the compact panel at the top of the screen.

<details>
<summary>Verify the V1.4.1 installer with SHA-256</summary>

Run this command in the download directory and compare the output with the digest below.

```sh
shasum -a 256 MacDeck-1.4.1-arm64.pkg
```

```text
d0f365daab1964ae12a1f97fc578d14644f1b340fac18cd26dc92ba736c3c539
```

</details>

## Quick start

1. Pin the panel with <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd>. Press <kbd>⌘</kbd> <kbd>4</kbd> for Settings (设置).
2. Connect your tools under Data Sources (数据源). Check their status under Features (功能).
3. Press <kbd>⌘</kbd> <kbd>5</kbd> to open Music. For NetEase Cloud Music, select a song in its Mac client and connect from MacDeck. Playback controls use Accessibility permission. On macOS 15.2 or later, you can also select the mini player in the system window picker for on-device recognition. This is optional and stops when the last Music panel closes.

<p align="center"><img src="docs/images/music-sources.png" width="580" alt="Music sources including NetEase Cloud Music"></p>

**V1.4.1 shortcuts**

Open **MacDeck → 全局快捷键** in the menu bar to change or disable the panel shortcut. Direct shortcuts to the clipboard and file shelf are off by default.

| ⌘1 | ⌘2 | ⌘3 | ⌘4 | ⌘5 | ⌘6 | ⌘7 | ⌘8 | ⌘9 | ⌘0 |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| Usage | Sessions | Monitor | Settings | Music | Transfers | Planner | Weather | Notifications | Batteries |
| 用量 | 会话 | 系统监控 | 设置 | 音乐 | 中转 | 计划 | 天气 | 通知 | 设备电量 |

Scroll over the icons or pin the panel and press ⌃Tab or ⌃⇧Tab to step through pages in toolbar order. Number shortcuts work while the panel has keyboard focus. You can also navigate from **MacDeck → 打开页面** in the menu bar. [Full guide in Chinese](docs/Guide.md)

## Privacy

- AI connections and automatic clipboard history are off by default. The session panel receives status updates without conversation text.
- MacDeck remembers your excluded apps and retention period. Automatic recording is off on every launch. Clipboard history and file references stay in memory and clear on quit. Favorites expire too. Pause recording before copying sensitive information.
- Local events, tasks, and notes stay on this Mac. Connecting the system calendar requires full calendar access. MacDeck only reads them. Audio level analysis for external players is opt-in and saves no audio.
- Weather requests send a search term or the selected city’s coordinates and time zone to [Open-Meteo](https://open-meteo.com/). Place names come from [GeoNames](https://www.geonames.org/). The current integration is for [non-commercial use](https://open-meteo.com/en/terms).

[Permissions, retention and how to disconnect](docs/Privacy.md)

## FAQ

**Does it work on displays without a notch?**<br>
Yes. Automatic mode uses a capsule on standard displays. Choose the thin line for a smaller footprint.

**Why do I see Codex quota but no sessions?**<br>
The two sources work independently. Follow the [integration guide](docs/Integrations.md) to enable session events, install and review the hooks, then start a new request.

**Does MacDeck collect notifications from other apps?**<br>
It only shows MacDeck session updates, event reminders, and timers.

**How do I uninstall MacDeck?**<br>
Disable launch at login and remove any AI hooks you installed. Quit MacDeck and move the app from Applications to the Trash. [Upgrade and removal guide](docs/Installer.md)

## Build and test

Use the Swift 6 toolchain and Apple Command Line Tools. From the repository root, run the following commands.

```sh
./scripts/build-app.sh
./scripts/verify-release.sh --local dist/MacDeck.app
```

The built app is at `dist/MacDeck.app`. [Issue reports](https://github.com/thorough0228/BrimDeck_Mac/issues) and pull requests are welcome. Include your macOS version, chip and steps to reproduce. Redact account details, conversations and calendar entries.

[Tests](docs/Guide.md#开发与验收) · [Acceptance report](docs/V1.4.1-Acceptance.md) · [Changelog](CHANGELOG.md) · [Roadmap](docs/Roadmap.md) · [Contributing](AGENTS.md)

## Credits

Thanks to [MoFeng2223](https://github.com/MoFeng2223) for [BrimDeck](https://github.com/MoFeng2223/BrimDeck). Its hover panel inspired the way MacDeck brings AI status and everyday controls to the top of the screen. Its [README](https://github.com/MoFeng2223/BrimDeck/blob/main/README.md) also inspired this guide’s layout. MacDeck is an independent macOS project. All app icons and screenshots shown here come from MacDeck.
