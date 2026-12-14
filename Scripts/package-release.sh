#!/bin/bash
# Prepare the universal test image locally. This script never uploads anything.
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build-macos.sh --universal
app='build/Skippy Beta.app'
version="$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")"
number="$(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$number" =~ ^[0-9]+$ ]]
name="Skippy-Beta-$version-$number.dmg"
for arch in arm64 x86_64; do
    lipo "$app/Contents/MacOS/Skippy" -verify_arch "$arch"
done
staging="$(mktemp -d "${TMPDIR:-/tmp}/skippy-image.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT
mkdir "$staging/volume"
ditto --norsrc --noextattr "$app" "$staging/volume/Skippy Beta.app"
codesign --verify --strict --deep "$staging/volume/Skippy Beta.app"
ln -s /Applications "$staging/volume/Applications"
hdiutil create -volname 'Skippy Beta' -srcfolder "$staging/volume" -format UDZO "$staging/$name"
hdiutil verify "$staging/$name"
mv "$staging/$name" "build/$name"
cd build
shasum -a 256 "$name" > "$name.sha256"
cat "$name.sha256"
