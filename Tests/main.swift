// Self-check of rule matching, bursts of alerts and the saved history. It uses made-up data in a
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
for i in 0..<1000 { s.handle(app:"Test", title:String(i), subtitle:"", body:"") }
precondition(s.alerts.count == 200 && s.unread == 1000)
s.flush()
let file = Store.dir.appendingPathComponent("history.json")
func history() throws -> [AlertRecord] { try JSONDecoder().decode([AlertRecord].self, from: Data(contentsOf: file)) }
let rows = try history()
precondition(rows.count == 200 && rows.first?.title == "999")
s.clearHistory()
s.flush()
let empty = try history()
precondition(empty.isEmpty && s.unread == 0)
print("PASS: patterns, burst, retention, flush, clear")
