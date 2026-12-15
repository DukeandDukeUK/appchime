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
    /// Settings → History, newest first.
    @Published var alerts: [AlertRecord] = []
    static let historyLimit = 100
    /// The dropdown menu: alerts not yet cleared by you or by switching to their app.
    var menuAlerts: [AlertRecord] { alerts.filter { $0.cleared != true } }
    @Published var unread = 0 {
        didSet { if unread == 0 { pending.removeAll(); stopInputWatch(); if iconColor != nil { iconColor = nil } } }
    }
    @Published var trusted = AXIsProcessTrusted()
    @Published var iconColor: NSColor?
    @Published var sounds: [SoundItem] = SoundLibrary.all()
    @Published var pane: Pane? = .general
    /// Set while changes aren't reaching the disk; cleared by the next save that works.
    @Published private(set) var configUnsaved = false
    @Published private(set) var historyUnsaved = false
    /// Tells you once that a damaged settings file was replaced.
    @Published var settingsNote: String?

    let watcher = Watcher()
    lazy var player = SoundPlayer()
    let flasher = Flasher()
    private var saveWork: DispatchWorkItem?
    private var gate = AlertGate()
    // Replaced by the self-check, so it can run without sound, flashes or waiting.
    var now: () -> TimeInterval = steadyTime
    lazy var playSound: (String, Double) -> Void = { [unowned self] in self.player.play($0, volume: $1) }
    lazy var showFlash: (AppRule, String) -> Void = { [unowned self] in self.flash($0, name: $1) }
    lazy var displayAsleep: () -> Bool = { [unowned self] in self.watcher.displayAsleep }
    /// One counter and last effect per app, regardless of burst length.
    private struct Pending { var count = 0; var color: NSColor?; var sequence = 0 }
    private var pending: [String: Pending] = [:]
    private var sequence = 0
    private var inputWatch: Any?
    private var inputWatchStart = Date()
    let configFile = SavedFile<Config>(Store.dir.appendingPathComponent("config.json"), keepsGoodCopy: true, pretty: true)
    let historyFile = SavedFile<[AlertRecord]>(Store.dir.appendingPathComponent("history.json"), keepsGoodCopy: false, pretty: false)
    /// APPCHIME_LOG=1 logs what happened without any message text. APPCHIME_LOG=full includes the text.
    private let verbose = ProcessInfo.processInfo.environment["APPCHIME_LOG"] != nil
    private let logsText = ProcessInfo.processInfo.environment["APPCHIME_LOG"] == "full"

    private init() {
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        loadConfig()
        if verbose { print("LOADED apps=\(config.apps.count) listUnconfigured=\(config.listUnconfigured)"); fflush(stdout) }
        loadHistory()
        watcher.onBanner = { [weak self] app, title, subtitle, body in self?.handle(app: app, title: title, subtitle: subtitle, body: body, source: .banner) ?? false }
        watcher.onTrustChange = { [weak self] t in self?.trusted = t }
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
    /// Alerts from the app now in front are seen: they leave the menu but stay in History, and the bell falls back to the newest alert still unseen.
    private func markSeen(_ front: NSRunningApplication) {
        guard config.clearOnAppFocus, !(pending.isEmpty && menuAlerts.isEmpty) else { return }
        var verdict: [String: Bool] = [:]
        func isFront(_ name: String) -> Bool {
            if let v = verdict[name] { return v }
            let v = isApp(front, named: name); verdict[name] = v; return v
        }
        let delisted = clearFromMenu(where: isFront)
        var removed = 0
        for app in pending.keys.filter(isFront) {
            removed += pending.removeValue(forKey: app)?.count ?? 0
        }
        if removed > 0 {
            unread = max(0, unread - removed)
            iconColor = pending.values.max { $0.sequence < $1.sequence }?.color
        }
        if verbose, removed > 0 || delisted > 0 {
            print("SEEN front=\(front.localizedName ?? "?") cleared=\(removed) delisted=\(delisted) unread=\(unread) bellColored=\(iconColor != nil)"); fflush(stdout)
        }
    }
    @discardableResult
    func clearFromMenu(where matches: (String) -> Bool) -> Int {
        var list = alerts, n = 0
        for i in list.indices where list[i].cleared != true && matches(list[i].app) { list[i].cleared = true; n += 1 }
        if n > 0 { alerts = list; saveHistory() }
        return n
    }
    /// The menu's Clear button. History keeps the alerts.
    func clearMenu() { clearFromMenu { _ in true }; unread = 0 }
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
    private func loadConfig() {
        switch configFile.load() {
        case .missing: break
        case .ok(let c): config = c; configUnsaved = false
        case .blocked: configUnsaved = true
        case .damaged(let good):
            if let good { config = good }
            settingsNote = good == nil
                ? "Your settings file was damaged, so AppChime started with default settings. The damaged file was kept."
                : "Your settings file was damaged. AppChime restored your last saved settings and kept the damaged file."
            saveConfig()
        }
    }
    private func loadHistory() {
        switch historyFile.load() {
        case .missing, .damaged: historyUnsaved = false
        case .ok(let a):
            let ids = Set(alerts.map(\.id))
            alerts = Array((alerts + a.filter { !ids.contains($0.id) }).prefix(Self.historyLimit)); historyUnsaved = false
        case .blocked: historyUnsaved = true
        }
    }
    private func saveConfig() {
        do { try configFile.save(config); if configUnsaved { configUnsaved = false } }
        catch { if !configUnsaved { configUnsaved = true }; NSLog("Could not save settings: %@", error.localizedDescription) }
    }
    /// Try again after a failed save. A file that couldn't be read before is read first, so it isn't overwritten.
    func retrySaving() {
        if configUnsaved {
            do { try configFile.save(config); configUnsaved = false }
            catch is SavedFile<Config>.Blocked { loadConfig() }
            catch { NSLog("Could not save settings: %@", error.localizedDescription) }
        }
        if historyUnsaved {
            writer.sync {}
            do { try historyFile.save(alerts); historyUnsaved = false }
            catch is SavedFile<[AlertRecord]>.Blocked { loadHistory(); if !historyUnsaved { saveHistory() } }
            catch { NSLog("Could not save alert history: %@", error.localizedDescription) }
        }
    }
    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.saveConfig()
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
        let snapshot = alerts, file = historyFile
        writer.async { [weak self] in
            var failed = false
            do { try file.save(snapshot) }
            catch { failed = true; NSLog("Could not save alert history: %@", error.localizedDescription) }
            DispatchQueue.main.async { if let self, self.historyUnsaved != failed { self.historyUnsaved = failed } }
        }
    }
    func flush() {
        if historyWork != nil { historyWork?.cancel(); commitHistory() }
        writer.sync {}
        if let work = saveWork { work.cancel(); saveWork = nil; saveConfig() } else if configUnsaved { saveConfig() }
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
    func clearHistory() { alerts = []; unread = 0; historyFile.deleteSetAside(); saveHistory() }

    // MARK: message previews
    /// Saved text is only shown or searched while previews are on.
    func title(of a: AlertRecord) -> String? { config.savePreview ? a.title : nil }
    func body(of a: AlertRecord) -> String? { config.savePreview ? a.body : nil }
    func alerts(matching query: String) -> [AlertRecord] {
        query.isEmpty ? alerts : alerts.filter { a in
            [a.app, title(of: a) ?? "", body(of: a) ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }
    var hasSavedPreviews: Bool { alerts.contains { $0.title != nil || $0.body != nil } }
    /// Removes saved message text but keeps which app alerted and when.
    func erasePreviews() {
        alerts = alerts.map { var a = $0; a.title = nil; a.body = nil; return a }
        historyFile.deleteSetAside()
        historyWork?.cancel(); commitHistory()
    }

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

    /// Returns whether the alert's banner should be closed.
    @discardableResult
    func handle(app: String, title: String, subtitle: String, body: String, source: AlertGate.Source) -> Bool {
        guard config.enabled else { return false }
        if verbose {
            print(logsText ? "BANNER app=\(app) | title=\(title) | subtitle=\(subtitle) | body=\(body)"
                           : "BANNER app=\(app) | title=\(title.count) characters | body=\(body.count) characters"); fflush(stdout)
        }
        let named = rule(for: app)
        let r: AppRule? = named ?? (config.other.enabled ? config.other : nil)

        if named == nil {
            // Remember the name so it can be added from Settings, even when it isn't listed.
            if !config.seenNames.contains(where: { $0.caseInsensitiveCompare(app) == .orderedSame }) {
                config.seenNames.insert(app, at: 0)
                if config.seenNames.count > 60 { config.seenNames.removeLast(config.seenNames.count - 60) }
            }
            // Apps without an entry are ignored unless you chose to list them or "All other apps" is on.
            if !config.listUnconfigured && !config.other.enabled { return false }
        }
        let key = app.lowercased(), time = now()
        // Only apps with their own entry have their banners closed.
        let mayClose = named.map { $0.enabled && (config.dismissBanners || $0.dismissBanner) } ?? false
        if let delivered = gate.copyDelivered(app: key, title: title, body: body, source: source, now: time) { return mayClose && delivered }

        var rec = AlertRecord(app: app)
        if config.savePreview { rec.title = title.isEmpty ? nil : title; rec.body = body.isEmpty ? nil : String(body.prefix(140)) }
        alerts.insert(rec, at: 0)
        if alerts.count > Self.historyLimit { alerts.removeLast(alerts.count - Self.historyLimit) }
        unread += 1
        pending[app, default: Pending()].count += 1
        watchInputIfInFront(app)
        saveHistory()

        // Rules come first, so an important message still gets through right after a routine one.
        var delivered = false
        if let r, r.enabled {
            let index = r.rules.firstIndex { Self.matches($0, title: title, subtitle: subtitle, body: body) }
            let hit = index.map { r.rules[$0] }, priority = index ?? AlertGate.routine
            let wantsSound = config.playSounds && (hit != nil || r.soundOn), wantsFlash = hit?.flash ?? r.flashOn
            let allowed = gate.allows(app: key, priority: priority, now: time)
            let sounds = allowed && wantsSound, flashes = allowed && wantsFlash && !displayAsleep()
            if sounds { playSound(hit?.sound ?? r.sound, r.volume) }
            if flashes { showFlash(r, app) }
            if sounds || flashes { gate.effectStarted(app: key, priority: priority, now: time) }
            // A skipped sound or flash leaves the banner up, so nothing goes by unnoticed.
            delivered = sounds || flashes || !(wantsSound || wantsFlash)
            if verbose { print("ACTION sound=\(sounds) flash=\(flashes) rule=\(index.map { String($0 + 1) } ?? "-") closeBanner=\(mayClose && delivered)"); fflush(stdout) }
            blinkIcon(NSColor(hex: r.colorHex), app: app)
        }
        gate.remember(app: key, title: title, body: body, source: source, delivered: delivered, now: time)
        return mayClose && delivered
    }

    /// Direct alerts from scripts: appchime://alert?app=Visual%20Studio%20Code&title=...&body=...
    func handle(url: URL) {
        guard url.scheme == "appchime", url.host == "alert",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return }
        func q(_ n: String) -> String { items.first { $0.name == n }?.value ?? "" }
        let app = q("app")
        guard !app.isEmpty else { return }
        handle(app: app, title: q("title"), subtitle: "", body: q("body"), source: .script)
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
