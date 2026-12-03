# TermRemote Android 0.1.40

Mosh-style 0ms local echo prediction for the live terminal mirror so typing into remote TUIs (Claude Code, Antigravity, shells) feels instantaneous even over high-latency Cloud Relay connections.

## Local Echo Prediction

- Added `TerminalLocalEchoState`: printable ASCII, Chinese/CJK text, spaces, punctuation, and Backspaces now render immediately at the terminal cursor on the next frame (0ms local latency) while being batched and transmitted in the background.
- Smoothly trims already-echoed prefixes as mid-burst remote frames arrive (zero duplicate characters or flicker) and swaps cleanly to the authoritative remote frame once post-send confirmation arrives; automatically clears on Enter, Escape, Tab, arrows, Ctrl/Alt combos, and non-echoing prompts.
- Enabled multi-character coalescing for consecutive Chinese/CJK IME commits to cut Relay round-trips in half.

## Install

Download `TermRemote-Android-0.1.40.apk`, open it on Android 10 or later. Same signing key as `0.1.39`; installs as an update.

TermRemote is not an official cmux product.
