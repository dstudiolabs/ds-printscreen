# DStudioKit

The shared base of DStudio’s Mac apps, compiled together with each app’s own sources by a single `swiftc` call
(see `bin/build.sh`) — no Xcode project, no SwiftPM.

- `Kit.swift` — app configuration (`KitConfig`), windows, clean test profiles, uninstall
- `Theme.swift` — lime-on-graphite design tokens, light and dark theme, buttons, cards, settings rows
- `Logo.swift` — the DStudio mark (static and animated), app and menu bar icons, .dmg background
- `Settings.swift`, `Onboarding.swift` — settings window and first-run setup
- `Permissions.swift` — microphone, accessibility, screen recording; live status checks
- `Components.swift` — optional downloads with progress, SHA-256 check, cancel and removal
- `Updater.swift` — update check via `latest.json`
- `HotKey.swift`, `MenuBar.swift`, `Hooks.swift`, `Lang.swift` — global shortcuts, menu bar panel, test hooks, languages

Interface strings live only in `i18n/<code>.json` (17 languages); `tools/strings.py` stops the build if a key is
missing in any language or a UI string is hard-coded.

MIT © 2026 DStudio
