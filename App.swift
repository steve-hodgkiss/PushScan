// The menu bar item and the Settings window.

import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

let projectURL = URL(string: "https://github.com/steve-hodgkiss/PushScan")!
let showSettingsNotification = Notification.Name("local.pushscan.showSettings")

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var watchers: Set<AnyCancellable> = []
    private var lastPrinterSettings = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        // In the sandbox, PushScan needs the user to choose each scan folder once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { FolderAccess.askIfNeeded() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = menuBarIcon(progress: nil)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.isVisible = Settings.d.bool(forKey: Key.menuBarIcon)

        UNUserNotificationCenter.current().delegate = self

        // Opening PushScan again (from Finder or Spotlight) shows Settings.
        DistributedNotificationCenter.default().addObserver(forName: showSettingsNotification, object: nil, queue: .main) { [weak self] _ in
            self?.showSettings()
        }

        // While scanning, fill in the menu bar icon and show a progress bar under it. When the printer
        // can't be found, turn the box around the page red.
        AppState.shared.$scanning.combineLatest(AppState.shared.$progress, AppState.shared.$printerLost)
            .receive(on: RunLoop.main)
            .sink { [weak self] scanning, progress, lost in
                self?.statusItem.button?.image = menuBarIcon(progress: scanning ? progress : nil, printerLost: lost)
                self?.statusItem.button?.toolTip = lost && !scanning ? "PushScan can't find the printer" : nil
            }.store(in: &watchers)

        // Give it a minute first, so the icon doesn't turn red each time the Mac starts or wakes up.
        AppState.shared.$printerReady.removeDuplicates()
            .map { ready in
                ready ? Just(false).eraseToAnyPublisher()
                      : Just(true).delay(for: .seconds(printerLostDelay), scheduler: RunLoop.main).eraseToAnyPublisher()
            }
            .switchToLatest()
            .receive(on: RunLoop.main)
            .sink { AppState.shared.printerLost = $0 }.store(in: &watchers)

        // React to Settings changes: show or hide the icon, and register again if the printer or name changed.
        lastPrinterSettings = Settings.printerHost + "|" + Settings.displayName
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.statusItem.isVisible = Settings.d.bool(forKey: Key.menuBarIcon)
                let printer = Settings.printerHost + "|" + Settings.displayName
                if printer != self.lastPrinterSettings {
                    self.lastPrinterSettings = printer
                    register(force: true)
                }
            }.store(in: &watchers)

        // First launch on this Mac: start at login, and open Settings so the printer can be checked.
        log("Start at login: \(["off", "on", "needs approval in System Settings", "not found"][min(SMAppService.mainApp.status.rawValue, 3)])")
        if !Settings.d.bool(forKey: "HasLaunched") {
            Settings.d.set(true, forKey: "HasLaunched")
            do { try SMAppService.mainApp.register() } catch { log("Couldn't add the login item: \(error.localizedDescription)") }
            showSettings()
        } else if !Settings.d.bool(forKey: Key.menuBarIcon) {
            showSettings()
        }
    }

    // Rebuilt every time it opens, so it shows the current status.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let state = AppState.shared
        menu.removeAllItems()

        let status = NSMenuItem(title: state.status, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if !state.printerReady && !state.scanning {
            menu.addItem(item("Reconnect to Printer", #selector(reconnect)))
        }
        menu.addItem(.separator())

        for preset in Preset.allCases {
            let title = state.scanning ? "Scanning…" : "Scan to \(preset.title)"
            let scan = NSMenuItem(title: title, action: state.scanning ? nil : #selector(scanPreset(_:)), keyEquivalent: "")
            scan.target = self
            scan.representedObject = preset.rawValue
            scan.image = NSImage(systemSymbolName: preset == .document ? "doc.text" : "photo", accessibilityDescription: nil)
            menu.addItem(scan)
        }
        menu.addItem(.separator())
        let docFolder = Settings.folder(.document), photoFolder = Settings.folder(.photo)
        if docFolder == photoFolder {
            menu.addItem(folderItem("Open Scans Folder", .document))
        } else {
            menu.addItem(folderItem("Open File Scans Folder", .document))
            menu.addItem(folderItem("Open Image Scans Folder", .photo))
        }
        if let last = state.lastScan {
            let open = item("Open “\(last.lastPathComponent)”", #selector(openLast))
            menu.addItem(open)
        }
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(showSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(item("About PushScan", #selector(showAbout)))
        menu.addItem(item("Quit PushScan", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    private func folderItem(_ title: String, _ preset: Preset) -> NSMenuItem {
        let i = item(title, #selector(openFolder(_:)))
        i.representedObject = preset.rawValue
        return i
    }

    @objc func scanPreset(_ sender: NSMenuItem) {
        startScan(Preset(rawValue: sender.representedObject as? String ?? "") ?? .document)
    }

    @objc func openFolder(_ sender: NSMenuItem) {
        let folder = Settings.folder(Preset(rawValue: sender.representedObject as? String ?? "") ?? .document)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    @objc func openLast() {
        if let url = AppState.shared.lastScan { openScan(url) }
    }

    @objc func reconnect() { register(force: true) }

    @objc func quit() { NSApp.terminate(nil) }

    /// The standard About window: icon, name, version and build, plus a link to the source.
    @objc func showAbout() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let credits = NSMutableAttributedString(
            string: "Scans from your Brother printer's Scan button.\n",
            attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style])
        credits.append(NSAttributedString(
            string: "github.com/steve-hodgkiss/PushScan",
            attributes: [.font: small, .link: projectURL, .paragraphStyle: style]))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let tabs = SettingsTabViewController()
            tabs.tabStyle = .toolbar
            func add(_ title: String, _ symbol: String, _ view: some View) {
                let host = NSHostingController(rootView: view.frame(width: 540).fixedSize(horizontal: false, vertical: true))
                host.sizingOptions = [.preferredContentSize]
                // Build and measure every tab now. Otherwise a tab's size is only known once it has
                // been shown, and the first switch to it jumps instead of animating.
                host.preferredContentSize = host.view.fittingSize
                host.title = title
                let item = NSTabViewItem(viewController: host)
                item.label = title
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
                tabs.addTabViewItem(item)
            }
            add("General", "gearshape", GeneralSettings())
            add("Printer", "printer", PrinterSettings())
            // File and Image differ by a few points (a picker row against a switch), which made the
            // window twitch when switching between them. Give both the taller height so it stays still.
            func height(_ view: some View) -> CGFloat {
                NSHostingController(rootView: view.frame(width: 540).fixedSize(horizontal: false, vertical: true))
                    .view.fittingSize.height
            }
            let presetHeight = Preset.allCases.map { height(PresetSettings(preset: $0)) }.max() ?? 0
            add(Preset.document.title, "doc.text.viewfinder",
                PresetSettings(preset: .document).frame(minHeight: presetHeight, alignment: .top))
            add(Preset.photo.title, "photo",
                PresetSettings(preset: .photo).frame(minHeight: presetHeight, alignment: .top))

            let window = NSWindow(contentViewController: tabs)
            // Apple's guidance for settings windows: no minimise or zoom.
            window.styleMask = [.titled, .closable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            tabs.restoreLastTab()
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        // Otherwise the first text field starts focused with everything selected.
        DispatchQueue.main.async { self.settingsWindow?.makeFirstResponder(nil) }
    }

    // Clicking a "Scan saved" notification opens the file.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let path = response.notification.request.content.userInfo["path"] as? String {
            DispatchQueue.main.async { openScan(URL(fileURLWithPath: path)) }
        }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }
}

/// The menu bar icon. While scanning it's filled in, with a thin progress bar underneath.
/// A template image, so it follows the menu bar's light or dark appearance.
func menuBarIcon(progress: Double?, printerLost: Bool = false) -> NSImage {
    let name = progress == nil ? "doc.viewfinder" : "doc.viewfinder.fill"
    let config = NSImage.SymbolConfiguration(pointSize: progress == nil ? 15 : 13, weight: .regular)
    guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: "PushScan")?
        .withSymbolConfiguration(config) else { return NSImage() }
    guard let progress else {
        if printerLost,
           let red = symbol.withSymbolConfiguration(config.applying(.init(paletteColors: [.labelColor, .systemRed]))) {
            red.isTemplate = false   // or the menu bar would draw it all in one colour
            red.accessibilityDescription = "PushScan, printer not found"
            return red
        }
        symbol.isTemplate = true
        return symbol
    }
    let size = NSSize(width: 20, height: 20)
    let image = NSImage(size: size, flipped: false) { _ in
        let s = symbol.size
        symbol.draw(in: NSRect(x: (size.width - s.width) / 2, y: 5 + (15 - s.height) / 2, width: s.width, height: s.height))
        let track = NSRect(x: 2, y: 0.5, width: size.width - 4, height: 2.5)
        NSColor.black.withAlphaComponent(0.3).setFill()
        NSBezierPath(roundedRect: track, xRadius: 1.25, yRadius: 1.25).fill()
        var bar = track
        bar.size.width = max(2.5, track.width * min(1, progress))
        NSColor.black.setFill()
        NSBezierPath(roundedRect: bar, xRadius: 1.25, yRadius: 1.25).fill()
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "PushScan, scanning \(Int(progress * 100))%"
    return image
}

// MARK: - Settings window

// Liquid Glass is for controls floating above content: the toolbar tabs and the action
// buttons use it; headers and settings stay in the content layer. Older macOS gets the
// standard bordered look.
extension View {
    /// The one main action on a page.
    @ViewBuilder func primaryAction(_ tint: Color) -> some View {
        if #available(macOS 26, *) { buttonStyle(.glassProminent).tint(tint) }
        else { buttonStyle(.borderedProminent).tint(tint) }
    }
    @ViewBuilder func secondaryAction() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glass) } else { buttonStyle(.bordered) }
    }
}

extension Preset {
    var tint: Color { self == .document ? .blue : .orange }
    var symbol: String { self == .document ? "doc.text.viewfinder" : "photo.on.rectangle.angled" }
}

/// A tab's header: an icon tile, a title, a line under it, and an optional main action.
struct PageHeader<Accessory: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    var subtitle = ""
    var chips: [String] = []
    @ViewBuilder var accessory: Accessory

    var body: some View {
        // Top-aligned so the icon sits at the same height on every tab, whatever is beside it.
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .shadow(color: tint.opacity(0.35), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title2.weight(.semibold))
                if !subtitle.isEmpty {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
                if !chips.isEmpty {
                    SummaryChips(items: chips, tint: tint).padding(.top, 3)
                }
            }
            // Takes all the room up to the button, so the labels row knows how much space it has.
            // Without labels, the two lines sit centred beside the icon rather than at its top.
            .frame(maxWidth: .infinity, minHeight: chips.isEmpty ? 52 : nil, alignment: .leading)
            accessory
                .fixedSize()         // never squeezed by the text beside it
                .padding(.leading, 12)
                .frame(height: 52)   // centred on the icon
        }
        .padding(.vertical, 6)
    }
}

/// Small rounded labels summing up the current settings.
struct SummaryChips: View {
    let items: [String]
    let tint: Color
    var body: some View {
        // Shows as many labels as fit, dropping them from the end, so the row never pushes
        // the button beside the header out of shape.
        ViewThatFits(in: .horizontal) {
            ForEach((1...max(1, items.count)).reversed(), id: \.self) { count in
                row(Array(items.prefix(count)))
            }
        }
    }

    private func row(_ shown: [String]) -> some View {
        HStack(spacing: 5) {
            ForEach(shown, id: \.self) { item in
                Text(item)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .foregroundStyle(tint)
                    .background(tint.opacity(0.12), in: Capsule())
            }
        }
        .fixedSize()
    }
}

/// Scan and save settings for one preset.
struct PresetSettings: View {
    let preset: Preset
    @AppStorage private var colour: Bool
    @AppStorage private var resolution: Int
    @AppStorage private var paper: String
    @AppStorage private var format: String
    @AppStorage private var quality: String
    @AppStorage private var searchable: Bool
    @AppStorage private var turnUpright: Bool

    init(preset: Preset) {
        self.preset = preset
        let doc = preset == .document
        _colour = AppStorage(wrappedValue: true, preset.key(PresetKey.colour))
        _resolution = AppStorage(wrappedValue: doc ? 300 : 600, preset.key(PresetKey.resolution))
        _paper = AppStorage(wrappedValue: "auto", preset.key(PresetKey.paper))
        _format = AppStorage(wrappedValue: doc ? "pdf" : "jpeg", preset.key(PresetKey.format))
        _quality = AppStorage(wrappedValue: "scanned", preset.key(PresetKey.quality))
        _searchable = AppStorage(wrappedValue: doc, preset.key(PresetKey.searchable))
        _turnUpright = AppStorage(wrappedValue: doc, preset.key(PresetKey.turnUpright))
    }

    @ObservedObject private var state = AppState.shared

    private var summary: [String] {
        // Documents are always PDF, so only photos show their format.
        var items: [String] = preset == .photo ? [format == "png" ? "PNG" : "JPEG"] : []
        if preset == .document && searchable { items.append("Searchable") }
        items.append(colour ? "Colour" : "Greyscale")
        items.append("\(resolution) dpi")
        items.append(["auto": "Auto", "a4": "A4", "a5": "A5", "letter": "Letter", "photo": "6 × 4", "glass": "Whole glass"][paper] ?? paper)
        if quality == "smaller" && format != "png" { items.append("Smaller") }
        return items
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Scan in") {
                    HStack(spacing: 8) {
                        Picker("Colour", selection: $colour) {
                            Text("Colour").tag(true)
                            Text("Greyscale").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                        Picker("Resolution", selection: $resolution) {
                            Text("100 dpi").tag(100)
                            Text("200 dpi").tag(200)
                            Text("300 dpi").tag(300)
                            Text("600 dpi").tag(600)
                        }
                        .fixedSize()
                    }
                    .labelsHidden()
                }
                Picker("Size", selection: $paper) {
                    Text("Auto-detect").tag("auto")
                    Divider()
                    Text("A4").tag("a4")
                    Text("A5").tag("a5")
                    Text("US Letter").tag("letter")
                    Text("6 × 4 in photo").tag("photo")
                    Text("Whole glass").tag("glass")
                }
                if preset == .photo {
                    Picker("Format", selection: $format) {
                        Text("JPEG").tag("jpeg")
                        Text("PNG — about 4× larger").tag("png")
                    }
                }
                if preset == .document || format == "jpeg" {
                    Picker("Quality", selection: $quality) {
                        Text("As scanned — best").tag("scanned")
                        Text("Smaller files — about half the size").tag("smaller")
                    }
                }
                if preset == .document {
                    Toggle("Make the PDF searchable", isOn: $searchable)
                        .help("Recognises the text so you can search it and copy from it.")
                }
                Toggle("Turn upside-down pages the right way up", isOn: $turnUpright)
            } header: {
                VStack(alignment: .leading, spacing: 10) {
                    PageHeader(symbol: preset.symbol, tint: preset.tint, title: "Scan to \(preset.title)",
                               subtitle: preset == .document ? "Also used for OCR and Email" : "For photos",
                               chips: summary) {
                        Button {
                            startScan(preset)
                        } label: {
                            Label(state.scanning ? "Scanning…" : "Scan", systemImage: "scanner")
                                .padding(.horizontal, 6)
                        }
                        .primaryAction(preset.tint)
                        .controlSize(.large)
                        .disabled(state.scanning)
                    }
                    Text("Scan").font(.headline).padding(.top, 4)
                }
                .textCase(nil)
            }
        }
        .formStyle(.grouped)
    }
}

/// Where scans go and what they're called: one folder and one name for File and Image scans.
/// Shown on the General tab.
struct SaveSettings: View {
    @AppStorage private var folder: String
    @AppStorage private var pattern: String
    @AppStorage private var imageFormat: String

    init() {
        _folder = AppStorage(wrappedValue: "~/Documents/Scans", Preset.document.key(PresetKey.folder))
        _pattern = AppStorage(wrappedValue: NamePattern.defaultPattern, Preset.document.key(PresetKey.pattern))
        _imageFormat = AppStorage(wrappedValue: "jpeg", Preset.photo.key(PresetKey.format))
    }

    var body: some View {
        Section {
            LabeledContent("Folder") {
                HStack {
                    Text(displayPath(folder))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Button("Choose…", action: chooseFolder)
                }
            }
            LabeledContent("File name") {
                NamePicker(pattern: $pattern)
            }
            .padding(.vertical, 4)
        } header: {
            // The first section on the General tab, so it carries the tab's header like the others.
            VStack(alignment: .leading, spacing: 12) {
                PageHeader(symbol: "gearshape.fill", tint: .indigo, title: "General",
                           subtitle: "Scan naming and app behaviour") { EmptyView() }
                Text("Saving").font(.headline).padding(.top, 8)
            }
            .textCase(nil)
        } footer: {
            Text("For example: \(example(.document))")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func example(_ preset: Preset) -> String {
        let p = pattern.trimmingCharacters(in: .whitespaces).isEmpty ? NamePattern.defaultPattern : pattern
        let name = NamePattern.render(p, preset: preset, name: preset == .document ? "Amazon Order" : nil,
                                      button: nil, number: Settings.nextNumber, date: Date())
        let ext = preset == .document ? "pdf" : (imageFormat == "png" ? "png" : "jpg")
        return name + "." + ext
    }

    private func chooseFolder() {
        if let url = FolderAccess.chooseFolder(startingAt: Settings.folder(.document)) {
            FolderAccess.grant(url, for: Preset.allCases)
            folder = displayPath(url.path)
        }
    }
}

/// The Settings tabs. Remembers the last tab used, and animates the window's height when the tab
/// changes (the top edge stays put), as Apple's own settings windows do.
final class SettingsTabViewController: NSTabViewController {
    private static let lastTabKey = "SettingsTab"

    /// Shows the tab used last time; the first time ever, Printer, so the printer can be checked.
    func restoreLastTab() {
        let last = Settings.d.string(forKey: Self.lastTabKey) ?? "Printer"
        if let index = tabViewItems.firstIndex(where: { $0.label == last }) { selectedTabViewItemIndex = index }
    }

    override func tabView(_ tabView: NSTabView, willSelect item: NSTabViewItem?) {
        super.tabView(tabView, willSelect: item)
        guard let window = view.window, window.isVisible, let next = item?.viewController else { return }
        // Use the same height the tab view controller will apply afterwards (the tab's preferred
        // size), so it has nothing left to adjust and the animation doesn't end with a bump.
        let preferred = next.preferredContentSize.height
        let height = preferred > 0 ? preferred : next.view.fittingSize.height
        guard height > 0 else { return }
        var frame = window.frame
        let change = height - window.contentLayoutRect.height
        guard abs(change) >= 1 else { return }
        frame.origin.y -= change
        frame.size.height += change
        // setFrame(animate:) scales the time with the distance, so small changes snap. Use a fixed,
        // eased duration instead, close to Mail's and Safari's settings windows.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        }
    }

    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        if let label = item?.label { Settings.d.set(label, forKey: Self.lastTabKey) }
    }
}

/// Settings shared by both presets.
struct GeneralSettings: View {
    @AppStorage(Key.afterScan) private var afterScan = "open"
    @AppStorage(Key.notify) private var notify = true
    @AppStorage(Key.menuBarIcon) private var menuBarIcon = true

    var body: some View {
        Form {
            SaveSettings()
            Section("After scanning") {
                Picker("Then", selection: $afterScan) {
                    Text("Open the scan").tag("open")
                    Text("Show it in Finder").tag("reveal")
                    Text("Do nothing").tag("nothing")
                }
                Toggle("Show a notification", isOn: $notify)
            }
            Section {
                Toggle("Show PushScan in the menu bar", isOn: $menuBarIcon)
                LoginItemToggle()
            } header: {
                Text("PushScan")
            } footer: {
                if !menuBarIcon {
                    Text("To get back here, open PushScan from your Applications folder.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct PrinterSettings: View {
    @ObservedObject var state = AppState.shared
    @ObservedObject var discovery = PrinterDiscovery.shared
    @AppStorage(Key.printerHost) private var printerHost = ""
    @AppStorage(Key.printerService) private var printerService = ""
    @AppStorage(Key.displayName) private var displayName = "Mac"

    private var statusColour: Color { state.scanning ? .blue : state.printerReady ? .green : .orange }
    private var statusTitle: String { state.scanning ? "Scanning" : state.printerReady ? "Ready" : "Not connected" }

    var body: some View {
        Form {
            Section {
                TextField("Printer address", text: $printerHost, prompt: Text("Use Find Printers below"))
                TextField("Name on the printer", text: $displayName)
                    .onChange(of: displayName) { new in
                        if new.count > 15 { displayName = String(new.prefix(15)) }
                    }
            } header: {
                VStack(alignment: .leading, spacing: 12) {
                    PageHeader(symbol: "printer.fill", tint: statusColour, title: statusTitle, subtitle: state.status) {
                        HStack(spacing: 8) {
                            Button("Open Log", systemImage: "doc.text.magnifyingglass") {
                                NSWorkspace.shared.open(URL(fileURLWithPath: logFilePath))
                            }
                            .help("Every connection, button press and scan, with the time it happened. Useful when something isn't working.")
                            Button("Reconnect", systemImage: "arrow.clockwise") { register(force: true) }
                        }
                        .secondaryAction()
                    }
                    .overlay(alignment: .topLeading) {
                        Circle()
                            .fill(statusColour)
                            .frame(width: 14, height: 14)
                            .overlay(Circle().stroke(.background, lineWidth: 2.5))
                            .offset(x: 44, y: 2)
                            .opacity(state.scanning ? 0.6 : 1)
                            .animation(state.scanning ? .easeInOut(duration: 0.8).repeatForever() : .default, value: state.scanning)
                    }
                    Text("Printer").font(.headline).padding(.top, 8)
                }
                .textCase(nil)
            } footer: {
                Text("On the printer choose Scan → Scan to PC → \(Settings.displayName), then File, OCR, Image or Email.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                if discovery.printers.isEmpty {
                    Text(discovery.searching ? "Looking for printers…" : "Find the printers on your network to choose one.")
                        .foregroundStyle(.secondary)
                }
                ForEach(discovery.printers) { printer in
                    let chosen = printer.host == printerHost
                    HStack(spacing: 12) {
                        Image(systemName: printer.supportsScanButton ? "printer.fill" : "printer")
                            .font(.title3)
                            .foregroundStyle(printer.supportsScanButton ? Color.accentColor : .secondary)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(printer.name)
                            Text(printer.supportsScanButton ? printer.host : "\(printer.host) · doesn't support the Scan button")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if chosen {
                            Label("In use", systemImage: "checkmark.circle.fill")
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(.green)
                                .font(.callout)
                        } else if printer.supportsScanButton {
                            Button("Use") { choosePrinter(printer) }
                                .primaryAction(.accentColor)
                        }
                    }
                    .opacity(printer.supportsScanButton ? 1 : 0.6)
                }
            } header: {
                HStack {
                    Text("Printers on your network")
                    Spacer()
                    // Same size whether or not it's searching, so nothing around it moves.
                    ProgressView()
                        .controlSize(.small)
                        .opacity(discovery.searching ? 1 : 0)
                    Button {
                        discovery.search()
                    } label: {
                        Label("Find Printers", systemImage: "magnifyingglass")
                    }
                    .secondaryAction()
                    .controlSize(.small)
                    .disabled(discovery.searching)
                }
            }

            Section("Scan from this Mac") {
                HStack(spacing: 10) {
                    ForEach(Preset.allCases) { preset in
                        Button {
                            startScan(preset)
                        } label: {
                            Label("Scan to \(preset.title)", systemImage: preset.symbol)
                                .frame(maxWidth: .infinity)
                        }
                        .secondaryAction()
                        .tint(preset.tint)
                        .controlSize(.large)
                        .disabled(state.scanning)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { if discovery.printers.isEmpty { discovery.search() } }
    }
}

/// "Start at login", using the system's login items (System Settings → General → Login Items).
final class LoginItem: ObservableObject {
    static let shared = LoginItem()
    @Published var status = SMAppService.mainApp.status

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log("Couldn't \(on ? "add" : "remove") the login item: \(error.localizedDescription)")
        }
        status = SMAppService.mainApp.status
    }
}

struct LoginItemToggle: View {
    @ObservedObject var item = LoginItem.shared

    var body: some View {
        Toggle("Start PushScan when you log in", isOn: Binding(
            get: { item.status == .enabled || item.status == .requiresApproval },
            set: { item.set($0) }
        ))
        if item.status == .requiresApproval {
            HStack {
                Text("macOS needs your OK to start PushScan at login.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
            }
        } else if item.status == .notFound {
            // macOS refuses login items for apps outside the usual places, such as a test build.
            Text("macOS can only start PushScan at login once it's in your Applications folder.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// Opens a saved scan, or explains that it's gone (deleted, moved or renamed) and offers its folder.
func openScan(_ url: URL) {
    if FileManager.default.fileExists(atPath: url.path) {
        NSWorkspace.shared.open(url)
        return
    }
    log("Couldn't open \(url.lastPathComponent): it's no longer in \(displayPath(url.deletingLastPathComponent().path)).")
    if AppState.shared.lastScan == url { AppState.shared.lastScan = nil }
    let folder = url.deletingLastPathComponent()
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "“\(url.lastPathComponent)” can’t be found"
    alert.informativeText = "It may have been deleted, moved or renamed since it was scanned."
    alert.addButton(withTitle: "OK")
    let folderExists = FileManager.default.fileExists(atPath: folder.path)
    if folderExists { alert.addButton(withTitle: "Open Folder") }
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertSecondButtonReturn, folderExists {
        NSWorkspace.shared.open(folder)
    }
}

// MARK: - File name pieces

/// One piece of the file name: a variable such as {{date}}, or text the user typed.
enum NamePart: Equatable {
    case variable(String)   // the token, e.g. "{{date}}"
    case text(String)

    var token: String? { if case .variable(let t) = self { t } else { nil } }

    var label: String {
        switch self {
        case .variable(let t): NamePattern.variables.first { $0.token == t }?.label ?? t
        case .text(let t): t
        }
    }
    var help: String {
        switch self {
        case .variable(let t): (NamePattern.variables.first { $0.token == t }?.help ?? "") + " Drag to move it."
        case .text: "Text you typed. Click to change it, or drag to move it."
        }
    }
    var colour: Color {
        switch token {
        case "{{name}}": .purple
        case "{{date}}": .blue
        case "{{time}}": .teal
        case "{{button}}": .orange
        case "{{n}}": .green
        default: .secondary
        }
    }
    static func symbol(for token: String) -> String {
        switch token {
        case "{{name}}": "sparkles"
        case "{{date}}": "calendar"
        case "{{time}}": "clock"
        case "{{button}}": "printer"
        default: "number"
        }
    }

    private static let variable = try! NSRegularExpression(pattern: "\\{\\{\\s*([A-Za-z]+)\\s*\\}\\}")

    /// Splits a pattern such as "{{name}} {{date}} at {{time}}" into pieces.
    static func parts(of pattern: String) -> [NamePart] {
        var parts: [NamePart] = []
        var last = pattern.startIndex
        func text(_ r: Range<String.Index>) {
            let t = pattern[r].trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { parts.append(.text(t)) }
        }
        for m in variable.matches(in: pattern, range: NSRange(pattern.startIndex..., in: pattern)) {
            guard let whole = Range(m.range, in: pattern), let name = Range(m.range(at: 1), in: pattern) else { continue }
            let token = "{{\(pattern[name].lowercased())}}"
            guard NamePattern.variables.contains(where: { $0.token == token }) else { continue }
            text(last..<whole.lowerBound)
            parts.append(.variable(token))
            last = whole.upperBound
        }
        text(last..<pattern.endIndex)
        return parts
    }

    /// Joins pieces with spaces, except next to joining punctuation, so "{{button}}-{{n}}" survives.
    static func pattern(of parts: [NamePart]) -> String {
        var out = ""
        for part in parts {
            let p = part.token ?? part.label
            if let end = out.last, let start = p.first, !"-_.(".contains(end), !"-_.,)".contains(start) { out += " " }
            out += p
        }
        return out
    }
}

/// The file name as a row of pieces, like Home Assistant's name picker: each variable or bit of
/// text is a chip that can be dragged to reorder, clicked to edit (text) and removed, with an
/// Add menu at the end.
struct NamePicker: View {
    @Binding var pattern: String

    private var parts: [NamePart] { NamePart.parts(of: pattern) }

    var body: some View {
        let parts = self.parts
        // Right-aligned like the other values in the form; wraps only if the name gets long.
        FlowLayout(spacing: 5, trailing: true) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                chip(for: part, at: index)
                    .onDrag { NSItemProvider(object: String(index) as NSString) }
                    .onDrop(of: [.text], isTargeted: nil) { providers in
                        guard let provider = providers.first else { return false }
                        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                            guard let text = object as? String, let from = Int(text) else { return }
                            DispatchQueue.main.async { move(from, to: index) }
                        }
                        return true
                    }
            }
            addMenu
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        // Tidy names saved before repeats were stopped.
        .onAppear { write(self.parts) }
    }

    @ViewBuilder
    private func chip(for part: NamePart, at index: Int) -> some View {
        let token = part.token
        let tint = part.colour
        HStack(spacing: 5) {
            if let token {
                Image(systemName: NamePart.symbol(for: token))
                    .font(.system(size: 10, weight: .semibold))
                Text(part.label)
                    .fontWeight(.medium)
            } else {
                Text(part.label)
                    .foregroundStyle(.primary)
            }
            Button {
                remove(at: index)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7, weight: .bold))
                    .frame(width: 13, height: 13)
                    .background(Circle().fill(tint.opacity(0.18)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Remove")
        }
        .font(.subheadline)
        .foregroundStyle(tint)
        .padding(.leading, token == nil ? 8 : 7)
        .padding(.trailing, 4)
        .padding(.vertical, 3)
        .background(Capsule().fill(token == nil ? Color.primary.opacity(0.06) : tint.opacity(0.16)))
        .overlay(Capsule().strokeBorder(token == nil ? Color.primary.opacity(0.15) : tint.opacity(0.35),
                                        style: StrokeStyle(lineWidth: 1, dash: token == nil ? [3, 2] : [])))
        .contentShape(Capsule())
        .onTapGesture {
            if case .text(let text) = part, let new = askForText(editing: text) { replace(at: index, with: new) }
        }
        .help(part.help)
    }

    private var addMenu: some View {
        Menu {
            ForEach(unused, id: \.token) { v in
                Button { append(v.token) } label: { Label(v.label, systemImage: NamePart.symbol(for: v.token)) }
            }
            Divider()
            Button("Text…") {
                if let text = askForText(editing: nil) { append(text) }
            }
            Divider()
            Button("Reset to Name, Date at Time") { pattern = NamePattern.defaultPattern }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .font(.subheadline)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1))
    }

    // MARK: Editing

    /// Saves the pieces, keeping only the first of any variable used twice.
    private func write(_ parts: [NamePart]) {
        var seen = Set<String>()
        let unique = parts.filter { part in
            guard let token = part.token else { return true }
            return seen.insert(token).inserted
        }
        let new = NamePart.pattern(of: unique)
        if new != pattern { pattern = new }
    }

    /// Variables not in the name yet: each can only be used once.
    private var unused: [(token: String, label: String, help: String)] {
        let used = Set(parts.compactMap(\.token))
        return NamePattern.variables.filter { !used.contains($0.token) }
    }

    private func append(_ piece: String) { write(parts + NamePart.parts(of: piece)) }

    private func remove(at index: Int) {
        var p = parts
        guard p.indices.contains(index) else { return }
        p.remove(at: index)
        write(p)
    }

    private func replace(at index: Int, with text: String) {
        var p = parts
        guard p.indices.contains(index) else { return }
        p[index] = .text(text)
        write(p)
    }

    private func move(_ from: Int, to: Int) {
        var p = parts
        guard from != to, p.indices.contains(from), p.indices.contains(to) else { return }
        let item = p.remove(at: from)
        p.insert(item, at: to)
        write(p)
    }

    /// A small sheet-style prompt for a piece of text, such as "at" or "Invoice".
    private func askForText(editing current: String?) -> String? {
        let alert = NSAlert()
        alert.messageText = current == nil ? "Add text to the name" : "Change the text"
        alert.informativeText = "It goes into the file name as you type it, such as “at” or “Invoice”."
        let field = NSTextField(string: current ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: current == nil ? "Add" : "Change")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}

/// Lays its children out left to right, wrapping onto new rows; with `trailing`, each row is
/// pushed to the right edge.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var trailing = false

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (positions: [CGPoint], size: CGSize) {
        var positions: [CGPoint] = []
        var rowStart = 0
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        func finishRow() {
            let rowWidth = max(0, x - spacing)
            if trailing && width.isFinite {
                for i in rowStart..<positions.count { positions[i].x += width - rowWidth }
            }
            widest = max(widest, rowWidth)
            rowStart = positions.count
        }
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                finishRow()
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        finishRow()
        return (positions, CGSize(width: widest, height: y + rowHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? result.size.width, height: result.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(subviews, width: bounds.width)
        for (view, point) in zip(subviews, result.positions) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
}
