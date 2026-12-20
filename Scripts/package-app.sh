#!/usr/bin/env bash
# Without arguments, build an ad-hoc signed bundle for local tests and CI.
# No entitlements file: the app is unsandboxed and has no network client or server entitlement.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

swift build -c release --product Clipkyu
bin_dir="$(swift build -c release --product Clipkyu --show-bin-path)"
app="${1:-$root/dist}/Clipkyu.app"

if [[ $# == 0 ]]; then
    rm -rf "$root/dist/Clipkyu.app"
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$root/App/Clipkyu.icns" "$app/Contents/Resources/Clipkyu.icns"
cp "$bin_dir/Clipkyu" "$app/Contents/MacOS/Clipkyu"
cp "$root/App/Info.plist" "$app/Contents/Info.plist"
chmod 755 "$app/Contents/MacOS/Clipkyu"
codesign --force --sign "${2:--}" "$app"

echo "Built $app"
