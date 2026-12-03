#!/usr/bin/env bash
# Generate Sparkle 2 appcast.xml and signed binary .delta patches against up to 3 recent GitHub Releases.
set -euo pipefail
cd "$(dirname "$0")/.."

version="${CMUX_REMOTE_MAC_VERSION:?Set CMUX_REMOTE_MAC_VERSION}"
repo="${GITHUB_REPOSITORY:-St0neWan9/cmux-remote}"
dist="${CMUX_REMOTE_MAC_DIST:-$PWD/.build/macos-release/dist}"
sparkle_version="2.10.1"

zip_asset="$dist/term-remote-$version.zip"
test -f "$zip_asset" || { echo "Missing release zip: $zip_asset" >&2; exit 1; }
[[ -n "${CMUX_REMOTE_SPARKLE_PRIVATE_KEY:-}" ]] || { echo "Missing CMUX_REMOTE_SPARKLE_PRIVATE_KEY" >&2; exit 1; }

work="$(mktemp -d "${TMPDIR:-/tmp}/sparkle-appcast.XXXXXX")"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/archives"
cp "$zip_asset" "$work/archives/"
if [[ -n "${CMUX_REMOTE_RELEASE_NOTES:-}" && -s "$CMUX_REMOTE_RELEASE_NOTES" ]]; then
  cp "$CMUX_REMOTE_RELEASE_NOTES" "$work/archives/term-remote-$version.md"
fi

# Fetch up to 3 previous stable release zips so generate_appcast builds real binary .delta patches.
if command -v gh >/dev/null 2>&1; then
  fetched=0
  while IFS= read -r tag; do
    [[ -z "$tag" || "$tag" == "v$version" ]] && continue
    if gh release download "$tag" --repo "$repo" --pattern "term-remote-*.zip" --dir "$work/archives" >/dev/null 2>&1; then
      fetched=$((fetched + 1))
      [[ "$fetched" -ge 3 ]] && break
    fi
  done < <(gh release list --repo "$repo" --exclude-drafts --exclude-pre-releases --limit 8 --json tagName --jq '.[].tagName' 2>/dev/null || true)
  echo "Fetched $fetched previous release archive(s) for Sparkle delta generation."
fi

curl -fsSL -o "$work/Sparkle.tar.xz" "https://github.com/sparkle-project/Sparkle/releases/download/$sparkle_version/Sparkle-$sparkle_version.tar.xz"
tar -xf "$work/Sparkle.tar.xz" -C "$work" ./bin/generate_appcast

key_file="$work/ed_key"
umask 077
printf '%s\n' "$CMUX_REMOTE_SPARKLE_PRIVATE_KEY" > "$key_file"

"$work/bin/generate_appcast" \
  --ed-key-file "$key_file" \
  --download-url-prefix "https://github.com/$repo/releases/download/v$version/" \
  --link "https://github.com/$repo/releases/tag/v$version" \
  --embed-release-notes \
  --maximum-deltas 3 \
  --maximum-versions 1 \
  -o "$dist/appcast.xml" \
  "$work/archives"

shopt -s nullglob
deltas=("$work/archives"/*.delta)
for delta in "${deltas[@]}"; do
  cp "$delta" "$dist/"
done

test -s "$dist/appcast.xml"
grep -q 'sparkle:edSignature=' "$dist/appcast.xml"
grep -q "term-remote-$version.zip" "$dist/appcast.xml"

(
  cd "$dist"
  files=(term-remote-"$version".dmg term-remote-"$version".zip appcast.xml)
  for d in *.delta; do files+=("$d"); done
  shasum -a 256 "${files[@]}" > SHA256SUMS.txt
)
echo "Generated appcast.xml and ${#deltas[@]} delta patch(es) in $dist"
