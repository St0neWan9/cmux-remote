# TermRemote Android 0.1.38

Direct in-terminal typing for the conversation terminal mirror — type directly into the terminal's own input box without a separate native text field.

## Direct Terminal Input

- Removed the separate native buffered input box and duplicate send button in IME mode; the Android system keyboard (Chinese Pinyin, voice dictation, English, Backspace, Return, and hardware keyboards) now connects directly to the terminal via a custom `BaseInputConnection`.
- Renders inline IME composing pre-edit text directly at the terminal cursor (including Ink/React inverse-video cursors used by Claude Code and Antigravity), and automatically scrolls back to the bottom prompt when opening the keyboard or typing.
- Keeps a compact single-row quick-key strip (`Esc`, `Tab`, `Ctrl`, `Alt`, `Ctrl+C`, arrows) directly above the system keyboard, freeing more vertical space for the terminal viewport.
- Fixed per-keystroke queue stalls in `TerminalMirrorController` by coalescing rapid plain-text input bursts before refreshing, cutting typing echo latency significantly.

## Install

Download `TermRemote-Android-0.1.38.apk`, open it on Android 10 or later. Same signing key as `0.1.37`; installs as an update.

TermRemote is not an official cmux product.
