import Foundation

/// A JSON file that is never silently replaced: a damaged file is copied aside before anything is written over it.
final class SavedFile<T: Codable> {
    enum Loaded {
        case missing
        case ok(T)
        /// The file was damaged and set aside. Holds the last good copy, if there was one.
        case damaged(T?)
        /// The file is there but can't be read or set aside. Saving is blocked until a later load works.
        case blocked
    }
    let url: URL
    private let goodCopy: URL?
    private let pretty: Bool
    private let lock = NSLock()
    private var isBlocked = false
    var write: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }
    struct Blocked: Error {}

    init(_ url: URL, keepsGoodCopy: Bool, pretty: Bool) {
        self.url = url; self.pretty = pretty
        goodCopy = keepsGoodCopy ? url.deletingPathExtension().appendingPathExtension("last-good.json") : nil
    }

    func load() -> Loaded {
        lock.lock(); defer { lock.unlock() }
        isBlocked = false
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { isBlocked = true; return .blocked }
        if let value = try? JSONDecoder().decode(T.self, from: data) {
            if let goodCopy { try? write(data, goodCopy) }
            return .ok(value)
        }
        let aside = url.deletingLastPathComponent().appendingPathComponent(asidePrefix + UUID().uuidString.prefix(8) + ".json")
        do { try fm.copyItem(at: url, to: aside) } catch { isBlocked = true; return .blocked }
        let good = goodCopy.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        return .damaged(good)
    }

    func save(_ value: T) throws {
        lock.lock(); defer { lock.unlock() }
        guard !isBlocked else { throw Blocked() }
        let e = JSONEncoder(); if pretty { e.outputFormatting = [.prettyPrinted, .sortedKeys] }
        let data = try e.encode(value)
        try write(data, url)
        if let goodCopy { try? write(data, goodCopy) }
    }

    private var asidePrefix: String { url.deletingPathExtension().lastPathComponent + ".damaged-" }
    var setAside: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(asidePrefix) }
    }
    func deleteSetAside() { for f in setAside { try? FileManager.default.removeItem(at: f) } }
}
