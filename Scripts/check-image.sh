#!/bin/bash
# Run the launch check only on the disposable GitHub runner.
set -euo pipefail
cd "$(dirname "$0")/../build"
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
images=(*.dmg)
[[ ${#images[@]} == 1 ]]
image="${images[0]}"
shasum -a 256 -c "$image.sha256"
mount="$(mktemp -d)"
pid=""
cleanup() {
  if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi
  hdiutil detach "$mount" && rmdir "$mount"
}
trap cleanup EXIT
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$image"
app="$mount/Skippy Beta.app"
[[ "$(readlink "$mount/Applications")" == /Applications ]]
codesign --verify --deep --strict "$app"
lipo "$app/Contents/MacOS/Skippy" -verify_arch arm64 x86_64
cd ..
python3 Scripts/check-beta.py "$app"
"$app/Contents/MacOS/Skippy" &
pid=$!
sleep 8
kill -0 "$pid"
echo "App is running after eight seconds."
