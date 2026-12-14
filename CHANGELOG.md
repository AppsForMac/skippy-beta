# Skippy Beta changelog

[All releases](https://github.com/AppsForMac/skippy-beta/releases) · [Update instructions](README.md#updates)

## [1.0.0-beta.26](https://github.com/AppsForMac/skippy-beta/releases/tag/v1.0.0-beta.26) · 14 December 2026

- Replaced the former product name throughout the app, Swift modules, Services, Shortcuts, search, ZIP manifests, test fixtures and build instructions. A group of files on the File Shelf is called a collection.
- Fixed a freeze reproduced during Intel testing when the Mac icon service stopped replying. File previews show a type-specific symbol immediately while Finder artwork loads separately.
- Fixed crash paths involving duplicate Quick Pins, duplicate recent actions and counters at their limit. File Shelf imports now flag recovery errors in Shortcuts.
- Protected clipboard image history during cleanup and rejected redirected storage folders. Cleanup also removes expired image copies once neither the shelf nor clipboard history needs them. Original-file actions now check both the input and the conversion result for changes.
- Matched File Shelf and Settings backgrounds to the selected Mac appearance and corrected the archive format label.
- Added native Intel and Apple silicon tests, release-mode coverage, window rendering, a ZIP round trip, a launch check and a universal installer check.

### Updating from open beta 25

Quit the old app before replacing it. The new build copies the previous library and settings into the new format. It leaves the prior library in place and never overwrites a newer one. If a library is unreadable, use the recovery option or restore a backup. Custom Apple Shortcuts made with the previous action identifiers may need to be re-added. The new action for making an archive is **Pack Collection**.

This remains a free, ad hoc signed test build without Apple notarization. The tool inventory is unchanged.

## [1.0.0-beta.25](https://github.com/AppsForMac/skippy-beta/releases/tag/v1.0.0-beta.25) · 14 December 2026

First open-source release. The feature baseline is the website's 1.0.0 Beta build 24. This history begins with the free edition.

### Included

- Scout, all eight positions, Quick Pins, shortcuts and [21 beta tools](README.md#all-21-beta-tools).
- Swift package, tests, local build and packaging scripts, permissions guide, screenshots and a short video.
- Universal disk image for Apple silicon and Intel, with SHA-256 checksum.

### Changes from the website beta

- Removed sign-in, licence checks, device activation, checkout and renewal requests. Tools and file exports work without an account.
- Separate app name, settings, File Shelf storage, Services names, Spotlight domain and URL scheme for the free edition.
- Clipboard history defaults to off. First launch opens Privacy and leaves screen access to the user.
- About links to the public source and release history.
- Floating tools keep the same size when pinned or unpinned on displays with different pixel densities.

### Known limits

The test app is ad hoc signed and lacks Apple notarization. Build from source if macOS blocks it. Quit other editions before using the same keyboard shortcuts. There is no automatic migration or updater. This version has still-image capture only.
