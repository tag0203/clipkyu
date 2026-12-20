#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

target=/Applications/Clipkyu.app
if [[ -L "$target" || -e "$target" ]]; then
    if [[ -L "$target" || "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" != app.clipkyu.Clipkyu ]]; then
        echo "Refusing to replace an unexpected $target" >&2
        exit 1
    fi
fi

# Keep the signed build out of dist and on the same volume as the destination.
stage="$(mktemp -d /Applications/.clipkyu.XXXXXXXX)"
trap 'rm -rf "$stage"' EXIT
app="$stage/Clipkyu.app"
./Scripts/package-app.sh "$stage" "${CLIPKYU_SIGN_IDENTITY:-Apple Development}"
codesign --verify --strict -R='anchor apple generic and identifier "app.clipkyu.Clipkyu" and certificate leaf[field.1.2.840.113635.100.6.1.12] exists' "$app"
"$app/Contents/MacOS/Clipkyu" --check-history-key
swift Scripts/replace-app.swift "$app" "$target"
open "$target"
