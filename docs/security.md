# Security

PushScan listens for messages from the local network while it's running, so it performs input
validation on received messages.

Brother's protocol isn't secure in itself as it's a plain text protocol, so someone on your network
with the right tools could see a scan as it's sent.

## What it listens to

It listens on one port, UDP 54925, for the printer's Scan button. It also connects out to the printer
on UDP 161 and TCP 54921.

- A button press only counts if it comes from the address of the printer you chose and has this Mac's
  name in it.
- PushScan only ever scans from that printer, wherever the message came from.
- A printer announcing that it has just started up is accepted from any address. All it does is make
  PushScan sign in to your chosen printer again, at most once every 30 seconds.
- Once you've chosen a printer, PushScan won't switch to a different one without you selecting it.

## What it accepts from the printer

- Pages can be up to 14 inches long and 200 MB each. A scan stops at 100 pages or 1 GB.
- Each page has to be a single JPEG, no bigger than the area PushScan asked for. This is checked before
  the picture is opened.
- JPEGs are rebuilt with only the parts needed to show the picture. Anything hidden in the file or added
  to the end is dropped.
- PDFs are made by PushScan and contain the pages and the recognised text. There are no scripts, links,
  forms or attachments. The text file from OCR holds nothing but the recognised text.
- Names suggested from a document can only contain letters, numbers, spaces and `-`, `&` or `'`, and
  are cut off at 60 characters.
- In file names, `/` and `:` become `-`, a name can't start with a dot (so it can't be hidden), and
  it's cut off at 200 characters. An existing file is never replaced.

## What it can get at on your Mac

PushScan runs in Apple's App Sandbox with the Hardened Runtime switched on. It can use the network, its
own private folder and the scan folders you've chosen. It can't read the rest of your files.

Settings and the log are kept in `~/Library/Containers/local.pushscan.agent/Data/Library/`. The log is
limited to about 5 MB, after which it's moved to `PushScan.old.log` and a new one is started.

When a scan or registration fails, the last few messages to and from the printer go in the log. They
include your Mac's name and network address, but none of the scanned page.
