import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Take URL events ourselves so a appchime:// alert never opens a window.
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }
    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let str = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue, let url = URL(string: str) else { return }
        Store.shared.handle(url: url)
    }
}

#if !SCREENSHOTS
@main
struct AppChimeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(store)
        } label: {
            MenuLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Window("AppChime Settings", id: "settings") {
            SettingsView().environmentObject(store)
        }
        .defaultSize(width: 760, height: 560)
        .handlesExternalEvents(matching: [])
    }
}
#endif

struct MenuLabel: View {
    @ObservedObject var store: Store
    var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: icon)
            if store.config.showBadge && store.unread > 0 { Text("\(store.unread)") }
        }
    }
    private var icon: NSImage {
        let name = !store.trusted ? "bell.slash" : (store.config.enabled ? (store.iconColor == nil ? "bell" : "bell.fill") : "bell.slash")
        let base = NSImage(systemSymbolName: name, accessibilityDescription: "AppChime") ?? NSImage()
        if let c = store.iconColor, let tinted = base.withSymbolConfiguration(.init(paletteColors: [c])) {
            tinted.isTemplate = false; return tinted
        }
        base.isTemplate = true
        return base
    }
}

struct MenuView: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow
    private static let time: DateFormatter = { let f = DateFormatter(); f.dateStyle = .none; f.timeStyle = .short; f.doesRelativeDateFormatting = true; return f }()
    private static let day: DateFormatter = { let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .short; f.doesRelativeDateFormatting = true; return f }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("AppChime").font(.headline)
                Spacer()
                Toggle("", isOn: $store.config.enabled).toggleStyle(.switch).labelsHidden()
            }
            if !store.trusted {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AppChime needs Accessibility permission to see notification banners.").font(.callout)
                    Button("Ask for permission") { store.askForAccessibility() }
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Text("Recent Alerts").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if !store.alerts.isEmpty { Button("Clear") { store.clearHistory() }.buttonStyle(.link) }
            }
            if store.alerts.isEmpty {
                Text("No alerts yet. Notifications you receive show up here.").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                // The menu grows to fit the alerts; it only scrolls when they'd run off the screen.
                let shown = Array(store.alerts.prefix(80))
                let maxH = max(240, (NSScreen.main?.visibleFrame.height ?? 800) - 220)
                let estimated = CGFloat(shown.count) * (store.config.savePreview ? 62 : 30)
                if estimated <= maxH {
                    VStack(spacing: 2) { ForEach(shown) { a in row(a) } }
                } else {
                    ScrollView { VStack(spacing: 2) { ForEach(shown) { a in row(a) } } }
                        .frame(height: maxH)
                }
            }
            Divider()
            HStack {
                Button("Settings…") { openSettings() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(12)
        .frame(width: 340)
        .onAppear { store.unread = 0 }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in store.unread = 0 }
    }

    private func row(_ a: AlertRecord) -> some View {
        let r = store.rule(for: a.app)
        return HStack(alignment: .top, spacing: 8) {
            Circle().fill(Color(nsColor: NSColor(hex: r?.colorHex ?? "#8E8E93"))).frame(width: 9, height: 9).padding(.top, 4)
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(a.app).fontWeight(.medium).lineLimit(1)
                    Spacer()
                    Text((Calendar.current.isDateInToday(a.date) ? Self.time : Self.day).string(from: a.date)).font(.caption).foregroundStyle(.secondary)
                }
                if let t = a.title { Text(t).font(.caption).lineLimit(1) }
                if let b = a.body { Text(b).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            if r == nil {
                Button("Add") { store.pane = .app(store.addApp(name: a.app, bundleID: nil)); openSettings() }.controlSize(.small)
            }
        }
        .padding(.vertical, 4).padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onTapGesture { store.open(appNamed: a.app) }
    }

    private func openSettings() {
        openWindow(id: "settings")
        NSApp.activate(ignoringOtherApps: true)
    }
}

enum Pane: Hashable { case general, other, app(UUID) }

struct SettingsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        NavigationSplitView {
            List(selection: $store.pane) {
                Label("General", systemImage: "gearshape").tag(Pane.general)
                Section("Apps") {
                    ForEach(store.config.apps) { a in
                        HStack {
                            Circle().fill(Color(nsColor: NSColor(hex: a.colorHex))).frame(width: 10, height: 10)
                            Text(a.name)
                        }.tag(Pane.app(a.id))
                    }
                    Label("All other apps", systemImage: "square.grid.2x2").tag(Pane.other)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Button { if let id = store.addAppFromPanel() { store.pane = .app(id) } } label: { Label("Add App…", systemImage: "plus") }
                    Button { if let id = store.addAppByName() { store.pane = .app(id) } } label: { Label("Add by Name…", systemImage: "character.cursor.ibeam") }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            }
        } detail: {
            switch store.pane {
            case .app(let id):
                if let i = store.config.apps.firstIndex(where: { $0.id == id }) {
                    AppDetail(rule: $store.config.apps[i], isOther: false) {
                        store.pane = .general
                        DispatchQueue.main.async { store.config.apps.removeAll { $0.id == id } }
                    }.id(id)
                } else { GeneralPane() }
            case .other: AppDetail(rule: $store.config.other, isOther: true, remove: {})
            default: GeneralPane()
            }
        }
    }
}

struct GeneralPane: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section {
                Toggle("AppChime is on", isOn: $store.config.enabled)
                Toggle("Play sounds", isOn: $store.config.playSounds)
                Toggle("Dismiss banners automatically for apps I've set up", isOn: $store.config.dismissBanners)
                Toggle("Start at login", isOn: Binding(get: { store.launchAtLogin }, set: { store.launchAtLogin = $0 }))
                HStack {
                    Image(systemName: store.trusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(store.trusted ? .green : .orange)
                    Text(store.trusted ? "Accessibility permission granted" : "Accessibility permission needed to see banners")
                    Spacer()
                    if !store.trusted { Button("Ask for permission") { store.askForAccessibility() } }
                }
            }
            Section("Screen flash defaults") {
                Picker("Brightness", selection: $store.config.intensity) { ForEach(Intensity.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Duration", selection: $store.config.length) { ForEach(FlashLength.allCases) { Text($0.rawValue).tag($0) } }
                Stepper("Flashes per notification: \(store.config.repeats)", value: $store.config.repeats, in: 1...5)
            }
            Section("Recent Alerts") {
                Toggle("Show unread count in the menu bar", isOn: $store.config.showBadge)
                Toggle("Mark an app's alerts as seen when I switch to that app", isOn: $store.config.clearOnAppFocus)
                Toggle("Show apps I haven't set up", isOn: $store.config.listUnconfigured)
                Toggle("Include message preview", isOn: $store.config.savePreview)
                Button("Clear History") { store.clearHistory() }.disabled(store.alerts.isEmpty)
            }
            if !store.detected.isEmpty {
                Section("Apps that notified you but aren't set up") {
                    ForEach(store.detected.prefix(20), id: \.self) { n in
                        HStack {
                            Text(n); Spacer()
                            Button("Add") { store.pane = .app(store.addApp(name: n, bundleID: nil)) }
                            Button { store.forget(seen: n) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Remove from this list")
                        }
                    }
                }
            }
            Section("Hearing two sounds?") {
                Text("AppChime adds its sound on top of the app's own. To hear only AppChime's, turn off that app's notification sound in macOS notification settings. Apps that play their own built-in sounds can't be changed from here.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct SoundPicker: View {
    @EnvironmentObject var store: Store
    let title: String
    @Binding var sound: String
    var volume: Double = 1

    var body: some View {
        HStack {
            Picker(title, selection: $sound) {
                ForEach(store.sounds) { Text($0.label).tag($0.id) }
                if !store.sounds.contains(where: { $0.id == sound }) { Text("(missing file)").tag(sound) }
            }
            Button("Choose file…") { if let id = store.chooseSoundFile() { sound = id } }
            Button("Test") { store.player.play(sound, volume: volume) }
        }
    }
}

struct AppDetail: View {
    @EnvironmentObject var store: Store
    @Binding var rule: AppRule
    let isOther: Bool
    let remove: () -> Void

    var body: some View {
        Form {
            Section {
                if isOther {
                    Toggle("Alert for apps that aren't in the list", isOn: $rule.enabled)
                } else {
                    TextField("Name as shown on its notifications", text: $rule.name)
                    Toggle("Alerts on for this app", isOn: $rule.enabled)
                    Toggle("Dismiss its banner after alerting", isOn: $rule.dismissBanner).disabled(store.config.dismissBanners)
                    Text(store.config.dismissBanners ? "On for every app (set in General)." : "Closes the macOS banner as soon as AppChime has alerted you, so it doesn't stay on screen.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Sound") {
                Toggle("Play a sound", isOn: $rule.soundOn)
                SoundPicker(title: "Sound", sound: $rule.sound, volume: rule.volume)
                HStack {
                    Text("Volume")
                    Slider(value: $rule.volume, in: 0.1...2.0)
                    Text("\(Int(round(rule.volume * 100)))%").monospacedDigit().frame(width: 48, alignment: .trailing)
                }
            }
            Section("Screen flash") {
                Toggle("Flash the screen", isOn: $rule.flashOn)
                ColorPicker("Color", selection: Binding(
                    get: { Color(nsColor: NSColor(hex: rule.colorHex)) },
                    set: { rule.colorHex = NSColor($0).hex }), supportsOpacity: false)
                Picker("Style", selection: $rule.style) { ForEach(FlashStyle.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Brightness", selection: $rule.intensity) {
                    Text("Use default").tag(Intensity?.none)
                    ForEach(Intensity.allCases) { Text($0.rawValue).tag(Intensity?.some($0)) }
                }
                Picker("Duration", selection: $rule.length) {
                    Text("Use default").tag(FlashLength?.none)
                    ForEach(FlashLength.allCases) { Text($0.rawValue).tag(FlashLength?.some($0)) }
                }
                Picker("Flashes per notification", selection: $rule.repeats) {
                    Text("Use default").tag(Int?.none)
                    ForEach(1...5, id: \.self) { Text("\($0)").tag(Int?.some($0)) }
                }
                Button("Preview Flash") { store.flash(rule, name: rule.name) }
            }
            if !isOther {
                Section("Keyword rules — a different sound when the message matches") {
                    ForEach($rule.rules) { $k in
                        VStack(alignment: .leading) {
                            HStack {
                                Picker("", selection: $k.field) { ForEach(MatchField.allCases) { Text($0.rawValue).tag($0) } }
                                    .labelsHidden().frame(width: 190)
                                TextField(k.field == .regex ? "pattern, e.g. jira.*assigned" : "word or phrase", text: $k.text)
                                Button(role: .destructive) { rule.rules.removeAll { $0.id == k.id } } label: { Image(systemName: "trash") }
                            }
                            SoundPicker(title: "Play", sound: $k.sound, volume: rule.volume)
                            Toggle("Flash the screen for this rule", isOn: $k.flash)
                        }
                    }
                    Button("Add Rule") { rule.rules.append(KeywordRule()) }
                }
                Section { Button("Remove This App", role: .destructive, action: remove) }
            }
        }
        .formStyle(.grouped)
    }
}
