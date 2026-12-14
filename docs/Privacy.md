# Permissions and local data

Skippy Beta starts without signing you in or asking for a licence. You can dismiss the first Privacy window. The controls are also available in **Skippy Settings → Privacy**.

## What each permission does

| Access | Used for |
| --- | --- |
| Screen capture | Picking regions, taking screenshots and reading text or QR codes from your display. |
| Accessibility | Collecting the selection from an app using the selection shortcut. This feature may briefly use the system clipboard. |
| Automation | Reading Finder selections, communicating with supported music players and asking Numbers to export a copy. |
| Calendar | Showing upcoming events. The beta requests full calendar access to read them. |
| Files and folders | Opening chosen files, listing Downloads and monitoring folders you add. |
| Notifications | Delivering timer alerts. |

You can review or revoke access in **System Settings → Privacy & Security**. Look for Screen Recording or Screen & System Audio Recording, depending on macOS. Reopen Skippy Beta after changing capture permission. If access is denied, you can keep using unrelated features.

## Where your data goes

- The local library, prepared files, received content and exports use `~/Library/Application Support/Skippy Beta/`. File Shelf entries may refer to originals outside this folder. Keep independent copies of anything important. Pin entries you want to keep beyond the default 24-hour cleanup.
- Settings, pins, recent activity, the scratch note and saved commands use Mac preferences under `app.tryskippy.open-beta`. The library and preferences are local data, with no separate Skippy encryption layer.
- Clipboard history starts off. If enabled it keeps up to 200 entries, including text, image copies and paths to files. Skippy skips clipboard items marked concealed, transient or auto-generated. Some apps do not mark sensitive content. Pause history before copying secrets. Pausing does not erase earlier entries.
- Spotlight indexing is enabled by default. Shelf titles, some filenames and extensions may appear in system search. Review the indexing option under **Advanced**.
- Commands in Quick Launch run with your Mac user permissions after confirmation. Read each command before accepting it.

## Network and other apps

The launcher and local tools do not need a Skippy server. Text recognition uses Vision. Summaries use Apple's on-device model when available. Web and integration actions have their own privacy implications.

| Action | Destination |
| --- | --- |
| Web search | Opens a Google search for the query in your browser. |
| Search with Lens | Places the selection on the clipboard and opens Google Lens. You choose whether to paste the image. |
| Shorten a link | Sends the full URL to da.gd, including any query parameters. Avoid private or signed links. |
| Music | Communicates with local players and can fetch Spotify artwork from i.scdn.co. |
| Share or open a file | Passes selected content to the app or service you choose. |
| Install an optional archiver | Uses Homebrew and its external package sources. |
| Source and updates | Opens GitHub in your browser. |

Keep real files, clipboard contents, names and calendar entries out of public issue reports. [Report a security concern privately](../SECURITY.md).
