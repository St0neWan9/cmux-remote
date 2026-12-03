# TermRemote Android 0.1.39

Low-latency direct terminal typing protocol (`?view=vt&since=<rev>`) and full IME extract-UI suppression.

## Performance & Direct Input

- Switched the live terminal mirror to the Bridge's fast `?view=vt&since=<rev>` endpoint: skips redundant plain-text payloads, returns ~180-byte unchanged responses when idle, and cuts post-input echo wait to `20ms` / `100ms` (pairs with macOS Bridge `v0.1.21` which eliminates ~35 redundant per-keystroke provider/RPC scans).
- Added `IME_FLAG_NO_EXTRACT_UI` alongside `IME_FLAG_NO_FULLSCREEN` on `TerminalDirectInputView` so Android never overlays an extracted native text box in landscape or third-party IMEs.

## Install

Download `TermRemote-Android-0.1.39.apk`, open it on Android 10 or later. Same signing key as `0.1.38`; installs as an update.

TermRemote is not an official cmux product.
