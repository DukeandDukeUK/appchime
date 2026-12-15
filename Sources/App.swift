import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Take URL events ourselves so a appchime:// alert never opens a window.
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }
    func applicationWillTerminate(_ notification: Notification) { Store.shared.flush() }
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
    @AppStorage("groupAlerts") private var grouped = true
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
            SavingNotices()
            HStack {
                Text("Recent Alerts").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button { grouped.toggle() } label: { Image(systemName: grouped ? "square.stack.fill" : "list.bullet") }
                    .buttonStyle(.plain).help(grouped ? "Show every alert" : "Group by app")
                if !store.menuAlerts.isEmpty { Button("Clear") { store.clearMenu() }.buttonStyle(.link) }
            }
            if store.menuAlerts.isEmpty {
                Text("No alerts yet. Notifications you receive show up here.").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                // The menu grows to fit the alerts; it only scrolls when they'd run off the screen.
                let current = store.menuAlerts
                let groups = Dictionary(grouping: current, by: { $0.app })
                let shown = Array(current.lazy.filter { !grouped || groups[$0.app]?.first?.id == $0.id }.prefix(80))
                let maxH = max(240, (NSScreen.main?.visibleFrame.height ?? 800) - 220)
                let estimated = CGFloat(shown.count) * (store.config.savePreview ? 76 : 42)
                if estimated <= maxH {
                    VStack(spacing: 2) { ForEach(shown) { a in row(a, count: grouped ? groups[a.app]?.count ?? 1 : 1) } }
                } else {
                    ScrollView { LazyVStack(spacing: 2) { ForEach(shown) { a in row(a, count: grouped ? groups[a.app]?.count ?? 1 : 1) } } }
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

    private func row(_ a: AlertRecord, count: Int) -> some View {
        let r = store.rule(for: a.app)
        return HStack(alignment: .top, spacing: 8) {
            AppBadge(name: a.app, bundle: r?.bundleID, hex: r?.colorHex ?? "#8E8E93")
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(a.app).fontWeight(.semibold).lineLimit(1)
                    if count > 1 { Text(String(count)).font(.caption2.bold()).padding(.horizontal, 5).background(.quaternary, in: Capsule()) }
                    Spacer()
                    Text((Calendar.current.isDateInToday(a.date) ? Self.time : Self.day).string(from: a.date)).font(.caption).foregroundStyle(.secondary)
                }
                if let t = store.title(of: a) { Text(t).font(.caption).lineLimit(1) }
                if let b = store.body(of: a) { Text(b).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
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

/// Shown only when settings or history couldn't be saved, or a damaged settings file was replaced.
struct SavingNotices: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if store.configUnsaved || store.historyUnsaved {
            notice(store.configUnsaved ? "Your latest settings aren't saved." : "Recent alerts aren't being saved.", button: "Retry") { store.retrySaving() }
        }
        if let note = store.settingsNote { notice(note, button: "OK") { store.settingsNote = nil } }
    }
    private func notice(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(button, action: action).controlSize(.small)
        }
    }
}

enum Pane: Hashable { case general, history, other, app(UUID) }

struct SettingsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        NavigationSplitView {
            List(selection: $store.pane) {
                Label("General", systemImage: "gearshape").tag(Pane.general)
                Label("History", systemImage: "clock").tag(Pane.history)
                Section("Apps") {
                    ForEach(store.config.apps) { a in
                        HStack {
                            AppBadge(name: a.name, bundle: a.bundleID, hex: a.colorHex)
                            Text(a.name).lineLimit(1)
                            if !a.enabled { Spacer(); Image(systemName: "bell.slash").foregroundStyle(.secondary) }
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
            case .history: HistoryView()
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
            SavingNotices()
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
                Toggle("Clear an app's alerts when I switch to that app", isOn: $store.config.clearOnAppFocus)
                Toggle("Show apps I haven't set up", isOn: $store.config.listUnconfigured)
                Toggle("Include message preview", isOn: $store.config.savePreview)
                if !store.config.savePreview && store.hasSavedPreviews {
                    HStack {
                        Text("Message text saved earlier is hidden.").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Erase Saved Text") { store.erasePreviews() }
                    }
                }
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
                HStack(spacing: 10) {
                    AppBadge(name: rule.name, bundle: rule.bundleID, hex: rule.colorHex)
                    Text(isOther ? "All other apps" : rule.name).font(.title2.bold())
                    Spacer()
                    Button { store.player.play(rule.sound, volume: rule.volume) } label: { Label("Test Sound", systemImage: "speaker.wave.2") }
                }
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
                HStack(spacing: 14) {
                    FlashSample(rule: rule, intensity: rule.intensity ?? store.config.intensity)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(rule.style.rawValue).font(.headline)
                        Text((rule.intensity ?? store.config.intensity).rawValue + " · " + (rule.length ?? store.config.length).rawValue).foregroundStyle(.secondary)
                        Button("Preview Full Size") { store.flash(rule, name: rule.name) }
                    }
                }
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
                            if k.field == .regex && !k.text.isEmpty && Store.regex(k.text) == nil {
                                Label("Check the pattern", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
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

struct AppBadge: View {
    let name: String
    let bundle: String?
    let hex: String
    private static let icons: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>(); c.countLimit = 40; return c
    }()
    private var icon: NSImage? {
        let key = (bundle ?? name) as NSString
        if let image = Self.icons.object(forKey: key) { return image }
        let path = bundle.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }
            ?? ["/Applications/", "/System/Applications/"].map { $0 + name + ".app" }.first { FileManager.default.fileExists(atPath: $0) }
        guard let path else { return nil }
        let source = NSWorkspace.shared.icon(forFile: path)
        let size = NSSize(width: 26, height: 26)
        let image = NSImage(size: size)
        image.lockFocus()
        source.draw(in: NSRect(origin: .zero, size: size))
        image.unlockFocus()
        Self.icons.setObject(image, forKey: key)
        return image
    }
    var body: some View {
        let tint = Color(nsColor: NSColor(hex: hex))
        ZStack(alignment: .bottomTrailing) {
            if let image = icon { Image(nsImage: image).resizable() }
            else { Text(String(name.prefix(1)).uppercased()).font(.headline).frame(width: 26, height: 26).background(tint.opacity(0.20), in: RoundedRectangle(cornerRadius: 7)) }
            Circle().fill(tint).frame(width: 9, height: 9).overlay(Circle().stroke(.background, lineWidth: 1.5))
        }.frame(width: 26, height: 26).accessibilityHidden(true)
    }
}

struct FlashSample: View {
    let rule: AppRule
    let intensity: Intensity
    var body: some View {
        let c = Color(nsColor: NSColor(hex: rule.colorHex)).opacity(intensity.alpha)
        let s = rule.style
        ZStack {
            LinearGradient(colors: [.indigo.opacity(0.7), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
            if s == .full { c.opacity(0.55) }
            Text(rule.name).font(.caption.bold()).foregroundStyle(.white).lineLimit(1).padding(5).background(.black.opacity(0.6), in: Capsule()).padding(8)
        }
        .frame(width: 148, height: 84)
        .overlay(alignment: .top) { if [.allEdges,.top,.topBottom].contains(s) { c.frame(height: 5) } }
        .overlay(alignment: .bottom) { if [.allEdges,.bottom,.topBottom].contains(s) { c.frame(height: 5) } }
        .overlay(alignment: .leading) { if [.allEdges,.left,.leftRight].contains(s) { c.frame(width: 5) } }
        .overlay(alignment: .trailing) { if [.allEdges,.right,.leftRight].contains(s) { c.frame(width: 5) } }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct HistoryView: View {
    @EnvironmentObject var store: Store
    final class Search: ObservableObject { @Published var query = "" }
    @StateObject private var search = Search()
    var body: some View {
        VStack {
            HStack {
                TextField("Search history", text: $search.query).textFieldStyle(.roundedBorder)
                Button("Clear History") { store.clearHistory() }.disabled(store.alerts.isEmpty)
            }.padding([.horizontal, .top])
            List {
                ForEach(store.alerts(matching: search.query)) { a in
                    let r = store.rule(for: a.app)
                    HStack {
                        AppBadge(name: a.app, bundle: r?.bundleID, hex: r?.colorHex ?? "#8E8E93")
                        VStack(alignment: .leading) {
                            Text(a.app).bold()
                            if let t = store.title(of: a) { Text(t) }
                            if let b = store.body(of: a) { Text(b).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Text(a.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.overlay { if store.alerts.isEmpty { Text("No alerts in history").foregroundStyle(.secondary) } }
        }
    }
}
