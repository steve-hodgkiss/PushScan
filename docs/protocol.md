# How PushScan talks to the printer

Brother doesn't publish this protocol. The scanning part comes from
[brother-scand](https://github.com/darsto/brother-scand), and the rest is what works with an
MFC-J890DW. Other models may do things differently. The code is in `Printer.swift` and `main.swift`.

## Getting on the printer's list

To appear under Scan to PC, PushScan sends the printer an SNMP v1 SetRequest on UDP 161. The community
is `internal` and the OID is `1.3.6.1.4.1.2435.2.3.9.2.11.1.1.0`. The value is a string like this:

```text
TYPE=BR;BUTTON=SCAN;USER="My Mac";FUNC=FILE;HOST=192.0.2.10:54925;APPNUM=5;DURATION=360;CC=1;
```

It sends one for each function:

| FUNC | APPNUM |
| --- | --- |
| IMAGE | 1 |
| EMAIL | 2 |
| OCR | 3 |
| FILE | 5 |

`DURATION` is in seconds, so the printer forgets about the Mac after six minutes. PushScan sends them
again every two.

## When someone presses Scan

The printer sends a message to UDP 54925 containing `BUTTON=SCAN`, the `USER` name and the `FUNC`.
PushScan sends the same message straight back to say it got it. The printer sometimes repeats itself,
so an identical message within 10 seconds is ignored.

The printer also sends a message containing `NODENAME=` when it's switched on. By then it has forgotten
every Mac on its list, so PushScan signs in again.

## Scanning

This part uses TCP 54921.

1. PushScan sends `ESC K` to ask for the printer's current settings.
2. It sends `ESC I` with the resolution and colour mode it wants. The printer answers with the
   resolution it will use and the largest area it can scan.
3. It sends `ESC X` with the area, JPEG compression and so on, which starts the scan.
4. The page comes back as JPEG data in chunks. Each chunk has a 12-byte header that starts with `0x64`
   and ends with the length of the data, two bytes, little-endian.
5. `0x82` marks the end of a page, and `0x80` means there aren't any more.
