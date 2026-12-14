#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Isolate the test library from the app's real File Shelf.
swift test -j 4 --disable-automatic-resolution -Xswiftc -DPARCEL_TESTING "$@"
