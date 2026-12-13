# Using PushScan

## Presets

| | Document | Photo |
| --- | --- | --- |
| Printer buttons | File, OCR, Email | Image |
| Saved as | PDF | JPEG or PNG |
| Default resolution | 300 dpi | 600 dpi |
| Default size | Auto-detect | Auto-detect |
| Searchable text | On | No |
| Named from its contents | On | No |

Each preset has its own tab in Settings, where you can change these as well as colour or greyscale,
quality and the folder to save in.

The **Email** button also starts a new message with the scan attached.

## Size

**Auto-detect** scans the whole glass and crops to what's on it. Documents are snapped to a standard
paper size; photos are cropped to their own edges. If no edges are found, the whole glass is kept.
If the crop is wrong, pick a fixed size instead.

## File names

With **Name it from the contents** on, PushScan reads the first page and Apple's on-device model
suggests a short name. Nothing is sent to a server. If that isn't available, the scan uses the file
name set in Settings. **Add the date and time to file names** is on the General tab.

## Folders

PushScan runs in the macOS App Sandbox, so it can only save in folders you choose. Use **Choose…** on
the Document or Photo tab to change one. Both presets start with `~/Documents/Scans`.

## Other settings

- **General:** what happens after a scan, notifications, start at login, and the menu bar icon. If you
  hide the icon, open PushScan from Applications to get Settings back.
- **Printer:** the name shown on the printer (up to 15 characters), the printer's address, and
  Find Printers.

## Uninstalling

Quit PushScan, then move it from Applications to the Trash. To remove its settings and log too, delete
`~/Library/Containers/local.pushscan.agent`. Your scans are not touched.
