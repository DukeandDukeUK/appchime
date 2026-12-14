import AppKit
import ApplicationServices

/// Watches Notification Center for banners. Event-driven: macOS calls us when a banner
/// appears, so nothing runs between notifications. A light health check re-attaches if
/// Notification Center restarts; it runs often while you're using the Mac and rarely
/// when you're away, and stops completely while the display sleeps.
final class Watcher {
    static let ncBundleID = "com.apple.notificationcenterui"
    var onBanner: ((_ app: String, _ title: String, _ subtitle: String, _ body: String) -> Void)?
    var onTrustChange: ((Bool) -> Void)?
    /// Asked after a banner is reported: should it be closed right away?
    var shouldDismiss: ((_ app: String) -> Bool)?

    private var observer: AXObserver?
    private var pid: pid_t = 0
    private var seen: [String: Date] = [:]
    private var scanPending = false
    private var healthTimer: Timer?
    private(set) var displayAsleep = false
    private var lastTrust: Bool?

    func start() {
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.health() }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == Self.ncBundleID { self?.attach() }
        }
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.displayAsleep = true; self?.healthTimer?.invalidate(); self?.healthTimer = nil
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.displayAsleep = false; self?.health()
        }
        health()
    }

    private func health() {
        let trusted = AXIsProcessTrusted()
        if trusted != lastTrust { lastTrust = trusted; onTrustChange?(trusted) }
        let nc = NSRunningApplication.runningApplications(withBundleIdentifier: Self.ncBundleID).first
        if trusted, let nc, nc.processIdentifier != pid || observer == nil { attach() }
        if !trusted { detach() }
        guard !displayAsleep else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        // Not yet permitted: check quickly so the permission is picked up without a restart.
        let interval: TimeInterval = !trusted ? (idle < 120 ? 3 : 60) : (idle < 120 ? 20 : 300)
        healthTimer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: false) { [weak self] _ in self?.health() }
        t.tolerance = interval * 0.3
        RunLoop.main.add(t, forMode: .common)
        healthTimer = t
    }

    private func detach() {
        if let o = observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes) }
        observer = nil; pid = 0
    }

    private func attach() {
        detach()
        guard AXIsProcessTrusted(),
              let nc = NSRunningApplication.runningApplications(withBundleIdentifier: Self.ncBundleID).first else { return }
        let p = nc.processIdentifier
        var obs: AXObserver?
        let cb: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            Unmanaged<Watcher>.fromOpaque(refcon).takeUnretainedValue().scheduleScan()
        }
        guard AXObserverCreate(p, cb, &obs) == .success, let obs else { return }
        let app = AXUIElementCreateApplication(p)
        let me = Unmanaged.passUnretained(self).toOpaque()
        var ok = false
        for n in ["AXWindowCreated", "AXCreated", "AXLayoutChanged"] {
            if AXObserverAddNotification(obs, app, n as CFString, me) == .success { ok = true }
        }
        guard ok else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        observer = obs; pid = p
        // Mark banners already on screen as seen so a restart doesn't replay them.
        for b in banners(in: app) { seen[b.key] = Date() }
    }

    private func scheduleScan() {
        guard !scanPending else { return }
        scanPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.scanPending = false; self?.scan(retry: true)
        }
    }

    private struct Banner { var element: AXUIElement; var key: String; var desc: String; var title: String; var subtitle: String; var body: String }

    private func scan(retry: Bool) {
        guard pid != 0 else { return }
        let app = AXUIElementCreateApplication(pid)
        var incomplete = false
        for b in banners(in: app) where seen[b.key] == nil {
            if b.desc.isEmpty && b.title.isEmpty && b.body.isEmpty { incomplete = true; continue }
            seen[b.key] = Date()
            let name = Self.appName(desc: b.desc, title: b.title, subtitle: b.subtitle, body: b.body)
            onBanner?(name, b.title, b.subtitle, b.body)
            if shouldDismiss?(name) == true { close(b.element) }
        }
        if incomplete && retry {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.scan(retry: false) }
        }
        if seen.count > 384 {
            let cut = Date().addingTimeInterval(-900)
            seen = Dictionary(uniqueKeysWithValues: seen.filter { $0.value > cut }.sorted { $0.value > $1.value }.prefix(256).map { ($0.key, $0.value) })
        }
    }

    /// Presses the banner's own "Close" action (the same as its ✕ button).
    private func close(_ e: AXUIElement) {
        var acts: CFArray?
        guard AXUIElementCopyActionNames(e, &acts) == .success, let names = acts as? [String] else { return }
        for a in names where a.contains("Name:Close") { AXUIElementPerformAction(e, a as CFString) }
    }

    /// The banner's description reads "App, title, subtitle, body". The app name is whatever
    /// comes before the first of the text parts.
    static func appName(desc: String, title: String, subtitle: String, body: String) -> String {
        for part in [title, subtitle, body] where !part.isEmpty {
            if let r = desc.range(of: ", " + part) { return String(desc[..<r.lowerBound]) }
        }
        return desc.components(separatedBy: ", ").first ?? desc
    }

    private func str(_ e: AXUIElement, _ a: String) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success else { return "" }
        return v as? String ?? ""
    }
    private func children(_ e: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v) == .success else { return [] }
        return v as? [AXUIElement] ?? []
    }

    private func banners(in root: AXUIElement) -> [Banner] {
        var out: [Banner] = []
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard depth < 10 else { return }
            for c in children(e) {
                let role = str(c, "AXRole")
                if role == "AXMenuBar" { continue }
                let sub = str(c, "AXSubrole")
                if sub.hasPrefix("AXNotificationCenterBanner") || sub.hasPrefix("AXNotificationCenterAlert") {
                    var b = Banner(element: c, key: "", desc: str(c, "AXDescription"), title: "", subtitle: "", body: "")
                    for t in children(c) where str(t, "AXRole") == "AXStaticText" {
                        let v = str(t, "AXValue")
                        switch str(t, "AXIdentifier") {
                        case "title": b.title = v
                        case "subtitle": b.subtitle = v
                        case "body": b.body = v
                        default: break
                        }
                    }
                    let ident = str(c, "AXIdentifier")
                    b.key = ident.isEmpty ? b.desc : ident
                    out.append(b)
                } else if role == "AXWindow" || role == "AXGroup" || role == "AXScrollArea" {
                    walk(c, depth + 1)
                }
            }
        }
        walk(root, 0)
        return out
    }
}
