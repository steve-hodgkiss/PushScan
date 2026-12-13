# Development

PushScan is plain Swift compiled with `swiftc`. There is no Xcode project and there are no package
dependencies.

```bash
./build.sh       # builds ~/Library/Caches/PushScan-build/PushScan.app
./make-dmg.sh    # also packages it as PushScan-<version>.dmg
```

The app is built outside the source folder because iCloud Drive adds file attributes that break code
signing. The version number is in the Info.plist section of `build.sh`.

## Signing

Builds are ad-hoc signed, with the Hardened Runtime and the sandbox entitlements in
`PushScan.entitlements`. That is enough on the Mac that built it. On other Macs, macOS asks for
confirmation in Privacy & Security, because the app isn't notarised.

## Command-line tests

Run these with the executable inside the app, `PushScan.app/Contents/MacOS/PushScan`.

| Option | What it does |
| --- | --- |
| `--register` | Registers with the printer once and exits |
| `--scan-now [photo\|FILE\|OCR\|IMAGE\|EMAIL]` | Scans and saves, as that preset or button would |
| `--autosize-test <image> <dpi> <document\|photo> [out]` | Shows what Auto-detect would keep |
| `--ocr-test <image>` | Times text recognition |
| `--render-settings <folder>` | Draws each Settings tab to a PNG |

The sandbox applies here too: test images and output folders must be inside
`~/Library/Containers/local.pushscan.agent/Data`.

There is no automated test suite. Test changes to the protocol code with a real printer, and say which
model you used.

## Checks on GitHub

- **Build** compiles and packages the app on every pull request, and checks its signature and sandbox.
- **CodeQL** scans the Swift code for security bugs on every pull request and weekly.
- **Dependabot** updates the GitHub Actions these use.
