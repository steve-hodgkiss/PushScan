// Scan folders in the App Sandbox.
//
// A sandboxed app can only write to its own container and to folders the user has chosen in an
// Open panel. PushScan keeps a security-scoped bookmark for each preset's folder, so access lasts
// across restarts, and asks once (per Mac) when it doesn't have access yet.

import AppKit

/// The user's real home folder. Inside the sandbox NSHomeDirectory() is the app's container.
let realHome: String = {
    if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir { return String(cString: dir) }
    return NSHomeDirectory()
}()

/// "~/Documents/Scans" → "/Users/name/Documents/Scans", using the real home folder.
func expandHome(_ path: String) -> String {
    path == "~" ? realHome : path.hasPrefix("~/") ? realHome + path.dropFirst() : path
}

/// "/Users/name/Documents/Scans" → "~/Documents/Scans".
func displayPath(_ path: String) -> String {
    let full = expandHome(path)
    return full == realHome ? "~" : full.hasPrefix(realHome + "/") ? "~" + full.dropFirst(realHome.count) : full
}

enum FolderAccess {
    private static let lock = NSLock()
    private static var granted: [String: URL] = [:]   // folder path → URL being accessed

    private static func bookmarkKey(_ p: Preset) -> String { p.key("FolderBookmark") }
    private static func bookmarkPathKey(_ p: Preset) -> String { p.key("FolderBookmarkPath") }

    /// At launch: start using the folders the user has already chosen.
    static func restore() {
        for preset in Preset.allCases {
            guard let data = Settings.d.data(forKey: bookmarkKey(preset)) else { continue }
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                                     relativeTo: nil, bookmarkDataIsStale: &stale) else {
                log("The saved permission for the \(preset.rawValue) folder no longer works.")
                Settings.d.removeObject(forKey: bookmarkKey(preset))
                continue
            }
            start(url)
            if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                                       relativeTo: nil) {
                Settings.d.set(fresh, forKey: bookmarkKey(preset))
            }
            // If the chosen folder was moved or renamed (its old path is gone), follow it.
            let setting = Settings.folder(preset).path
            if url.path != setting, !FileManager.default.fileExists(atPath: setting),
               Settings.d.string(forKey: bookmarkPathKey(preset)) == setting {
                Settings.d.set(displayPath(url.path), forKey: preset.key(PresetKey.folder))
                Settings.d.set(url.path, forKey: bookmarkPathKey(preset))
                log("The \(preset.rawValue) folder moved to \(displayPath(url.path)); following it.")
            }
        }
    }

    /// After the user chose `url` in an Open panel: remember it for these presets.
    static func grant(_ url: URL, for presets: [Preset]) {
        guard let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                               relativeTo: nil) else {
            log("Couldn't remember permission for \(url.path).")
            return
        }
        start(url)
        for preset in presets {
            Settings.d.set(data, forKey: bookmarkKey(preset))
            Settings.d.set(url.path, forKey: bookmarkPathKey(preset))
            Settings.d.set(displayPath(url.path), forKey: preset.key(PresetKey.folder))
        }
        log("Allowed to save \(presets.map(\.rawValue).joined(separator: " and ")) scans in \(displayPath(url.path)).")
    }

    private static func start(_ url: URL) {
        lock.lock(); defer { lock.unlock() }
        guard granted[url.path] == nil else { return }
        if url.startAccessingSecurityScopedResource() { granted[url.path] = url }
    }

    /// True if PushScan can save into the preset's folder: one the user chose (or a folder inside it),
    /// or one inside the app's own container.
    static func canWrite(_ preset: Preset) -> Bool {
        let path = Settings.folder(preset).standardizedFileURL.path
        if path.hasPrefix(NSHomeDirectory() + "/") { return true }
        lock.lock(); defer { lock.unlock() }
        return granted.keys.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// Presets whose folder PushScan can't save into yet.
    static var missing: [Preset] { Preset.allCases.filter { !canWrite($0) } }

    /// Asks the user to choose each folder PushScan can't save into yet (one Open panel per folder).
    /// Call on the main thread.
    static func askIfNeeded() {
        let byFolder = Dictionary(grouping: missing) { Settings.folder($0).path }
        for (path, presets) in byFolder.sorted(by: { $0.key < $1.key }) {
            let alert = NSAlert()
            alert.messageText = "Allow PushScan to save scans in “\(displayPath(path))”?"
            alert.informativeText = "macOS only lets PushScan save in folders you choose. In the next window, "
                + "click Allow to use this folder for \(presets.map(\.rawValue).joined(separator: " and ")) scans, "
                + "or pick another folder."
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Later")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { continue }
            if let url = chooseFolder(startingAt: URL(fileURLWithPath: path), prompt: "Allow") {
                grant(url, for: presets)
            }
        }
    }

    /// Shows an Open panel for a folder, starting at `start` (or the nearest folder above it that exists).
    static func chooseFolder(startingAt start: URL, prompt: String = "Choose") -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = "Choose where PushScan saves scans."
        var dir = start
        while !FileManager.default.fileExists(atPath: dir.path) && dir.path != "/" { dir.deleteLastPathComponent() }
        panel.directoryURL = dir
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }
}
