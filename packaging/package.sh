#!/bin/bash
# Package in a private staging directory so a failed render or signature
# never leaves a partially assembled app in the output location.
set -euo pipefail
cd "$(dirname "$0")/.."
stage=$(mktemp -d build/package.XXXXXXXX)
destination=build/bloodcirculation.app
cleanup() {
    local rc=$?
    trap - EXIT
    if [ -d "$stage/before.app" ] && [ ! -e "$destination" ]; then
        if ! mv "$stage/before.app" "$destination"; then
            printf 'Previous bundle preserved in %s/before.app\n' "$stage" >&2
            exit 1
        fi
    fi
    rm -rf "$stage"
    exit "$rc"
}
trap cleanup EXIT
bundle="$stage/bloodcirculation.app"
mac="$bundle/Contents/MacOS"
frameworks="$bundle/Contents/Frameworks"
res="$bundle/Contents/Resources"
mkdir -p "$mac" "$frameworks" "$res" "$stage/logo.iconset"
cp packaging/Info.plist "$bundle/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$bundle/Contents/Info.plist")
test "$(build/bloodcirculation --version)" = "bloodcirculation $version"
grep -Fq "version: \"$version\"" package.blood
cp build/bloodcirculation "$mac/bloodcirculation-agent"
cp build/bloodcirculation "$mac/bloodcirculation"
cp build/libCirculation.dylib "$frameworks/"
cp LICENSE config.example.toml "$res/"
mkdir -p "$res/Actions"
cp scripts/bloodcirculation-*.sh "$res/Actions/"
for script in "$res"/Actions/*.sh; do sh -n "$script"; done
build/bloodcirculation --render icon "$stage/logo.png"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [ "$scale" = 2 ]; then suffix="@2x"; fi
        sips -Z "$((size * scale))" "$stage/logo.png" --out "$stage/logo.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
iconutil -c icns "$stage/logo.iconset" -o "$res/bloodcirculation.icns"
identity="${SIGN_IDENTITY:--}"
if [ "$identity" != "-" ]; then
    set -- --options runtime --timestamp
else
    set --
fi
codesign --force --sign "$identity" "$@" --identifier local.sylvan.bloodcirculation.adapter "$frameworks/libCirculation.dylib"
codesign --force --sign "$identity" "$@" --identifier local.sylvan.bloodcirculation.cli "$mac/bloodcirculation"
codesign --force --sign "$identity" "$@" "$bundle"
codesign --verify --deep --strict "$bundle"
"$mac/bloodcirculation" --render hud "$stage/verified.png"
if [ -e "$destination" ]; then
    test ! -L "$destination"
    test "$(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist")" = local.sylvan.bloodcirculation
    mv "$destination" "$stage/before.app"
fi
mv "$bundle" "$destination"
