#!/bin/sh
# macos.sh <binary> <arm64|x64|universal>  (run from desktop/ on a Mac)
# Writes lupo-macos-<name>.dmg (to download) and .tar.gz (for install.sh).
set -eu
bin=$1 name=$2
here=$(cd "$(dirname "$0")" && pwd)
version=$(grep -m1 '^version' "$here/../Cargo.toml" | cut -d'"' -f2)

rm -rf dist && mkdir -p dist/Lupo.app/Contents/MacOS dist/Lupo.app/Contents/Resources dist/Lupo.iconset
for size in 16 32 128 256 512; do
  sips -z $size $size "$here/icon.png" --out "dist/Lupo.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$here/icon.png" --out "dist/Lupo.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns dist/Lupo.iconset -o dist/Lupo.app/Contents/Resources/Lupo.icns
rm -rf dist/Lupo.iconset
install -m 755 "$bin" dist/Lupo.app/Contents/MacOS/lupo
sed "s/VERSION/$version/" "$here/Info.plist" > dist/Lupo.app/Contents/Info.plist
# Ad-hoc signature: Apple silicon refuses to run unsigned code
codesign --force --deep --sign - dist/Lupo.app

tar -czf "lupo-macos-$name.tar.gz" -C dist Lupo.app
ln -s /Applications dist/Applications
hdiutil create -quiet -volname Lupo -srcfolder dist -ov -format UDZO "lupo-macos-$name.dmg"
