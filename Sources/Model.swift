import SwiftUI
import AppKit

enum FlashStyle: String, Codable, CaseIterable, Identifiable {
    case full = "Full screen", allEdges = "All edges", top = "Top edge", bottom = "Bottom edge"
    case left = "Left edge", right = "Right edge", topBottom = "Top & bottom", leftRight = "Left & right"
    var id: String { rawValue }
}
enum Intensity: String, Codable, CaseIterable, Identifiable {
    case gentle = "Gentle", normal = "Normal", strong = "Strong"
    var id: String { rawValue }
    var alpha: Double { switch self { case .gentle: 0.35; case .normal: 0.65; case .strong: 0.95 } }
}
enum FlashLength: String, Codable, CaseIterable, Identifiable {
    case short = "Short", medium = "Medium", long = "Long"
    var id: String { rawValue }
    var seconds: Double { switch self { case .short: 0.35; case .medium: 0.8; case .long: 1.6 } }
}
enum MatchField: String, Codable, CaseIterable, Identifiable {
    case any = "Title or body contains", title = "Title contains", body = "Body contains", regex = "Matches pattern"
    var id: String { rawValue }
}

struct KeywordRule: Codable, Identifiable, Hashable {
    var id = UUID()
    var field: MatchField = .any
    var text = ""
    var sound = "Hero"
    var flash = true
}

struct AppRule: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var bundleID: String?
    var enabled = true
    var soundOn = true
    var sound = "Glass"
    var volume = 1.0
    var flashOn = true
    var colorHex = "#00C2FF"
    var style: FlashStyle = .allEdges
    var intensity: Intensity?
    var length: FlashLength?
    var repeats: Int?
    var rules: [KeywordRule] = []
    /// Close the macOS banner right after alerting, so it doesn't linger or pile up.
    var dismissBanner = false
}

extension AppRule {
    /// Tolerant decoding: entries saved by an older version (missing newer keys) still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try c.decodeIfPresent(String.self, forKey: .name) ?? "")
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? id
        bundleID = try c.decodeIfPresent(String.self, forKey: .bundleID)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        soundOn = try c.decodeIfPresent(Bool.self, forKey: .soundOn) ?? soundOn
        sound = try c.decodeIfPresent(String.self, forKey: .sound) ?? sound
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? volume
        flashOn = try c.decodeIfPresent(Bool.self, forKey: .flashOn) ?? flashOn
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? colorHex
        style = try c.decodeIfPresent(FlashStyle.self, forKey: .style) ?? style
        intensity = try c.decodeIfPresent(Intensity.self, forKey: .intensity)
        length = try c.decodeIfPresent(FlashLength.self, forKey: .length)
        repeats = try c.decodeIfPresent(Int.self, forKey: .repeats)
        rules = try c.decodeIfPresent([KeywordRule].self, forKey: .rules) ?? rules
        dismissBanner = try c.decodeIfPresent(Bool.self, forKey: .dismissBanner) ?? dismissBanner
    }
}

struct Config: Codable {
    var enabled = true
    var playSounds = true
    var intensity: Intensity = .normal
    var length: FlashLength = .medium
    var repeats = 1
    var showBadge = true
    var savePreview = false
    var apps: [AppRule] = []
    var other = AppRule(name: "All other apps", enabled: false, sound: "Tink", colorHex: "#8E8E93")
    /// Show apps without an entry in Recent Alerts and the unread count.
    var listUnconfigured = false
    /// Names of apps that sent a notification but have no entry yet (offered in Settings).
    var seenNames: [String] = []
    /// Close banners right after alerting, for every app that has an entry.
    var dismissBanners = false
    /// Mark an app's alerts as seen when that app comes to the front.
    var clearOnAppFocus = true
}

extension Config {
    /// Tolerant decoding: settings saved by an older version (missing newer keys) still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        playSounds = try c.decodeIfPresent(Bool.self, forKey: .playSounds) ?? playSounds
        intensity = try c.decodeIfPresent(Intensity.self, forKey: .intensity) ?? intensity
        length = try c.decodeIfPresent(FlashLength.self, forKey: .length) ?? length
        repeats = try c.decodeIfPresent(Int.self, forKey: .repeats) ?? repeats
        showBadge = try c.decodeIfPresent(Bool.self, forKey: .showBadge) ?? showBadge
        savePreview = try c.decodeIfPresent(Bool.self, forKey: .savePreview) ?? savePreview
        apps = try c.decodeIfPresent([AppRule].self, forKey: .apps) ?? apps
        other = try c.decodeIfPresent(AppRule.self, forKey: .other) ?? other
        listUnconfigured = try c.decodeIfPresent(Bool.self, forKey: .listUnconfigured) ?? listUnconfigured
        seenNames = try c.decodeIfPresent([String].self, forKey: .seenNames) ?? seenNames
        dismissBanners = try c.decodeIfPresent(Bool.self, forKey: .dismissBanners) ?? dismissBanners
        clearOnAppFocus = try c.decodeIfPresent(Bool.self, forKey: .clearOnAppFocus) ?? clearOnAppFocus
    }
}

struct AlertRecord: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var app: String
    var title: String?
    var body: String?
    /// Cleared from the dropdown menu. It stays in Settings → History.
    var cleared: Bool?
}

extension NSColor {
    convenience init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces); if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0; Scanner(string: s).scanHexInt64(&v)
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
    var hex: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
    var isLight: Bool {
        let c = usingColorSpace(.sRGB) ?? self
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.6
    }
}

struct SoundItem: Identifiable, Hashable { var id: String; var label: String }

enum SoundLibrary {
    static let systemDir = URL(fileURLWithPath: "/System/Library/Sounds")
    static var userDir: URL { Store.dir.appendingPathComponent("Sounds") }
    static let exts = ["aiff", "aif", "wav", "mp3", "m4a", "caf"]

    static func all() -> [SoundItem] {
        var out: [SoundItem] = []
        let fm = FileManager.default
        let sys = ((try? fm.contentsOfDirectory(at: systemDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { exts.contains($0.pathExtension.lowercased()) }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
        out += sys.map { SoundItem(id: $0, label: $0) }
        let mine = ((try? fm.contentsOfDirectory(at: userDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { exts.contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        out += mine.map { SoundItem(id: $0.path, label: "★ " + $0.deletingPathExtension().lastPathComponent) }
        return out
    }
    static func url(for id: String) -> URL? {
        if id.hasPrefix("/") { return FileManager.default.fileExists(atPath: id) ? URL(fileURLWithPath: id) : nil }
        for e in exts {
            let u = systemDir.appendingPathComponent(id + "." + e)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }
    /// Copies a chosen audio file into AppChime's own folder so it keeps working if the original moves.
    static func importFile(_ src: URL) -> String? {
        let fm = FileManager.default
        try? fm.createDirectory(at: userDir, withIntermediateDirectories: true)
        let dst = userDir.appendingPathComponent(src.lastPathComponent)
        if !fm.fileExists(atPath: dst.path) { do { try fm.copyItem(at: src, to: dst) } catch { return nil } }
        return dst.path
    }
}
