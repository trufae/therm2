#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
configuration=${1:-release}
case "$configuration" in debug|release) ;; *) echo 'usage: scripts/build.sh [debug|release]' >&2; exit 2 ;; esac
if [ "$#" -gt 0 ]; then shift; fi
./scripts/prepare-deps.sh "$@"
scratch=${THERM2_BUILD_PATH:-.build}
swift build --scratch-path "$scratch" --configuration "$configuration" --product Therm2 "$@"
bin_dir=$(swift build --scratch-path "$scratch" --configuration "$configuration" --show-bin-path "$@")
if [ "${THERM2_NO_XCODE:-}" = 1 ]; then
    # Command Line Tools lack actool: pack the committed PNG exports with iconutil.
    # The bundle gets no Assets.car, so macOS 26 shows this icon without Liquid Glass.
    iconset=build/icons-noxcode/AppIcon.iconset
    rm -rf build/icons-noxcode
    mkdir -p "$iconset"
    while read -r source destination; do
        cp "Resources/Assets.xcassets/AppIcon.appiconset/$source" "$iconset/$destination"
    done <<'ICONS'
Icon-16.png icon_16x16.png
Icon-32.png icon_16x16@2x.png
Icon-33.png icon_32x32.png
Icon-64.png icon_32x32@2x.png
Icon-128.png icon_128x128.png
Icon-256.png icon_128x128@2x.png
Icon-257.png icon_256x256.png
Icon-513.png icon_256x256@2x.png
Icon-512.png icon_512x512.png
Icon-1024.png icon_512x512@2x.png
ICONS
    iconutil --convert icns --output build/icons-noxcode/AppIcon.icns "$iconset"
    icons=build/icons-noxcode/AppIcon.icns
else
    ./scripts/generate-icons.sh --if-needed
    icons='build/icons/AppIcon.icns build/icons/Assets.car'
fi
# Recreate the bundle to invalidate macOS's icon cache, without cleaning SwiftPM.
mkdir -p build
bundle_work=$(mktemp -d build/.therm2-app.XXXXXX)
trap 'rm -rf "$bundle_work"' EXIT
trap 'exit 1' HUP INT TERM
app="$bundle_work/Therm2.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp $icons "$app/Contents/Resources/"
binary="$app/Contents/MacOS/Therm2"
cp "$bin_dir/Therm2" "$binary.tmp"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp COPYING "$app/Contents/Resources/COPYING"
cp Resources/SwiftTerm-LICENSE "$app/Contents/Resources/SwiftTerm-LICENSE"
mkdir -p "$app/Contents/Resources/Fonts"
cp Resources/Fonts/* "$app/Contents/Resources/Fonts/"
if [ "$configuration" = release ]; then
    strip -x "$binary.tmp"
fi
mv -f "$binary.tmp" "$binary"
codesign --force --sign - "$app"
if [ -e build/Therm2.app ]; then mv build/Therm2.app "$bundle_work/previous.app"; fi
if ! mv "$app" build/Therm2.app; then
    if [ -d "$bundle_work/previous.app" ]; then mv "$bundle_work/previous.app" build/Therm2.app; fi
    exit 1
fi
touch build/Therm2.app
echo build/Therm2.app
