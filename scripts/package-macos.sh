#!/usr/bin/env bash
# Build, Developer ID sign, notarize and package the Mac menu bar app for download.
# Signing material comes from scripts/with-macos-signing.py; nothing secret is printed.
set -euo pipefail
cd "$(dirname "$0")/.."
version="${CMUX_REMOTE_MAC_VERSION:-0.1.0}"
build="${CMUX_REMOTE_MAC_BUILD_NUMBER:-1}"
notarize=0
for arg in "$@"; do
  case "$arg" in
    --version=*) version="${arg#*=}" ;;
    --build-number=*) build="${arg#*=}" ;;
    --notarize) notarize=1 ;;
    -h|--help) echo 'Usage: scripts/package-macos.sh [--version=0.1.0] [--build-number=1] [--notarize]'; exit 0 ;;
    *) echo 'Unknown packaging option' >&2; exit 1 ;;
  esac
done
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Invalid version' >&2; exit 1; }
[[ "$build" =~ ^[1-9][0-9]{0,8}$ ]] || { echo 'Invalid build number' >&2; exit 1; }
identity="${CMUX_REMOTE_MAC_SIGNING_IDENTITY:?Run through scripts/with-macos-signing.py}"
notary=()
if [[ "$notarize" == 1 ]]; then
  notary=(--key "${CMUX_REMOTE_NOTARY_KEY_PATH:?}" --key-id "${CMUX_REMOTE_NOTARY_KEY_ID:?}" --issuer "${CMUX_REMOTE_NOTARY_ISSUER:?}")
  # Fail before a long build when the notary credentials are wrong or lack access.
  xcrun notarytool history "${notary[@]}" --output-format json >/dev/null || { echo 'Notary credentials rejected' >&2; exit 1; }
fi

out="$PWD/.build/macos-release"
dist="$out/dist"
rm -rf "$out"
mkdir -p "$dist"
echo "Packaging term remote $version ($build)"

scripts/ensure-sparkle.sh
python3 scripts/generate-macos-project.py >/dev/null
swift build -c release --arch arm64 --arch x86_64 --product term-remote
helper_source="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/term-remote"
xcodebuild -project mac/TermRemoteMac.xcodeproj -scheme TermRemoteMac -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$out/DerivedData" \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO \
  "MARKETING_VERSION=$version" "CURRENT_PROJECT_VERSION=$build" build

app="$out/TermRemote.app"
ditto "$out/DerivedData/Build/Products/Release/TermRemote.app" "$app"
mkdir -p "$app/Contents/Helpers"
cp "$helper_source" "$app/Contents/Helpers/term-remote"
main_binary="$app/Contents/MacOS/TermRemote"
helper="$app/Contents/Helpers/term-remote"

for binary in "$main_binary" "$helper"; do
  archs="$(lipo -archs "$binary")"
  [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || { echo "$(basename "$binary") is not universal: $archs" >&2; exit 1; }
  minos="$(vtool -show-build "$binary" | awk '/minos/ {print $2; exit}')"
  [[ "$(printf '%s\n14.0\n' "$minos" | sort -V | tail -1)" == "14.0" ]] || { echo "$(basename "$binary") requires macOS $minos" >&2; exit 1; }
done

sign() { codesign --force --options runtime --timestamp --sign "$identity" "$@"; }
# Inside-out: Sparkle nested XPC/Updater binaries and dylibs first, frameworks next, outer bundle last.
sparkle_v="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
if [[ -d "$sparkle_v" ]]; then
  for xpc in "$sparkle_v"/XPCServices/*.xpc; do
    [[ -d "$xpc" ]] && sign "$xpc"
  done
  [[ -f "$sparkle_v/Autoupdate" ]] && sign "$sparkle_v/Autoupdate"
  [[ -d "$sparkle_v/Updater.app" ]] && sign "$sparkle_v/Updater.app"
fi
while IFS= read -r -d '' nested; do sign "$nested"; done < <(find "$app/Contents" \( -name '*.dylib' -o -name '*.framework' \) -print0)
sign "$helper"
sign "$app"

codesign --verify --deep --strict --verbose=2 "$app"
for binary in "$main_binary" "$helper"; do
  details="$(codesign -dvv "$binary" 2>&1)"
  grep -q '^Authority=Developer ID Application:' <<<"$details" || { echo "$(basename "$binary") lacks a Developer ID signature" >&2; exit 1; }
  grep -q '^Timestamp=' <<<"$details" || { echo "$(basename "$binary") lacks a secure timestamp" >&2; exit 1; }
  grep -Eq 'flags=0x[0-9a-f]*\(.*runtime' <<<"$details" || { echo "$(basename "$binary") lacks the hardened runtime" >&2; exit 1; }
  if codesign -d --entitlements - "$binary" 2>/dev/null | grep -q 'get-task-allow'; then
    echo "$(basename "$binary") carries get-task-allow" >&2; exit 1
  fi
done

# One field of a notary JSON answer, or empty when the answer is not JSON: a dropped connection or a
# timeout message used to fail the whole packaging run with a decoder traceback.
notary_field() {
  local name="$1" text="$2"
  python3 -c '
import json, sys
try:
    value = json.loads(sys.stdin.read())
except (ValueError, UnicodeDecodeError):
    value = {}
print((value or {}).get(sys.argv[1], "") if isinstance(value, dict) else "")
' "$name" <<<"$text" 2>/dev/null || true
}

# Submit, then poll: `--wait` gives up on Apple's queue after half an hour and answers with a timeout
# message instead of a status, which is a slow submission — not a failed one. The queue has been seen to
# take forty minutes, so the wait is longer and can be raised with CMUX_REMOTE_NOTARY_TIMEOUT_SECONDS.
submit() {
  local id status answer deadline=$((SECONDS + ${CMUX_REMOTE_NOTARY_TIMEOUT_SECONDS:-3600}))
  answer="$(xcrun notarytool submit "$1" "${notary[@]}" --output-format json 2>&1 || true)"
  id="$(notary_field id "$answer")"
  status="$(notary_field status "$answer")"
  if [[ -z "$id" ]]; then
    echo "Notarization submission failed: $(head -c 400 <<<"$answer" | tr '\n' ' ')" >&2
    exit 1
  fi
  while [[ "$status" != "Accepted" && "$status" != "Invalid" && "$status" != "Rejected" && "$SECONDS" -lt "$deadline" ]]; do
    sleep 15
    answer="$(xcrun notarytool info "$id" "${notary[@]}" --output-format json 2>&1 || true)"
    status="$(notary_field status "$answer")"
  done
  echo "Notarization $id: ${status:-still in progress}"
  if [[ "$status" != "Accepted" ]]; then
    # A log only exists once Apple finished judging the submission.
    [[ "$status" == "Invalid" || "$status" == "Rejected" ]] && xcrun notarytool log "$id" "${notary[@]}" || true
    exit 1
  fi
}

# Stapling and validating both reach Apple's ticket service, which can lag behind an Accepted
# notarization or drop the connection (stapler error 68), so retry the pair briefly.
staple() {
  local attempt
  for attempt in 1 2 3 4 5 6; do
    if xcrun stapler staple "$1" && xcrun stapler validate "$1"; then return 0; fi
    [[ "$attempt" == 6 ]] && return 1
    sleep $((attempt * 15))
  done
}

if [[ "$notarize" == 1 ]]; then
  ditto -c -k --keepParent "$app" "$out/notarize.zip"
  submit "$out/notarize.zip"
  rm "$out/notarize.zip"
  # Staple before archiving: a zip cannot carry a ticket, but the app inside it can.
  staple "$app"
  spctl --assess --type execute --verbose=2 "$app"
fi

ditto -c -k --keepParent "$app" "$dist/term-remote-$version.zip"

dmg_root="$out/dmg"
mkdir -p "$dmg_root"
ditto "$app" "$dmg_root/TermRemote.app"
ln -s /Applications "$dmg_root/Applications"
dmg="$dist/term-remote-$version.dmg"
# hdiutil occasionally reports a busy device on CI runners; retry a bounded number of times.
for attempt in 1 2 3; do
  if hdiutil create -volname "term remote $version" -srcfolder "$dmg_root" -fs HFS+ -format UDZO -ov "$dmg"; then break; fi
  [[ "$attempt" == 3 ]] && exit 1
  sleep 5
done
codesign --force --timestamp --sign "$identity" "$dmg"
if [[ "$notarize" == 1 ]]; then
  submit "$dmg"
  staple "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
fi

(cd "$dist" && shasum -a 256 "term-remote-$version.dmg" "term-remote-$version.zip" > SHA256SUMS.txt)
cat "$dist/SHA256SUMS.txt"
echo "Artifacts in $dist"
