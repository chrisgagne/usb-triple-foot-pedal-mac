import SwiftUI
import Combine
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Model

struct Shortcut: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt   // NSEvent.ModifierFlags raw value, limited to ⌃⌥⇧⌘
    var label: String
}

struct Rule: Codable, Identifiable, Equatable {
    var id = UUID()
    var bundleID: String  // an app, "*" for the fallback row, or "@site" for a website row
    var name: String
    var domain: String?   // website rows: applies when a supported browser's front tab is on this site
    var pedals: [Shortcut?]

    /// "https://Teams.Microsoft.com/v2/" and "teams.microsoft.com" both give "teams.microsoft.com".
    var site: String? {
        guard var d = domain?.trimmingCharacters(in: .whitespaces).lowercased(), !d.isEmpty else { return nil }
        if let r = d.range(of: "://") { d = String(d[r.upperBound...]) }
        return d.split(separator: "/").first.map(String.init)
    }
}

/// Browsers that can report the front tab's URL, and the AppleScript phrase each one uses for it.
let browsers: [String: String] = [
    "com.kagi.kagimacOS": "current tab", "com.apple.Safari": "current tab", "com.google.Chrome": "active tab",
]

let logPressesKey = "logPresses"

/// Appends a line to ~/Library/Logs/Pedals.log, the record of what each press did, if the user has
/// switched the log on. It's off by default because it shows which apps and websites were in front.
func plog(_ message: String) {
    guard UserDefaults.standard.bool(forKey: logPressesKey) else { return }
    let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Pedals.log")
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile(); handle.write(line.data(using: .utf8)!); try? handle.close()
    } else {
        try? line.write(to: url, atomically: true, encoding: .utf8)
    }
}

func frontTabHost(of bundleID: String) -> String? {
    guard let tab = browsers[bundleID] else { return nil }
    let script = NSAppleScript(source: "tell application id \"\(bundleID)\" to get URL of \(tab) of front window")
    var error: NSDictionary?
    guard let url = script?.executeAndReturnError(&error).stringValue else {
        let code = error?[NSAppleScript.errorNumber] as? Int ?? 0
        plog("could not read the front tab of \(bundleID): error \(code) \(error?[NSAppleScript.errorMessage] ?? "")")
        Store.shared.blockedBrowser = code == -1743 ? bundleID : nil
        return nil
    }
    Store.shared.blockedBrowser = nil
    return URL(string: url)?.host?.lowercased()
}

let fallbackID = "*"
let siteID = "@site"

/// The keys the pedal's own memory is programmed to send, left to right.
let pedalKeys: [(name: String, keyCode: UInt32)] = [
    ("Left", UInt32(kVK_F16)), ("Middle", UInt32(kVK_F17)), ("Right", UInt32(kVK_F19)),
]

final class Store: ObservableObject {
    static let shared = Store()

    @Published var rules: [Rule] = [] { didSet { save() } }
    @Published var flash: Int? = nil
    @Published var trusted = AXIsProcessTrusted()
    @Published var blockedBrowser: String? = nil   // a browser that refused the front-tab lookup

    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pedals", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("config.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([Rule].self, from: data) {
            rules = saved
        }
        // Website rows once belonged to one browser; they now apply in every supported browser.
        for i in rules.indices where rules[i].bundleID != siteID && rules[i].site != nil {
            rules[i].bundleID = siteID
            rules[i].name = ""
        }
        var seen = Set<String>()
        rules = rules.sorted { a, _ in a.pedals.contains { $0 != nil } }   // keep the copy that has shortcuts
            .filter { $0.bundleID != siteID || seen.insert($0.site ?? "").inserted }
        if let i = rules.firstIndex(where: { $0.bundleID == fallbackID }) { rules.append(rules.remove(at: i)) }
        if !rules.contains(where: { $0.bundleID == fallbackID }) {
            rules.append(Rule(bundleID: fallbackID, name: "All other apps", pedals: [nil, nil, nil]))
        }
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(rules) { try? data.write(to: url, options: .atomic) }
    }

    func pressed(_ pedal: Int) {
        flash = pedal
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            if self?.flash == pedal { self?.flash = nil }
        }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        var chain: [Rule] = []
        var host: String? = nil
        let sites = rules.filter { $0.bundleID == siteID && $0.site != nil }
        if let front, browsers[front] != nil, !sites.isEmpty {
            host = frontTabHost(of: front)
            if let host {
                let hits = sites.filter { host == $0.site! || host.hasSuffix("." + $0.site!) }
                if let best = hits.max(by: { $0.site!.count < $1.site!.count }) { chain.append(best) }
            }
        }
        chain += rules.filter { $0.bundleID == front } + rules.filter { $0.bundleID == fallbackID }
        let shortcut = chain.lazy.compactMap { $0.pedals[pedal] }.first
        plog("\(pedalKeys[pedal].name) pedal in \(front ?? "?")\(host.map { " on \($0)" } ?? "") sends "
             + "\(shortcut?.label ?? "nothing")\(AXIsProcessTrusted() ? "" : " (no Accessibility access, so it is dropped)")")
        if let shortcut { send(shortcut) }
    }

    /// Types the shortcut the way a keyboard would: modifiers down, key down, key up, modifiers up.
    /// Web apps such as Teams ignore a bare key event that only carries modifier flags.
    private func send(_ s: Shortcut) {
        let mods = NSEvent.ModifierFlags(rawValue: s.modifiers)
        let held: [(CGEventFlags, Int)] = [
            (.maskControl, kVK_Control), (.maskAlternate, kVK_Option), (.maskShift, kVK_Shift), (.maskCommand, kVK_Command),
        ].filter { flag, _ in
            (flag == .maskControl && mods.contains(.control)) || (flag == .maskAlternate && mods.contains(.option))
                || (flag == .maskShift && mods.contains(.shift)) || (flag == .maskCommand && mods.contains(.command))
        }
        let source = CGEventSource(stateID: .hidSystemState)
        var flags: CGEventFlags = []
        var steps: [(CGKeyCode, Bool, CGEventFlags)] = []
        for (flag, key) in held { flags.insert(flag); steps.append((CGKeyCode(key), true, flags)) }
        steps.append((s.keyCode, true, flags))
        steps.append((s.keyCode, false, flags))
        for (flag, key) in held.reversed() { flags.remove(flag); steps.append((CGKeyCode(key), false, flags)) }

        DispatchQueue.global(qos: .userInteractive).async {
            for (key, down, flags) in steps {
                let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
                event?.flags = flags
                event?.post(tap: .cghidEventTap)
                usleep(8_000)
            }
        }
    }
}

// MARK: - Global hot keys (the system delivers only these three keys)

func registerHotKeys() {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        var id = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
        let pedal = Int(id.id)
        DispatchQueue.main.async { Store.shared.pressed(pedal) }
        return noErr
    }, 1, &spec, nil, nil)

    for (index, key) in pedalKeys.enumerated() {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x5045444C), id: UInt32(index))  // 'PEDL'
        let status = RegisterEventHotKey(key.keyCode, 0, id, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { NSLog("Pedals: could not register \(key.name) pedal key (\(status))") }
    }
}

// MARK: - Shortcut labels

let specialKeys: [Int: String] = [
    kVK_Space: "Space", kVK_Tab: "⇥", kVK_Return: "↩", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
    kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
    kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_ANSI_KeypadEnter: "⌤",
    kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
    kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F19: "F19", kVK_F20: "F20",
]

func shortcut(from event: NSEvent) -> Shortcut {
    let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
    var label = ""
    if mods.contains(.control) { label += "⌃" }
    if mods.contains(.option) { label += "⌥" }
    if mods.contains(.shift) { label += "⇧" }
    if mods.contains(.command) { label += "⌘" }
    label += specialKeys[Int(event.keyCode)]
        ?? event.characters(byApplyingModifiers: [])?.uppercased()
        ?? "key \(event.keyCode)"
    return Shortcut(keyCode: event.keyCode, modifiers: mods.rawValue, label: label)
}

// MARK: - Views

struct Recorder: View {
    @Binding var shortcut: Shortcut?
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 2) {
            Button(action: toggle) {
                Text(monitor != nil ? "Press keys…" : (shortcut?.label ?? "—"))
                    .foregroundStyle(monitor != nil || shortcut == nil ? .secondary : .primary)
                    .frame(maxWidth: .infinity)
            }
            Button { stop(); shortcut = nil } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .opacity(shortcut == nil ? 0 : 1)
                .accessibilityLabel("Clear")
        }
        .frame(width: 130)
        .onDisappear(perform: stop)
    }

    private func toggle() {
        if monitor != nil { return stop() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let bare = event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty
            if !(bare && Int(event.keyCode) == kVK_Escape) { shortcut = Pedals.shortcut(from: event) }
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

struct AppIcon: View {
    let bundleID: String
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
        } else {
            Image(systemName: bundleID == fallbackID ? "square.grid.2x2" : "app.dashed")
                .frame(width: 20, height: 20).foregroundStyle(.secondary)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var store = Store.shared
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @AppStorage(logPressesKey) private var logPresses = false
    private let poll = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Apps")
                    ForEach(pedalKeys.indices, id: \.self) { i in
                        Text(pedalKeys[i].name)
                            .frame(width: 130)
                            .padding(.vertical, 2)
                            .background(store.flash == i ? Color.accentColor.opacity(0.35) : .clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                    }
                    Text("")
                }
                .font(.headline)
                Divider()
                ForEach($store.rules) { $rule in
                    if rule.bundleID != siteID {
                        row($rule) {
                            AppIcon(bundleID: rule.bundleID)
                            Text(rule.name).lineLimit(1)
                        }
                    }
                }
                Menu("Add App") {
                    ForEach(candidates(), id: \.bundleIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier!) {
                            add(bundleID: app.bundleIdentifier!, name: app.localizedName ?? app.bundleIdentifier!)
                        }
                    }
                    Divider()
                    Button("Choose…", action: choose)
                }
                .fixedSize()

                VStack(alignment: .leading, spacing: 2) {
                    Text("Websites").font(.headline)
                    Text("Works in Orion, Safari and Chrome").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.top, 14)
                .gridCellColumns(5)
                Divider()
                ForEach($store.rules) { $rule in
                    if rule.bundleID == siteID {
                        row($rule) {
                            Image(systemName: "globe").frame(width: 20, height: 20).foregroundStyle(.secondary)
                            TextField("example.com", text: Binding(get: { rule.domain ?? "" }, set: { rule.domain = $0 }))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 190)
                                .accessibilityLabel("Website")
                        }
                    }
                }
                Button("Add Website") {
                    store.rules.insert(Rule(bundleID: siteID, name: "", domain: "", pedals: [nil, nil, nil]), at: 0)
                }
            }

            Divider()
            Toggle("Launch at login", isOn: $loginItem)
                .onChange(of: loginItem) { _, on in
                    do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
                    catch { NSLog("Pedals: login item: \(error)") }
                    loginItem = SMAppService.mainApp.status == .enabled
                }
            Toggle("Log presses to ~/Library/Logs/Pedals.log", isOn: $logPresses)

            if !store.trusted {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text("Pedals needs Accessibility access to send shortcuts.")
                    Spacer()
                    Button("Open Settings") {
                        NSWorkspace.shared.open(URL(string:
                            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
            }
            if let blocked = store.blockedBrowser {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text("Pedals isn't allowed to read tabs from \(store.rules.first { $0.bundleID == blocked }?.name ?? "this browser").")
                    Spacer()
                    Button("Open Settings") {
                        NSWorkspace.shared.open(URL(string:
                            "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                    }
                }
            }
        }
        .padding(20)
        .fixedSize()
        .onReceive(poll) { _ in store.trusted = AXIsProcessTrusted() }
    }

    private func row<Label: View>(_ rule: Binding<Rule>, @ViewBuilder label: () -> Label) -> some View {
        GridRow {
            HStack(spacing: 6, content: label).frame(minWidth: 150, alignment: .leading)
            ForEach(pedalKeys.indices, id: \.self) { i in
                Recorder(shortcut: rule.pedals[i])
            }
            Button { store.rules.removeAll { $0.id == rule.wrappedValue.id } } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.plain)
                .opacity(rule.wrappedValue.bundleID == fallbackID ? 0 : 1)
                .disabled(rule.wrappedValue.bundleID == fallbackID)
                .accessibilityLabel("Remove")
        }
    }

    private func candidates() -> [NSRunningApplication] {
        let taken = Set(store.rules.map(\.bundleID))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil
                && !taken.contains($0.bundleIdentifier!) && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    private func add(bundleID: String, name: String) {
        guard !store.rules.contains(where: { $0.bundleID == bundleID }) else { return }
        let rule = Rule(bundleID: bundleID, name: name, pedals: [nil, nil, nil])
        store.rules.insert(rule, at: max(store.rules.count - 1, 0))  // keep the fallback row last
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url),
              let id = bundle.bundleIdentifier else { return }
        add(bundleID: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ note: Notification) {
        // `Pedals --snapshot out.png` draws the settings view to a file and quits (for checking layout).
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 1 {
            let view = NSHostingView(rootView: SettingsView())
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            let host = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
            host.contentView = view
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                NSApp.terminate(nil)
            }
            return
        }
        registerHotKeys()
        if !AXIsProcessTrusted() {
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        if Store.shared.rules.allSatisfy({ $0.pedals.allSatisfy { $0 == nil } }) { showSettings() }
    }

    /// Opening the app again while it runs brings up the settings.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    func showSettings() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "Pedals"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
struct PedalsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra("Pedals", systemImage: "shoeprints.fill") {
            Button("Settings…") { delegate.showSettings() }
            Divider()
            Button("Quit Pedals") { NSApp.terminate(nil) }
        }
    }
}
