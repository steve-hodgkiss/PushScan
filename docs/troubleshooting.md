# Troubleshooting

Start with the log: **PushScan menu → Open Log**. It records each registration, button press and scan.

> The log contains scan file names (which can describe the document), folder paths, your Mac's name
> and local network addresses. Remove anything private before posting it in an issue.

## The Mac isn't listed on the printer

1. Click **Reconnect** in Settings → Printer. (The menu also has **Reconnect to Printer** while PushScan
   isn't connected.)
2. Check **System Settings → Privacy & Security → Local Network** and turn PushScan on.
3. In Settings → Printer, click **Find Printers** and choose yours.
4. Check that the Mac and printer are on the same network. Guest Wi-Fi often blocks devices from
   seeing each other.

PushScan renews its registration every 2 minutes, and again after sleep, a network change or the
printer restarting.

## The Mac is listed, but pressing Scan does nothing

- If the macOS firewall is on, allow incoming connections for PushScan in
  **System Settings → Network → Firewall → Options**.
- "Ignored … from other devices" in the log means the message didn't come from the chosen printer's
  address. Choose the printer again in Settings → Printer.

## PushScan isn't allowed to save in a folder

Choose the folder again with **Choose…** in Settings, then scan again.

## The scan is cropped wrongly

Auto-detect relies on the faint shadow at the paper's edge. Choose a fixed size or **Whole glass**.

## Scans aren't named from their contents

This needs macOS 26 or later with Apple Intelligence turned on, and a page with readable text.

## macOS won't open PushScan

A copy built on another Mac isn't notarised by Apple. Try to open it once, then go to
**System Settings → Privacy & Security** and click **Open Anyway**. Only do this for a copy you trust.
