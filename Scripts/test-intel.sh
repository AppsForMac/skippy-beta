#!/bin/bash
# Stream XCTest directly so a stalled framework call can be traced on GitHub.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${RUNNER_TEMP:?Use the GitHub Actions test job}"
swift build --build-tests -j 4 --disable-automatic-resolution -Xswiftc -DSKIPPY_TESTING
bundle="$(swift build --show-bin-path)/SkippyPackageTests.xctest"
log="$RUNNER_TEMP/tests.log"
NSUnbufferedIO=YES xcrun xctest "$bundle" > "$log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
idle=0
last=-1
while kill -0 "$pid" 2>/dev/null; do
  sleep 10
  count="$(wc -l < "$log")"
  tail -2 "$log"
  if [[ "$last" -eq "$count" ]]; then idle=$((idle+10)); else idle=0; fi
  last="$count"
  if (( idle >= 90 )); then
    echo "No new XCTest output in 90 seconds"
    sample "$pid" 2 -file "$RUNNER_TEMP/trace.sample" || true
    head -110 "$RUNNER_TEMP/trace.sample" || true
    tail -24 "$log"
    exit 1
  fi
done
result=0
wait "$pid" || result=$?
trap - EXIT
cat "$log"
exit "$result"
