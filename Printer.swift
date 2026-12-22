// Talking to the Brother printer: SNMP registration, and scanning over Brother's
// own protocol on TCP 54921. The scan protocol follows the reverse-engineered
// brother-scand project (github.com/darsto/brother-scand, MIT), adjusted to what
// the MFC-J890DW accepts.

import Foundation
import ImageIO

struct ScanError: Error, CustomStringConvertible { let description: String }

func show(_ bytes: [UInt8]) -> String {
    String(decoding: bytes.map { (32...126).contains($0) ? $0 : UInt8(ascii: ".") }, as: UTF8.self)
}

// MARK: - Recent messages, for the log when something fails

/// The last few messages to and from the printer. They're only written to the log when a scan or a
/// registration fails, to help with models I can't test. Never holds any of the scanned page: image
/// data is only counted.
final class PrinterTrace {
    static let scan = PrinterTrace()            // only used on the scan queue
    static let registration = PrinterTrace()    // only used on the registration queue

    private var lines: [String] = []
    private var started = Date()
    private let limit = 40

    func start() { lines = []; started = Date() }

    func note(_ line: String) {
        lines.append(String(format: "  +%.1f s  ", Date().timeIntervalSince(started)) + line)
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
    }

    func writeToLog() {
        guard !lines.isEmpty else { return }
        log("Last messages to and from the printer:\n" + lines.joined(separator: "\n"))
        lines = []
    }

    /// A short reply as text, or as its first few bytes in hex if it isn't mostly text.
    static func describe(_ bytes: [UInt8]) -> String {
        guard !bytes.isEmpty else { return "nothing" }
        let readable = bytes.filter { (32...126).contains($0) || $0 == 0x0a || $0 == 0x0d }.count
        let size = "\(bytes.count) byte\(bytes.count == 1 ? "" : "s")"
        if bytes.count > 3, readable * 10 >= bytes.count * 6 {
            return "“\(show(Array(bytes.prefix(200))))”\(bytes.count > 200 ? "…" : "") (\(size))"
        }
        return hex(bytes.prefix(12)) + (bytes.count > 12 ? "…" : "") + " (\(size))"
    }

    static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

// MARK: - Addresses

func resolveIPv4(_ host: String) -> String? {
    var hints = addrinfo()
    hints.ai_family = AF_INET
    hints.ai_socktype = SOCK_DGRAM
    var result: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, nil, &hints, &result) == 0, let info = result else { return nil }
    defer { freeaddrinfo(result) }
    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
    info.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { p in
        var a = p.pointee.sin_addr
        inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN))
    }
    return String(cString: buf)
}

func socketAddress(_ ip: String, _ port: UInt16) -> sockaddr_in {
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    inet_pton(AF_INET, ip, &addr.sin_addr)
    return addr
}

/// The address of this Mac on the interface that reaches the printer.
func localIP(toward ip: String) -> String? {
    let fd = socket(AF_INET, SOCK_DGRAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var addr = socketAddress(ip, 161)
    let ok = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard ok == 0 else { return nil }
    var local = sockaddr_in()
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &local) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
    }
    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
    inet_ntop(AF_INET, &local.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN))
    return String(cString: buf)
}

// MARK: - Minimal SNMP v1 SET

enum BER {
    static func length(_ n: Int) -> [UInt8] {
        if n < 0x80 { return [UInt8(n)] }
        if n < 0x100 { return [0x81, UInt8(n)] }
        return [0x82, UInt8(n >> 8), UInt8(n & 0xff)]
    }
    static func tlv(_ tag: UInt8, _ value: [UInt8]) -> [UInt8] { [tag] + length(value.count) + value }
    static func integer(_ i: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        var x = i
        repeat { bytes.insert(UInt8(x & 0xff), at: 0); x >>= 8 } while x > 0
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return tlv(0x02, bytes)
    }
    static func string(_ s: String) -> [UInt8] { tlv(0x04, Array(s.utf8)) }
    static func oid(_ s: String) -> [UInt8] {
        let parts = s.split(separator: ".").compactMap { Int($0) }
        var bytes: [UInt8] = [UInt8(40 * parts[0] + parts[1])]
        for v in parts.dropFirst(2) {
            var chunk: [UInt8] = [UInt8(v & 0x7f)]
            var x = v >> 7
            while x > 0 { chunk.insert(UInt8(x & 0x7f) | 0x80, at: 0); x >>= 7 }
            bytes += chunk
        }
        return tlv(0x06, bytes)
    }

    struct Reader {
        let bytes: [UInt8]
        var i = 0
        init(_ b: [UInt8]) { bytes = b }
        mutating func next() -> (tag: UInt8, value: [UInt8])? {
            guard i + 2 <= bytes.count else { return nil }
            let tag = bytes[i]; i += 1
            var len = Int(bytes[i]); i += 1
            if len & 0x80 != 0 {
                // Every reply fits in one UDP packet, so more than two length bytes is malformed
                // (and could overflow Int).
                let n = len & 0x7f
                guard (1...2).contains(n) else { return nil }
                len = 0
                for _ in 0..<n { guard i < bytes.count else { return nil }; len = len << 8 | Int(bytes[i]); i += 1 }
            }
            guard i + len <= bytes.count else { return nil }
            defer { i += len }
            return (tag, Array(bytes[i..<i + len]))
        }
    }
    static func intValue(_ b: [UInt8]) -> Int { b.reduce(0) { $0 << 8 | Int($1) } }
}

/// Sends an SNMP v1 SetRequest with one string value. Returns nil if the printer accepted it, or
/// what happened instead.
func snmpSet(ip: String, community: String, oid: String, value: String) -> String? {
    let requestID = Int.random(in: 1...0x7fff_ffff)
    let varbind = BER.tlv(0x30, BER.oid(oid) + BER.string(value))
    let pdu = BER.tlv(0xA3, BER.integer(requestID) + BER.integer(0) + BER.integer(0) + BER.tlv(0x30, varbind))
    let packet = BER.tlv(0x30, BER.integer(0) + BER.string(community) + pdu)

    let fd = socket(AF_INET, SOCK_DGRAM, 0)
    guard fd >= 0 else { return "couldn't open a socket" }
    defer { close(fd) }
    var problem = "no reply"
    var timeout = timeval(tv_sec: 3, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var addr = socketAddress(ip, 161)

    for _ in 0..<2 {   // one retry
        let sent = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard sent == packet.count else { problem = "couldn't send: \(String(cString: strerror(errno)))"; continue }
        var buf = [UInt8](repeating: 0, count: 1500)
        let n = recv(fd, &buf, buf.count, 0)
        guard n > 0 else { problem = "no reply"; continue }

        let unexpected = "unexpected reply: \(PrinterTrace.describe(Array(buf[0..<n])))"
        var outer = BER.Reader(Array(buf[0..<n]))
        guard let message = outer.next(), message.tag == 0x30 else { return unexpected }
        var fields = BER.Reader(message.value)
        _ = fields.next()   // version
        _ = fields.next()   // community
        guard let response = fields.next(), response.tag == 0xA2 else { return unexpected }
        var r = BER.Reader(response.value)
        guard let id = r.next(), BER.intValue(id.value) == requestID, let error = r.next() else { problem = unexpected; continue }
        let status = BER.intValue(error.value)
        return status == 0 ? nil : "refused, SNMP error \(status)"
    }
    return problem
}

// MARK: - Which printer to trust

/// The chosen printer's IP address, set each time PushScan registers with it. Messages on UDP 54925
/// are only acted on when they come from this address, and scans only ever connect to it.
enum TrustedPrinter {
    private static let lock = NSLock()
    private static var ip: String?
    static var address: String? { lock.lock(); defer { lock.unlock() }; return ip }
    static func set(_ new: String?) { lock.lock(); ip = new; lock.unlock() }
}

// MARK: - Registering for the printer's Scan button

let listenPort: UInt16 = 54925
/// The printer's "Scan to PC" functions and the app numbers Brother uses for them.
let buttonFunctions: [(name: String, appNum: Int)] = [("IMAGE", 1), ("OCR", 3), ("EMAIL", 2), ("FILE", 5)]

/// Tells the printer to list this Mac under "Scan to PC". Registrations last 6 minutes.
/// Returns nil on success, or a message saying what went wrong.
func registerWithPrinter(host: String, name: String) -> String? {
    let trace = PrinterTrace.registration
    trace.start()
    guard let printerIP = resolveIPv4(host) else { return "Can't find the printer at \(host)." }
    guard let myIP = localIP(toward: printerIP) else { return "No network route to the printer at \(printerIP)." }
    var failed: [String] = []
    for f in buttonFunctions {
        let value = "TYPE=BR;BUTTON=SCAN;USER=\"\(name)\";FUNC=\(f.name);HOST=\(myIP):\(listenPort);APPNUM=\(f.appNum);DURATION=360;CC=1;"
        let problem = snmpSet(ip: printerIP, community: "internal", oid: "1.3.6.1.4.1.2435.2.3.9.2.11.1.1.0", value: value)
        trace.note("Sent: \(value) Answer: \(problem ?? "accepted")")
        if problem != nil { failed.append(f.name) }
    }
    return failed.isEmpty ? nil : "The printer at \(printerIP) didn't accept the registration."
}

// MARK: - Scanning over TCP 54921

/// Opens a TCP connection, giving up after `timeout` seconds. Left to itself, macOS waits over a
/// minute for a printer that's switched off.
func connectSocket(ip: String, port: UInt16, timeout: TimeInterval) -> Result<Int32, POSIXError> {
    let s = socket(AF_INET, SOCK_STREAM, 0)
    func fail(_ code: Int32) -> Result<Int32, POSIXError> {
        if s >= 0 { close(s) }
        return .failure(POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO))
    }
    guard s >= 0 else { return fail(errno) }
    let flags = fcntl(s, F_GETFL)
    guard flags >= 0, fcntl(s, F_SETFL, flags | O_NONBLOCK) == 0 else { return fail(errno) }
    var addr = socketAddress(ip, port)
    let started = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    if started != 0 {
        guard errno == EINPROGRESS else { return fail(errno) }
        var waiting = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
        let ready = poll(&waiting, 1, Int32(timeout * 1000))
        guard ready > 0 else { return fail(ready == 0 ? ETIMEDOUT : errno) }
        var problem: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(s, SOL_SOCKET, SO_ERROR, &problem, &size) == 0 else { return fail(errno) }
        guard problem == 0 else { return fail(problem) }
    }
    // Back to normal for the rest of the scan, which waits for each reply.
    guard fcntl(s, F_SETFL, flags) == 0 else { return fail(errno) }
    return .success(s)
}

/// A TCP connection with a byte buffer and per-read timeouts.
final class BrotherConnection {
    let fd: Int32
    var buffer: [UInt8] = []
    private let trace = PrinterTrace.scan

    /// Tries up to five times, for 15 seconds at most: the printer can turn a connection away for a
    /// moment while it finishes something else.
    init(ip: String, port: UInt16) throws {
        let deadline = Date().addingTimeInterval(15)
        var lastError: Int32 = 0
        for attempt in 0..<5 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.2 * Double(attempt)) }
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { break }
            switch connectSocket(ip: ip, port: port, timeout: min(3, left)) {
            case .success(let s):
                fd = s
                trace.note("Connected to \(ip) port \(port)")
                return
            case .failure(let error):
                lastError = error.code.rawValue
                trace.note("Couldn't connect to \(ip) port \(port): \(String(cString: strerror(lastError)))")
            }
        }
        if [ETIMEDOUT, EHOSTUNREACH, EHOSTDOWN, ENETUNREACH].contains(lastError) {
            throw ScanError(description: "Can't reach the printer. Is it switched on?")
        }
        throw ScanError(description: "Couldn't connect to the printer's scan port: \(String(cString: strerror(lastError))).")
    }
    deinit { close(fd) }

    func send(_ bytes: [UInt8]) throws {
        var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBufferPointer { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
            guard n > 0 else { throw ScanError(description: "Lost the connection to the printer.") }
            sent += n
        }
    }

    /// Reads more data into the buffer. False on timeout or when the printer closed the connection.
    @discardableResult
    func fill(timeout: Int) -> Bool {
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var chunk = [UInt8](repeating: 0, count: 65536)
        let n = recv(fd, &chunk, chunk.count, 0)
        guard n > 0 else {
            trace.note(n == 0 ? "The printer closed the connection" : "Nothing more within \(timeout) s")
            return false
        }
        buffer += chunk[0..<n]
        return true
    }

    /// Reads until `done(buffer)` holds, or throws after `timeout` seconds of silence.
    func read(timeout: Int, what: String, until done: ([UInt8]) -> Bool) throws {
        while !done(buffer) {
            guard fill(timeout: timeout) else {
                trace.note("Waiting for the \(what), had: \(PrinterTrace.describe(buffer))")
                throw ScanError(description: "The printer stopped responding (\(what)).")
            }
        }
        trace.note("Received \(what): \(PrinterTrace.describe(buffer))")
    }
}

func paramLines(_ params: [(String, String)]) -> [UInt8] {
    Array(params.filter { !$0.1.isEmpty }.map { "\($0.0)=\($0.1)\n" }.joined().utf8)
}

/// Finds the resolution reply "00 LEN 00 digits,…, 00" anywhere in the buffer; returns its body.
func findResolutionReply(_ b: [UInt8]) -> Range<Int>? {
    var i = 0
    while i + 4 <= b.count {
        let isDigit = (0x30...0x39).contains(b[i + 3])
        if b[i] == 0x00, b[i + 2] == 0x00, isDigit, b[i + 1] >= 8 {
            let end = i + 3 + Int(b[i + 1])
            if end > b.count { return nil }   // not all here yet
            if b[end - 1] == 0x00 { return (i + 3)..<end }
        }
        i += 1
    }
    return nil
}

/// Limits on what's accepted from the scanner, well above anything a real scan needs.
enum ScanLimits {
    static let maxInches = 14.0                  // longest side of anything that can be scanned
    static let maxPageBytes = 200 << 20          // a 600 dpi colour page is about 13 MB
    static let maxPages = 100
    static let maxTotalBytes = 1 << 30
}

/// Checks a page is a single JPEG no bigger than the area asked for, by reading only its header,
/// before anything decodes it, and returns it rebuilt from only the parts needed to show the image.
func checkScannedPage(_ data: Data, maxWidth: Int, maxHeight: Int) throws -> Data {
    let bad = ScanError(description: "The printer sent a page that isn't a valid scan, so it wasn't saved.")
    guard let clean = sanitisedJPEG([UInt8](data)).map({ Data($0) }),
          let source = CGImageSourceCreateWithData(clean as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
          CGImageSourceGetType(source) as String? == "public.jpeg",
          CGImageSourceGetCount(source) == 1,
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let w = properties[kCGImagePropertyPixelWidth] as? Int,
          let h = properties[kCGImagePropertyPixelHeight] as? Int else { throw bad }
    guard (1...maxWidth).contains(w), (1...maxHeight).contains(h) else {
        log("Rejected a \(w)×\(h) page: larger than the \(maxWidth)×\(maxHeight) asked for.")
        throw bad
    }
    if clean.count != data.count { log("Removed \((data.count - clean.count) / 1024) KB of extra data from a page.") }
    return clean
}

/// A clean JPEG with a minimal Exif block holding just the orientation (1 upright, 3 upside down)
/// and resolution, placed after the JFIF header. Nil if the JPEG isn't well formed.
func jpegForSaving(_ jpeg: Data, orientation: UInt16, dpi: Int) -> Data? {
    guard let clean = sanitisedJPEG([UInt8](jpeg)) else { return nil }
    func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    func u32(_ v: Int) -> [UInt8] { u16(v >> 16) + u16(v & 0xFFFF) }
    // Big-endian TIFF: header, one IFD with 4 entries, then the two resolution fractions.
    var tiff: [UInt8] = Array("MM".utf8) + u16(42) + u32(8) + u16(4)
    tiff += u16(0x0112) + u16(3) + u32(1) + u16(Int(orientation)) + u16(0)   // Orientation
    tiff += u16(0x011A) + u16(5) + u32(1) + u32(62)                            // XResolution → offset 62
    tiff += u16(0x011B) + u16(5) + u32(1) + u32(70)                            // YResolution → offset 70
    tiff += u16(0x0128) + u16(3) + u32(1) + u16(2) + u16(0)                    // ResolutionUnit: inches
    tiff += u32(0)                                                              // no next IFD
    tiff += u32(dpi) + u32(1) + u32(dpi) + u32(1)
    let body = Array("Exif".utf8) + [0, 0] + tiff
    let app1: [UInt8] = [0xFF, 0xE1] + u16(body.count + 2) + body
    // After SOI and the JFIF header (if there is one).
    var at = 2
    if clean.count > 6, clean[2] == 0xFF, clean[3] == 0xE0 { at = 4 + (Int(clean[4]) << 8 | Int(clean[5])) }
    return Data(clean[..<at] + app1 + clean[at...])
}

/// Rebuilds a JPEG from just the segments needed to draw it (JFIF header with the resolution, quantisation
/// and Huffman tables, frame and scan headers, the image data and the end marker), leaving out metadata,
/// comments and anything after the end. Nil if it isn't a well-formed baseline or progressive JPEG.
func sanitisedJPEG(_ d: [UInt8]) -> [UInt8]? {
    guard d.count > 4, d[0] == 0xFF, d[1] == 0xD8 else { return nil }
    let keep: Set<UInt8> = [0xE0, 0xDB, 0xC0, 0xC1, 0xC2, 0xC4, 0xDD, 0xDA]
    var out: [UInt8] = [0xFF, 0xD8]
    var i = 2
    while i + 1 < d.count {
        guard d[i] == 0xFF else { return nil }
        let marker = d[i + 1]
        if marker == 0xFF { i += 1; continue }                      // fill byte
        if marker == 0xD9 { return out + [0xFF, 0xD9] }               // end of image: stop here
        guard i + 4 <= d.count else { return nil }
        let length = Int(d[i + 2]) << 8 | Int(d[i + 3])
        guard length >= 2, i + 2 + length <= d.count else { return nil }
        let end = i + 2 + length
        if marker == 0xDA {
            // Image data follows the scan header, up to the next marker that isn't byte stuffing
            // (FF 00), a restart marker (FF D0–D7) or a fill byte.
            var j = end
            while j + 1 < d.count {
                let next = d[j + 1]
                if d[j] == 0xFF, next != 0x00, next != 0xFF, !(0xD0...0xD7).contains(next) { break }
                j += 1
            }
            guard j + 1 < d.count else { return nil }
            out += d[i..<j]
            i = j
            continue
        }
        if keep.contains(marker) { out += d[i..<end] }
        i = end
    }
    return nil
}

struct ScanOptions {
    var dpi: Int
    var colour: Bool
    /// Page size in inches; nil scans the whole glass.
    var paper: (width: Double, height: Double)?
}

/// Scans every page in the feeder, or one page from the glass. Returns JPEG pages and their dpi.
/// Works both after a press of the printer's Scan button and when started from the Mac.
/// `progress` is called with 0–1 as image data arrives (an estimate: the printer doesn't say how big the JPEG
/// will be, so it uses the bytes per pixel of the last scan in the same colour mode).
func brotherScan(printerIP: String, options: ScanOptions, progress: ((Double) -> Void)? = nil) throws -> (pages: [Data], dpi: Int) {
    let trace = PrinterTrace.scan
    trace.start()
    let conn = try BrotherConnection(ip: printerIP, port: 54921)

    // 1. Greeting: "+OK 200" (or "-NG 401" when busy).
    try conn.read(timeout: 5, what: "greeting") { $0.contains(0x0a) }
    guard conn.buffer.first == UInt8(ascii: "+") else {
        throw ScanError(description: "The printer is busy (\(show(conn.buffer).trimmingCharacters(in: .whitespaces))).")
    }
    conn.buffer.removeAll()

    // 2. Ask for the panel's settings (ESC K). The MFC-J890DW answers with a single
    //    status byte (0xD0); other models send "ID=value" lines. We use our own
    //    settings either way. Its replies can also lag one step behind (even across
    //    connections), so don't rely on what arrives here: take whatever comes.
    try conn.send([0x1b, 0x4b, 0x0a, 0x80])
    trace.note("Sent ESC K")
    if conn.fill(timeout: 2) { trace.note("Received: \(PrinterTrace.describe(conn.buffer))") }
    conn.buffer.removeAll()

    // 3. Resolution inquiry (ESC I). Reply: 00 LEN 00 "dpiX,dpiY,?,?,maxWidth,?,maxHeight," 00,
    //    possibly after a late status byte, so look for it rather than expect it first.
    let mode = options.colour ? "CGRAY" : "GRAY64"
    let inquiry = paramLines([("R", "\(options.dpi),\(options.dpi)"), ("M", mode), ("D", "SIN")])
    try conn.send([0x1b, 0x49, 0x0a] + inquiry + [0x80])
    trace.note("Sent ESC I: \(show(inquiry))")
    var reply: Range<Int>?
    try conn.read(timeout: 5, what: "resolution reply") { buffer in
        reply = findResolutionReply(buffer)
        return reply != nil
    }
    let numbers = String(decoding: conn.buffer[reply!].filter { $0 != 0 }, as: UTF8.self)
        .split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    conn.buffer.removeFirst(reply!.upperBound)
    // Give a late reply time to arrive now, so it isn't mistaken for image data.
    if conn.buffer.isEmpty { conn.fill(timeout: 1) }
    conn.buffer.removeAll()
    guard numbers.count >= 7 else { throw ScanError(description: "The printer sent an unexpected reply.") }
    let (dpiX, dpiY) = (numbers[0], numbers[1])
    var width = numbers[4], height = numbers[6]
    // Don't trust the reply's numbers further than a real scanner could need.
    guard (50...2400).contains(dpiX), (50...2400).contains(dpiY),
          (1...Int(ScanLimits.maxInches * Double(dpiX))).contains(width),
          (1...Int(ScanLimits.maxInches * Double(dpiY))).contains(height) else {
        throw ScanError(description: "The printer sent an unexpected reply (\(numbers.prefix(7).map(String.init).joined(separator: ","))).")
    }
    if let paper = options.paper {
        width = min(width, Int(paper.width * Double(dpiX)))
        height = min(height, Int(paper.height * Double(dpiY)))
    }

    // 4. Start (ESC X). This parameter set is what the MFC-J890DW accepts.
    let start: [(String, String)] = [
        ("R", "\(dpiX),\(dpiY)"), ("M", mode), ("C", "JPEG"), ("J", "MID"), ("B", "50"), ("N", "50"),
        ("A", "0,0,\(width),\(height)"), ("S", "NORMAL_SCAN"), ("P", "0"), ("G", "0"), ("L", "128"),
    ]
    try conn.send([0x1b, 0x58, 0x0a] + paramLines(start) + [0x80])
    trace.note("Sent ESC X: \(show(paramLines(start)))")
    log("Scanning at \(dpiX) dpi, \(options.colour ? "colour" : "greyscale"), \(width)×\(height)…")

    // 5. Image stream. Each chunk has a 12-byte header:
    //    [0] 0x64 image data | 0x82 end of page,  [1..2] 0x0007,  [10..11] payload length (LE).
    //    A lone 0x80 (or silence) between pages means there are no more pages.
    var pages: [Data] = []
    var page = Data()
    var inPage = false
    var total = 0
    var chunks = 0, skipped = 0, sawStream = false
    defer {
        if skipped > 0 { trace.note("Skipped \(skipped) bytes before the first image data") }
        if !page.isEmpty { trace.note("Stopped partway through page \(pages.count + 1), \(page.count) bytes in \(chunks) chunk\(chunks == 1 ? "" : "s")") }
    }
    let ratioKey = "BytesPerPixel.\(options.colour ? "Colour" : "Grey").\(dpiX)"
    let ratio = UserDefaults.standard.double(forKey: ratioKey)
    let expected = Double(width * height) * (ratio > 0 ? ratio : (options.colour ? 0.35 : 0.15))
    var lastReported = -1.0
    func report() {
        let fraction = min(0.97, Double(page.count) / expected)
        if fraction - lastReported >= 0.01 { lastReported = fraction; progress?(fraction) }
    }
    progress?(0)
    while true {
        if conn.buffer.isEmpty {
            guard conn.fill(timeout: inPage ? 30 : 60) else { break }
            continue
        }
        let id = conn.buffer[0]
        if !sawStream {
            // Only the size of a header, so none of the picture itself.
            sawStream = true
            trace.note("The scan data starts: \(PrinterTrace.hex(conn.buffer.prefix(12)))")
        }
        if id == 0x80 { trace.note("Received 80: no more pages"); break }
        if id == 0x64 {
            if conn.buffer.count < 12 { guard conn.fill(timeout: 30) else { break }; continue }
            let length = Int(conn.buffer[10]) | Int(conn.buffer[11]) << 8
            if conn.buffer.count < 12 + length { guard conn.fill(timeout: 30) else { break }; continue }
            page.append(contentsOf: conn.buffer[12..<12 + length])
            conn.buffer.removeFirst(12 + length)
            inPage = true
            chunks += 1
            guard page.count <= ScanLimits.maxPageBytes else {
                throw ScanError(description: "The printer sent far more data than a page needs, so the scan was stopped.")
            }
            report()
        } else if id == 0x82 {
            // End of page. Its header is 10 or 12 bytes; take 10 when a new chunk or 0x80 follows at byte 10.
            if conn.buffer.count < 10 { guard conn.fill(timeout: 5) else { break }; continue }
            if conn.buffer.count < 12 { conn.fill(timeout: 1) }
            let b = conn.buffer
            let ten = b.count == 10 || b[10] == 0x80 || (b.count > 12 && (b[10] == 0x64 || b[10] == 0x82) && b[11] == 0x07 && b[12] == 0x00)
            conn.buffer.removeFirst(ten ? 10 : min(12, b.count))
            trace.note("End of page \(pages.count + 1), \(page.count) bytes in \(chunks) chunk\(chunks == 1 ? "" : "s")")
            chunks = 0
            if !page.isEmpty {
                let clean = try checkScannedPage(page, maxWidth: width + 64, maxHeight: height + 64)
                pages.append(clean)
                total += clean.count
                guard pages.count <= ScanLimits.maxPages, total <= ScanLimits.maxTotalBytes else {
                    throw ScanError(description: "The printer sent more pages than expected, so the scan was stopped.")
                }
                log("Got page \(pages.count) (\(page.count / 1024) KB).")
                // Learn the bytes per pixel for next time's progress estimate, ignoring pages that are
                // nearly empty or implausibly dense, and blending with what was learnt before.
                let measured = Double(clean.count) / Double(width * height)
                if (0.05...1.5).contains(measured) {
                    UserDefaults.standard.set(ratio > 0 ? (ratio + measured) / 2 : measured, forKey: ratioKey)
                }
                lastReported = -1
                progress?(0)
            }
            page = Data()
            inPage = false
        } else if !inPage && pages.isEmpty && page.isEmpty {
            // A stray byte before the first image (a late reply): skip it.
            conn.buffer.removeFirst()
            skipped += 1
        } else if conn.buffer.count == 1 {
            throw ScanError(description: String(format: "The printer reported error 0x%02X.", id))
        } else {
            // Just the first byte: what follows could be part of the picture.
            trace.note(String(format: "Expected a header but got %02X, with %d bytes waiting", id, conn.buffer.count))
            throw ScanError(description: "The printer sent unexpected data.")
        }
    }
    if !page.isEmpty {
        pages.append(try checkScannedPage(page, maxWidth: width + 64, maxHeight: height + 64))
    }
    guard !pages.isEmpty else { throw ScanError(description: "The printer didn't send any pages.") }
    return (pages, dpiY)
}
