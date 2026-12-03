# TermRemote Android 0.1.37

In-conversation live terminal mirror with selectable dark/light themes, mobile-adaptive TUI reflow for Claude Code and Antigravity, an auto-hiding theme-matched header, and UU-Remote-style dual keyboards.

## Conversation Terminal Mirror

- Added a terminal mirror toggle directly to the left of the top-right conversation menu button for live sessions backed by a terminal.
- Renders live VT/ANSI/256-color/TrueColor/CJK terminal frames directly in Compose Canvas with ordered FIFO key delivery and instant theme switching.
- Added UU-Remote-style dual keyboards: switch between the native Android IME (with quick `Esc`/`Tab`/`Ctrl`/`Alt`/`Ctrl+C`/arrow strip) and a full PC virtual keyboard (`Esc`, `Tab`, `Home`/`End`/`PgUp`/`PgDn`/`Ins`/`Del`, `Fn -> F1–F12`, full QWERTY + shifted legends, three-state sticky `Shift`/`Ctrl`/`Alt`/`⌘`, and arrows).

## Mobile TUI Reflow & Themes

- Defaulted mobile terminal reading size to crisp `14 pt` (adjustable `12 / 14 / 16 / 18 pt`) with mobile viewport reflow that resizes Claude Code rounded boxes (`╭───╮` / `╰───╯`) and Antigravity dividers cleanly, keeps split bottom status bars on one compact line, and offers one-tap switching back to the raw desktop grid.
- Added a swatch-preview style bottom sheet with 8 curated themes (4 dark: Ghostty Dark, Tokyo Night, Catppuccin Mocha, Dracula; 4 light: Paper Light, Catppuccin Latte, GitHub Light, Solarized Light), WCAG foreground contrast adaptation, and automatic light-theme highlight background adaptation for Antigravity inline code and diff tints.
- Matched the header, status bar icons, dock, and virtual keyboards to the active terminal theme, with a 3.5s auto-hiding header, stable scroll-up reading without snapping back to bottom, and compact landscape PC keyboard sizing.

## Install

Download `TermRemote-Android-0.1.37.apk`, open it on Android 10 or later. Same signing key as `0.1.36`; installs as an update.

TermRemote is not an official cmux product.
