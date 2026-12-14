import AppKit
import AVFoundation

final class SoundPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let eq = AVAudioUnitEQ(numberOfBands: 0)
    private var generation = 0

    private var connected: AVAudioFormat?
    private let cache = NSCache<NSString, AVAudioPCMBuffer>()
    init() {
        cache.countLimit = 8
        cache.totalCostLimit = 3 * 1024 * 1024
        engine.attach(node); engine.attach(eq) }

    /// volume: 1.0 = normal, up to 2.0 = boosted to 200%.
    func play(_ id: String, volume: Double) {
        guard let url = SoundLibrary.url(for: id) else { NSSound.beep(); return }
        var buffer = cache.object(forKey: id as NSString)
        var stream: AVAudioFile?
        if buffer == nil {
            guard let file = try? AVAudioFile(forReading: url) else { NSSound.beep(); return }
            let f = file.processingFormat
            let bytes = Double(file.length) * Double(f.channelCount) * 4
            if file.length > 0, bytes <= 768 * 1024,
               let pcm = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(file.length)),
               (try? file.read(into: pcm)) != nil, pcm.frameLength > 0 {
                buffer = pcm
                cache.setObject(pcm, forKey: id as NSString, cost: Int(bytes))
            } else { file.framePosition = 0; stream = file }
        }
        guard let format = buffer?.format ?? stream?.processingFormat else { return }
        generation += 1
        let gen = generation
        node.stop()
        if connected != format || engine.outputConnectionPoints(for: node, outputBus: 0).isEmpty {
            engine.stop()
            engine.disconnectNodeOutput(node); engine.disconnectNodeOutput(eq)
            engine.connect(node, to: eq, format: format)
            engine.connect(eq, to: engine.mainMixerNode, format: format)
            connected = format
        }
        eq.globalGain = Float(20 * log10(max(min(volume, 2.0), 0.02)))
        do { if !engine.isRunning { try engine.start() } } catch { NSSound(contentsOf: url, byReference: true)?.play(); return }
        let secs: Double
        if let pcm = buffer {
            secs = Double(pcm.frameLength) / format.sampleRate
            node.scheduleBuffer(pcm, at: nil)
        } else if let file = stream {
            secs = Double(file.length) / format.sampleRate
            node.scheduleFile(file, at: nil)
        } else { return }
        node.play()
        // Stop the audio engine once the sound ends so it doesn't keep the audio hardware awake.
        DispatchQueue.main.asyncAfter(deadline: .now() + secs + 0.4) { [weak self] in
            guard let self, self.generation == gen else { return }
            self.node.stop(); self.engine.stop()
        }
    }
}

final class FlashView: NSView {
    var color = NSColor.systemBlue
    var style = FlashStyle.allEdges
    var strength = 0.65
    var name = ""

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds
        let band: CGFloat = 18
        if style == .full {
            color.withAlphaComponent(strength * 0.55).setFill(); b.fill()
        } else {
            color.withAlphaComponent(strength).setFill()
            let top = [.allEdges, .top, .topBottom].contains(style), bottom = [.allEdges, .bottom, .topBottom].contains(style)
            let left = [.allEdges, .left, .leftRight].contains(style), right = [.allEdges, .right, .leftRight].contains(style)
            if top { NSRect(x: 0, y: b.maxY - band, width: b.width, height: band).fill() }
            if bottom { NSRect(x: 0, y: 0, width: b.width, height: band).fill() }
            let y0: CGFloat = bottom ? band : 0, h = b.height - (top ? band : 0) - y0
            if left { NSRect(x: 0, y: y0, width: band, height: h).fill() }
            if right { NSRect(x: b.maxX - band, y: y0, width: band, height: h).fill() }
        }
        guard !name.isEmpty else { return }
        let big = style == .full
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: big ? 56 : 20, weight: .semibold),
            .foregroundColor: color.isLight ? NSColor.black : NSColor.white]
        let size = (name as NSString).size(withAttributes: attrs)
        let pad: CGFloat = big ? 28 : 12
        let w = size.width + pad * 2, h = size.height + pad
        var r: NSRect
        switch style {
        case .full: r = NSRect(x: b.midX - w / 2, y: b.midY - h / 2, width: w, height: h)
        case .bottom: r = NSRect(x: b.midX - w / 2, y: band + 10, width: w, height: h)
        case .left: r = NSRect(x: band + 10, y: b.midY - h / 2, width: w, height: h)
        case .right: r = NSRect(x: b.maxX - band - 10 - w, y: b.midY - h / 2, width: w, height: h)
        case .leftRight: r = NSRect(x: band + 10, y: b.midY - h / 2, width: w, height: h)
        default: r = NSRect(x: b.midX - w / 2, y: b.maxY - band - 10 - h, width: w, height: h)
        }
        color.withAlphaComponent(min(1, strength + 0.25)).setFill()
        NSBezierPath(roundedRect: r, xRadius: h / 3, yRadius: h / 3).fill()
        (name as NSString).draw(at: NSPoint(x: r.minX + pad, y: r.minY + pad / 2), withAttributes: attrs)
    }
}

final class Flasher {
    private var live: [NSWindow] = []

    func flash(name: String, color: NSColor, style: FlashStyle, intensity: Intensity, length: FlashLength, repeats: Int) {
        // A burst must not stack multiple full-screen surfaces per display.
        for old in live { old.orderOut(nil) }
        live.removeAll()
        for screen in NSScreen.screens {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
            w.ignoresMouseEvents = true
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let v = FlashView(frame: NSRect(origin: .zero, size: screen.frame.size))
            v.color = color; v.style = style; v.strength = intensity.alpha; v.name = name
            w.contentView = v
            w.alphaValue = 0
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            live.append(w)
            pulse(w, remaining: max(1, min(repeats, 5)), fade: intensity == .gentle ? 0.4 : 0.12, hold: length.seconds)
        }
    }

    private func pulse(_ w: NSWindow, remaining: Int, fade: Double, hold: Double) {
        guard live.contains(where: { $0 === w }) else { return }
        NSAnimationContext.runAnimationGroup({ c in c.duration = fade; w.animator().alphaValue = 1 }, completionHandler: { [weak self, weak w] in
            DispatchQueue.main.asyncAfter(deadline: .now() + hold) { [weak self, weak w] in
                guard let self, let w, self.live.contains(where: { $0 === w }) else { return }
                NSAnimationContext.runAnimationGroup({ c in c.duration = max(fade, 0.25); w.animator().alphaValue = 0 }, completionHandler: { [weak self] in
                    if remaining > 1 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.pulse(w, remaining: remaining - 1, fade: fade, hold: hold) }
                    } else {
                        w.orderOut(nil); self?.live.removeAll { $0 === w }
                    }
                })
            }
        })
    }
}
