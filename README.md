<p align="center">
  <img src="Assets/AppIcon.iconset/icon_128x128@2x.png" width="104" alt="Skippy">
</p>

<h1 align="center">Skippy Beta for Mac</h1>

<p align="center">
  21 tools in a small launcher called Scout.<br>
  macOS 14 or later · Apple silicon and Intel · Free and open source
</p>

<p align="center">
  <a href="https://github.com/AppsForMac/skippy-beta/releases/tag/v1.0.0-beta.26"><strong>Get the beta</strong></a> ·
  <a href="https://github.com/AppsForMac/skippy-beta/blob/main/docs/media/Skippy-Beta-Tour.mp4">Watch the tour</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="CHANGELOG.md">What's new</a>
</p>

[![Skippy Tool Drawer with file, capture and everyday tools. Play the 37-second walkthrough.](docs/media/tour.png)](https://github.com/AppsForMac/skippy-beta/blob/main/docs/media/Skippy-Beta-Tour.mp4)

Drag files from different folders onto one shelf, turn a few screenshots into one image, or copy the colour of a pixel without leaving your work. Scout sits where you put it. Press **Control + Option + Command + Space** to bring it up from another app.

This is the open-source edition of the **1.0.0 website beta**. It includes the 21 tools from build 24. No account, activation key, payment or trial timer is required. The free beta has its own app identity and local library.

## Get started

1. **Choose your build.** [Build locally](#build-from-source) with Xcode, or download [Skippy-Beta-1.0.0-26.dmg](https://github.com/AppsForMac/skippy-beta/releases/download/v1.0.0-beta.26/Skippy-Beta-1.0.0-26.dmg) from the [GitHub prerelease](https://github.com/AppsForMac/skippy-beta/releases/tag/v1.0.0-beta.26).
2. **Install.** Quit other editions of Skippy to avoid shortcut conflicts. For the disk image, verify the checksum below, open it, drag **Skippy Beta** to Applications and eject the image.
3. **Choose permissions.** First launch opens **Settings → Privacy**. Clipboard history starts off. You can close Settings and enable permissions when a particular tool needs them.
4. **Find a tool.** Open Scout, choose the Tool Drawer and type `qr`. Press Return, enter some text and choose **Copy QR**. The star adds a shortcut to Scout. The pin keeps a tool in a movable window.

> [!IMPORTANT]
> The test app is ad hoc signed. It has no Apple Developer ID signature or Apple notarization. macOS may block the downloaded app. If that happens, build from the tagged source below. Keep your Mac’s security protections enabled.

To check the disk image, download the [checksum file](https://github.com/AppsForMac/skippy-beta/releases/download/v1.0.0-beta.26/Skippy-Beta-1.0.0-26.dmg.sha256) to the same folder and run this there.

```sh
shasum -a 256 -c Skippy-Beta-1.0.0-26.dmg.sha256
```

The result should end in `OK`. This checks the file against the published copy. It does not verify the developer's identity.

## Three things to try

- **Collect a handoff.** Open File Shelf, add a document and an image from different folders, then choose Compress files. Use ZIP for a portable archive. Save a copy somewhere permanent. By default Skippy clears unpinned entries older than 24 hours on launch.
- **Share a visual comparison.** Open Screenshots, capture an area and add another region. Choose Stack or Grid, then **Save PNG**. Use sample content if you plan to share the result.
- **Work with a colour.** Open Pick colour and choose **Pick a pixel**. Skippy copies the sRGB hex value. Click a recent swatch to copy it again.

<p align="center">
  <img src="docs/media/drawer.png" width="39%" alt="The Tool Drawer in dark mode">
  &nbsp;
  <img src="docs/media/calculator.png" width="48%" alt="Scientific Calculator showing 128 times 6 equals 768">
</p>
<p align="center">
  <img src="docs/media/qr.png" width="39%" alt="A QR code created from Skippy Beta">
  &nbsp;
  <img src="docs/media/screenshots.png" width="48%" alt="The Screenshots panel with Stack and Grid controls">
</p>

[See all eight screenshots and the video chapters](docs/Tour.md)

## All 21 beta tools

Hold **Control + Option + Command** and press the key shown. Change these in **Settings → Shortcuts** if another app uses the same combination.

| Tool | Key | What you can do |
| --- | :---: | --- |
| File Shelf | F | Gather files, preview items, group them and drag them out together. |
| Convert files | V | Choose a format supported by the inputs, such as PDF pages to PNG or CSV to XLSX. |
| Compress files | Z | Pack files together. ZIP works out of the box. |
| Extract archive | X | Expand ZIP archives into the shelf. |
| Downloads | D | Find recently downloaded files. |
| Recent actions | R | Return to recently used actions. |
| Pick colour | I | Sample a screen pixel and copy its hex code. |
| Extract text | E | Recognise text from a screen selection, clipboard content, image or PDF. |
| Screenshots | 4 | Capture an area, window, display or several regions. Combine shots into one PNG. |
| Draw on screen | B | Mark up the screen with a pen, highlighter, lines and shapes. |
| QR tools | Q | Generate a code or scan from the screen, clipboard or an image. |
| Clipboard | C | Search text, images and file references after enabling history. |
| Notes | N | Keep a scratch note and copy it. |
| Calculator | K | Evaluate expressions, switch to scientific mode and recall results. |
| Temporal | T | Start, pause and adjust a countdown. |
| Stay awake | W | Temporarily prevent idle sleep. |
| Calendar | L | View upcoming events after granting access. |
| Quick Launch | A | Open selected Mac apps or confirm a saved command. |
| Search | S | Send a web search to your browser. |
| Music | M | Control supported players, including Music and Spotify. |
| Mac | Y | See processor, memory, available disk, network and uptime readings. |

Scout supports **eight positions** across the menu bar, notch, Dock, floating mode and four screen edges. Add tools and apps in **Settings → Pins**. You can also send Finder selections to the shelf using **Control + Option + Command + P**. Shortcuts actions include Open Skippy, Add Files to File Shelf, Pack Collection and Search Skippy.

The standalone palette workspace, palette discovery, contrast checker, screen recorder, Recording Studio and later screenshot editor are outside this beta. There are no Pro modules in this repository.

## Privacy and compatibility

- Skippy stores its open beta library in `~/Library/Application Support/Skippy Beta/`. The other edition's library and activation stay separate. This edition does not import them.
- Clipboard history is optional. Turning it off pauses collection. Clear saved entries separately. Spotlight indexing can show shelf names and filenames in system search.
- The local tools work without a Skippy account. Search, link shortening and some media features contact external services. Review [permissions, local data and network use](docs/Privacy.md) before using sensitive content.
- Some conversions require Numbers or optional archive tools. Summaries depend on Apple’s on-device model being available. macOS permissions and supported hardware vary.

## Build from source

Use a Mac with the full Xcode app selected as the developer toolchain. Use Xcode 26 or newer. The package targets macOS 14 and uses Swift 5 language mode. The first build fetches [ZIPFoundation 0.9.20](https://github.com/weichsel/ZIPFoundation/tree/0.9.20), pinned in `Package.resolved`.

```sh
git clone --branch v1.0.0-beta.26 https://github.com/AppsForMac/skippy-beta.git
cd skippy-beta
Scripts/build-macos.sh
open "build/Skippy Beta.app"
```

The script creates a local app for your Mac, bundles the icon and resources, extracts Shortcuts metadata and verifies the ad hoc signature. No developer account or service keys are needed. For development, check out `main` and open `Package.swift` in Xcode. Use the bundled app when testing macOS permissions and Services.

| Command | Purpose |
| --- | --- |
| `Scripts/test.sh` | Run the Swift tests with a temporary shelf library. |
| `Scripts/build-macos.sh --universal` | Build for both Intel and Apple silicon. |
| `Scripts/package-release.sh` | Make and verify the universal test DMG and SHA-256 file locally. |

[Build details and troubleshooting](docs/Building.md) · [Contribute](CONTRIBUTING.md) · [Report a bug](https://github.com/AppsForMac/skippy-beta/issues/new/choose) · [Report a security issue privately](SECURITY.md)

## Updates

Open **Settings → About → Source and updates on GitHub**. Under **Releases**, compare the newest beta build with your installed version. To receive release notices, choose **Watch → Custom → Releases** on GitHub.

Build 26 copies your open beta 25 library and settings on first launch. Re-add any saved Apple Shortcuts that still reference the previous actions.

Updates are manual. Quit Skippy Beta, keep a backup of any important files, verify the new download and replace only **Skippy Beta.app**. There is no automatic update or switch to a paid edition. See the [changelog](CHANGELOG.md) for release history.

## Licence

The original project files are available under the [Mozilla Public License 2.0](LICENSE). ZIPFoundation retains its [MIT licence](ThirdParty/ZIPFoundation-LICENSE.txt). The name and logo identify this project. Please distinguish independent builds from official releases.
