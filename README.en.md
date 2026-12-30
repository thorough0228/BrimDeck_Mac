<div align="center">

<a href="README.md"><img src="https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-353941?style=for-the-badge" alt="简体中文"></a>
<a href="README.en.md"><img src="https://img.shields.io/badge/English-087F69?style=for-the-badge" alt="English"></a>

<img src="docs/images/icon.png" width="96" alt="MacDeck app icon">

# MacDeck · A Dynamic Island for macOS

Check how much Codex and Claude Code quota you have left and see which sessions need you.<br>
Hover at the top of the screen to peek. Move away to close, or press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd> to pin the panel.

**Inspired by [MoFeng2223 / BrimDeck](https://github.com/MoFeng2223/BrimDeck)** · Built independently for macOS with SwiftUI and AppKit

[![Download the installer](https://img.shields.io/badge/PKG-Apple%20Silicon-67E3C2?style=flat-square)](https://github.com/thorough0228/BrimDeck_Mac/releases/download/V1.0.0/MacDeck-1.0.0-arm64.pkg)
[![Release V1.0.0](https://img.shields.io/badge/Release-V1.0.0-9CB9FF?style=flat-square)](https://github.com/thorough0228/BrimDeck_Mac/releases/tag/V1.0.0)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-BCABFF?style=flat-square)
![Simplified Chinese interface](https://img.shields.io/badge/UI-Simplified%20Chinese-FFA678?style=flat-square)

[**Download and install**](#install) · [Features](#features) · [Quick start](#quick-start) · [Privacy](#privacy) · [FAQ](#faq) · [Contribute](#build-and-test) · [Credits](#credits)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/usage.png">
  <img src="docs/images/hero.webp" width="100%" alt="MacDeck expands on hover, cycles through AI usage, sessions, system activity, batteries, settings, music, transfers, calendar, weather and notifications, then collapses">
</picture>

<sub>MacDeck V1.0.0 · Built-in demo data · Simplified Chinese interface · <a href="docs/images/usage.png">View still image</a></sub>

</div>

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

### AI usage and sessions

| Session status | Notifications and timers |
| :---: | :---: |
| ![Codex and Claude Code sessions filtered by state](docs/images/sessions.png) | ![Session updates, unread items and a countdown](docs/images/today-notifications.png) |

- **Usage** shows remaining quota and reset times. Select a day in the Codex chart for its token count. The Claude Code card reports the current context separately.
- **Sessions** lists tasks by status. Filter for tasks waiting on you, then choose “打开来源” to return to the original app or terminal for approvals and replies. [Connect Codex and Claude Code](docs/Integrations.md)
- **Notifications** under Today lists session updates. Set a timer for 1, 5 or 15 minutes and optionally enable macOS banners.

### Music and transfers

| Playback and synced lyrics | Clipboard and file shelf |
| :---: | :---: |
| ![Playback position, audio levels and a highlighted lyric line](docs/images/music.png) | ![Demo clipboard entries, search and favorites](docs/images/transfer.png) |

- **Music** plays local files and controls Apple’s Music app or Spotify for Mac. Import timed `.lrc` or plain `.txt` lyrics. Audio levels for external players require macOS 14.2 or later and separate permission. [Music guide](docs/Music.md)
- **Transfers** keeps copied text and images available for search and starring. Drop files or folders onto the panel, select several and drag them out together using the handle on the right. [Transfers and retention](docs/Transfer.md)

### System monitor and batteries

| Last 60 samples | Mac and Bluetooth devices |
| :---: | :---: |
| ![CPU, memory and network trends](docs/images/system.png) | ![Battery levels for a Mac, earbuds, keyboard and mouse](docs/images/system-devices.png) |

Check CPU, memory and network activity, then open Details for GPU usage, thermal state and disk space. On the Devices tab, click “读取设备” to query connected accessories. Individual earbud and charging case levels depend on what the device reports. [Device support](docs/Power.md)

### Calendar and weather

| Monthly calendar and schedule | Current conditions and five-day forecast |
| :---: | :---: |
| ![A day selected in the monthly calendar with three events](docs/images/today.png) | ![Temperature, wind, rain probability and daily highs and lows](docs/images/today-weather.png) |

Browse dates offline or connect your calendar to see events for the selected month. Search for a city to check conditions and a five-day forecast starting today in that city. Device location is never required. [Today guide](docs/Today.md)

## Install

**Apple Silicon Mac · macOS 14 or later**　[Download MacDeck-1.0.0-arm64.pkg](https://github.com/thorough0228/BrimDeck_Mac/releases/download/V1.0.0/MacDeck-1.0.0-arm64.pkg) · [Release notes](https://github.com/thorough0228/BrimDeck_Mac/releases/tag/V1.0.0)

> [!IMPORTANT]
> The V1.0.0 installer is unsigned and has not been notarized. The app has an ad hoc signature. If macOS blocks installation, keep its protections enabled and [build from trusted source](#build-and-test) or wait for a signed and notarized release.

1. Quit any older copy of MacDeck. If you moved the app after connecting AI tools, [remove hooks pointing to the old path](docs/Integrations.md).
2. Double-click the downloaded `.pkg` and follow the installer.
3. Open **MacDeck** in Applications. Look for the compact panel at the top of the screen.

<details>
<summary>Verify the V1.0.0 installer with SHA-256</summary>

Run this command in the download directory and compare the output with the digest below.

```sh
shasum -a 256 MacDeck-1.0.0-arm64.pkg
```

```text
d9bdb74601de8165ccd4d73e802d4b156c48f2ddf4704d72ad404a78844e0cba
```

</details>

## Quick start

1. Pin the panel with <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd>. Press <kbd>⌘</kbd> <kbd>4</kbd> for Settings (设置).
2. Switch on **Demo mode (演示模式)** in the top right to explore without signing in or granting permissions. Music playback is simulated and silent.
3. Leave demo mode to connect your tools under Data Sources (数据源). Check their status under Features (功能). Press <kbd>Esc</kbd> to collapse the panel.

<p align="center"><img src="docs/images/settings-features.png" width="580" alt="Settings with the demo switch in the top right and eight feature controls"></p>

| ⌘1 | ⌘2 | ⌘3 | ⌘4 | ⌘5 | ⌘6 | ⌘7 |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| Usage | Sessions | System | Settings | Music | Transfers | Today |
| 用量 | 会话 | 系统 | 设置 | 音乐 | 中转 | 今日 |

The page shortcuts work while the panel has keyboard focus. You can also navigate from **MacDeck → 打开页面** in the menu bar. [Full guide in Chinese](docs/Guide.md)

## Privacy

- AI connections and automatic clipboard history are off by default. The session panel receives status updates without conversation text.
- Clipboard history and file references stay in memory and clear on quit. Favorites expire too. Pause recording before copying sensitive information.
- macOS requests full calendar access to read events. MacDeck only reads them. Audio level analysis for external players is opt-in and saves no audio.
- Weather requests send a search term or the selected city’s coordinates and time zone to [Open-Meteo](https://open-meteo.com/). Place names come from [GeoNames](https://www.geonames.org/). The current integration is for [non-commercial use](https://open-meteo.com/en/terms).

[Permissions, retention and how to disconnect](docs/Privacy.md)

## FAQ

**Does it work on displays without a notch?**<br>
Yes. Automatic mode uses a capsule on standard displays. Choose the thin line for a smaller footprint.

**Why do I see Codex quota but no sessions?**<br>
The two sources work independently. Follow the [integration guide](docs/Integrations.md) to enable session events, install and review the hooks, then start a new request.

**Does Today collect notifications from other apps?**<br>
It only shows MacDeck session updates and timers.

**How do I uninstall MacDeck?**<br>
Disable launch at login and remove any AI hooks you installed. Quit MacDeck and move the app from Applications to the Trash. [Upgrade and removal guide](docs/Installer.md)

## Build and test

Use the Swift 6 toolchain and Apple Command Line Tools. From the repository root, run the following commands.

```sh
./scripts/build-app.sh
./scripts/verify-release.sh --local dist/MacDeck.app
```

The built app is at `dist/MacDeck.app`. [Issue reports](https://github.com/thorough0228/BrimDeck_Mac/issues) and pull requests are welcome. Include your macOS version, chip and steps to reproduce. Redact account details, conversations and calendar entries.

[Tests](docs/Guide.md#开发与验收) · [Acceptance report](docs/V1.0-Acceptance.md) · [Changelog](CHANGELOG.md) · [Roadmap](docs/Roadmap.md) · [Contributing](AGENTS.md)

## Credits

Thanks to [MoFeng2223](https://github.com/MoFeng2223) for [BrimDeck](https://github.com/MoFeng2223/BrimDeck). Its hover panel inspired the way MacDeck brings AI status and everyday controls to the top of the screen. Its [README](https://github.com/MoFeng2223/BrimDeck/blob/main/README.md) also inspired this guide’s layout. MacDeck is an independent macOS project. All app icons and screenshots shown here come from MacDeck.
