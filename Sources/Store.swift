import SwiftUI
import AppKit
import ServiceManagement

final class Store: ObservableObject {
    static let shared = Store()
    static var dir: URL {
        if isDemo { return FileManager.default.temporaryDirectory.appendingPathComponent("appchime-demo") }
        if let h = ProcessInfo.processInfo.environment["APPCHIME_HOME"] { return URL(fileURLWithPath: h) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AppChime")
    }
    /// Demo mode (APPCHIME_DEMO=1): made-up apps and alerts, nothing watched, nothing read from your real settings.
    /// Used for screenshots.
    static let isDemo = ProcessInfo.processInfo.environment["APPCHIME_DEMO"] != nil
    static let palette = ["#00C2FF", "#FF9F0A", "#30D158", "#BF5AF2", "#FF375F", "#FFD60A", "#5E5CE6", "#AC8E68"]
    static let starterSounds = ["Glass", "Hero", "Ping", "Submarine", "Funk", "Purr", "Bottle", "Blow", "Frog", "Morse", "Pop", "Sosumi"]

    @Published var config = Config() { didSet { scheduleSave() } }
    @Published var alerts: [AlertRecord] = []
    @Published var unread = 0 {
        didSet { if unread == 0 { pending.removeAll(); stopInputWatch(); if iconColor != nil { iconColor = nil } } }
    }
    @Published var trusted = AXIsProcessTrusted()
    @Published var iconColor: NSColor?
    @Published var sounds: [SoundItem] = SoundLibrary.all()
    @Published var pane: Pane? = .general

    let watcher = Watcher()
    lazy var player = SoundPlayer()
    let flasher = Flasher()
    private var saveWork: DispatchWorkItem?
    private var lastEffect: [String: Date] = [:]
    /// One counter and last effect per app, regardless of burst length.
    private struct Pending { var count = 0; var color: NSColor?; var sequence = 0 }
    private var pending: [String: Pending] = [:]
    private var sequence = 0
    private var inputWatch: Any?
    private var inputWatchStart = Date()
    private var configURL: URL { Self.dir.appendingPathComponent("config.json") }
    private var historyURL: URL { Self.dir.appendingPathComponent("history.json") }
    private let verbose = ProcessInfo.processInfo.environment["APPCHIME_LOG"] != nil

    private init() {
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: configURL), let c = try? JSONDecoder().decode(Config.self, from: d) { config = c }
        if verbose { print("LOADED apps=\(config.apps.count) listUnconfigured=\(config.listUnconfigured)"); fflush(stdout) }
        if let d = try? Data(contentsOf: historyURL), let a = try? JSONDecoder().decode([AlertRecord].self, from: d) { alerts = a }
        watcher.onBanner = { [weak self] app, title, subtitle, body in self?.handle(app: app, title: title, subtitle: subtitle, body: body) }
        watcher.onTrustChange = { [weak self] t in self?.trusted = t }
        watcher.shouldDismiss = { [weak self] app in
            guard let self, self.config.enabled, let r = self.rule(for: app) else { return false }
            return r.enabled && (self.config.dismissBanners || r.dismissBanner)
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let front = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self.stopInputWatch()
            self.markSeen(front)
        }
        if Self.isDemo { loadDemo() } else { watcher.start() }
    }

    // MARK: seen when you switch to the app
    private func isApp(_ front: NSRunningApplication, named name: String) -> Bool {
        if let b = rule(for: name)?.bundleID, b == front.bundleIdentifier { return true }
        let names = [front.localizedName, front.bundleURL?.deletingPathExtension().lastPathComponent].compactMap { $0 }
        return names.contains { $0.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }
    /// Alerts from the app now in front are seen: they leave the list, and the bell falls back to the newest alert still unseen.
    private func markSeen(_ front: NSRunningApplication) {
        guard config.clearOnAppFocus, !(pending.isEmpty && alerts.isEmpty) else { return }
        var verdict: [String: Bool] = [:]
        func isFront(_ name: String) -> Bool {
            if let v = verdict[name] { return v }
            let v = isApp(front, named: name); verdict[name] = v; return v
        }
        let listed = alerts.count
        alerts.removeAll { isFront($0.app) }
        if alerts.count != listed { saveHistory() }
        var removed = 0
        for app in pending.keys.filter(isFront) {
            removed += pending.removeValue(forKey: app)?.count ?? 0
        }
        if removed > 0 {
            unread = max(0, unread - removed)
            iconColor = pending.values.max { $0.sequence < $1.sequence }?.color
        }
        if verbose, removed > 0 || alerts.count != listed {
            print("SEEN front=\(front.localizedName ?? "?") cleared=\(removed) delisted=\(listed - alerts.count) unread=\(unread) bellColored=\(iconColor != nil)"); fflush(stdout)
        }
    }
    /// The app was already in front when it alerted: count it as seen at your next click or keypress there.
    private func watchInputIfInFront(_ app: String) {
        guard config.clearOnAppFocus, inputWatch == nil,
              let front = NSWorkspace.shared.frontmostApplication, isApp(front, named: app) else { return }
        inputWatchStart = Date()
        inputWatch = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] _ in
            guard let self, Date().timeIntervalSince(self.inputWatchStart) > 3 else { return }   // let the bell show first
            self.stopInputWatch()
            if let f = NSWorkspace.shared.frontmostApplication { self.markSeen(f) }
        }
    }
    private func stopInputWatch() {
        if let w = inputWatch { NSEvent.removeMonitor(w); inputWatch = nil }
    }

    func loadDemo() {
        var slack = AppRule(name: "Slack", sound: "Glass", colorHex: "#7C3AED", style: .allEdges)
        slack.rules = [KeywordRule(field: .any, text: "urgent", sound: "Hero", flash: true)]
        slack.volume = 1.4
        config = Config()
        config.apps = [
            slack,
            AppRule(name: "Mail", sound: "Ping", colorHex: "#0A84FF", style: .top),
            AppRule(name: "Messages", sound: "Purr", colorHex: "#30D158", style: .leftRight),
            AppRule(name: "Calendar", sound: "Submarine", colorHex: "#FF453A", style: .full),
            AppRule(name: "Reminders", sound: "Tink", colorHex: "#FF9F0A", style: .bottom),
        ]
        config.savePreview = true
        config.seenNames = ["Amazon", "Home"]
        let now = Date()
        alerts = [
            AlertRecord(date: now.addingTimeInterval(-40), app: "Slack", title: "#launch", body: "The build is ready for review"),
            AlertRecord(date: now.addingTimeInterval(-400), app: "Calendar", title: "Design review", body: "In 10 minutes"),
            AlertRecord(date: now.addingTimeInterval(-1500), app: "Messages", title: "Sam", body: "Are we still on for lunch?"),
            AlertRecord(date: now.addingTimeInterval(-3200), app: "Mail", title: "Invoice 1042", body: "Your receipt is attached"),
            AlertRecord(date: now.addingTimeInterval(-7000), app: "Reminders", title: "Water the plants", body: nil),
        ]
        unread = 2
        iconColor = NSColor(hex: slack.colorHex)
        trusted = true
        pane = .app(slack.id)
    }

    // MARK: persistence
    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let d = try? e.encode(self.config) { try? d.write(to: self.configURL, options: .atomic) }
            self.saveWork = nil
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
    private let writer = DispatchQueue(label: "appchime.history", qos: .utility)
    private var historyWork: DispatchWorkItem?
    private func saveHistory() {
        guard historyWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.commitHistory() }
        historyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
    private func commitHistory() {
        historyWork = nil
        let snapshot = alerts, url = historyURL
        writer.async {
            do { try JSONEncoder().encode(snapshot).write(to: url, options: .atomic) }
            catch { NSLog("Could not save alert history: %@", error.localizedDescription) }
        }
    }
    func flush() {
        if historyWork != nil { historyWork?.cancel(); commitHistory() }
        writer.sync {}
        if let work = saveWork { work.perform(); saveWork = nil }
    }
    private static let expressions: NSCache<NSString, NSRegularExpression> = {
        let cache = NSCache<NSString, NSRegularExpression>()
        cache.countLimit = 64
        return cache
    }()
    static func regex(_ pattern: String) -> NSRegularExpression? {
        if let cached = expressions.object(forKey: pattern as NSString) { return cached }
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return nil }
        expressions.setObject(re, forKey: pattern as NSString)
        return re
    }
    func clearHistory() { alerts = []; unread = 0; saveHistory() }

    // MARK: notifications
    func rule(for app: String) -> AppRule? {
        config.apps.first { $0.name.compare(app, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    static func matches(_ k: KeywordRule, title: String, subtitle: String, body: String) -> Bool {
        let t = k.text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return false }
        switch k.field {
        case .title: return title.localizedCaseInsensitiveContains(t)
        case .body: return body.localizedCaseInsensitiveContains(t)
        case .any: return [title, subtitle, body].contains { $0.localizedCaseInsensitiveContains(t) }
        case .regex:
            guard let re = regex(t) else { return false }
            let all = [title, subtitle, body].joined(separator: "\n")
            return re.firstMatch(in: all, range: NSRange(all.startIndex..., in: all)) != nil
        }
    }

    func handle(app: String, title: String, subtitle: String, body: String) {
        guard config.enabled else { return }
        if verbose { print("BANNER app=\(app) | title=\(title) | subtitle=\(subtitle) | body=\(body)"); fflush(stdout) }
        let named = rule(for: app)
        let r: AppRule? = named ?? (config.other.enabled ? config.other : nil)

        if named == nil {
            // Remember the name so it can be added from Settings, even when it isn't listed.
            if !config.seenNames.contains(where: { $0.caseInsensitiveCompare(app) == .orderedSame }) {
                config.seenNames.insert(app, at: 0)
                if config.seenNames.count > 60 { config.seenNames.removeLast(config.seenNames.count - 60) }
            }
            // Apps without an entry are ignored unless you chose to list them or "All other apps" is on.
            if !config.listUnconfigured && !config.other.enabled { return }
        }
        var rec = AlertRecord(app: app)
        if config.savePreview { rec.title = title.isEmpty ? nil : title; rec.body = body.isEmpty ? nil : String(body.prefix(140)) }
        alerts.insert(rec, at: 0)
        if alerts.count > 200 { alerts.removeLast(alerts.count - 200) }
        unread += 1
        pending[app, default: Pending()].count += 1
        watchInputIfInFront(app)
        saveHistory()

        guard let r, r.enabled else { return }
        // The same app alerting twice within 1.5s (e.g. a banner plus a direct alert) plays once.
        let key = app.lowercased()
        if let t = lastEffect[key], Date().timeIntervalSince(t) < 1.5 { return }
        if lastEffect.count > 64 { lastEffect = lastEffect.filter { Date().timeIntervalSince($0.value) < 1.5 } }
        lastEffect[key] = Date()
        let hit = r.rules.first { Self.matches($0, title: title, subtitle: subtitle, body: body) }
        if verbose { print("ACTION sound=\(hit?.sound ?? r.sound) soundOn=\(hit != nil || r.soundOn) flash=\(hit?.flash ?? r.flashOn) rule=\(hit?.text ?? "-")"); fflush(stdout) }
        if config.playSounds, hit != nil || r.soundOn { player.play(hit?.sound ?? r.sound, volume: r.volume) }
        let color = NSColor(hex: r.colorHex)
        if hit?.flash ?? r.flashOn, !watcher.displayAsleep { flash(r, name: app) }
        blinkIcon(color, app: app)
    }

    /// Direct alerts from scripts: appchime://alert?app=Visual%20Studio%20Code&title=...&body=...
    func handle(url: URL) {
        guard url.scheme == "appchime", url.host == "alert",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return }
        func q(_ n: String) -> String { items.first { $0.name == n }?.value ?? "" }
        let app = q("app")
        guard !app.isEmpty else { return }
        handle(app: app, title: q("title"), subtitle: "", body: q("body"))
    }

    func flash(_ r: AppRule, name: String) {
        flasher.flash(name: name, color: NSColor(hex: r.colorHex), style: r.style,
                      intensity: r.intensity ?? config.intensity, length: r.length ?? config.length, repeats: r.repeats ?? config.repeats)
    }

    /// The menu-bar bell takes the app's color and keeps it until the alert is seen (menu opened, or its app brought to the front).
    private func blinkIcon(_ c: NSColor, app: String) {
        iconColor = c
        sequence += 1
        pending[app]?.color = c
        pending[app]?.sequence = sequence
    }

    // MARK: apps
    func addApp(name: String, bundleID: String?) -> UUID {
        if let e = rule(for: name) { return e.id }
        let n = config.apps.count
        let r = AppRule(name: name, bundleID: bundleID, sound: Self.starterSounds[n % Self.starterSounds.count],
                        colorHex: Self.palette[n % Self.palette.count])
        config.apps.append(r)
        return r.id
    }
    func addAppFromPanel() -> UUID? {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = false
        p.message = "Choose the app whose notifications should get their own sound"
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url else { return nil }
        var name = FileManager.default.displayName(atPath: u.path)
        if name.hasSuffix(".app") { name.removeLast(4) }
        return addApp(name: name, bundleID: Bundle(url: u)?.bundleIdentifier)
    }
    /// App names that sent notifications but have no entry yet.
    var detected: [String] { config.seenNames.filter { rule(for: $0) == nil } }
    func forget(seen name: String) { config.seenNames.removeAll { $0 == name } }
    /// Add an app by typing the name shown on its notifications (for iPhone apps mirrored to the Mac).
    func addAppByName() -> UUID? {
        let alert = NSAlert()
        alert.messageText = "Add an app by name"
        alert.informativeText = "Type the app's name exactly as it appears at the top of its notifications. Use this for iPhone apps whose notifications show up on your Mac."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "App name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Add"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : addApp(name: name, bundleID: nil)
    }
    func chooseSoundFile() -> String? {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.message = "Choose a sound file"
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url, let id = SoundLibrary.importFile(u) else { return nil }
        sounds = SoundLibrary.all()
        return id
    }
    func open(appNamed name: String) {
        if let b = rule(for: name)?.bundleID, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) {
            NSWorkspace.shared.openApplication(at: u, configuration: .init())
        } else if let u = ["/Applications", NSHomeDirectory() + "/Applications", "/System/Applications"]
            .map({ URL(fileURLWithPath: $0).appendingPathComponent(name + ".app") }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            NSWorkspace.shared.openApplication(at: u, configuration: .init())
        }
    }

    // MARK: system
    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set { do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {}; objectWillChange.send() }
    }
    func askForAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }
}
