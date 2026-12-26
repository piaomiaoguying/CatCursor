#!/bin/zsh
set -eu
cd "${0:A:h}"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/猫猫光标.app"
icons="$stage/AppIcon.iconset"
mkdir -p "$app/Contents/"{MacOS,Resources} "$icons" dist
for size in 16 32 128 256 512; do
    sips -z $size $size Resources/AppIcon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -z $((size*2)) $((size*2)) Resources/AppIcon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
cp Info.plist "$app/Contents/"
cp LICENSE "$app/Contents/Resources/"
arch=$(uname -m)
xcrun swiftc -O -target "$arch-apple-macosx14.0" Sources/*.swift -o "$app/Contents/MacOS/CatCursor"
strip -x "$app/Contents/MacOS/CatCursor"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --norsrc --noextattr --keepParent "$app" "$stage/CatCursor-Native-macOS-$arch.zip"
mv "$stage/CatCursor-Native-macOS-$arch.zip" "dist/CatCursor-Native-macOS-$arch.zip"
ditto --norsrc --noextattr "$app" "dist/猫猫光标.app"
codesign --verify "dist/猫猫光标.app"
shasum -a 256 "dist/CatCursor-Native-macOS-$arch.zip"
