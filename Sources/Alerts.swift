import Foundation

/// Time that only moves forward and keeps counting during sleep, so changing the clock can't silence alerts.
func steadyTime() -> TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000 }

/// Decides whether an alert is a second copy of one already handled, and whether its sound and flash should go ahead.
struct AlertGate {
    enum Source { case banner, script }
    static let window: TimeInterval = 1.5
    /// Priority of an alert that matched no keyword rule. Rules count up from 0, and lower is more important.
    static let routine = Int.max

    private struct Recent { var title: String; var body: String; var source: Source; var time: TimeInterval; var delivered: Bool }
    private var recent: [String: [Recent]] = [:]
    private var lastEffect: [String: (time: TimeInterval, priority: Int)] = [:]

    /// The same text arriving twice within the window is one alert, e.g. a script's link plus its banner.
    /// Two banners are always two messages, since macOS shows each message once.
    /// Returns nil for a new alert; for a copy, whether the original was delivered.
    mutating func copyDelivered(app: String, title: String, body: String, source: Source, now: TimeInterval) -> Bool? {
        recent = recent.compactMapValues { let r = $0.filter { now - $0.time < Self.window }; return r.isEmpty ? nil : r }
        return recent[app]?.last { $0.title == title && $0.body == body && !($0.source == .banner && source == .banner) }?.delivered
    }
    mutating func remember(app: String, title: String, body: String, source: Source, delivered: Bool, now: TimeInterval) {
        var list = recent[app] ?? []
        list.append(Recent(title: title, body: body, source: source, time: now, delivered: delivered))
        recent[app] = Array(list.suffix(16))
    }

    /// One effect per app per window, unless a more important rule matched.
    func allows(app: String, priority: Int, now: TimeInterval) -> Bool {
        guard let last = lastEffect[app], now - last.time < Self.window else { return true }
        return priority < last.priority
    }
    mutating func effectStarted(app: String, priority: Int, now: TimeInterval) {
        lastEffect = lastEffect.filter { now - $0.value.time < Self.window }
        lastEffect[app] = (now, priority)
    }
}

/// Remembers which banners were already reported, so each appearance is reported once.
struct BannerTracker {
    struct Item { var id: String; var desc: String; var title: String; var subtitle: String; var body: String }
    /// A banner without an ID may drop out briefly while macOS rearranges the screen.
    static let grace: TimeInterval = 2
    static let limit = 384

    private struct Entry { var item: Item; var visible: Bool; var lastSeen: TimeInterval }
    private var entries: [String: Entry] = [:]
    var count: Int { entries.count }

    /// Takes everything on screen now and returns the positions of the banners to report.
    mutating func update(_ items: [Item], now: TimeInterval) -> [Int] {
        var fresh: [Int] = [], present = Set<String>(), repeats: [String: Int] = [:]
        for (i, item) in items.enumerated() {
            var key = "id:" + item.id
            if item.id.isEmpty {
                let n = repeats[item.desc, default: 0]; repeats[item.desc] = n + 1
                key = "text:\(n):" + item.desc
            }
            present.insert(key)
            guard let old = entries[key] else {
                fresh.append(i); entries[key] = Entry(item: item, visible: true, lastSeen: now); continue
            }
            var merged = item
            if item.id.isEmpty {
                // No ID: the same text coming back after it went away is a new banner.
                if !old.visible, now - old.lastSeen > Self.grace { fresh.append(i) }
            } else {
                // Same ID: macOS lists old banners again when Notification Center opens, so only new text counts.
                func changed(_ a: String, _ b: String) -> Bool { !a.isEmpty && !b.isEmpty && a != b }
                if changed(old.item.title, item.title) || changed(old.item.subtitle, item.subtitle) || changed(old.item.body, item.body) { fresh.append(i) }
                if merged.title.isEmpty { merged.title = old.item.title }
                if merged.subtitle.isEmpty { merged.subtitle = old.item.subtitle }
                if merged.body.isEmpty { merged.body = old.item.body }
            }
            entries[key] = Entry(item: merged, visible: true, lastSeen: now)
        }
        // lastSeen of a banner that just went away becomes the moment it was found missing.
        for (key, e) in entries where e.visible && !present.contains(key) { entries[key]?.visible = false; entries[key]?.lastSeen = now }
        if entries.count > Self.limit {
            let old = entries.filter { !$0.value.visible }.sorted { $0.value.lastSeen < $1.value.lastSeen }
            for (key, _) in old.prefix(entries.count - 256) { entries[key] = nil }
        }
        return fresh
    }
}
