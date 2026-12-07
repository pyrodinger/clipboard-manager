<img src="Resources/AppIcon.png" width="128" alt="">

# Clipboard manager

A clipboard history app for macOS that lives in the menu bar.

Press a shortcut, find something you copied earlier this week, and paste it again.

## Features

- Keeps text, images and screenshots, animated GIFs, links, files and colors
- Pick a color from anywhere on screen with ⌃⌘C, then copy it as HEX, RGB, HSL, OKLCH or SwiftUI and check its contrast on white and black
- Shows each link's page title and site icon, and plays GIFs from Tenor or Giphy links
- Hover an item to magnify it (adjustable in Settings)
- Rename anything you copied so it's easy to find again
- History for the last 7 days (adjustable), pinned items and favorites that never expire
- Search across everything you copied
- Recognizes text in images on-device so screenshots are searchable (can be turned off)
- Delete single items with undo, or hold to clear all history
- Never saves passwords copied from password managers
- A soft sound when something is copied (can be turned off)
- Tells you when a new version is on GitHub (checks once a day; can be turned off)
- Light and dark mode

## Install

You need a Mac on macOS 14 (Sonoma) or later. There is no download yet, so you build the app from this source code. It takes about a minute.

1. **Install the Swift tools.** If you don't have Xcode, open Terminal and run:

   ```bash
   xcode-select --install
   ```

   Click Install in the window that appears and wait for it to finish. If you already have Xcode, skip this step.

2. **Get the code.** In Terminal:

   ```bash
   git clone https://github.com/pyrodinger/clipboard-manager.git
   cd clipboard-manager
   ```

   No git? Click **Code › Download ZIP** on GitHub, unzip it, then `cd` into the folder in Terminal.

3. **Build and install.**

   ```bash
   ./scripts/install.sh
   ```

   This builds the app, copies it to Applications and opens it. A clipboard icon appears in the menu bar.

4. **Try it.** Copy a few things, then press ⇧⌘V to open the history.

5. **Allow pasting (optional but recommended).** To paste with ⏎ straight into the app you were using, open System Settings › Privacy & Security › Accessibility and turn on Clipboard Manager. Without it, ⏎ copies the item and you press ⌘V yourself.

   The app is signed only on your Mac, so macOS may ask for this permission again after you update or rebuild. If pasting stops working, turn Clipboard Manager off and on again in that list.

**Pick colors (optional).** The color picker's magnifier needs System Settings › Privacy & Security › Screen & System Audio Recording turned on for Clipboard Manager. Without it, ⌃⌘C uses the standard macOS color sampler instead.

**Start at login:** System Settings › General › Login Items › click + and pick Clipboard Manager.

**Update:** run `git pull` in the folder, then `./scripts/install.sh` again. Your history is kept.

**Uninstall:** run `pkill -x ClipboardManager` in Terminal to quit it, then delete Clipboard Manager from Applications. To remove your history too, delete `~/Library/Application Support/Clipboard Manager`.

To build without installing, run `./scripts/build-app.sh`; the app is written to `build/`.

## Keyboard

| Key | Action |
| --- | --- |
| ⇧⌘V | Open or close the history at the mouse pointer |
| ⌃⌘C | Pick a color from the screen (click to copy, Space changes the format, arrow keys nudge, esc cancels) |
| ↑ ↓ | Move the selection |
| ⏎ | Paste |
| ⌥⏎ | Paste as plain text |
| ⌘1 to ⌘9 | Paste that item |
| ⌘P | Pin or unpin |
| ⌘D | Add to or remove from Favorites |
| ⌘R | Rename the selected item |
| Space | Open the selected item to see all of it (when the search is empty) |
| ⇥ | Switch between History and Favorites |
| ⌫ | Delete the selected item (when the search is empty) |
| ⌘Z | Undo the last delete |
| ⌘, | Settings |
| esc | Clear search, then close |

## Development

```bash
swift run ClipCoreChecks                          # logic checks
swift run ClipboardManager --snapshot /tmp/snaps  # render every screen to PNG
swift scripts/make-icon.swift                     # redraw the app icon
```

History is stored in `~/Library/Application Support/Clipboard Manager`. Set `CLIPBOARD_MANAGER_DATA` to use another folder.

## Status

Early version.

## License

MIT. See [LICENSE](LICENSE).
