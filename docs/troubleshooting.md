# Troubleshooting

It's worth looking at the log first. Click Open Log on the Printer tab in Settings. Every
registration, button press and scan is in there, usually with a reason if something failed.

If the printer itself was the problem, the log also shows the last few messages PushScan sent it and
what came back. Please include those if you open an issue.

## The menu bar icon has a red box

PushScan hasn't been able to find the printer for a minute or more. It may just be switched off. The box
goes back to normal once the printer is found again.

## My Mac isn't listed on the printer

Open Settings, go to the Printer tab and click Reconnect. If that doesn't do it:

- Check PushScan is switched on in System Settings, under Privacy & Security > Local Network.
- Click Find Printers and choose yours from the list.
- Make sure the Mac and the printer are on the same network. Guest Wi-Fi often stops devices seeing
  each other.

PushScan signs in to the printer again every two minutes, and whenever the Mac wakes up, the network
changes or the printer is switched on.

## My Mac is listed, but nothing happens when I press Scan

The macOS firewall may be blocking it. Look in System Settings, under Network > Firewall > Options,
and allow incoming connections for PushScan.

If the log says it ignored messages from other devices, the printer's address has probably changed.
Choose the printer again on the Printer tab.

## It says it isn't allowed to save

Pick the folder again with the Choose… button on the General tab in Settings, then scan again.

## The scan is cropped in the wrong place

Auto-detect looks for the faint shadow along the edge of the paper, and sometimes there isn't much of
one. Choose a fixed size, or Whole glass.

## Documents aren't being named from their contents

You need macOS 26 or later with Apple Intelligence switched on, and the page has to have some readable
text on it.

## macOS won't open the app

Apple hasn't checked PushScan, so macOS blocks it the first time. If you trust where you got it from,
try to open it once, then go to Privacy & Security in System Settings and click Open Anyway.
