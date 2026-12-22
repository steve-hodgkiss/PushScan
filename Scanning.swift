// Settings, running a scan, and saving the result.

import AppKit
import CoreText
import ImageIO
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif
import UserNotifications

private let logLock = NSLock()
private var logWrites = 0
let logFilePath = NSHomeDirectory() + "/Library/Logs/PushScan.log"

func log(_ message: String) {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    logLock.lock()
    print("[\(f.string(from: Date()))] \(message)")
    logWrites += 1
    let check = logWrites % 100 == 0
    logLock.unlock()
    if check { rotateLogIfNeeded() }
}

/// Keeps the log under about 5 MB: when it's bigger, it becomes PushScan.old.log and a new one starts.
func rotateLogIfNeeded(limit: Int = 5 << 20) {
    guard isatty(STDOUT_FILENO) == 0,
          let size = (try? FileManager.default.attributesOfItem(atPath: logFilePath))?[.size] as? Int,
          size > limit else { return }
    logLock.lock()
    defer { logLock.unlock() }
    fflush(stdout)
    let old = NSHomeDirectory() + "/Library/Logs/PushScan.old.log"
    try? FileManager.default.removeItem(atPath: old)
    try? FileManager.default.moveItem(atPath: logFilePath, toPath: old)
    freopen(logFilePath, "a", stdout)
    freopen(logFilePath, "a", stderr)
    setvbuf(stdout, nil, _IOLBF, 0)
}

// MARK: - Settings (UserDefaults domain local.pushscan.agent)

/// What's being scanned. Each preset has its own scan and save settings.
/// On the printer, File, OCR and Email use Document; Image uses Photo.
/// The raw values name the stored settings, so they stay as they are; `title` is what's shown,
/// using the printer's own words.
enum Preset: String, CaseIterable, Identifiable {
    case document = "Document", photo = "Photo"
    var id: String { rawValue }
    var title: String { self == .document ? "File" : "Image" }

    /// The settings key for this preset, e.g. "Document.Resolution".
    func key(_ name: String) -> String { "\(rawValue).\(name)" }

    static func forButton(_ button: String?) -> Preset { button == "IMAGE" ? .photo : .document }
}

/// Per-preset setting names (used as Preset.key(...)).
enum PresetKey {
    static let colour = "Colour", resolution = "Resolution", paper = "Paper", format = "Format"
    static let quality = "Quality", searchable = "Searchable", turnUpright = "TurnUpright"
    static let folder = "Folder", pattern = "NamePattern", counter = "NameCounter"
    /// Before 1.9: a fixed name, and whether to name documents from their contents.
    static let prefix = "Prefix", smartName = "SmartName"
}

/// Settings shared by both presets.
enum Key {
    static let printerHost = "PrinterHost", printerService = "PrinterService", displayName = "DisplayName"
    /// Before 1.9: whether to add the date and time to every file name.
    static let addDate = "AddDate"
    static let afterScan = "AfterScan", notify = "Notify", menuBarIcon = "ShowMenuBarIcon"
}

enum Settings {
    static var d: UserDefaults { .standard }

    static func registerDefaults() {
        let doc = Preset.document, photo = Preset.photo
        d.register(defaults: [
            Key.printerHost: "",
            Key.displayName: String((Host.current().localizedName ?? "Mac").prefix(15)),
            Key.afterScan: "open",
            Key.notify: true,
            Key.menuBarIcon: true,

            doc.key(PresetKey.colour): true,
            doc.key(PresetKey.resolution): 300,
            doc.key(PresetKey.paper): "auto",
            doc.key(PresetKey.format): "pdf",
            doc.key(PresetKey.quality): "scanned",
            doc.key(PresetKey.searchable): true,
            doc.key(PresetKey.turnUpright): true,
            doc.key(PresetKey.folder): "~/Documents/Scans",
            doc.key(PresetKey.pattern): NamePattern.defaultPattern,

            photo.key(PresetKey.colour): true,
            photo.key(PresetKey.resolution): 600,
            photo.key(PresetKey.paper): "auto",
            photo.key(PresetKey.format): "jpeg",
            photo.key(PresetKey.quality): "scanned",
            photo.key(PresetKey.searchable): false,
            photo.key(PresetKey.turnUpright): false,
            photo.key(PresetKey.folder): "~/Documents/Scans",
        ])
        migrateToNamePatterns()
    }

    /// 1.9 replaced the fixed name, "Name it from the contents" and "Add the date and time"
    /// with a name pattern per preset. Build each pattern from the old settings, if any were changed.
    private static func migrateToNamePatterns() {
        let stored = d.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "local.pushscan.agent") ?? [:]
        let oldKeys = [Key.addDate] + Preset.allCases.flatMap { [$0.key(PresetKey.prefix), $0.key(PresetKey.smartName)] }
        guard oldKeys.contains(where: { stored[$0] != nil }) else { return }
        let addDate = stored[Key.addDate] as? Bool ?? true
        // One pattern for both now: {{name}} gives "Photo" for Image scans, as before.
        let p = Preset.document
        if stored[p.key(PresetKey.pattern)] == nil {
            let prefix = nonEmpty(stored[p.key(PresetKey.prefix)] as? String) ?? "Scan"
            let smart = stored[p.key(PresetKey.smartName)] as? Bool ?? true
            let pattern = (smart ? "{{name}}" : prefix) + (addDate ? " {{date}} at {{time}}" : "")
            d.set(pattern, forKey: p.key(PresetKey.pattern))
            log("File names now use the pattern “\(pattern)”.")
        }
        for key in oldKeys { d.removeObject(forKey: key) }
    }

    /// The printer's address, or "" until one is found or chosen.
    static var printerHost: String { nonEmpty(d.string(forKey: Key.printerHost)) ?? "" }
    /// The name listed on the printer's screen: at most 15 characters, none of ; " =
    static var displayName: String {
        let raw = nonEmpty(d.string(forKey: Key.displayName)) ?? "Mac"
        return String(raw.filter { $0 != ";" && $0 != "\"" && $0 != "=" }.prefix(15))
    }

    /// The scan folder. "~" means the real home folder, not the app's container.
    /// Since 1.9 File and Image scans share one folder, one name pattern and one counter,
    /// all stored under the Document keys; the parameter is kept so callers needn't care.
    static func folder(_ p: Preset) -> URL {
        URL(fileURLWithPath: expandHome(nonEmpty(d.string(forKey: Preset.document.key(PresetKey.folder))) ?? "~/Documents/Scans"))
    }
    static var pattern: String {
        nonEmpty(d.string(forKey: Preset.document.key(PresetKey.pattern))) ?? NamePattern.defaultPattern
    }
    /// The number {{n}} gives the next scan (starting at 1).
    static var nextNumber: Int { max(1, d.integer(forKey: Preset.document.key(PresetKey.counter))) }
    /// Uses up the next number and returns it.
    static func takeNumber() -> Int {
        let n = nextNumber
        d.set(n + 1, forKey: Preset.document.key(PresetKey.counter))
        return n
    }
    /// "pdf", "jpeg" or "png". Documents are always PDF.
    static func format(_ p: Preset) -> String { p == .document ? "pdf" : (d.string(forKey: p.key(PresetKey.format)) ?? "jpeg") }
    static func smaller(_ p: Preset) -> Bool { d.string(forKey: p.key(PresetKey.quality)) == "smaller" }
    static func flag(_ p: Preset, _ name: String) -> Bool { d.bool(forKey: p.key(name)) }

    /// Scan the whole glass and crop to what's on it.
    static func autoSize(_ p: Preset) -> Bool { (d.string(forKey: p.key(PresetKey.paper)) ?? "auto") == "auto" }

    static func options(_ p: Preset) -> ScanOptions {
        let paper: (Double, Double)? = switch d.string(forKey: p.key(PresetKey.paper)) {
            case "a4": (8.27, 11.69)
            case "a5": (5.83, 8.27)
            case "letter": (8.5, 11.0)
            case "photo": (6.0, 4.0)
            default: nil
        }
        return ScanOptions(dpi: d.integer(forKey: p.key(PresetKey.resolution)),
                           colour: d.bool(forKey: p.key(PresetKey.colour)), paper: paper)
    }

    fileprivate static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        return t
    }
}

// MARK: - App state shown in the menu and Settings

final class AppState: ObservableObject {
    static let shared = AppState()
    @Published var status = "Starting…"
    @Published var printerReady = false
    /// The printer hasn't been found for a while (see `printerLostDelay`), so the menu bar icon shows it.
    @Published var printerLost = false
    @Published var scanning = false
    /// 0–1 while scanning: receiving the page fills 90%, saving (and OCR) the rest.
    @Published var progress = 0.0
    @Published var lastScan: URL?
}

let printerLostDelay = 60

func onMain(_ work: @escaping (AppState) -> Void) {
    DispatchQueue.main.async { work(AppState.shared) }
}

// MARK: - Registration

private let registrationQueue = DispatchQueue(label: "registration")
private var lastRegistrationMessage = ""

private var retryScheduled = false

/// Registers with the printer in the background; logs only when the outcome changes.
/// If the printer can't be found at its address, looks for it on the network. If registering
/// fails, tries again every 20 seconds until it works.
func register(force: Bool = false) {
    registrationQueue.async {
        var host = Settings.printerHost
        let name = Settings.displayName
        if host.isEmpty || resolveIPv4(host) == nil {
            onMain { if !$0.scanning { $0.status = "Looking for the printer…" } }
            if let found = rediscoverPrinter() { host = found }
        }
        let problem = host.isEmpty ? "No printer chosen yet: use Find Printers in Settings." : registerWithPrinter(host: host, name: name)
        if problem == nil { TrustedPrinter.set(resolveIPv4(host)) }
        let message = problem ?? "Registered \"\(name)\" with the printer at \(host)."
        if force || message != lastRegistrationMessage {
            log(message)
            if problem != nil { PrinterTrace.registration.writeToLog() }
        }
        lastRegistrationMessage = message
        onMain { state in
            state.printerReady = problem == nil
            if !state.scanning { state.status = problem ?? "Ready — listed as “\(name)” on the printer" }
        }
        if problem != nil && !retryScheduled {
            retryScheduled = true
            registrationQueue.asyncAfter(deadline: .now() + 20) {
                retryScheduled = false
                register()
            }
        }
    }
}

// MARK: - Running a scan

let scanQueue = DispatchQueue(label: "scan")
private let scanLock = NSLock()
private var scanInProgress = false
private var pressWaiting = false
/// How long a button press waits for the scan before it. After this the page may have been taken away.
private let longestWait: TimeInterval = 120

/// Scans and saves with a preset. `button` is the printer function pressed (FILE, IMAGE, OCR,
/// EMAIL), or nil when the scan was started from the Mac.
func startScan(_ preset: Preset, button: String? = nil, printerIP: String? = nil, interactive: Bool = true) {
    scanLock.lock()
    if scanInProgress {
        // A press on the printer waits its turn, one at a time so pressing twice doesn't scan twice.
        let wait = button != nil && interactive && !pressWaiting
        if wait { pressWaiting = true }
        scanLock.unlock()
        guard let button, wait else { log("Already scanning, so that was ignored."); return }
        log("Scan button pressed: \(button). It'll start when the current scan has finished.")
        let pressed = Date()
        scanQueue.async {
            // The scan before this one has finished by now.
            scanLock.lock(); pressWaiting = false; scanLock.unlock()
            guard Date().timeIntervalSince(pressed) <= longestWait else {
                log("The \(button) button was pressed too long ago, so it wasn't scanned.")
                notify(title: "Scan not started", body: "The scan before it took too long. Press Scan on the printer again.", file: nil)
                return
            }
            // On this queue already, so nothing else can have started in between except from here.
            scanLock.lock(); scanInProgress = true; scanLock.unlock()
            runScan(preset, button: button, printerIP: printerIP, interactive: true)
            scanLock.lock(); scanInProgress = false; scanLock.unlock()
        }
        return
    }
    scanInProgress = true
    scanLock.unlock()

    let work = {
        runScan(preset, button: button, printerIP: printerIP, interactive: interactive)
        scanLock.lock(); scanInProgress = false; scanLock.unlock()
    }
    if interactive { scanQueue.async(execute: work) } else { work() }
}

private func runScan(_ preset: Preset, button: String?, printerIP: String?, interactive: Bool) {
    log((button.map { "Scan button pressed: \($0)" } ?? "Scan started from the Mac") + " (\(preset.rawValue))")
    onMain { $0.progress = 0; $0.scanning = true; $0.status = "Scanning to \(preset.title.lowercased())…" }
    let progress: (Double) -> Void = { fraction in onMain { $0.progress = fraction * 0.9 } }
    var printerFailed = false
    do {
        guard let ip = printerIP ?? resolveIPv4(Settings.printerHost) ?? rediscoverPrinter().flatMap(resolveIPv4) else {
            throw ScanError(description: Settings.printerHost.isEmpty ? "No printer chosen yet: use Find Printers in Settings."
                                                                      : "Can't find the printer at \(Settings.printerHost).")
        }
        let options = Settings.options(preset)
        printerFailed = true   // until the scan has arrived
        let result: (pages: [Data], dpi: Int)
        do {
            result = try brotherScan(printerIP: ip, options: options, progress: progress)
        } catch let error as ScanError where error.description.contains("stopped responding") && button == nil {
            // Usually the printer is still finishing a previous scan: wait and try once more.
            log("\(error) Trying again…")
            PrinterTrace.scan.writeToLog()
            Thread.sleep(forTimeInterval: 5)
            result = try brotherScan(printerIP: ip, options: options, progress: progress)
        }
        printerFailed = false
        onMain { $0.progress = 0.92 }
        var pages = result.pages
        if Settings.autoSize(preset) {
            pages = pages.enumerated().map { i, page in
                guard let crop = autoCropped(page, dpi: result.dpi, mode: preset == .photo ? .photo : .document) else {
                    log("Page \(i + 1): kept the whole glass (no clear edges found, or it fills the glass).")
                    return page
                }
                log("Page \(i + 1): detected \(crop.size).")
                return crop.data
            }
        }
        let url = try save(pages, dpi: result.dpi, preset: preset, button: button)
        let n = result.pages.count
        log("Saved \(n) page\(n == 1 ? "" : "s") to \(url.path)")
        onMain {
            $0.scanning = false
            $0.lastScan = url
            $0.status = "Saved “\(url.lastPathComponent)”"
        }
        if interactive { afterScan(url, button: button, pages: n) }
    } catch {
        log("Scan failed: \(error)")
        if printerFailed { PrinterTrace.scan.writeToLog() }
        onMain { $0.scanning = false; $0.status = "Scan failed: \(error)" }
        if interactive { notify(title: "Scan failed", body: "\(error)", file: nil) }
    }
}

// MARK: - Saving

/// File names built from a pattern such as "{{name}} {{date}} at {{time}}".
enum NamePattern {
    /// The variables, with the label and description shown in Settings.
    static let variables: [(token: String, label: String, help: String)] = [
        ("{{name}}", "Name", "For documents, what the page is, such as “Amazon Order”, worked out by Apple Intelligence on this Mac (“Scan” if it can't tell). For images, “Photo”."),
        ("{{date}}", "Date", "The date of the scan, such as 2026-12-19."),
        ("{{time}}", "Time", "The time of the scan, such as 11-40-12."),
        ("{{button}}", "Button", "File, OCR, Email or Image: the option chosen on the printer."),
        ("{{n}}", "Number", "A number that goes up by one with each scan: 001, 002 and so on."),
    ]

    static let defaultPattern = "{{name}} {{date}} at {{time}}"

    private static let token = try! NSRegularExpression(pattern: "\\{\\{\\s*([A-Za-z]+)\\s*\\}\\}")

    /// Whether the pattern uses a variable, e.g. uses("{{Name}} x", "name") is true.
    static func uses(_ pattern: String, _ variable: String) -> Bool {
        token.matches(in: pattern, range: NSRange(pattern.startIndex..., in: pattern))
            .contains { Range($0.range(at: 1), in: pattern).map { pattern[$0].lowercased() } == variable }
    }

    /// Fills in the pattern and makes the result safe as a file name. Unknown variables are left as typed.
    static func render(_ pattern: String, preset: Preset, name: String?, button: String?, number: Int, date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB_POSIX")
        func formatted(_ format: String) -> String { f.dateFormat = format; return f.string(from: date) }
        let values: [String: String] = [
            "name": name ?? (preset == .document ? "Scan" : "Photo"),
            "date": formatted("yyyy-MM-dd"),
            "time": formatted("HH-mm-ss"),
            "button": button.map { $0 == "OCR" ? "OCR" : $0.capitalized } ?? preset.title,
            "n": String(format: "%03d", number),
        ]
        var out = pattern
        for m in token.matches(in: pattern, range: NSRange(pattern.startIndex..., in: pattern)).reversed() {
            guard let whole = Range(m.range, in: out), let key = Range(m.range(at: 1), in: pattern),
                  let value = values[pattern[key].lowercased()] else { continue }
            out.replaceSubrange(whole, with: value)
        }
        // No folders, colons or hidden files; tidy the spaces; keep it a sensible length.
        out = out.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        out = out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while out.hasPrefix(".") { out.removeFirst() }
        out = String(out.prefix(200)).trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? (preset == .document ? "Scan" : "Photo") : out
    }
}

/// A file URL in the folder that doesn't overwrite anything.
private func freshURL(_ folder: URL, _ base: String, _ ext: String) -> URL {
    var url = folder.appendingPathComponent("\(base).\(ext)")
    var n = 2
    while FileManager.default.fileExists(atPath: url.path) {
        url = folder.appendingPathComponent("\(base) \(n).\(ext)")
        n += 1
    }
    return url
}

/// JPEG quality used for "Smaller files". The scanner's own JPEGs are about twice this size.
private let smallerQuality = 0.6

/// Saves the pages with the preset's settings. OCR always makes a searchable PDF, and also a
/// plain text file of what it read beside it; the text file is the one returned (and opened).
func save(_ pages: [Data], dpi: Int, preset: Preset, button: String?) throws -> URL {
    let folder = Settings.folder(preset)
    guard FolderAccess.canWrite(preset) else {
        DispatchQueue.main.async { FolderAccess.askIfNeeded() }
        throw ScanError(description: "PushScan isn't allowed to save in \(displayPath(folder.path)) yet. "
                        + "Choose the folder in Settings → \(preset.title), then scan again.")
    }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let format = Settings.format(preset)
    let smaller = Settings.smaller(preset)
    let searchable = format == "pdf" && (button == "OCR" || Settings.flag(preset, PresetKey.searchable))
    let turnUpright = Settings.flag(preset, PresetKey.turnUpright)
    let pattern = Settings.pattern
    var contentName: String?

    // Name documents from what's on the first page, using Apple's on-device model.
    var firstPageText: RecognisedText?
    if format == "pdf" && NamePattern.uses(pattern, "name"),
       let source = CGImageSourceCreateWithData(pages[0] as CFData, nil),
       let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
        onMain { $0.status = "Reading the document…" }
        let text = recogniseText(in: image)
        firstPageText = text
        if let name = suggestName(for: text.lines.map(\.text).joined(separator: "\n")) {
            log("Named it “\(name)” from its contents.")
            contentName = name
        }
    }
    let number = NamePattern.uses(pattern, "n") ? Settings.takeNumber() : 0
    let base = NamePattern.render(pattern, preset: preset, name: contentName, button: button, number: number, date: Date())

    if format == "pdf" {
        let saved = try savePDF(pages, dpi: dpi, searchable: searchable, turnUpright: turnUpright, smaller: smaller,
                                firstPageText: firstPageText, to: freshURL(folder, base, "pdf"))
        guard button == "OCR" else { return saved.url }
        let text = saved.pageTexts.map(plainText).joined(separator: "\n\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            log("No text found on the page, so no text file was made.")
            return saved.url
        }
        var textURL = saved.url.deletingPathExtension().appendingPathExtension("txt")
        if FileManager.default.fileExists(atPath: textURL.path) { textURL = freshURL(folder, base, "txt") }
        try (text + "\n").write(to: textURL, atomically: true, encoding: .utf8)
        log("Saved the text to \(textURL.path)")
        return textURL
    }

    var first: URL?
    for (i, page) in pages.enumerated() {
        let name = pages.count > 1 ? "\(base) (page \(i + 1))" : base
        let url = freshURL(folder, name, format == "png" ? "png" : "jpg")
        guard let source = CGImageSourceCreateWithData(page as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ScanError(description: "Couldn't read the scanned page.")
        }
        let upsideDown = turnUpright && isUpsideDown(image)
        if format == "png" {
            try write(upsideDown ? rotated180(image) : image, to: url, type: "public.png", quality: nil, dpi: dpi)
        } else if smaller {
            try write(upsideDown ? rotated180(image) : image, to: url, type: "public.jpeg", quality: smallerQuality, dpi: dpi)
        } else {
            // Write a rebuilt copy rather than the bytes received: only the image itself, with a
            // small metadata block of our own for the orientation and resolution. No recompression.
            guard let clean = jpegForSaving(page, orientation: upsideDown ? 3 : 1, dpi: dpi) else {
                throw ScanError(description: "Couldn't save \(url.lastPathComponent): the scan isn't a valid JPEG.")
            }
            try clean.write(to: url)
        }
        first = first ?? url
    }
    return first!
}

private func write(_ image: CGImage, to url: URL, type: String, quality: Double?, dpi: Int) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else {
        throw ScanError(description: "Couldn't create \(url.lastPathComponent).")
    }
    var options: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
    if let quality { options[kCGImageDestinationLossyCompressionQuality] = quality }
    CGImageDestinationAddImage(dest, image, options as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw ScanError(description: "Couldn't save \(url.lastPathComponent).") }
}

/// Re-compresses a JPEG at "Smaller files" quality.
private func recompressed(_ image: CGImage) -> CGImage {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return image }
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: smallerQuality] as CFDictionary)
    guard CGImageDestinationFinalize(dest),
          let source = CGImageSourceCreateWithData(data, nil),
          let out = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return image }
    return out
}

private func rotated180(_ image: CGImage) -> CGImage {
    guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
    ctx.translateBy(x: CGFloat(image.width), y: CGFloat(image.height))
    ctx.rotate(by: .pi)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return ctx.makeImage() ?? image
}

/// One PDF page per scanned JPEG, sized from the dpi so it prints at real size.
/// Quartz embeds the JPEG data as-is, so "As scanned" adds no extra compression.
/// When searchable, each page gets an invisible text layer from Vision's text recognition.
/// Pages scanned upside down are turned the right way up (always when searchable).
private func savePDF(_ pages: [Data], dpi: Int, searchable: Bool, turnUpright: Bool, smaller: Bool,
                     firstPageText: RecognisedText? = nil, to url: URL) throws -> (url: URL, pageTexts: [RecognisedText]) {
    guard let context = CGContext(url as CFURL, mediaBox: nil, nil) else {
        throw ScanError(description: "Couldn't create \(url.lastPathComponent).")
    }
    if searchable { onMain { $0.status = "Recognising text…" } }
    var drawn = 0
    var pageTexts: [RecognisedText] = []
    for page in pages {
        guard let source = CGImageSourceCreateWithData(page as CFData, nil),
              let scanned = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
        var box = CGRect(x: 0, y: 0, width: CGFloat(scanned.width) * 72 / CGFloat(dpi),
                         height: CGFloat(scanned.height) * 72 / CGFloat(dpi))
        let text = searchable ? (drawn == 0 ? firstPageText : nil) ?? recogniseText(in: scanned) : nil
        let upsideDown = text?.upsideDown ?? (turnUpright && isUpsideDown(scanned))
        let image = smaller ? recompressed(scanned) : scanned
        context.beginPage(mediaBox: &box)
        context.saveGState()
        if upsideDown {
            context.translateBy(x: box.width, y: box.height)
            context.rotate(by: .pi)
        }
        context.draw(image, in: box)
        context.restoreGState()
        if searchable, let text {
            drawInvisibleText(text.lines, in: box, context: context)
            pageTexts.append(text)
        }
        context.endPage()
        drawn += 1
    }
    context.closePDF()
    guard drawn > 0 else {
        try? FileManager.default.removeItem(at: url)
        throw ScanError(description: "Couldn't read the scanned pages.")
    }
    return (url, pageTexts)
}

/// A page's recognised lines as plain text in reading order: top to bottom, and left to
/// right for lines that sit side by side (columns of a table, a date opposite an address).
func plainText(_ page: RecognisedText) -> String {
    let lines = page.lines.sorted { $0.box.midY > $1.box.midY }
    var rows: [[(text: String, box: CGRect)]] = []
    for line in lines {
        if let last = rows.last?.last, abs(last.box.midY - line.box.midY) < min(last.box.height, line.box.height) / 2 {
            rows[rows.count - 1].append(line)
        } else {
            rows.append([line])
        }
    }
    return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: "    ") }
        .joined(separator: "\n")
}

// MARK: - Naming from the contents

/// A short name such as "Amazon Order" for a document's text, from Apple's on-device model
/// (macOS 26 with Apple Intelligence). Nil when there's too little text or the model isn't available.
func suggestName(for text: String) -> String? {
    let text = String(text.prefix(2000))
    guard text.split(whereSeparator: \.isWhitespace).count >= 5 else { return nil }
    #if canImport(FoundationModels)
    guard #available(macOS 26, *) else { return nil }
    guard case .available = SystemLanguageModel.default.availability else {
        log("Can't name the scan from its contents: Apple Intelligence isn't available.")
        return nil
    }
    let instructions = """
        You name scanned letters and documents. Reply with only a short file name of 2 to 6 words: \
        who it's from, then what it is. Examples: "Amazon Order", "HMRC Tax Code Notice", \
        "Thames Water Bill", "Dr Patel Appointment Letter". Use the organisation's name as written. \
        No dates, no quotes, no punctuation except hyphens, no file extension.
        """
    for attempt in 1...2 {
        let done = DispatchSemaphore(value: 0)
        var reply: String?
        var failure: Error?
        Task.detached {
            do {
                let session = LanguageModelSession(instructions: instructions)
                reply = try await session.respond(to: "Document text:\n\(text)").content
            } catch { failure = error }
            done.signal()
        }
        if done.wait(timeout: .now() + 30) == .timedOut {
            log("Naming the scan took too long; using the usual name.")
            return nil
        }
        if let reply, let name = cleanName(reply) { return name }
        if let failure { log("Couldn't name the scan (attempt \(attempt)): \(failure.localizedDescription)") }
    }
    #endif
    return nil
}

/// Makes a model reply safe and tidy as a file name.
private func cleanName(_ reply: String) -> String? {
    let firstLine = reply.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    let allowed = CharacterSet.alphanumerics.union(.whitespaces).union(CharacterSet(charactersIn: "-&'"))
    let cleaned = String(firstLine.unicodeScalars.filter { allowed.contains($0) })
        .split(separator: " ").prefix(8).joined(separator: " ")
        .trimmingCharacters(in: CharacterSet(charactersIn: " -'"))
    return cleaned.count >= 3 ? String(cleaned.prefix(60)) : nil
}

// MARK: - Text recognition (OCR)

struct RecognisedText {
    /// Each line's text and its box, in 0–1 page coordinates with the origin at the bottom left.
    var lines: [(text: String, box: CGRect)]
    var upsideDown: Bool
}

/// Reads the text on a page with Vision. Vision reads upside-down text too, so we check
/// which way up the characters sit and, if most are upside down, turn the page (and the
/// text boxes) round so the PDF comes out the right way up.
func recogniseText(in image: CGImage) -> RecognisedText {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.recognitionLanguages = Array(Locale.preferredLanguages.prefix(3))
    try? VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])

    var lines: [(String, CGRect)] = []
    var upsideDownVotes = 0, uprightVotes = 0
    for observation in request.results ?? [] {
        guard let best = observation.topCandidates(1).first, !best.string.isEmpty else { continue }
        lines.append((best.string, observation.boundingBox))
        // The first character's box: its top edge is below its bottom edge when upside down.
        let first = best.string.startIndex..<best.string.index(after: best.string.startIndex)
        if let quad = try? best.boundingBox(for: first) {
            if quad.topLeft.y < quad.bottomLeft.y { upsideDownVotes += 1 } else { uprightVotes += 1 }
        }
    }
    let flipped = upsideDownVotes > uprightVotes
    if flipped {
        lines = lines.map { ($0.0, CGRect(x: 1 - $0.1.maxX, y: 1 - $0.1.maxY, width: $0.1.width, height: $0.1.height)) }
    }
    log("Recognised \(lines.count) lines of text\(flipped ? " (page was upside down; turned it round)" : "").")
    return RecognisedText(lines: lines, upsideDown: flipped)
}

/// A quick check of which way up a page is, for scans that don't need a text layer.
/// Vision's fast mode reads upside-down text as gibberish rather than turning it, so
/// read the page both ways up and see which gives more real (correctly spelled) words.
func isUpsideDown(_ image: CGImage) -> Bool {
    func realWords(_ orientation: CGImagePropertyOrientation) -> Int {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        let words = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .flatMap { $0.split(whereSeparator: { !$0.isLetter }) }
            .filter { $0.count >= 3 }
            .map(String.init)
        let check = {
            words.filter { NSSpellChecker.shared.checkSpelling(of: $0, startingAt: 0).location == NSNotFound }.count
        }
        return Thread.isMainThread ? check() : DispatchQueue.main.sync(execute: check)
    }
    let upright = realWords(.up)
    let flipped = realWords(.down)
    // Turn only on a clear majority, so photos and pages with little text are left alone.
    let upsideDown = flipped >= 5 && Double(flipped) > Double(upright) * 1.3
    if upsideDown { log("Page was upside down (\(flipped) vs \(upright) words); turned it round.") }
    return upsideDown
}

/// Draws the text invisibly over the page image, each line stretched to fit its box,
/// so it can be searched, selected and copied but doesn't show.
private func drawInvisibleText(_ lines: [(text: String, box: CGRect)], in page: CGRect, context: CGContext) {
    context.saveGState()
    context.setTextDrawingMode(.invisible)
    for line in lines {
        let rect = CGRect(x: line.box.minX * page.width, y: line.box.minY * page.height,
                          width: line.box.width * page.width, height: line.box.height * page.height)
        guard rect.width > 1, rect.height > 1 else { continue }
        let font = CTFontCreateWithName("Helvetica" as CFString, rect.height * 0.85, nil)
        let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: line.text, attributes: [.font: font]))
        let width = CTLineGetTypographicBounds(ctLine, nil, nil, nil)
        guard width > 0 else { continue }
        context.textMatrix = CGAffineTransform(scaleX: rect.width / CGFloat(width), y: 1)
        context.textPosition = CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.2)
        CTLineDraw(ctLine, context)
    }
    context.restoreGState()
}

// MARK: - After a scan

private func afterScan(_ url: URL, button: String?, pages: Int) {
    DispatchQueue.main.async {
        if button == "EMAIL" {
            // A new message in the default mail app with the scan attached (works in the sandbox).
            if let service = NSSharingService(named: .composeEmail) {
                service.subject = url.deletingPathExtension().lastPathComponent
                service.perform(withItems: [url])
            }
        } else {
            switch Settings.d.string(forKey: Key.afterScan) {
            case "open": NSWorkspace.shared.open(url)
            case "reveal": NSWorkspace.shared.activateFileViewerSelecting([url])
            default: break
            }
        }
        notify(title: "Scan saved", body: "\(url.lastPathComponent) · \(pages) page\(pages == 1 ? "" : "s")", file: url)
    }
}

func notify(title: String, body: String, file: URL?) {
    guard Settings.d.bool(forKey: Key.notify) else { return }
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
        guard granted else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let file { content.userInfo = ["path": file.path] }
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
