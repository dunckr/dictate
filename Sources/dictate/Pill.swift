import AppKit

/// A black island near the bottom of the screen: a glowing red dot and bars
/// that bounce in place with your voice, breathing wider as you talk. Messages
/// ("Transcribing…") show in the same island. Never takes focus or clicks.
@MainActor
final class Pill {
    private let panel: NSPanel
    private let island = IslandView()
    private var hideWork: DispatchWorkItem?
    /// Room for the widest island plus its shadow.
    private static let size = NSSize(width: 360, height: 100)

    init() {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        island.frame = NSRect(origin: .zero, size: Self.size)
        island.autoresizingMask = [.width, .height]
        panel.contentView = island
    }

    /// Recording: dot and bars.
    func showRecording() {
        island.message = nil
        island.liveText = ""
        present(hideAfter: nil)
    }

    /// A message in the island.
    func show(_ text: String, hideAfter seconds: Double? = nil) {
        island.message = text
        present(hideAfter: seconds)
    }

    func setLevel(_ level: Float) {
        island.push(CGFloat(level))
    }

    /// The words that may still change, shown shimmering in the island.
    func setLiveText(_ text: String) {
        island.liveText = text
    }

    func hide() {
        hideWork?.cancel()
        panel.orderOut(nil)
        island.stop()
    }

    /// Renders the island to a PNG without showing it, for checking the design.
    func renderPNG(to url: URL, steps: Int) throws {
        for i in 0 ..< steps {
            island.push(CGFloat(0.5 + 0.5 * abs(sin(Double(i) * 0.5))))
            island.advance()
        }
        guard let rep = island.bitmapImageRepForCachingDisplay(in: island.bounds) else { return }
        island.cacheDisplay(in: island.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    private func present(hideAfter seconds: Double?) {
        hideWork?.cancel()
        if !panel.isVisible, let screen = NSScreen.main {
            // Near the bottom of the screen, above the Dock, centred.
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - Self.size.width / 2, y: frame.minY + 40))
        }
        island.start()
        panel.orderFrontRegardless()
        if let seconds {
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }
}

final class IslandView: NSView {
    private static let barCount = 11
    private static let barWidth: CGFloat = 3
    private static let barGap: CGFloat = 2.5
    private static let height: CGFloat = 34
    private static let textRow: CGFloat = 22
    private static let red = NSColor(red: 0.878, green: 0.424, blue: 0.459, alpha: 1) // #e06c75

    var message: String? { didSet { needsDisplay = true } }
    var liveText = ""

    private static let liveFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    /// Widest the live words get before the start is cut with an ellipsis.
    private static let liveMaxWidth: CGFloat = 300

    /// Latest mic level, and what each bar is easing towards.
    private var level: CGFloat = 0
    private var shownLevel: CGFloat = 0
    private var heights = [CGFloat](repeating: 0, count: barCount)
    private var timer: Timer?
    private var tick = 0

    override var isFlipped: Bool { true }

    func push(_ value: CGFloat) {
        level = max(level * 0.6, value)
    }

    func start() {
        guard timer == nil else { return }
        // Scheduled on the main run loop, so the block runs on the main actor.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        level = 0
        shownLevel = 0
        liveText = ""
        heights = heights.map { _ in 0 }
    }

    /// One animation frame.
    func advance() {
        tick += 1
        level *= 0.92
        shownLevel += (level - shownLevel) * 0.25
        let mid = CGFloat(Self.barCount - 1) / 2
        for i in heights.indices {
            // Taller in the middle, with jitter so the bars dance rather
            // than move as one block.
            let centre = 1 - abs(CGFloat(i) - mid) / (mid + 1) * 0.6
            let jitter = 0.55 + 0.45 * abs(sin(CGFloat(tick) * 0.21 + CGFloat(i) * 1.7))
            let target = message == nil ? min(1, shownLevel * 1.3) * centre * jitter : 0
            let ease: CGFloat = target > heights[i] ? 0.5 : 0.18
            heights[i] += (target - heights[i]) * ease
        }
        needsDisplay = true
    }

    private static let textAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: NSColor(white: 0.95, alpha: 1),
    ]

    private var islandWidth: CGFloat {
        if let message {
            let width = (message as NSString).size(withAttributes: Self.textAttributes).width
            return min(bounds.width - 30, max(150, width + 44))
        }
        return max(150, liveTextWidth + 40) + shownLevel * 26
    }

    private static var barsWidth: CGFloat {
        CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barGap
    }

    private var barsWidth: CGFloat { Self.barsWidth }

    /// The live words, cut from the start to fit.
    private var displayedLiveText: String {
        var text = liveText
        let attrs: [NSAttributedString.Key: Any] = [.font: Self.liveFont]
        while !text.isEmpty, (text as NSString).size(withAttributes: attrs).width > Self.liveMaxWidth {
            text = "…" + text.dropFirst(2)
        }
        return text
    }

    private var liveTextWidth: CGFloat {
        let text = displayedLiveText
        return text.isEmpty ? 0 : (text as NSString).size(withAttributes: [.font: Self.liveFont]).width
    }

    /// Draws text with a bright band sweeping across it, plus a few small
    /// sparkles riding the band.
    private func drawShimmer(_ text: String, at origin: NSPoint, height: CGFloat) {
        let width = liveTextWidth
        let travel = width + 80
        let sweep = CGFloat(tick * 5).truncatingRemainder(dividingBy: travel) - 40
        let shimmering = NSMutableAttributedString()
        var x: CGFloat = 0
        for character in text {
            let piece = String(character)
            let w = (piece as NSString).size(withAttributes: [.font: Self.liveFont]).width
            let distance = abs(x + w / 2 - sweep)
            let glow = max(0, 1 - distance / 34)
            let color = NSColor(white: 0.62 + 0.38 * glow, alpha: 1)
                .blended(withFraction: glow * 0.35, of: NSColor(red: 0.596, green: 0.765, blue: 0.475, alpha: 1)) ??
                .white
            shimmering.append(NSAttributedString(
                string: piece,
                attributes: [.font: Self.liveFont, .foregroundColor: color]
            ))
            x += w
        }
        let size = shimmering.size()
        shimmering.draw(at: NSPoint(x: origin.x, y: origin.y + (height - size.height) / 2))

        // Sparkles: small four-point stars that twinkle near the band.
        guard sweep > 0, sweep < width else { return }
        NSColor.white.setFill()
        for i in 0 ..< 3 {
            let phase = CGFloat(tick + i * 7)
            let twinkle = abs(sin(phase * 0.35))
            guard twinkle > 0.35 else { continue }
            let r = 1.2 + 2.2 * twinkle
            let cx = origin.x + sweep + CGFloat(i - 1) * 11 + sin(phase) * 3
            let cy = origin.y + height / 2 + (i == 1 ? -9 : 7) + cos(phase * 0.7) * 2
            let star = NSBezierPath()
            star.move(to: NSPoint(x: cx, y: cy - r))
            star.curve(
                to: NSPoint(x: cx + r, y: cy),
                controlPoint1: NSPoint(x: cx, y: cy),
                controlPoint2: NSPoint(x: cx, y: cy)
            )
            star.curve(
                to: NSPoint(x: cx, y: cy + r),
                controlPoint1: NSPoint(x: cx, y: cy),
                controlPoint2: NSPoint(x: cx, y: cy)
            )
            star.curve(
                to: NSPoint(x: cx - r, y: cy),
                controlPoint1: NSPoint(x: cx, y: cy),
                controlPoint2: NSPoint(x: cx, y: cy)
            )
            star.curve(
                to: NSPoint(x: cx, y: cy - r),
                controlPoint1: NSPoint(x: cx, y: cy),
                controlPoint2: NSPoint(x: cx, y: cy)
            )
            star.fill()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = islandWidth
        let live = message == nil ? displayedLiveText : ""
        // The live words get a second row; the island grows upwards so its
        // bottom edge stays put above the Dock.
        let h = live.isEmpty ? Self.height : Self.height + Self.textRow
        let rect = NSRect(x: (bounds.width - w) / 2, y: bounds.height - 22 - h, width: w, height: h)
        let row = NSRect(x: rect.minX, y: rect.minY, width: w, height: Self.height)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.55)
        shadow.shadowBlurRadius = 14
        shadow.shadowOffset = NSSize(width: 0, height: -5)
        shadow.set()
        NSColor.black.setFill()
        NSBezierPath(roundedRect: rect, xRadius: Self.height / 2, yRadius: Self.height / 2).fill()
        NSGraphicsContext.restoreGraphicsState()

        if let message {
            let text = message as NSString
            let size = text.size(withAttributes: Self.textAttributes)
            text.draw(
                at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                withAttributes: Self.textAttributes
            )
            return
        }

        // Red dot with a glow that follows the voice.
        let dot = NSRect(x: row.minX + 14, y: row.midY - 4, width: 8, height: 8)
        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow()
        glow.shadowColor = Self.red.withAlphaComponent(0.6 + 0.4 * shownLevel)
        glow.shadowBlurRadius = 6 + 8 * shownLevel
        glow.set()
        Self.red.setFill()
        NSBezierPath(ovalIn: dot).fill()
        NSGraphicsContext.restoreGraphicsState()

        if !live.isEmpty {
            let x = rect.midX - liveTextWidth / 2
            drawShimmer(live, at: NSPoint(x: x, y: row.maxY - 6), height: Self.textRow)
        }

        // Bars on the right of the island, mirrored around the middle.
        var x = row.maxX - 14 - barsWidth
        NSColor(white: 0.95, alpha: 1).setFill()
        for h in heights {
            let half = max(1.5, h * 10)
            let bar = NSRect(x: x, y: row.midY - half, width: Self.barWidth, height: half * 2)
            NSBezierPath(roundedRect: bar, xRadius: Self.barWidth / 2, yRadius: Self.barWidth / 2).fill()
            x += Self.barWidth + Self.barGap
        }
    }
}
