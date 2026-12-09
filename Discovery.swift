// Finding printers on the local network (Bonjour), and keeping the registration alive
// across sleep, wake and network changes.

import AppKit
import Network

// MARK: - Discovery

/// A printer or scanner found on the network.
struct FoundPrinter: Identifiable, Hashable {
    var id: String { name }
    let name: String        // Bonjour name, e.g. "Brother MFC-J890DW"
    var host: String        // e.g. "inkjet.local"
    var model: String
    /// Advertises Brother's network scan service (_scanner._tcp on port 54921), which PushScan uses.
    var supportsScanButton: Bool
}

/// Browses Bonjour for scanners and printers. Runs on the main run loop.
final class PrinterDiscovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    static let shared = PrinterDiscovery()

    @Published private(set) var printers: [FoundPrinter] = []
    @Published private(set) var searching = false

    private static let types = ["_scanner._tcp.", "_uscan._tcp.", "_ipp._tcp.", "_pdl-datastream._tcp."]
    private var browsers: [NetServiceBrowser] = []
    private var resolving: [NetService] = []
    private var found: [String: FoundPrinter] = [:]
    private var waiting: [([FoundPrinter]) -> Void] = []

    /// Searches for `seconds`, then calls `done` with what was found (Brother scanners first).
    /// Call on the main thread.
    func search(seconds: Double = 4, done: (([FoundPrinter]) -> Void)? = nil) {
        if let done { waiting.append(done) }
        guard !searching else { return }
        searching = true
        // Keep showing the last results while searching, and update the list once at the end:
        // changing it as each printer turns up resizes the Settings window and makes it flash.
        found = [:]
        for type in Self.types {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.searchForServices(ofType: type, inDomain: "local.")
            browsers.append(browser)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [self] in
            browsers.forEach { $0.stop() }
            resolving.forEach { $0.stop() }
            browsers = []
            resolving = []
            let result = found.values.sorted {
                $0.supportsScanButton != $1.supportsScanButton ? $0.supportsScanButton : $0.name < $1.name
            }
            if result != printers { printers = result }
            searching = false
            let callbacks = waiting
            waiting = []
            callbacks.forEach { $0(result) }
        }
    }

    /// Searches from a background thread and waits for the result.
    static func searchAndWait(seconds: Double = 4) -> [FoundPrinter] {
        precondition(!Thread.isMainThread)
        let done = DispatchSemaphore(value: 0)
        var result: [FoundPrinter] = []
        DispatchQueue.main.async {
            shared.search(seconds: seconds) { result = $0; done.signal() }
        }
        _ = done.wait(timeout: .now() + seconds + 3)
        return result
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        resolving.append(service)
        service.resolve(withTimeout: 3)
    }

    func netServiceDidResolveAddress(_ service: NetService) {
        guard let rawHost = service.hostName else { return }
        let host = rawHost.hasSuffix(".") ? String(rawHost.dropLast()) : rawHost
        var txt: [String: String] = [:]
        if let data = service.txtRecordData() {
            for (key, value) in NetService.dictionary(fromTXTRecord: data) {
                txt[key.lowercased()] = String(decoding: value, as: UTF8.self)
            }
        }
        let isBrotherScanner = service.type.hasPrefix("_scanner._tcp")
            && ((txt["mfg"] ?? "") + (txt["ty"] ?? "") + service.name).localizedCaseInsensitiveContains("brother")
        var printer = found[service.name]
            ?? FoundPrinter(name: service.name, host: host, model: txt["ty"] ?? txt["mdl"] ?? service.name, supportsScanButton: false)
        printer.supportsScanButton = printer.supportsScanButton || isBrotherScanner
        if let model = txt["ty"], !model.isEmpty { printer.model = model }
        found[service.name] = printer
    }
}

// MARK: - Choosing a printer

/// Uses this printer from now on.
func choosePrinter(_ printer: FoundPrinter) {
    Settings.d.set(printer.host, forKey: Key.printerHost)
    Settings.d.set(printer.name, forKey: Key.printerService)
    log("Using the printer “\(printer.name)” at \(printer.host).")
    register(force: true)
}

private var reportedPrinters: Set<String> = []

/// When no printer has been chosen yet (first setup), picks the only Brother scanner on the network.
/// Once one is chosen, it never switches by itself: anything on the network can claim to be a Brother
/// scanner. If the chosen printer can't be reached and another is found, it says so instead.
/// Returns the new address when it chose one. Call off the main thread.
func rediscoverPrinter() -> String? {
    let scanners = PrinterDiscovery.searchAndWait().filter(\.supportsScanButton)
    let current = Settings.printerHost

    if current.isEmpty {
        guard scanners.count == 1 else {
            log(scanners.isEmpty ? "No Brother scanners found on the network."
                                 : "Found \(scanners.count) Brother scanners; choose one in Settings → Printer.")
            return nil
        }
        let printer = scanners[0]
        Settings.d.set(printer.host, forKey: Key.printerHost)
        Settings.d.set(printer.name, forKey: Key.printerService)
        log("Found the printer “\(printer.name)” at \(printer.host) and chose it.")
        return printer.host
    }

    let others = scanners.filter { $0.host != current }
    if let other = others.first, !reportedPrinters.contains(other.host) {
        reportedPrinters.insert(other.host)
        log("Can't reach the printer at \(current). Found “\(other.name)” at \(other.host); not switching without asking.")
        notify(title: "Can't reach your printer",
               body: "PushScan found “\(other.name)” at \(other.host). To use it, choose it in Settings → Printer.",
               file: nil)
    }
    return nil
}

// MARK: - Staying registered

/// Registrations last 6 minutes, so renew every 2. The timer uses wall-clock time, so a renewal that
/// fell due while the Mac was asleep happens as soon as it wakes. Waking and network changes
/// (new Wi-Fi, new IP address) also register again straight away.
final class RegistrationKeeper {
    static let shared = RegistrationKeeper()
    private let timer = DispatchSource.makeTimerSource(queue: .global())
    private let pathMonitor = NWPathMonitor()
    private var lastPath: String?

    func start() {
        timer.schedule(wallDeadline: .now() + 120, repeating: 120, leeway: .seconds(5))
        timer.setEventHandler { register() }
        timer.resume()

        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            log("Woke from sleep; registering with the printer again.")
            // The network can take a few seconds to come back after waking.
            for delay in [2.0, 10.0, 30.0] {
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) { register() }
            }
        }

        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            // Describe the path by its status and interfaces; register again when that changes.
            let description = "\(path.status) " + path.availableInterfaces.map(\.name).joined(separator: ",")
            defer { self.lastPath = description }
            guard self.lastPath != nil, description != self.lastPath, path.status == .satisfied else { return }
            log("Network changed; registering with the printer again.")
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { register() }
        }
        pathMonitor.start(queue: .global())
    }
}
