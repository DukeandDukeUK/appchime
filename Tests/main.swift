// Self-check of rule matching, alert timing, repeated banners, previews, bursts and saved files. It uses made-up data in a
// temporary folder and never reads or changes your real settings. From the project folder, run:
//   swiftc -O -swift-version 5 -D SCREENSHOTS Sources/*.swift Tests/main.swift -o /tmp/appchime-test && APPCHIME_DEMO=1 /tmp/appchime-test
import AppKit
precondition(Store.isDemo)
let s = Store.shared
s.clearHistory()
s.config.playSounds = false
s.config.clearOnAppFocus = false
s.config.listUnconfigured = true
s.config.other.enabled = false
let k = KeywordRule(field: .regex, text: "hello.*world", sound: "Glass", flash: false)
precondition(Store.matches(k, title:"Hello", subtitle:"", body:"World"))
precondition(Store.regex("[") == nil)
precondition(Store.regex("abc") === Store.regex("abc"))
for i in 0..<1000 { s.handle(app:"Test", title:String(i), subtitle:"", body:"", source: .script) }
precondition(s.alerts.count == 100 && s.unread == 1000)
s.flush()
let file = Store.dir.appendingPathComponent("history.json")
func history() throws -> [AlertRecord] { try JSONDecoder().decode([AlertRecord].self, from: Data(contentsOf: file)) }
let rows = try history()
precondition(rows.count == 100 && rows.first?.title == "999")
s.clearHistory()
s.flush()
let empty = try history()
precondition(empty.isEmpty && s.unread == 0)

// --- Two alerts close together (made-up clock, no real sound or flash)
var clock = 100.0, sounds: [String] = [], flashes = 0, asleep = false
s.now = { clock }
s.playSound = { name, _ in sounds.append(name) }
s.showFlash = { _, _ in flashes += 1 }
s.displayAsleep = { asleep }
func fresh(_ change: (inout Config) -> Void = { _ in }) {
    s.clearHistory(); clock += 100; sounds = []; flashes = 0; asleep = false
    var c = Config(); c.clearOnAppFocus = false; c.dismissBanners = true; c.savePreview = true
    var a = AppRule(name: "Chat", sound: "Glass"); a.rules = [KeywordRule(text: "urgent", sound: "Hero"), KeywordRule(text: "soon", sound: "Ping")]
    c.apps = [a, AppRule(name: "Mail", sound: "Pop")]
    change(&c); s.config = c
}
func send(_ app: String, _ text: String, _ source: AlertGate.Source = .banner, after: Double = 0) -> Bool {
    clock += after; return s.handle(app: app, title: "T", subtitle: "", body: text, source: source)
}
fresh()
precondition(send("Chat", "hello"))
precondition(send("Chat", "hello", .script, after: 0.1))           // the same alert again
precondition(send("Chat", "urgent: call", after: 0.2))             // a rule beats the routine alert
precondition(sounds == ["Glass", "Hero"] && flashes == 2 && s.alerts.count == 2 && s.unread == 2)
precondition(!send("Chat", "bye", after: 0.1) && sounds.count == 2)  // skipped: banner stays
precondition(!send("Chat", "soon", after: 0.1) && sounds.count == 2) // a lesser rule doesn't cut off a greater one
precondition(send("Mail", "hi") && sounds.last == "Pop")           // another app is unaffected
precondition(send("Chat", "later", after: 2) && sounds.last == "Glass")
fresh()                                                            // two banners with the same words are two messages
precondition(send("Chat", "ok") && !send("Chat", "ok", after: 0.1) && s.alerts.count == 2 && sounds.count == 1)
fresh { $0.playSounds = false }                                    // sounds off: the flash still goes ahead
precondition(send("Chat", "hello") && sounds.isEmpty && flashes == 1)
fresh { $0.playSounds = false }; asleep = true                     // nothing could be seen or heard
precondition(!send("Chat", "hello") && sounds.isEmpty && flashes == 0)
fresh(); asleep = true
precondition(send("Chat", "hello") && sounds == ["Glass"] && flashes == 0)
fresh { $0.apps[0].soundOn = false; $0.apps[0].flashOn = false }   // set to make no sound or flash
precondition(send("Chat", "a") && send("Chat", "b", after: 0.1) && sounds.isEmpty)
fresh { $0.dismissBanners = false }
precondition(!send("Chat", "hello") && sounds == ["Glass"])
fresh { $0.enabled = false }
precondition(!send("Chat", "urgent") && sounds.isEmpty && s.alerts.isEmpty)

// --- Repeated banners
typealias Item = BannerTracker.Item
func item(_ id: String, _ body: String) -> Item { Item(id: id, desc: "Chat, T, " + body, title: "T", subtitle: "", body: body) }
var t = BannerTracker()
let plain = item("", "same"), other = item("", "other")
precondition(t.update([plain], now: 0) == [0])
for i in 1...50 { precondition(t.update([plain], now: Double(i) * 10).isEmpty) }          // stays on screen
precondition(t.update([], now: 501).isEmpty && t.update([plain], now: 501.5).isEmpty)     // brief rearranging
precondition(t.update([plain, other], now: 502) == [1])
precondition(t.update([], now: 503).isEmpty && t.update([plain], now: 803) == [0])        // back after five minutes
precondition(t.update([plain, plain], now: 804) == [1])                                   // two at once
t = BannerTracker()
precondition(t.update([item("A", "one")], now: 0) == [0] && t.update([], now: 5).isEmpty)
precondition(t.update([item("A", "one")], now: 400).isEmpty)                              // listed again by Notification Center
precondition(t.update([item("A", "two")], now: 401) == [0])                               // same ID, new text
precondition(t.update([item("B", "")], now: 402) == [0] && t.update([item("B", "loaded")], now: 403).isEmpty)
for i in 0..<2000 { _ = t.update([item("n\(i)", "x")], now: 500 + Double(i)) }
precondition(t.count <= BannerTracker.limit)

// --- Previews off
fresh()
_ = send("Chat", "private words")
precondition(s.alerts(matching: "private").count == 1)
s.config.savePreview = false
precondition(s.alerts(matching: "private").isEmpty && s.alerts(matching: "chat").count == 1)
precondition(s.title(of: s.alerts[0]) == nil && s.body(of: s.alerts[0]) == nil && s.hasSavedPreviews)
_ = send("Chat", "more words", after: 5)
precondition(s.alerts[0].body == nil)
s.erasePreviews(); s.flush()
let erased = try String(contentsOf: file, encoding: .utf8)
precondition(!erased.contains("private") && !s.hasSavedPreviews && s.alerts.count == 2)

// --- Clearing the menu keeps History
fresh()
_ = send("Chat", "one"); _ = send("Mail", "two")
precondition(s.clearFromMenu { $0 == "Chat" } == 1)
precondition(s.menuAlerts.map(\.app) == ["Mail"] && s.alerts.count == 2 && s.alerts(matching: "one").count == 1)
s.clearMenu(); s.flush()
precondition(s.menuAlerts.isEmpty && s.unread == 0 && s.alerts.count == 2)
let reread = try history()
precondition(reread.count == 2 && reread.allSatisfy { $0.cleared == true })
_ = send("Chat", "three", after: 5)
precondition(s.menuAlerts.count == 1 && s.alerts.count == 3)
s.clearHistory()
precondition(s.alerts.isEmpty && s.menuAlerts.isEmpty)
let older = try JSONDecoder().decode([AlertRecord].self, from: Data(#"[{"id":"11111111-1111-1111-1111-111111111111","date":0,"app":"Chat"}]"#.utf8))
precondition(older[0].cleared == nil)

// --- Saved files
let box = Store.dir.appendingPathComponent("files-" + UUID().uuidString)
try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
let url = box.appendingPathComponent("config.json")
func settings() -> SavedFile<Config> { SavedFile(url, keepsGoodCopy: true, pretty: true) }
var c = Config(); c.repeats = 4
if case .missing = settings().load() {} else { fatalError("missing") }
try settings().save(c)
if case .ok(let v) = settings().load() { precondition(v.repeats == 4) } else { fatalError("ok") }
let full = settings(); full.write = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
c.repeats = 5
do { try full.save(c); fatalError("a full disk must be reported") } catch {}
if case .ok(let v) = settings().load() { precondition(v.repeats == 4) } else { fatalError("kept") }
try Data("{broken".utf8).write(to: url)
let broken = settings()
if case .damaged(let v) = broken.load() { precondition(v?.repeats == 4) } else { fatalError("damaged") }
let kept = try broken.setAside.map { try String(contentsOf: $0, encoding: .utf8) }
precondition(kept == ["{broken"])
try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
let locked = settings()
if case .blocked = locked.load() {} else { fatalError("blocked") }
do { try locked.save(c); fatalError("an unreadable file must not be replaced") } catch {}
try FileManager.default.removeItem(at: box)

// --- The store reports a failed save, and Retry clears it; quitting right after a change saves it
fresh()
let normal = s.configFile.write
s.configFile.write = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
s.config.repeats = 3; s.flush()
precondition(s.configUnsaved)
s.configFile.write = normal
s.retrySaving()
precondition(!s.configUnsaved)
s.config.repeats = 2; s.flush()
if case .ok(let v) = s.configFile.load() { precondition(v.repeats == 2) } else { fatalError("quit") }
print("PASS: patterns, burst, retention, alert timing, repeated banners, previews, saved files")
