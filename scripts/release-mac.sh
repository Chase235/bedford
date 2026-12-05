#!/bin/bash
# Builds the Mac installer for Apple silicon: an arm64 release of Bedford.app, signed with the Developer ID
# Application identity under the hardened runtime, in a disk image with an Applications link, notarized by Apple and
# stapled, so a friend's Mac opens it without a warning. Writes dist/Bedford-<version>-arm64.dmg, and beside it
# dist/Bedford.dmg, the same file under the one name the site links to through GitHub's
# releases/latest/download/Bedford.dmg. Publish releases as full releases: that link skips prereleases.
#
# Once per Mac, before the first release:
#   1. A Developer ID Application certificate, from developer.apple.com/account/resources/certificates/add.
#   2. A team API key with Developer access, from appstoreconnect.apple.com/access/integrations/api, then
#      xcrun notarytool store-credentials bedford-notary --key ~/Downloads/AuthKey_*.p8
#
# BEDFORD_VERSION sets the version (default 0.2.2). --unsigned makes a local test image that is not for sharing.
set -euo pipefail
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$root"
version="${BEDFORD_VERSION:-0.2.2}"
unsigned=false
[ "${1:-}" = "--unsigned" ] && unsigned=true

identity="$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -1 | sed -E 's/.*"(.*)"/\1/' || true)"
if ! $unsigned; then
    [ -n "$identity" ] || { echo "No Developer ID Application identity in the keychain. See step 1 at the top of this script."; exit 1; }
    xcrun notarytool history --keychain-profile bedford-notary >/dev/null 2>&1 \
        || { echo "No notary credentials under the profile bedford-notary. See step 2 at the top of this script."; exit 1; }
fi

BEDFORD_SIGN=adhoc BEDFORD_VERSION="$version" BEDFORD_ARCH=arm64 ./scripts/build-app.sh >/dev/null
app="build/Bedford.app"
[ "$(lipo -archs "$app/Contents/MacOS/Bedford")" = "arm64" ] || { echo "The executable is not arm64 alone."; exit 1; }

if ! $unsigned; then
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
    codesign --verify --strict --deep "$app"
fi

mkdir -p dist
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
# The window's layout, from installer-window.sh. Its picture is found by the volume's name, so the name stays "Bedford".
mkdir "$stage/.background"
cp Resources/Installer/board.tiff "$stage/.background/board.tiff"
cp Resources/Installer/DS_Store "$stage/.DS_Store"
dmg="dist/Bedford-$version-arm64$($unsigned && echo -test || true).dmg"
rm -f "$dmg"
hdiutil create -volname Bedford -srcfolder "$stage" -ov -format UDZO -fs APFS "$dmg" >/dev/null

if ! $unsigned; then
    codesign --force --timestamp --sign "$identity" "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile bedford-notary --wait
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature -v "$dmg"
fi
$unsigned || cp "$dmg" dist/Bedford.dmg
shasum -a 256 "$dmg"
echo "Wrote $dmg$($unsigned || echo ' and dist/Bedford.dmg')"
