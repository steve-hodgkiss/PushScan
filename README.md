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

## Build

```bash
./build.sh       # builds ~/Library/Caches/PushScan-build/PushScan.app (ad-hoc signed)
./make-dmg.sh    # builds PushScan-<version>.dmg
```

Needs the Xcode command line tools. Built outside iCloud Drive because its extended attributes
break code signing.

## Files

| File | What's in it |
| --- | --- |
| `main.swift` | Entry point, button listener, command-line test flags |
| `Printer.swift` | SNMP registration and the Brother scan protocol |
| `Scanning.swift` | Settings, presets, saving, OCR, upright detection |
| `App.swift` | Menu bar item and Settings window |
| `make-icon.swift` | Draws `icon-1024.png` |
