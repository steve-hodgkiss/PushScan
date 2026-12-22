# Using PushScan

## Documents and photos

PushScan has two sets of scan settings, on the File and Image tabs in Settings, named after the
options on the printer. File, OCR and Email on the printer all use the File settings, and Image uses
the Image ones.

OCR always makes the PDF searchable, even if you've turned that off on the File tab. It also saves
the text it read as a .txt file next to the PDF, and opens that rather than the PDF.

To begin with, they're set up like this:

| | File | Image |
| --- | --- | --- |
| Saved as | PDF | JPEG (or PNG) |
| Resolution | 300 dpi | 600 dpi |
| Size | Auto-detect | Auto-detect |
| Searchable text | Yes | No |

You can change these in Settings, along with colour or greyscale and the quality. Documents are
always PDFs.

If you press Email on the printer, PushScan saves the scan and then starts a new email with it
attached.

## Paper size

Auto-detect scans the whole glass and crops to whatever is on it. Documents are rounded to the nearest
standard paper size, and photos are cropped to their edges. If PushScan can't clearly see an edge, or
cropping would cut off something printed, it leaves the scan uncropped.

It won't get it right every time. If it keeps cropping something badly, choose a fixed size.

## File names

All scans go in one folder and share one file name, set on the General tab in Settings. The name is
a row of pieces. Click Add to put in any of these, or Text… for words of your own such as "at" or
"Invoice":

| | Gives you |
| --- | --- |
| Name | For documents, what the page is, such as "Amazon Order". For images, "Photo". |
| Date | 2026-12-19 |
| Time | 11-40-12 |
| Button | File, OCR, Email or Image |
| Number | A number that goes up with each scan: 001, 002 and so on |

Drag a piece to move it, and click its × to take it out. Click a piece of your own text to change it.
Each of the five can only be used once, and Reset at the bottom of the Add menu puts the name back as
it started.

To begin with it's Name, Date, "at", Time, which gives names like `Amazon Order 2026-12-19 at
11-40-12.pdf` and `Photo 2026-12-19 at 11-40-12.jpg`. If a file with the same name is already there,
PushScan adds a number rather than replace it.

For Name, PushScan reads the first page and comes up with a short name using the language model
built into macOS. This all happens on your Mac. If the model isn't available, or it can't tell, you
get "Scan".

## Changing the folder

Use the Choose… button on the General tab. You can't type a path in, because macOS only lets
PushScan save to folders you've picked yourself.

## Hiding the menu bar icon

You can switch the icon off on the General tab and PushScan will carry on working. To get back to
Settings, open PushScan from your Applications folder.

## Removing PushScan

Quit it from the menu and drag it from Applications to the Bin. Its settings and log are in
`~/Library/Containers/local.pushscan.agent`, which you can delete as well. Your scans stay where they
are.
