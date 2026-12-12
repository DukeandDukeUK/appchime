// Renders README screenshots from the real views with made-up demo data (no screen capture needed).
// Run: ./scripts/make-screenshots.sh
import SwiftUI
import AppKit

@main
enum Screenshots {
    static func main() {
        let demo = FileManager.default.temporaryDirectory.appendingPathComponent("appchime-demo-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.createDirectory(at: demo, withIntermediateDirectories: true)
        setenv("APPCHIME_HOME", demo.path, 1)
        let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs")

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .aqua)

        let store = Store.shared
        store.loadDemo()

        func shoot<V: View>(_ view: V, size: NSSize, name: String) {
            let host = NSHostingView(rootView: view.environmentObject(store))
            let win = NSWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size), styleMask: [.titled], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.alphaValue = 0; win.ignoresMouseEvents = true
            win.contentView = host
            win.setContentSize(size)
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            host.layoutSubtreeIfNeeded()
            let target = host.fittingSize.height > 10 && size.height == 0 ? host.fittingSize : host.bounds.size
            _ = target
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("no rep", name); return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name))
            print("wrote", name, rep.pixelsWide, "x", rep.pixelsHigh)
            win.orderOut(nil)
        }

        // 1. Menu
        shoot(MenuView().background(Color(nsColor: .windowBackgroundColor)), size: NSSize(width: 340, height: 420), name: "screenshot-menu.png")
        // 2. Settings for one app
        shoot(SettingsView(), size: NSSize(width: 820, height: 900), name: "screenshot-settings.png")
        // 3. Flash over a plain desktop
        let size = NSSize(width: 1280, height: 800)
        let img = NSImage(size: size)
        img.lockFocus()
        NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.13, blue: 0.22, alpha: 1), NSColor(srgbRed: 0.24, green: 0.30, blue: 0.46, alpha: 1)])!
            .draw(in: NSRect(origin: .zero, size: size), angle: 70)
        // a plain "document window" so the flash has something to sit over
        let doc = NSRect(x: 240, y: 150, width: 800, height: 500)
        NSColor.white.setFill(); NSBezierPath(roundedRect: doc, xRadius: 12, yRadius: 12).fill()
        NSColor(white: 0.93, alpha: 1).setFill(); NSBezierPath(roundedRect: NSRect(x: doc.minX, y: doc.maxY - 44, width: doc.width, height: 44), xRadius: 12, yRadius: 12).fill()
        NSColor(white: 0.86, alpha: 1).setFill()
        for i in 0..<9 { NSBezierPath(roundedRect: NSRect(x: doc.minX + 40, y: doc.maxY - 100 - CGFloat(i) * 38, width: i % 3 == 2 ? 420 : 680, height: 14), xRadius: 7, yRadius: 7).fill() }
        let flash = FlashView(frame: NSRect(origin: .zero, size: size))
        flash.color = NSColor(hex: "#7C3AED"); flash.style = .allEdges; flash.strength = Intensity.strong.alpha; flash.name = "Slack"
        flash.draw(flash.bounds)
        img.unlockFocus()
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("screenshot-flash.png"))
            print("wrote screenshot-flash.png")
        }
        try? FileManager.default.removeItem(at: demo)
        exit(0)
    }
}
