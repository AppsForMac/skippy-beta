# Skippy Beta changelog

[All releases](https://github.com/AppsForMac/skippy-beta/releases) · [Update instructions](README.md#updates)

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
