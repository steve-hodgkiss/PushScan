// PushScan — a native (Apple silicon) stand-in for Brother's iPrint&Scan Push Scan Tool.
//
// 1. Registers this Mac with the printer over SNMP so it shows up under "Scan to PC".
//    Registrations expire, so they are renewed every few minutes.
// 2. Listens on UDP 54925 for the printer's "button pressed" message and echoes it back.
// 3. Scans over Brother's own protocol (TCP 54921) and saves the result as set in Settings.
//
// Runs as a menu bar app (started at login by ~/Library/LaunchAgents/local.pushscan.agent.plist).
// Settings live in the defaults domain local.pushscan.agent.
//
// Test modes:  PushScan --register        register once and exit
//              PushScan --scan-now [photo|FILE|OCR|IMAGE|EMAIL]
//                                         scan now with that preset (or as that printer button would), save, and exit

import AppKit
import ImageIO
import SwiftUI

// When opened from Finder (not a terminal), write output to ~/Library/Logs/PushScan.log.
if isatty(STDOUT_FILENO) == 0 {
    let logPath = NSHomeDirectory() + "/Library/Logs/PushScan.log"
    freopen(logPath, "a", stdout)
    freopen(logPath, "a", stderr)
}
setvbuf(stdout, nil, _IOLBF, 0)
Settings.registerDefaults()

let args = CommandLine.arguments
if args.contains("--register") {
    print(registerWithPrinter(host: Settings.printerHost, name: Settings.displayName) ?? "Registered.")
    exit(0)
}
if let i = args.firstIndex(of: "--ocr-test"), args.count > i + 1 {
    // Times text recognition on an image file.
    let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[i + 1]) as CFURL, nil)!
    let start = Date()
    let text = recogniseText(in: CGImageSourceCreateImageAtIndex(source, 0, nil)!)
    print(String(format: "%.1f s", Date().timeIntervalSince(start)), text.lines.prefix(4).map(\.text))
    exit(0)
}
if let i = args.firstIndex(of: "--render-settings"), args.count > i + 1 {
    // Draws each Settings tab to a PNG in the given folder, to check the layout.
    _ = NSApplication.shared
    PrinterDiscovery.shared.search(seconds: 4)
    RunLoop.main.run(until: Date() + 5)
    let tabs: [(String, AnyView)] = [("document", AnyView(PresetSettings(preset: .document))),
                                     ("photo", AnyView(PresetSettings(preset: .photo))),
                                     ("general", AnyView(GeneralSettings())), ("printer", AnyView(PrinterSettings()))]
    for (name, view) in tabs {
        let host = NSHostingView(rootView: view.frame(width: 520).fixedSize(horizontal: false, vertical: true))
        host.setFrameSize(host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(args[i + 1])/\(name).png"))
    }
    for p in [0.0, 0.4, 0.9] {
        let icon = menuBarIcon(progress: p)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 80, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 80, height: 80).fill()
        icon.draw(in: NSRect(x: 0, y: 0, width: 80, height: 80))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(args[i + 1])/icon-\(Int(p * 100)).png"))
    }
    exit(0)
}
if let i = args.firstIndex(of: "--autosize-test"), args.count > i + 3 {
    // --autosize-test <image.jpg> <dpi> <document|photo> [out.jpg]: shows what Auto-detect would keep.
    let data = try! Data(contentsOf: URL(fileURLWithPath: args[i + 1]))
    let mode: AutoSizeMode = args[i + 3] == "photo" ? .photo : .document
    if let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
       let found = detectContent(in: image, dpi: Int(args[i + 2]) ?? 300, mode: mode) {
        print("\(image.width)×\(image.height) → \(found.size): \(found.rect)")
        if args.count > i + 4, let crop = autoCropped(data, dpi: Int(args[i + 2]) ?? 300, mode: mode) {
            try! crop.data.write(to: URL(fileURLWithPath: args[i + 4]))
        }
    } else {
        print("Nothing to crop: keeps the whole glass.")
    }
    exit(0)
}
if let i = args.firstIndex(of: "--scan-now") {
    // Optional: "photo", or a printer button name (FILE, IMAGE, OCR, EMAIL) to act as that button would.
    let arg = args.count > i + 1 ? args[i + 1].uppercased() : ""
    let button = ["FILE", "IMAGE", "OCR", "EMAIL"].contains(arg) ? arg : nil
    startScan(arg == "PHOTO" ? .photo : Preset.forButton(button), button: button, interactive: false)
    exit(0)
}

// MARK: - Listening for the printer's Scan button

private var lastPress: (packet: [UInt8], time: Date)?
private var lastHello: Date?

func handle(packet: [UInt8], from printerIP: String) {
    let text = show(packet)

    // When the printer starts up it announces itself ("IP=…;NODENAME=…"): it has forgotten every
    // registration, so register again straight away rather than waiting for the next renewal.
    // Its network services can take a moment to be ready, so try twice.
    if text.contains("NODENAME=") && !text.contains("BUTTON=SCAN") {
        if let last = lastHello, Date().timeIntervalSince(last) < 30 { return }
        lastHello = Date()
        log("The printer has just started up; registering with it again.")
        for delay in [2.0, 10.0] {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { register(force: true) }
        }
        return
    }

    guard text.contains("BUTTON=SCAN") else { return }
    // The printer may send the same message more than once.
    if let last = lastPress, last.packet == packet, Date().timeIntervalSince(last.time) < 10 { return }
    lastPress = (packet, Date())

    var function = "FILE"
    if let r = text.range(of: #"FUNC=([A-Z]+)"#, options: .regularExpression) {
        function = String(text[r].dropFirst(5))
    }
    startScan(Preset.forButton(function), button: function, printerIP: printerIP)
}

/// Binds UDP 54925; false if another copy of PushScan already has it.
func startListener() -> Bool {
    let fd = socket(AF_INET, SOCK_DGRAM, 0)
    var addr = socketAddress("0.0.0.0", listenPort)
    let bound = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard fd >= 0, bound == 0 else { close(fd); return false }
    Thread.detachNewThread {
        var buf = [UInt8](repeating: 0, count: 2048)
        while true {
            var from = sockaddr_in()
            var fromLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &fromLength) }
            }
            guard n > 0 else { continue }
            let packet = Array(buf[0..<n])
            // Acknowledge by echoing the message back, as Brother's tool does.
            _ = withUnsafePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, packet, packet.count, 0, $0, fromLength) }
            }
            var ipBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &from.sin_addr, &ipBuffer, socklen_t(INET_ADDRSTRLEN))
            let senderIP = String(cString: ipBuffer)
            log("Printer \(senderIP) says: \(show(packet))")
            DispatchQueue.main.async { handle(packet: packet, from: senderIP) }
        }
    }
    return true
}

// MARK: - Start

guard startListener() else {
    // PushScan is already running (it starts at login): ask it to show Settings instead.
    DistributedNotificationCenter.default().postNotificationName(showSettingsNotification, object: nil, userInfo: nil,
                                                                 deliverImmediately: true)
    exit(0)
}

log("PushScan starting. Printer: \(Settings.printerHost.isEmpty ? "not chosen yet" : Settings.printerHost). Documents to \(Settings.folder(.document).path), photos to \(Settings.folder(.photo).path).")
// Register once the app is running: finding the printer on the network needs the main run loop.
DispatchQueue.main.async { register() }
RegistrationKeeper.shared.start()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
