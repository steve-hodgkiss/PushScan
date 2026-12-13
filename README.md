# PushScan

A native Apple silicon menu bar app that replaces Brother's Intel-only iPrint&Scan Push Scan Tool,
so the printer's **Scan → Scan to PC** button works on macOS without Rosetta.

- Listens for the printer's Scan button (Brother SNMP registration + UDP 54925) and scans over
  Brother's network scan protocol (TCP 54921). Tested with an MFC-J890DW.
- **Document** preset: PDF, searchable (Vision OCR), upside-down pages turned upright,
  named from the contents.
  Used by File, OCR and Email on the printer.
- **Photo** preset: JPEG or PNG. Used by Image on the printer.
- **Auto-detect size** (default): scans the whole glass and crops to what is on it. Documents are
  found by the faint shadow along their edge and snapped to a standard paper size; photos are
  cropped to their own edges.
- Settings window with tabs, progress bar under the menu bar icon, starts at login.

## Will it work for me?

- **Mac:** Apple silicon, built for macOS 13 or later. Only tested on macOS 27.
  Naming scans from their contents needs macOS 26 or later with Apple Intelligence turned on;
  without it, scans get the file name set in Settings.
- **Printer:** only tested with a Brother **MFC-J890DW**. Other Brother network models with
  **Scan to PC** may work if they use the same protocol. Reports either way are welcome.
- **Network:** the Mac and printer must be on the same local network.

## Install

There is no ready-made download yet, so build it yourself. You need the Xcode 26 (or later)
command line tools, which `xcode-select --install` installs.

```bash
git clone https://github.com/steve-hodgkiss/PushScan.git
cd PushScan
./build.sh
ditto ~/Library/Caches/PushScan-build/PushScan.app /Applications/PushScan.app
open /Applications/PushScan.app
```

On first launch:

1. Allow PushScan to find devices on your local network.
2. Allow it to save in `~/Documents/Scans`, or choose another folder.
3. If you have more than one Brother scanner, choose yours in **Settings → Printer**.

## Scan

- **From the printer:** Scan → Scan to PC → your Mac's name → File, OCR, Image or Email.
- **From the Mac:** click PushScan in the menu bar → **Scan Document** or **Scan Photo**.

## Documentation

- [Using PushScan](docs/usage.md): presets, settings and file names
- [Troubleshooting](docs/troubleshooting.md): the Mac isn't listed, scans fail, reading the log
- [How it talks to the printer](docs/protocol.md): the Brother protocol
- [Development](docs/development.md): building, packaging and testing

## Reporting bugs

First see [Troubleshooting](docs/troubleshooting.md), then
[check whether it's already reported](https://github.com/steve-hodgkiss/PushScan/issues). If not,
[open an issue](https://github.com/steve-hodgkiss/PushScan/issues/new) with:

- your printer model, macOS version and PushScan version (Settings → General)
- what you did, what you expected and what happened instead
- whether you started the scan from the printer or the Mac
- the log lines from around that time (PushScan menu → **Open Log**)

Issues are public. The log includes scan file names, folder paths, your Mac's name and network
addresses, so remove anything private first, and don't attach scans of personal documents.

**Security problems:** please don't open a public issue. Use **Report a vulnerability** on the
repository's [Security tab](https://github.com/steve-hodgkiss/PushScan/security) instead.

## Files

| File | What's in it |
| --- | --- |
| `main.swift` | Entry point, button listener, command-line test flags |
| `Printer.swift` | SNMP registration and the Brother scan protocol |
| `Scanning.swift` | Settings, presets, saving, OCR, upright detection |
| `Discovery.swift` | Bonjour printer discovery; staying registered across sleep and network changes |
| `AutoSize.swift` | Auto-detect size: finding the edges of what's on the glass |
| `Folders.swift` | Scan folder access in the sandbox (bookmarks, permission prompt) |
| `App.swift` | Menu bar item and Settings window |
| `PushScan.entitlements` | App Sandbox entitlements |
| `make-icon.swift` | Draws `icon-1024.png` |

## Security

PushScan listens on UDP 54925 (all interfaces) for the printer's Scan button and makes outgoing
connections to the printer (SNMP 161, TCP 54921). It has no listening TCP ports.

- Button messages are only acted on (and echoed) when they come from the chosen printer's address,
  and name this Mac; scans only ever connect to the chosen printer, never to the sender.
- Messages from other devices are counted and logged at most once a minute. The log is capped at
  about 5 MB (older lines move to PushScan.old.log).
- Replies and scans from the printer are limited: page dimensions up to 14 in, 200 MB per page,
  100 pages, 1 GB per scan. Each page must be a single JPEG no bigger than the area asked for,
  checked from its header before anything decodes it.
- Saved JPEGs are rebuilt from only the image segments (no metadata, comments or trailing data),
  with PushScan's own orientation and resolution. PDFs are generated by PushScan and contain only
  the images and an invisible text layer: no scripts, actions, links, forms or attachments.
- Once a printer has been chosen, Bonjour discovery never switches to another one by itself.
- File names suggested from a document's text are limited to letters, numbers, spaces, `-`, `&`
  and `'`, at most 60 characters.

- Runs in the **App Sandbox** with the **Hardened Runtime**: it can reach the network, its own
  container and the scan folders chosen in its Open panel (remembered with security-scoped
  bookmarks, asked for once per Mac), and nothing else in the user's account.

Settings and the log live in the app's container:
`~/Library/Containers/local.pushscan.agent/Data/Library/` (`Preferences/local.pushscan.agent.plist`,
`Logs/PushScan.log`; the menu has Open Log). Earlier versions' settings and log move there on the
first run (`container-migration.plist`).

Brother's protocol itself has no encryption or authentication: scans cross the network as plain
data, and registration uses the printer's fixed SNMP community.

## Licence

[MIT](LICENSE). The scan protocol code follows
[brother-scand](https://github.com/darsto/brother-scand), also MIT; see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

PushScan is an independent project. It is not made, endorsed or supported by Brother.
Brother and iPrint&Scan are trademarks of their owners.
