# Building and testing Skippy Beta

Use macOS, the full Xcode app and a terminal. Confirm that `xcodebuild -version`, `swift --version` and `xcrun --find appintentsmetadataprocessor` succeed. The standalone Command Line Tools do not include everything needed to package Shortcuts. If needed, select the installed Xcode in its Settings under Locations.

## Project map

| Location | Responsibility |
| --- | --- |
| `Sources/SkippyApp/Services` | Scout, the shelf, tool state, permissions, Shortcuts and media pipelines |
| `Sources/SkippyApp/Views` | SwiftUI panels, settings and AppKit bridges |
| `Sources/SkippyCore` | File operations, search, packaging, persistence and layout geometry |
| `Sources/SkippyCheck` | Small command-line archive check |
| `Tests` | Native app and core regression tests |
| `Assets`, `Config` | App icon, identity and macOS configuration |
| `Scripts` | Local builds, tests and release packaging |

The Swift package is Skippy and the bundled product is Skippy Beta. Release builds use `app.tryskippy.open-beta` and the `skippy-beta` URL scheme. If you maintain a fork, give it distinct identifiers, Services names, Spotlight domain, data directory and branding before distributing it.

## Run tests

```sh
Scripts/test.sh
Scripts/test.sh --filter OpenBetaTests
```

The wrapper defines `SKIPPY_TESTING` to isolate the shelf. Use a logged-in Mac desktop for window, drag, clipboard and image tests. Close the app while running tests. An optional layout export is skipped unless you set its output directory. Use a clean test account for screenshots and inspect them before sharing.

```sh
mkdir -p build/previews
SKIPPY_PREVIEW_DIRECTORY="$PWD/build/previews" Scripts/test.sh
```

The [GitHub workflow](../.github/workflows/macos.yml) only runs for public repositories. It uses standard hosted Macs. Debug tests run on macOS 26 on Apple silicon and on macOS 15 and 26 on Intel. Intel jobs report the last active test and a sample of the call stack if progress stops for 90 seconds. Optimized tests run on macOS 15 on Apple silicon. Each run must complete all suites, render at least 57 window layouts and pass an independent ZIP round trip. Missing suites and skipped tests fail the job. The image job checks both architectures, bundle identity, signature, resources and Shortcuts metadata, then starts the packaged app and checks that it stays running for eight seconds. The workflow never publishes a release.

The installed app needs a single historical identifier to read the previous open beta’s settings and library. The source scan permits that constant only in BetaUpgrade.swift and rejects old branding in all other tracked files and packaged resources. It also checks the beta identity and selected commercial dependencies.

The CI preview check verifies rendering and dimensions. Human review is still needed for clipping, animation timing, permissions, optional apps, Shortcuts saved in earlier versions and macOS 14 compatibility.

## Make an app

```sh
Scripts/build-macos.sh
codesign --verify --strict --deep "build/Skippy Beta.app"
```

The script compiles the native architecture, collects Swift package resources, produces the icon, extracts App Intents metadata and applies a local signature. Use `--universal` to compile both slices. The first run needs network access to GitHub for the locked dependency.

## Prepare a release

1. Update the version and build number in `Config/Info.plist`. Record changes, migration steps and known issues in `CHANGELOG.md`.
2. Build and test from a clean checkout. Review new paths, dependencies, assets and permissions. Scan the staged files and built app for secrets and personal data.
3. Run `Scripts/package-release.sh`. Inspect the image, app signature, both architectures, resource bundles, acknowledgements and checksum. Launch the app on a clean Mac and check the drawer and a local file operation.
4. Tag the tested commit as `vMAJOR.MINOR.PATCH-beta.BUILD`. Attach the DMG, checksum and walkthrough to a GitHub prerelease. State the actual signing status and what has been tested.
5. Download the published artefacts, check hashes and verify that the tag matches the tested source. Never silently replace a published build.

## Troubleshooting

- **No launcher or shortcut.** Quit any other running Skippy edition, then review Placement and Shortcuts. Other apps may already own a key combination.
- **No screen capture.** Review the permissions guide and reopen the app after granting access.
- **Missing Shortcuts metadata.** Check Xcode selection and run the bundle script. A bare executable from Swift Package Manager does not include all app resources.
- **An optional tool is missing.** Check the required app, system version and permissions. ZIP needs no extra archiver. Numbers export requires Numbers.
- **macOS blocks a downloaded build.** Keep Gatekeeper enabled. Review and compile the tagged source locally.
