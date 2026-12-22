# PushScan

PushScan is a small Mac menu bar app that gets the Scan button on a Brother printer working again.

Brother's own iPrint&Scan Push Scan Tool is Intel-only, so it needs Rosetta on a newer Mac. PushScan
does the same job natively on Apple silicon, and you don't need any of Brother's software installed.
Press Scan on the printer, pick your Mac, and the scan turns up in a folder.

<img src="docs/screenshot.png" width="540" alt="PushScan's Settings window on the General tab, showing the scans folder and the file name made up of Name, Date and Time">

Documents are saved as searchable PDFs. Pages scanned upside down are turned the right way up, and
the file is named after what's in it if your Mac has Apple Intelligence. Photos are saved as JPEG or
PNG. Either way the scan is cropped to whatever was on the glass, unless you'd rather set a size.

## Will it work with my printer?

I've only tried it with my own, an MFC-J890DW. Other Brother network printers with a "Scan to PC"
option may well work, but I can't promise. If you try one, please open an issue and tell me how you
got on.

You'll need a Mac with Apple silicon, on the same network as the printer. The app is built for
macOS 13 and later, though I've only run it on macOS 27. Naming files from their contents needs
macOS 26 or later.

## Installing

Download the DMG from the [latest release](https://github.com/steve-hodgkiss/PushScan/releases/latest),
open it and drag PushScan onto the Applications folder.

The first time you open it, macOS will say it can't check PushScan for malware. That's because I
haven't paid for an Apple developer account, which Apple requires before it will check an app. Click
Done, open System Settings, go to Privacy & Security, scroll down and click Open Anyway. You only have
to do this once.

If you'd rather not, you can [build it yourself](docs/development.md) instead.

The first time it runs, macOS asks whether PushScan can find devices on your network. Say yes, or it
won't be able to see the printer. PushScan then asks where to save scans, and suggests
`~/Documents/Scans`.

It should find the printer by itself. If you have more than one Brother scanner, pick the right one
in Settings, on the Printer tab.

## Scanning

On the printer, choose Scan, then Scan to PC, then your Mac's name. File and Email give you a PDF,
OCR gives you a searchable PDF and a text file of what's on the page, and Image gives you a photo.

You can also start a scan from the Mac: click the PushScan icon in the menu bar and choose
Scan to File or Scan to Image.

## More information

- [Using PushScan](docs/usage.md)
- [Troubleshooting](docs/troubleshooting.md)
- [Security](docs/security.md)
- [How it talks to the printer](docs/protocol.md)
- [Building and changing it](docs/development.md)

## Reporting bugs

Have a look at [Troubleshooting](docs/troubleshooting.md) and the
[existing issues](https://github.com/steve-hodgkiss/PushScan/issues) first. If neither helps,
[open a new issue](https://github.com/steve-hodgkiss/PushScan/issues/new) and tell me:

- which printer you have
- your macOS and PushScan versions (choose About PushScan from the menu bar icon)
- what you did and what went wrong
- whether you started the scan from the printer or the Mac

The log usually helps too. Click Open Log on the Printer tab in Settings and copy the lines from
around the time it happened. Issues are public, and the log includes file names, folder paths, your
Mac's name and network addresses, so take out anything you'd rather keep to yourself. Please don't
attach scans of personal documents.

If you've found a security problem, don't open an issue. Use "Report a vulnerability" on the
[Security tab](https://github.com/steve-hodgkiss/PushScan/security) so it stays private until it's
fixed.

## Licence

PushScan is released under the [MIT licence](LICENSE). The scanning code is based on
[brother-scand](https://github.com/darsto/brother-scand), which worked out Brother's protocol and is
also MIT licensed. Its licence is in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

This project has nothing to do with Brother, and they don't support it. Brother and iPrint&Scan are
their trademarks.
