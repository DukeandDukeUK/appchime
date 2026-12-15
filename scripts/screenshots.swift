// Renders the README screenshots from the real views with made-up demo data (no screen capture needed).
// Run: ./scripts/make-screenshots.sh  (it also strips every picture's metadata and checks it).
//
// Only demo data can ever appear: demo mode is switched on before the Store exists, so the
// notification watcher never starts and your real settings and alert history are never read.
import SwiftUI
import AppKit

/// Reports itself as the active app, so controls draw in their normal colors. A tool started from a script
/// can't really become the active app, and an inactive app's switches draw grey.
final class ShotApp: NSApplication { override var isActive: Bool { true } }

/// Screens report 2x, so images the app draws itself (such as its 26-point app icons) are drawn at Retina
/// sharpness even when this Mac's display is not Retina.
extension NSScreen {
    @objc var shotsBackingScaleFactor: CGFloat { Screenshots.scale }
    static func reportRetina() {
        guard let a = class_getInstanceMethod(NSScreen.self, #selector(getter: NSScreen.backingScaleFactor)),
              let b = class_getInstanceMethod(NSScreen.self, #selector(getter: NSScreen.shotsBackingScaleFactor)) else { return }
        method_exchangeImplementations(a, b)
    }
}

@main
enum Screenshots {
    /// Every picture is drawn at this many pixels per point (2 = Retina), whatever the display is.
    static let scale: CGFloat = 2

    static func main() {
        // Demo mode first, before anything touches Store.shared: Store.init starts the watcher only outside demo mode.
        setenv("APPCHIME_DEMO", "1", 1)
        guard Store.isDemo else {
            FileHandle.standardError.write("Demo mode is not on; refusing to start (it would watch real notifications).\n".data(using: .utf8)!)
            exit(1)
        }
        let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let app = ShotApp.shared
        NSScreen.reportRetina()
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .aqua)

        let store = Store.shared
        // The menu's "group by app" switch is kept in memory only, so nothing is written to your defaults.
        let defaults = UserDefaults(suiteName: "appchime-screenshots-\(ProcessInfo.processInfo.processIdentifier)")!

        // Made-up apps and alerts. Apps that ship with macOS, so the menu shows real app icons; names and messages are invented.
        func demo() {
            store.loadDemo()
            var messages = AppRule(name: "Messages", sound: "Glass", colorHex: "#7C3AED", style: .full)
            // The second rule's pattern is unfinished on purpose, to show the "Check the pattern" warning.
            messages.rules = [KeywordRule(field: .any, text: "urgent", sound: "Hero", flash: true),
                              KeywordRule(field: .regex, text: "lunch|dinner(", sound: "Pop", flash: false)]
            messages.volume = 1.4
            messages.intensity = .strong
            var config = Config()
            config.apps = [
                messages,
                AppRule(name: "Mail", sound: "Ping", colorHex: "#0A84FF", style: .top),
                AppRule(name: "Calendar", sound: "Submarine", colorHex: "#FF453A", style: .allEdges),
                AppRule(name: "Reminders", sound: "Tink", colorHex: "#FF9F0A", style: .bottom),
                AppRule(name: "FaceTime", sound: "Purr", colorHex: "#30D158", style: .leftRight),
            ]
            config.savePreview = true
            config.seenNames = []
            store.config = config
            // Fixed times on today's date, so every run looks the same.
            let today = Calendar.current.startOfDay(for: Date())
            func at(_ h: Int, _ m: Int) -> Date { today.addingTimeInterval(TimeInterval(h * 3600 + m * 60)) }
            store.alerts = [
                AlertRecord(date: at(10, 42), app: "Messages", title: "Sam", body: "Are we still on for lunch?"),
                AlertRecord(date: at(10, 38), app: "Calendar", title: "Design review", body: "In 10 minutes"),
                AlertRecord(date: at(10, 31), app: "Messages", title: "Sam", body: "I can book the table for 12:30"),
                AlertRecord(date: at(10, 12), app: "Mail", title: "Invoice 1042", body: "Your receipt is attached"),
                AlertRecord(date: at(9, 55), app: "Messages", title: "Alex", body: "Urgent: can you check the slides?"),
                AlertRecord(date: at(9, 40), app: "Reminders", title: "Water the plants", body: nil),
                AlertRecord(date: at(9, 18), app: "Mail", title: "Weekly notes", body: "Three things for Monday"),
                AlertRecord(date: at(8, 50), app: "FaceTime", title: "Jo", body: "Missed FaceTime call"),
            ]
            store.trusted = true
            store.pane = .app(messages.id)
        }
        demo()
        guard let featured = store.config.apps.first else { exit(1) }

        /// Draws `draw` into an sRGB bitmap at `scale` pixels per point.
        func bitmap(_ size: NSSize, _ draw: (NSBitmapImageRep) -> Void) -> NSBitmapImageRep {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                .retagging(with: .sRGB)!
            rep.size = size
            draw(rep)
            return rep
        }
        /// Every picture is flattened onto the opaque light window background and saved without an alpha
        /// channel. Parts SwiftUI leaves transparent (such as the History page's search bar) would otherwise
        /// show whatever is behind the picture, e.g. a dark band in dark mode.
        func save(_ src: NSBitmapImageRep, _ name: String) {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: src.pixelsWide, pixelsHigh: src.pixelsHigh,
                                       bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                       colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 32)!
                .retagging(with: .sRGB)!
            rep.size = src.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                NSRect(origin: .zero, size: src.size).fill()
            }
            src.draw(in: NSRect(origin: .zero, size: src.size), from: .zero, operation: .sourceOver, fraction: 1,
                     respectFlipped: false, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name))
            print("wrote", name, rep.pixelsWide, "x", rep.pixelsHigh, rep.hasAlpha ? "WITH ALPHA" : "opaque")
        }

        /// A window that always draws as the active, key window, so controls show their normal (not dimmed) look.
        final class KeyWindow: NSWindow {
            override var canBecomeKey: Bool { true }
            override var canBecomeMain: Bool { true }
            override var isKeyWindow: Bool { true }
            override var isMainWindow: Bool { true }
        }
        /// A list's selected row is drawn with a system material that can't be drawn off screen (it comes out black).
        /// Swap it for the plain grey highlight macOS uses when the list isn't focused.
        func plainSelection(_ v: NSView) {
            if let row = v as? NSTableRowView {
                row.isEmphasized = false
                for e in row.subviews.compactMap({ $0 as? NSVisualEffectView }) where e.material == .selection {
                    e.isHidden = true
                    let plain = NSView(frame: e.frame)
                    plain.autoresizingMask = e.autoresizingMask
                    plain.wantsLayer = true
                    plain.layer?.backgroundColor = NSColor.unemphasizedSelectedContentBackgroundColor.cgColor
                    plain.layer?.cornerRadius = 8
                    row.addSubview(plain, positioned: .below, relativeTo: nil)
                }
            }
            v.subviews.forEach(plainSelection)
        }
        /// height 0 = as tall as the view wants.
        func shoot<V: View>(_ view: V, size: NSSize, name: String, prepare: () -> Void = {}) {
            demo(); prepare()
            let host = NSHostingView(rootView: view.environmentObject(store).defaultAppStorage(defaults))
            let start = NSSize(width: size.width, height: size.height > 0 ? size.height : 400)
            let win = KeyWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: start), styleMask: [.borderless],
                                backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.alphaValue = 0; win.ignoresMouseEvents = true
            win.contentView = host
            win.makeKeyAndOrderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(1.0))
            if size.height == 0 {
                host.layoutSubtreeIfNeeded()
                win.setContentSize(NSSize(width: size.width, height: host.fittingSize.height))
            }
            RunLoop.main.run(until: Date().addingTimeInterval(1.0))
            plainSelection(host)
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            host.layoutSubtreeIfNeeded()
            save(bitmap(host.bounds.size) { host.cacheDisplay(in: host.bounds, to: $0) }, name)
            win.orderOut(nil)
        }

        // 1. The menu: every alert with its app's icon, then the same alerts grouped by app.
        // The menu's height fits its content, as the real menu does.
        func menu() -> some View { MenuView().background(Color(nsColor: .windowBackgroundColor)) }
        defaults.register(defaults: ["groupAlerts": false])
        shoot(menu(), size: NSSize(width: 340, height: 0), name: "screenshot-menu.png")
        defaults.register(defaults: ["groupAlerts": true])
        shoot(menu(), size: NSSize(width: 340, height: 0), name: "screenshot-menu-grouped.png")
        // 2. Settings for one app: Test Sound, the small flash picture and Preview Full Size.
        shoot(SettingsView(), size: NSSize(width: 780, height: 1196), name: "screenshot-settings.png")
        // 3. The History page.
        shoot(SettingsView(), size: NSSize(width: 780, height: 560), name: "screenshot-history.png") { store.pane = .history }

        // 4. The flash, drawn by the app's own FlashView over a plain made-up desktop.
        let screen = NSSize(width: 1280, height: 800)
        func desktop() {
            NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.13, blue: 0.22, alpha: 1), NSColor(srgbRed: 0.24, green: 0.30, blue: 0.46, alpha: 1)])!
                .draw(in: NSRect(origin: .zero, size: screen), angle: 70)
            // a plain "document window" so the flash has something to sit over
            let doc = NSRect(x: 240, y: 150, width: 800, height: 500)
            NSColor.white.setFill(); NSBezierPath(roundedRect: doc, xRadius: 12, yRadius: 12).fill()
            NSColor(white: 0.93, alpha: 1).setFill(); NSBezierPath(roundedRect: NSRect(x: doc.minX, y: doc.maxY - 44, width: doc.width, height: 44), xRadius: 12, yRadius: 12).fill()
            NSColor(white: 0.86, alpha: 1).setFill()
            for i in 0..<9 { NSBezierPath(roundedRect: NSRect(x: doc.minX + 40, y: doc.maxY - 100 - CGFloat(i) * 38, width: i % 3 == 2 ? 420 : 680, height: 14), xRadius: 7, yRadius: 7).fill() }
        }
        func flash(_ rule: AppRule, crop: NSRect, name: String) {
            let rep = bitmap(crop.size) { rep in
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                let t = NSAffineTransform(); t.translateX(by: -crop.minX, yBy: -crop.minY); t.concat()
                desktop()
                let v = FlashView(frame: NSRect(origin: .zero, size: screen))
                v.color = NSColor(hex: rule.colorHex); v.style = rule.style
                v.strength = (rule.intensity ?? store.config.intensity).alpha; v.name = rule.name
                v.draw(v.bounds)
                NSGraphicsContext.restoreGraphicsState()
            }
            save(rep, name)
        }
        flash(featured, crop: NSRect(origin: .zero, size: screen), name: "screenshot-flash.png")
        // Demo mode keeps its made-up settings in a temporary folder; leave nothing behind.
        store.flush()
        if Store.isDemo { try? FileManager.default.removeItem(at: Store.dir) }
        exit(0)
    }
}
