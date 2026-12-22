# Building and changing PushScan

It's plain Swift, compiled with `swiftc`. There's no Xcode project. You need a Mac with Apple silicon
and the command line tools for Xcode 26 or later (run `xcode-select --install` if you haven't got them).

To build it and install it:

```bash
git clone https://github.com/steve-hodgkiss/PushScan.git
cd PushScan
./build.sh
ditto ~/Library/Caches/PushScan-build/PushScan.app /Applications/PushScan.app
open /Applications/PushScan.app
```

`./make-dmg.sh` builds it and packages it as `PushScan-<version>.dmg`. It lays out the DMG's window
through Finder, so the first time you run it macOS asks whether Terminal may control Finder. If you
say no you still get a DMG, just without the background and tidy icons.

The app is built in Caches because iCloud Drive adds attributes to files that break code signing. The
version number is in `build.sh`, in the Info.plist section.

## What's in each file

| File | |
| --- | --- |
| `main.swift` | Starts the app, listens for the Scan button, handles the test options |
| `Printer.swift` | Talks to the printer and checks what it sends |
| `Scanning.swift` | Settings, saving, text recognition and naming |
| `Discovery.swift` | Finds printers and keeps the Mac on the printer's list |
| `AutoSize.swift` | Works out the paper size |
| `Folders.swift` | Permission to save in the folders you've chosen |
| `App.swift` | The menu, the Settings window and the About window |
| `PushScan.entitlements` | What the sandbox allows |
| `make-icon.swift` | Draws the icon |
| `make-dmg-background.swift` | Draws the DMG window's background (`--preview` adds the icons, to check the layout) |

## Signing

The app is signed ad hoc, so you don't need an Apple developer account to build it. It'll run on the Mac
you built it on. Any other Mac will warn you about it the first time, because it isn't notarised.

## Testing

There aren't any automated tests. If you change how it talks to the printer, try it with a real one and
say which model you used.

The executable, `PushScan.app/Contents/MacOS/PushScan`, has a few options that help:

| Option | What it does |
| --- | --- |
| `--register` | Registers with the printer once and exits |
| `--scan-now [photo\|FILE\|OCR\|IMAGE\|EMAIL]` | Scans and saves, as that preset or button would |
| `--autosize-test <image> <dpi> <document\|photo> [out]` | Shows what Auto-detect would keep |
| `--ocr-test <image>` | Times text recognition |
| `--render-settings <folder>` | Draws each Settings tab to a PNG |

The sandbox still applies, so any files you use with these have to be inside
`~/Library/Containers/local.pushscan.agent/Data`.

## Checks on GitHub

Every pull request is built on GitHub, which also checks the signature and sandbox. CodeQL looks for
security bugs once a week. It takes about 20 minutes, which is normal. Dependabot keeps the GitHub
Actions behind all this up to date.
