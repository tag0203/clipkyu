#!/usr/bin/env bash
# Reproducible macOS package without development credentials.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
out="${1:?Usage: Scripts/package-public.sh NEW_ABSOLUTE_OUTPUT_DIRECTORY}"
[[ "$out" == /* && ! -e "$out" && ! -L "$out" ]] || exit 2
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
env -u CLIPKYU_PROFILE "$root/Scripts/package-app.sh" "$stage" -
app="$stage/Clipkyu.app"
binary="$app/Contents/MacOS/Clipkyu"
arch="$(uname -m)"
case "$arch" in arm64) other=x86_64;; x86_64) other=arm64;; *) exit 2;; esac
triple="$other-apple-macosx13.0"
swift build -c release --product Clipkyu --triple "$triple"
other_bin="$(swift build -c release --product Clipkyu --triple "$triple" --show-bin-path)/Clipkyu"
lipo -create "$binary" "$other_bin" -output "$stage/Clipkyu-universal"
mv "$stage/Clipkyu-universal" "$binary"
chmod 755 "$binary"
plutil -replace CFBundleIdentifier -string app.clipkyu.Clipkyu.public "$app/Contents/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
codesign --force --options runtime --sign - "$app"
codesign --verify --deep --strict "$app"
[[ "$(lipo -archs "$binary" | tr " " "\n" | LC_ALL=C sort | paste -sd " " -)" == "arm64 x86_64" ]]
plutil -lint "$app/Contents/Info.plist"
test ! -e "$app/Contents/embedded.provisionprofile"
mkdir "$out"
zip="Clipkyu-$version-macOS-universal.zip"
ditto -c -k --norsrc --keepParent "$app" "$out/$zip"
(cd "$out" && shasum -a 256 "$zip" > SHA256SUMS.txt)
