# Using PushScan

## Documents and photos

PushScan has two sets of scan settings, one for documents and one for photos. Image on the printer
uses the photo settings. File, OCR and Email use the document ones.

To begin with, they're set up like this:

| | Documents | Photos |
| --- | --- | --- |
| Saved as | PDF | JPEG (or PNG) |
| Resolution | 300 dpi | 600 dpi |
| Size | Auto-detect | Auto-detect |
| Searchable text | Yes | No |
| Named from the contents | Yes | No |

You can change these in Settings, along with colour or greyscale, the quality and where scans are
saved. Documents are always PDFs.

If you press Email on the printer, PushScan saves the scan and then starts a new email with it
attached.

## Paper size

Auto-detect scans the whole glass and crops to whatever is on it. Documents are rounded to the nearest
standard paper size, and photos are cropped to their edges. If PushScan can't find any edges, it
keeps the whole glass.

It won't get it right every time. If it keeps cropping something badly, choose a fixed size.

## File names

With "Name it from the contents" switched on, PushScan reads the first page and comes up with a short
name using the language model built into macOS. This all happens on your Mac. If the model isn't
available, you get the ordinary file name from Settings.

To add the date and time to every file name, use the setting on the General tab.

## Changing the folder

Use the Choose… button on the Document or Photo tab. You can't type a path in, because macOS only lets
PushScan save to folders you've picked yourself.

## Hiding the menu bar icon

You can switch the icon off on the General tab and PushScan will carry on working. To get back to
Settings, open PushScan from your Applications folder.

## Removing PushScan

Quit it from the menu and drag it from Applications to the Bin. Its settings and log are in
`~/Library/Containers/local.pushscan.agent`, which you can delete as well. Your scans stay where they
are.
