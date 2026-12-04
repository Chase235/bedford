#!/bin/bash
# Draws the installer's chess board and has Finder lay out its window: Bedford's icon and the Applications folder a
# knight's move apart. Writes Resources/Installer/board.tiff and Resources/Installer/DS_Store, which release-mac.sh
# copies into every disk image. Run it only to change the window. It needs ImageMagick and a built app, and it opens a
# Finder window for a few seconds.
set -euo pipefail
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$root"
app="${1:-build/Bedford.app}"
out="Resources/Installer"
volume="/Volumes/Bedford"
[ -d "$app" ] || { echo "No app at $app. Build one first."; exit 1; }
[ ! -e "$volume" ] || { echo "Eject the disk named Bedford first."; exit 1; }
work="$(mktemp -d /tmp/bedford-window.XXXXXX)"
trap 'hdiutil detach "$volume" -quiet 2>/dev/null || true; rm -rf "$work"' EXIT
mkdir -p "$out"

# Eight files by six ranks of 128 pt squares. The window shows five by four, and a larger one shows more board.
# Finder labels are black over a picture in both appearances, so the move's two squares are light enough to read on.
draw=()
for row in 0 1 2 3 4 5; do
    for column in 0 1 2 3 4 5 6 7; do
        tone='#586d84'
        (( (row + column) % 2 )) || tone='#75828c'
        case "$column,$row" in 1,2 | 3,1) tone='#aea586' ;; esac
        draw+=(-fill "$tone" -draw "rectangle $((column * 256)),$((row * 256)) $((column * 256 + 255)),$((row * 256 + 255))")
    done
done
magick -size 2048x1536 xc:'#586d84' "${draw[@]}" -units PixelsPerInch -density 144 "$work/board@2x.png"
magick "$work/board@2x.png" -filter box -resize 50% -units PixelsPerInch -density 72 "$work/board.png"
tiffutil -cathidpicheck "$work/board.png" "$work/board@2x.png" -out "$out/board.tiff" >/dev/null 2>&1

hdiutil create -volname Bedford -size 80m -fs HFS+ "$work/window.dmg" >/dev/null 2>&1
hdiutil attach "$work/window.dmg" -noautoopen >/dev/null 2>&1
mkdir "$volume/.background"
cp "$out/board.tiff" "$volume/.background/board.tiff"
cp -R "$app" "$volume/Bedford.app"
ln -s /Applications "$volume/Applications"
osascript >/dev/null <<'A'
with timeout of 60 seconds
    tell application "Finder"
        tell disk "Bedford"
            open
            set w to container window
            set current view of w to icon view
            set toolbar visible of w to false
            set statusbar visible of w to false
            set bounds of w to {300, 160, 940, 704}
            set o to icon view options of w
            set arrangement of o to not arranged
            set icon size of o to 88
            set text size of o to 13
            set background picture of o to file ".background:board.tiff"
            set position of item "Bedford.app" to {192, 305}
            set position of item "Applications" to {448, 177}
            update without registering applications
            delay 2
            close w
        end tell
    end tell
end timeout
A
sync
cp "$volume/.DS_Store" "$out/DS_Store"
# Finder records this Mac's disk IDs in the file, which is public. The picture is found without them.
perl -0pi -e 's/[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}/00000000-0000-0000-0000-000000000000/g' "$out/DS_Store"
echo "Wrote $out/board.tiff and $out/DS_Store"
