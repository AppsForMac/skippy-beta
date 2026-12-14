"""Fail the job if a suite goes missing, a test is skipped or preview generation breaks."""
import os, pathlib, re, sys

log = pathlib.Path(sys.argv[1]).read_text(errors="replace")
images = list(pathlib.Path(sys.argv[2]).glob("*.png"))
passed = re.findall(r"Test Case .+ passed \(", log)
if len(passed) < 247 or re.search(r"Test Case .+ skipped|[1-9]\d* skipped", log):
    sys.exit(f"Expected at least 247 XCTest passes with no skips, found {len(passed)} passes. Check the log.")
for suite in ("BetaReleaseTests", "OpenBetaTests", "PackagingTests", "ShelfPreviewTests"):
    if not re.search(r"Test Suite '[^']*" + suite + "' passed", log):
        sys.exit(f"Missing suite: {suite}")
if len(images) < 57 or any(not p.read_bytes().startswith(b"\x89PNG\r\n\x1a\n") for p in images):
    sys.exit("Incomplete layout export")
summary = f"{len(passed)} XCTest passes, {len(images)} rendered layouts."
print(summary)
if os.getenv("GITHUB_STEP_SUMMARY"):
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
        print("### " + summary, file=out)
        suites = re.findall(r"Test Suite '(\w+Tests)' passed.*?\n\s*Executed (\d+) tests?", log)
        for name, count in sorted(suites):
            print(f"- {name} ({count})", file=out)
