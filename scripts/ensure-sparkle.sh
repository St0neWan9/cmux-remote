#!/usr/bin/env bash
# Fetches and SHA-256-verifies Sparkle.xcframework into .build/sparkle/ for macOS builds.
set -euo pipefail
cd "$(dirname "$0")/.."

version="2.10.1"
expected_sha="4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"
dest="$PWD/.build/sparkle"
marker="$dest/.version"

if [[ -d "$dest/Sparkle.xcframework" && -f "$marker" && "$(cat "$marker")" == "$version:$expected_sha" ]]; then
  exit 0
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/sparkle-xcf.XXXXXX")"
trap 'rm -rf "$work"' EXIT

url="https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-for-Swift-Package-Manager.zip"
curl -fsSL -o "$work/Sparkle.zip" "$url"
actual_sha="$(shasum -a 256 "$work/Sparkle.zip" | awk '{print $1}')"
if [[ "$actual_sha" != "$expected_sha" ]]; then
  echo "Sparkle archive SHA-256 mismatch: expected $expected_sha, got $actual_sha" >&2
  exit 1
fi

rm -rf "$dest"
mkdir -p "$dest"
ditto -x -k "$work/Sparkle.zip" "$dest"
test -d "$dest/Sparkle.xcframework" || { echo "Sparkle.xcframework missing from archive" >&2; exit 1; }
printf '%s\n' "$version:$expected_sha" > "$marker"
echo "Prepared Sparkle.xcframework $version in $dest"
