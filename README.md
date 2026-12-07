# DS PrintScreen

⇧⌘9 — select an area, add an arrow, box or text, and drag the thumbnail into Telegram. A native Mac app, free.

[![Latest release](https://img.shields.io/github/v/release/dstudiolabs/ds-printscreen?label=download&color=C6F43F&labelColor=0E0F12)](https://github.com/dstudiolabs/ds-printscreen/releases)
[![macOS 14.0+](https://img.shields.io/badge/macOS-14.0%2B-0E0F12)](#macos)
[![Windows 10/11](https://img.shields.io/badge/Windows-10%20%7C%2011-0E0F12)](#windows)
[![License: MIT](https://img.shields.io/badge/license-MIT-0E0F12)](LICENSE)

**Download for macOS:** [DS-PrintScreen.dmg](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen.dmg) · **for Windows:** [DS-PrintScreen-Setup.exe](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen-Setup.exe) · [all files](https://github.com/dstudiolabs/ds-printscreen/releases)

<p align="center"><img src="docs/demo.gif" width="720" alt="DS PrintScreen in action — animation from dstudio.com.ua/soft"></p>

<p align="center">
  <img src="docs/en-12-panel.png" width="46.9%" alt="DS PrintScreen — menu bar panel" title="DS PrintScreen — menu bar panel">
  <img src="docs/en-05-settings-general.png" width="49.1%" alt="DS PrintScreen — settings: general" title="DS PrintScreen — settings: general">
</p>
<p align="center">
  <img src="docs/en-01-onboarding-welcome.png" width="44.3%" alt="DS PrintScreen — first-run setup: welcome" title="DS PrintScreen — first-run setup: welcome">
  <img src="docs/en-02-onboarding-perms.png" width="44.3%" alt="DS PrintScreen — first-run setup: permissions" title="DS PrintScreen — first-run setup: permissions">
</p>

Press ⇧⌘9, select what you need and draw an arrow, box or caption right on the screenshot. Done — the image is already on your clipboard, and you can drag the thumbnail into Telegram, email or Finder.

## Features

- **⇧⌘9 from anywhere** — Its own hotkey that doesn’t clash with the standard macOS screenshots.
- **Just the tools you need** — Arrow, line, box, pen, highlighter and text. Not a hundred buttons nobody uses.
- **Drag the thumbnail** — Just like macOS: a thumbnail in the bottom-right corner — drag it into Telegram, the terminal, Finder. Click to open in Preview.
- **The screen freezes** — A pop-up menu or tooltip won’t vanish while you select: you capture exactly what you saw.
- **Multiple monitors** — Works on every display at full resolution — small text stays crisp.
- **Tidies up itself** — Screenshots live in a temporary folder and are deleted after a day. Your desktop stays clean.

17 interface languages (follows the system, switchable in Settings), light and dark theme, built-in update check.
Everything runs on your computer — no accounts, no servers of ours.

## Install

### macOS

**Download:** [DS-PrintScreen.dmg](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen.dmg) (or [DS-PrintScreen.zip](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen.zip)) from the [latest release](https://github.com/dstudiolabs/ds-printscreen/releases) or from
[dstudio.com.ua/soft/ds-printscreen](https://dstudio.com.ua/soft/ds-printscreen/). Open the .dmg and drag **DS PrintScreen** to Applications.
The app is signed with a Developer ID and notarized by Apple.

**Homebrew:**

```sh
brew tap dstudiolabs/tap
brew trust dstudiolabs/tap   # Homebrew 5 asks to trust third-party taps once
brew install --cask ds-printscreen
```

Requires macOS 14.0 or later, Apple Silicon or Intel.

### Windows

**Download:** [DS-PrintScreen-Setup.exe](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen-Setup.exe) — installs for the current user, no admin rights needed.
Also: [DS-PrintScreen-Portable.zip](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen-Portable.zip) (portable, settings next to the program) and
[DS-PrintScreen.msi](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen.msi) (per-user, for company deployment via GPO/Intune).

Requires Windows 10 or 11, 64-bit. The Windows build is not code-signed yet, so SmartScreen may say
“Windows protected your PC” — click **More info → Run anyway**. Checksums: `SHA256SUMS-windows.txt` in the
[latest release](https://github.com/dstudiolabs/ds-printscreen/releases). The app checks for updates itself.

## Build from source

This repository holds the macOS app. Needs Xcode Command Line Tools (`xcode-select --install`) and Python 3 —
no Xcode project, no SwiftPM.

```sh
git clone https://github.com/dstudiolabs/ds-printscreen.git
cd ds-printscreen
bin/build.sh screenshot               # → build/screenshot/DS PrintScreen.app
bin/build.sh screenshot --universal   # arm64 + x86_64
```

Without a signing certificate the app is signed ad-hoc (`SIGN_ID=-`); set `SIGN_ID="Developer ID Application: …"` to use yours.

Layout: `screenshot/` — the app (`app.conf`, `Sources/`, `i18n/`), `DStudioKit/` — the shared base of DStudio apps
(theme, onboarding, settings, permissions, components, updates), `tools/strings.py` — builds the localizations and stops
the build if a string is missing in any language.

## License

[MIT](LICENSE) © 2026 DStudio. Made in [DStudio](https://dstudio.com.ua) — more free apps: <https://dstudio.com.ua/soft>.

## Українською

**DS PrintScreen** — ⇧⌘9 — виділили область, домалювали стрілку, рамку чи текст і перетягнули мініатюру в Telegram. Рідна програма для Mac, безкоштовно.

- macOS 14.0+ (Apple Silicon і Intel): [DS-PrintScreen.dmg](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen.dmg) (або [.zip](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen.zip)).
- Через Homebrew: `brew tap dstudiolabs/tap && brew trust dstudiolabs/tap && brew install --cask ds-printscreen`
- Windows 10/11 (64-біт): [DS-PrintScreen-Setup.exe](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen-Setup.exe) — без прав адміністратора; також [портативний .zip](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen-Portable.zip) і [.msi](https://github.com/dstudiolabs/ds-printscreen/releases/latest/download/DS-PrintScreen.msi) для компаній. Підпису Windows поки немає — SmartScreen може попередити: «Докладніше» → «Виконати в будь-якому разі».
- Сторінка програми: <https://dstudio.com.ua/soft/ds-printscreen/>

Безкоштовно, відкритий код (MIT). Працює на вашому комп’ютері, без наших серверів.
