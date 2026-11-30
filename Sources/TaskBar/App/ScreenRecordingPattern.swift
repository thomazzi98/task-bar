import AppKit
@preconcurrency import AVFoundation
import QuartzCore
import TaskBarCore

/// The window `--screen-record --pattern` draws and records, so that pictures and sync can be
/// checked without recording anything private.
///
/// It moves all the time (scrolling stripes and a turning square, animated by the render server
/// so they cost this process nothing), which gives the encoder real motion to measure. And once a
/// second it marks time: a patch in its corner turns white for 50 ms and a short, quiet click is
/// played at the same instant. The recording is read back afterwards, the flashes are found in the
/// picture and the clicks in the sound, and the distance between them is the audio/video offset.
@MainActor
final class RecordingPatternWindow: NSObject {
    static let defaultSize = CGSize(width: 480, height: 270)
    /// Where the patch sits in the picture, as fractions of the window: top-left, a quarter each way.
    static let patch = CGRect(x: 0, y: 0, width: 0.25, height: 0.25)
    /// About -30 dBFS: audible to a detector and barely to a person. System audio is captured
    /// before the volume control, so the volume of the Mac does not change what is recorded.
    static let clickAmplitude: Float = 0.0316
    static let flashDuration: TimeInterval = 0.05

    private let window: NSWindow
    private let content: PatternView
    private var blinkTimer: Timer?
    private var isBlinkOn = false
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var clickBuffer: AVAudioPCMBuffer?
    private var link: CADisplayLink?
    /// When the first flash and click are due; every later one is a second after the one before.
    private var firstDue: TimeInterval?
    private var hideAt: TimeInterval?
    private var clicksScheduled = 0
    private(set) var flashesShown = 0

    /// When the first flash was due, on the host clock the recorder uses (`CACurrentMediaTime` and the
    /// host time clock both count `mach_absolute_time`), and the flash after it a second later, and so on.
    /// Nil until `startMarking`. What lets a recording with pauses say where in the file each flash belongs.
    var firstFlashDue: TimeInterval? { firstDue }

    /// The content size in points.
    let size: CGSize

    /// `isStill` draws a page of text-like detail that never moves, with a small box that blinks twice
    /// a second (`startBlinking()`): the screen of someone reading or typing, which is where a keyframe
    /// costs more than everything between two of them.
    init(size: CGSize = RecordingPatternWindow.defaultSize, isStill: Bool = false) {
        self.size = size
        content = PatternView(isStill: isStill)
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false
        )
        super.init()
        window.title = "TaskBar test pattern"
        window.isReleasedWhenClosed = false
        // Above the other windows, so that a recording of the display or of a region sees it too.
        window.level = .floating
        window.contentView = content
        window.setContentSize(size)
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 24, y: screen.visibleFrame.minY + 24))
        }
    }

    var windowID: UInt32 { UInt32(window.windowNumber) }

    /// The window's frame in the capture coordinate space: the origin at the top-left of the
    /// primary display, y growing downwards.
    var captureFrame: CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? window.frame.maxY
        let frame = window.frame
        return CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    /// The display the window is on, which is the one a region of it is taken from.
    var displayID: UInt32? {
        window.screen.flatMap(DisplayProbe.displayID(of:))
    }

    func show() {
        window.orderFrontRegardless()
    }

    /// The composition of a window takes a moment to reach the window server.
    func showAndWait() async {
        show()
        try? await Task.sleep(for: .seconds(0.7))
    }

    func close() {
        stopMarking()
        window.orderOut(nil)
        window.close()
    }

    func resize(to size: CGSize) {
        var frame = window.frame
        let delta = size.height - frame.height
        frame.size = NSSize(width: size.width, height: size.height + (window.frame.height - window.contentLayoutRect.height))
        frame.origin.y -= delta
        window.setFrame(frame, display: true, animate: false)
    }

    // MARK: Marking time

    /// Starts the once-a-second flash and click, the first one `delay` seconds from now.
    func startMarking(after delay: TimeInterval = 1) {
        guard link == nil else { return }
        prepareClick()
        firstDue = Self.now() + delay
        let link = content.displayLink(target: self, selector: #selector(refresh(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Blinks the still pattern's box twice a second, the only thing on it that changes.
    func startBlinking() {
        guard blinkTimer == nil else { return }
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.toggleBlink() }
        }
    }

    private func toggleBlink() {
        isBlinkOn.toggle()
        content.setBlink(isBlinkOn)
    }

    func stopMarking() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        link?.invalidate()
        link = nil
        player.stop()
        if engine.isRunning { engine.stop() }
    }

    private static func now() -> TimeInterval { CACurrentMediaTime() }

    @objc private func refresh(_ link: CADisplayLink) {
        guard let first = firstDue else { return }
        // The frame being drawn now reaches the screen at the target time.
        let shownAt = link.targetTimestamp

        // Clicks are scheduled well ahead, at a host time, because the audio engine renders a few
        // milliseconds before it plays and drops a buffer that is already late.
        while first + Double(clicksScheduled) <= shownAt + 1.5 {
            scheduleClick(at: first + Double(clicksScheduled))
            clicksScheduled += 1
        }
        if let hide = hideAt, shownAt >= hide {
            content.setFlash(false)
            hideAt = nil
        }
        // The flash goes up on the first frame at or after the click's time: at most one display
        // refresh late, which is part of what the measurement cannot tell apart.
        if shownAt >= first + Double(flashesShown) {
            content.setFlash(true)
            hideAt = shownAt + Self.flashDuration
            flashesShown += 1
        }
    }

    private func prepareClick() {
        guard clickBuffer == nil, let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2) else { return }
        let frames = 480
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channels = buffer.floatChannelData
        else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        let attack = 48.0
        for index in 0..<frames {
            // A 1 kHz burst that reaches full level in a millisecond: an onset a detector can place.
            let envelope = min(Double(index) / attack, 1)
            let sample = Float(sin(2 * .pi * 1_000 * Double(index) / 48_000) * envelope) * Self.clickAmplitude
            for channel in 0..<2 { channels[channel][index] = sample }
        }
        clickBuffer = buffer
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            player.play()
        } catch {
            clickBuffer = nil
        }
    }

    private func scheduleClick(at time: TimeInterval) {
        guard let clickBuffer, engine.isRunning else { return }
        let when = AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: time))
        player.scheduleBuffer(clickBuffer, at: when, options: [], completionHandler: nil)
    }
}

/// The pattern itself.
private final class PatternView: NSView {
    private let stripes = CALayer()
    private let square = CALayer()
    private let flash = CALayer()
    private let sparks = CAEmitterLayer()
    private let page = CALayer()
    private let blink = CALayer()
    private let isStill: Bool
    private var laidOutSize = CGSize.zero

    init(isStill: Bool) {
        self.isStill = isStill
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        guard !isStill else {
            // Nothing moves: a page of small marks, and a box that is switched by hand.
            layer?.addSublayer(page)
            blink.backgroundColor = NSColor.white.cgColor
            blink.bounds = CGRect(x: 0, y: 0, width: 10, height: 18)
            layer?.addSublayer(blink)
            return
        }
        layer?.addSublayer(stripes)
        layer?.addSublayer(sparks)

        square.backgroundColor = NSColor.white.cgColor
        square.bounds = CGRect(x: 0, y: 0, width: 70, height: 70)
        layer?.addSublayer(square)

        flash.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(flash)

        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = 2 * Double.pi
        turn.duration = 3
        turn.repeatCount = .infinity
        square.add(turn, forKey: "turn")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func setBlink(_ on: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        blink.backgroundColor = (on ? NSColor.white : NSColor(white: 0.12, alpha: 1)).cgColor
        CATransaction.commit()
    }

    /// Rows of small marks of random width and brightness, a few of them coloured: as much fine detail
    /// as a page of code, drawn once and never touched again.
    private func drawPage(in size: CGSize) {
        let scale = window?.backingScaleFactor ?? 2
        let width = Int(size.width * scale)
        let height = Int(size.height * scale)
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        context.setFillColor(CGColor(gray: 0.12, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Double {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Double(state >> 11) / Double(1 << 53)
        }
        let rowHeight = 14 * scale
        let markHeight = 8 * scale
        var y = rowHeight
        while y < Double(height) - rowHeight {
            var x = 10 * scale + Double(Int(next() * 4)) * 14 * scale
            while x < Double(width) - 20 * scale {
                let markWidth = (3 + next() * 12) * 4 * scale / 2
                let tone = 0.55 + next() * 0.4
                let isColoured = next() < 0.15
                context.setFillColor(isColoured
                    ? CGColor(red: 0.3 + next() * 0.6, green: 0.3 + next() * 0.6, blue: 0.3 + next() * 0.6, alpha: 1)
                    : CGColor(gray: tone, alpha: 1))
                context.fill(CGRect(x: x, y: y, width: markWidth, height: markHeight))
                x += markWidth + 5 * scale
            }
            y += rowHeight
        }
        page.contents = context.makeImage()
        page.contentsScale = scale
    }

    func setFlash(_ on: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flash.backgroundColor = (on ? NSColor.white : NSColor.black).cgColor
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        let size = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The patch is a fraction of the window, so it stays where the analysis looks for it.
        let patch = RecordingPatternWindow.patch
        flash.frame = CGRect(
            x: patch.minX * size.width, y: size.height - patch.maxY * size.height,
            width: patch.width * size.width, height: patch.height * size.height
        )
        square.position = CGPoint(x: size.width * 0.7, y: size.height * 0.85)
        if size != laidOutSize {
            laidOutSize = size
            if isStill {
                page.frame = CGRect(origin: .zero, size: size)
                blink.position = CGPoint(x: size.width - 30, y: 24)
                drawPage(in: size)
            } else {
                rebuildStripes(in: size)
            }
        }
        CATransaction.commit()
    }

    /// Hard-edged bars in the lower part of the window, eight to a window width, scrolling one
    /// window width every two seconds. The colours repeat every eight bars, so the loop has no seam.
    private func rebuildStripes(in size: CGSize) {
        let colors: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemTeal, .systemBlue, .systemPurple, .systemPink]
        let barWidth = size.width / 8
        let height = size.height * 0.7
        stripes.sublayers = nil
        for index in 0..<16 {
            let bar = CALayer()
            bar.backgroundColor = colors[index % colors.count].cgColor
            bar.frame = CGRect(x: CGFloat(index) * barWidth, y: 0, width: barWidth, height: height)
            stripes.addSublayer(bar)
        }
        stripes.removeAllAnimations()
        stripes.anchorPoint = .zero
        stripes.frame = CGRect(x: 0, y: 0, width: barWidth * 16, height: height)
        let scroll = CABasicAnimation(keyPath: "position.x")
        scroll.fromValue = 0
        scroll.toValue = -size.width
        scroll.duration = 2
        scroll.repeatCount = .infinity
        stripes.add(scroll, forKey: "scroll")

        // Scrolling flat colours is the easiest motion there is for an encoder. Particles flying in
        // every direction are about the hardest, so the pattern has some of those too.
        sparks.frame = CGRect(x: 0, y: 0, width: size.width, height: height)
        sparks.emitterShape = .rectangle
        sparks.emitterPosition = CGPoint(x: size.width / 2, y: height / 2)
        sparks.emitterSize = CGSize(width: size.width, height: height)
        sparks.renderMode = .unordered
        let cell = CAEmitterCell()
        cell.contents = Self.dot
        cell.birthRate = Float(size.width * size.height / 400)
        cell.lifetime = 1.5
        cell.velocity = 120
        cell.velocityRange = 100
        cell.emissionRange = 2 * .pi
        cell.scale = 0.5
        cell.scaleRange = 0.3
        cell.redRange = 1
        cell.greenRange = 1
        cell.blueRange = 1
        sparks.emitterCells = [cell]
    }

    private static let dot: CGImage? = {
        guard let context = CGContext(
            data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 0, y: 0, width: 10, height: 10))
        return context.makeImage()
    }()
}
