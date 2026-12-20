#!/usr/bin/env bash
# Without arguments, build an ad-hoc signed bundle for local tests and CI.
# Optional local provisioning enables the app-specific data protection keychain.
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
if [[ $# -gt 0 && -n "${CLIPKYU_PROFILE:-}" ]]; then
    # A development profile with the standard Team ID prefix and an explicit or wildcard App ID.
    cp "$CLIPKYU_PROFILE" "$app/Contents/embedded.provisionprofile"
    team="$(security cms -D -i "$CLIPKYU_PROFILE" | plutil -extract TeamIdentifier.0 raw -)"
    [[ "$team" =~ ^[A-Z0-9]{10}$ ]] || exit 1
    entitlements="$1/Clipkyu.entitlements"
    plutil -create xml1 "$entitlements"
    plutil -insert 'com\.apple\.application-identifier' -string "$team.app.clipkyu.Clipkyu" "$entitlements"
    plutil -insert 'com\.apple\.developer\.team-identifier' -string "$team" "$entitlements"
    codesign --force --options runtime --sign "$2" --entitlements "$entitlements" "$app"
else
    codesign --force --options runtime --sign "${2:--}" "$app"
fi

echo "Built $app"
