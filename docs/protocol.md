# How PushScan talks to the printer

These notes describe what PushScan does with an MFC-J890DW. The protocol is not officially documented;
the scan part follows [brother-scand](https://github.com/darsto/brother-scand). Other models may differ.
The code is in `Printer.swift` and `main.swift`.

## 1. Registering (SNMP, UDP 161)

PushScan sends an SNMP v1 SetRequest to the printer for each function, with community `internal` and
OID `1.3.6.1.4.1.2435.2.3.9.2.11.1.1.0`. The value is a string:

```text
TYPE=BR;BUTTON=SCAN;USER="My Mac";FUNC=FILE;HOST=192.0.2.10:54925;APPNUM=5;DURATION=360;CC=1;
```

| FUNC | APPNUM |
| --- | --- |
| IMAGE | 1 |
| EMAIL | 2 |
| OCR | 3 |
| FILE | 5 |

`DURATION` is in seconds, so a registration lasts 6 minutes. PushScan renews it every 2.

## 2. The Scan button (UDP 54925)

When someone picks this Mac on the printer, the printer sends a message containing `BUTTON=SCAN`, the
`USER` name and the `FUNC`. PushScan echoes it back unchanged to acknowledge it. The same message can
arrive more than once, so repeats within 10 seconds are ignored.

When the printer starts up it sends a message containing `NODENAME=`. It has forgotten every
registration by then, so PushScan registers again.

## 3. Scanning (TCP 54921)

1. PushScan connects and sends `ESC K` to ask for the printer's current settings.
2. It sends `ESC I` with the resolution and colour mode it wants. The printer replies with the
   resolution it will use and the largest area it can scan.
3. It sends `ESC X` with the scan settings, including the area and JPEG compression, to start.
4. The page arrives as JPEG data in chunks. Each has a 12-byte header: `0x64` first, and the payload
   length in the last two bytes (little-endian).
5. `0x82` ends a page. `0x80` means there are no more pages.

## Security

The protocol has no encryption or authentication. The README's Security section lists the checks
PushScan makes on what it receives.
