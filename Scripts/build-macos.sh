#!/bin/bash
# Build a standalone macOS app and its Shortcuts metadata with Apple's tools.
set -euo pipefail
cd "$(dirname "$0")/.."
architectures=("$(uname -m)")
case "${1:-}" in
    --universal) architectures=(arm64 x86_64) ;;
    "") ;;
    *) echo "Usage: $0 [--universal]" >&2; exit 2 ;;
esac
xcrun --find appintentsmetadataprocessor >/dev/null
mkdir -p build
intent_staging="$(mktemp -d "${TMPDIR:-/tmp}/skippy.XXXXXX")"
trap 'rm -rf -- "$intent_staging"' EXIT
binaries=()
echo '["AppIntent","AppEntity","AppEnum","AppShortcutsProvider","EntityQuery","DynamicOptionsProvider"]' > "$intent_staging/protocols.json"
for arch in "${architectures[@]}"; do
    scratch=".build/bundle-$arch"
    swift build -j 4 --disable-automatic-resolution --scratch-path "$scratch" -c release --product Skippy --arch "$arch" \
      -Xswiftc -emit-const-values -Xswiftc -Xfrontend -Xswiftc -const-gather-protocols-file \
      -Xswiftc -Xfrontend -Xswiftc "$intent_staging/protocols.json"
    bin="$(swift build --scratch-path "$scratch" -c release --arch "$arch" --show-bin-path)"
    binaries+=("$bin/Skippy")
    resource_bin="$bin"
done
app="$intent_staging/Skippy Beta.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [[ ${#binaries[@]} -eq 2 ]]; then
    lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/Skippy"
else
    cp "${binaries[0]}" "$app/Contents/MacOS/Skippy"
fi
cp Config/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/MPL-2.0.txt"
for resource in "$resource_bin"/*.bundle; do
    [[ ! -d "$resource" ]] || cp -R "$resource" "$app/Contents/Resources/"
done
cp Sources/SkippyApp/Resources/PrivacyInfo.xcprivacy "$app/Contents/Resources/"
cp Sources/SkippyApp/Resources/Acknowledgements.txt "$app/Contents/Resources/"
cp Sources/SkippyApp/Resources/paper-seal.wav "$app/Contents/Resources/"

# SwiftPM compiles App Intents but does not package their discoverability
# metadata into a hand-assembled .app. Mirror Xcode's metadata extraction so
# Shortcuts, Siri and Spotlight can discover Skippy's actions after install.
primary_arch="${architectures[0]}"
intent_sources="$intent_staging/sources.txt"
find "$PWD/Sources/SkippyApp" -type f -name '*.swift' | sort > "$intent_sources"
# SwiftPM's Swift Build engine names the executable product Skippy-p.
find "$PWD/.build/bundle-$primary_arch" -type f -name '*.swiftconstvalues' \
    \( -path '*/SkippyApp.build/*' -o -path '*/Skippy-p.build/*' \) > "$intent_staging/const-values.txt"
if [[ -s "$intent_staging/const-values.txt" ]]; then
    xcrun appintentsmetadataprocessor \
        --output "$intent_staging" \
        --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
        --module-name SkippyApp \
        --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
        --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" \
        --platform-family macOS \
        --deployment-target 14.0 \
        --target-triple "$primary_arch-apple-macos14.0" \
        --source-file-list "$intent_sources" \
        --swift-const-vals-list "$intent_staging/const-values.txt" \
        --force
    if [[ -d "$intent_staging/Metadata.appintents" ]]; then
        cp -R "$intent_staging/Metadata.appintents" "$app/Contents/Resources/"
    else
        echo 'Missing App Intents metadata.' >&2
        exit 1
    fi
else
    echo 'No compiler metadata found for Shortcuts.' >&2
    exit 1
fi
if ! iconutil -c icns Assets/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"; then
    python3 Scripts/pack-icon.py Assets/AppIcon.iconset "$app/Contents/Resources/AppIcon.icns"
fi
xcrun strip -S "$app/Contents/MacOS/Skippy"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
plutil -lint "$app/Contents/Info.plist"
if [[ -e "build/Skippy Beta.app" ]]; then
    mv "build/Skippy Beta.app" "$intent_staging/previous.app"
fi
mv "$app" build/
echo "Built build/Skippy Beta.app (ad hoc signed, not notarized)"
