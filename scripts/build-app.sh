#!/bin/bash
# Builds the release executable and assembles build/Bedford.app.
# Signs with the first "Apple Development" identity in the keychain, else ad hoc.
# Setting BEDFORD_SIGN to adhoc skips the identity. If the keychain asks for a password, the
# signing step is abandoned after 30 seconds and the bundle is signed ad hoc.
set -euo pipefail

root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$root"

# BEDFORD_ARCH builds for one architecture, as the Apple silicon installer does with arm64.
arch=()
[ -n "${BEDFORD_ARCH:-}" ] && arch=(--arch "$BEDFORD_ARCH")
swift build -c release ${arch[@]+"${arch[@]}"}
bin="$(swift build -c release ${arch[@]+"${arch[@]}"} --show-bin-path)/Bedford"

app="build/Bedford.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Bedford"
# The library of games lives in a resource bundle that Review looks for in Contents/Resources.
for bundle in "$(dirname "$bin")"/*.bundle; do
    [ -d "$bundle" ] && cp -R "$bundle" "$app/Contents/Resources/"
done
# Sparkle, the updater, sits in Contents/Frameworks. Bedford is not sandboxed, so Sparkle's XPC services are left out.
frameworks="$app/Contents/Frameworks"
mkdir -p "$frameworks"
ditto "$(dirname "$bin")/Sparkle.framework" "$frameworks/Sparkle.framework"
rm -rf "$frameworks/Sparkle.framework/Versions/B/XPCServices" "$frameworks/Sparkle.framework/XPCServices"
install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/Bedford"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# macOS shrinks an icon that has only an icns onto a gray or black plate. The compiled Icon Composer package fills the
# tile. actool comes with Xcode, so a Mac with only the command line tools keeps the icns.
if xcrun --find actool >/dev/null 2>&1; then
    icon="$(mktemp -d)"
    xcrun actool "$root/Resources/AppIcon.icon" --compile "$icon" --platform macosx --minimum-deployment-target 26.0 \
        --app-icon AppIcon --output-partial-info-plist "$icon/partial.plist" --output-format human-readable-text >/dev/null
    cp "$icon/Assets.car" "$icon/AppIcon.icns" "$app/Contents/Resources/"
    rm -rf "$icon"
fi

version="${BEDFORD_VERSION:-0.2.3}"
# Only a release build carries the update feed and key, so a build made here is never replaced by a public one.
updates=""
if [ "${BEDFORD_RELEASE:-}" = "1" ]; then
    updates="<key>SUFeedURL</key><string>https://github.com/Chase235/bedford/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key><string>j34X2uJt0hbOy6B9Tx+0eNpmiA1NmjyHIc4Ly+/5/4U=</string>
    <key>SUEnableAutomaticChecks</key><true/>"
fi
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>app.bedford</string>
    <key>CFBundleName</key><string>Bedford</string>
    <key>CFBundleDisplayName</key><string>Bedford</string>
    <key>CFBundleExecutable</key><string>Bedford</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${version}</string>
    <key>CFBundleVersion</key><string>${version}</string>
    ${updates}
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticTermination</key><false/>
    <key>NSSupportsSuddenTermination</key><false/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Chess game</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Default</string>
            <key>LSItemContentTypes</key>
            <array><string>com.apple.chess.pgn</string></array>
        </dict>
    </array>
    <key>UTImportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key><string>com.apple.chess.pgn</string>
            <key>UTTypeDescription</key><string>Chess game</string>
            <key>UTTypeConformsTo</key>
            <array><string>public.utf8-plain-text</string></array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array><string>pgn</string></array>
            </dict>
        </dict>
    </array>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>app.bedford.oauth</string>
            <key>CFBundleURLSchemes</key>
            <array><string>app.bedford</string></array>
        </dict>
    </array>
</dict>
</plist>
EOF

# Sparkle's helpers are signed before the framework, and the framework before the app.
for part in Versions/B/Autoupdate Versions/B/Updater.app ""; do
    codesign --force --sign - "$frameworks/Sparkle.framework/$part" >/dev/null 2>&1
done

identity=""
if [ "${BEDFORD_SIGN:-}" != "adhoc" ]; then
    identity="$(security find-identity -v -p codesigning | grep "Apple Development" | head -1 | awk '{print $2}' || true)"
fi

signed=""
if [ -n "$identity" ]; then
    # codesign can block on a keychain dialog, so it runs in the background and is abandoned if it stalls.
    codesign --force --sign "$identity" "$app" >/dev/null 2>&1 &
    pid=$!
    for _ in $(seq 1 30); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 1
    done
    if kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true
        echo "Signing with the Apple Development identity waited on a keychain prompt, so the app is signed ad hoc."
    elif wait "$pid"; then
        signed="$identity"
    fi
fi

if [ -z "$signed" ]; then
    codesign --force --sign - "$app" >/dev/null
    echo "Signed ad hoc: $app"
else
    echo "Signed with Apple Development ($signed): $app"
fi
