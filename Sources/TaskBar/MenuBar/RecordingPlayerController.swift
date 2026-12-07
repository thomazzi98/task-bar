import AppKit
import AVFoundation
import AVKit
import TaskBarCore

/// The small window that plays a screen recording from a line of a meeting's transcript.
///
/// There is no public way to open a file in QuickTime Player or the default player at a moment
/// without automation permission, which would be a new prompt, so the recording plays here: an
/// `AVPlayerView` in a panel of its own that opens at the line's moment, is called by the line,
/// remembers the size the person gave it, plays and pauses with Space, seeks with the arrow keys and
/// closes with Escape. "Open in the default player" is a button in its title bar.
///
/// It exists only while it is open. Closing it pauses, lets go of the file and the window, and leaves
/// nothing running: it keeps no timer and no time observer, so there is nothing to stop.
@MainActor
final class RecordingPlayerController: NSObject, NSWindowDelegate {
    private let settings: SettingsStore
    private var panel: RecordingPlayerPanel?
    private var playerView: AVPlayerView?
    private var player: AVPlayer?
    private var readyTask: Task<TimeInterval?, Never>?
    /// The sentence that says the video opened paused on purpose, and what hides it once it plays.
    private var pausedNote: NSView?
    private var playbackWatch: PlaybackWatch?
    /// The file being played, which the title bar's button hands to the default player.
    private(set) var file: URL?

    /// Told when the recording could not be played, so the interface can say so.
    var onFailure: (@MainActor () -> Void)?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    // MARK: What a developer command looks at

    /// The window is on screen.
    var isOpen: Bool { panel != nil }
    var isPlaying: Bool { player?.timeControlStatus == .playing }
    /// Where the player is now, in seconds from the start of the video.
    var currentSeconds: TimeInterval? {
        guard let seconds = player?.currentTime().seconds, seconds.isFinite else { return nil }
        return seconds
    }
    var windowTitle: String? { panel?.title }
    /// The window says why it opened paused, and the person has not played it since.
    var showsPausedNote: Bool { pausedNote?.isHidden == false }
    /// The size of the window's content, in points.
    var contentSize: CGSize? { panel.map { $0.contentRect(forFrameRect: $0.frame).size } }
    /// The window took the keyboard, which it needs for Space, the arrows and Escape.
    var isKey: Bool { panel?.isKeyWindow == true }
    /// The window's content as it is drawn now, to look at its layout. The video itself is not part of it.
    func renderContent() -> NSBitmapImageRep? {
        guard let view = panel?.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: image)
        return image
    }

    // MARK: Opening

    /// Opens `file` at `moment` seconds and plays, under `title`. A second call while the window is
    /// open plays the new moment in the same window, where the person left it.
    ///
    /// With `plays` false the video opens paused at the moment and the window says why (a meeting is
    /// being recorded): Space, or the play button, plays it.
    ///
    /// The window appears once the file is known to play: a file that cannot be read says so and
    /// shows nothing, instead of an empty window.
    func open(file: URL, at moment: TimeInterval, title: String, plays: Bool = true) {
        readyTask?.cancel()
        let asset = AVURLAsset(url: file)
        readyTask = Task { [weak self] in
            await self?.prepare(asset: asset, file: file, moment: moment, title: title, plays: plays)
        }
    }

    /// Returns once the player is at the moment it was opened at, with what its time said then.
    /// Nil when the file could not be played or the player was closed first.
    func whenReady() async -> TimeInterval? {
        await readyTask?.value
    }

    private func prepare(asset: AVURLAsset, file: URL, moment: TimeInterval, title: String, plays: Bool) async -> TimeInterval? {
        let duration: TimeInterval
        let size: CGSize?
        do {
            let (isPlayable, length, tracks) = try await asset.load(.isPlayable, .duration, .tracks)
            // A load that was cancelled (a second line was clicked while this one loaded, or the window
            // was closed) says nothing about the file: it is not a recording that cannot be played.
            guard !Task.isCancelled else { return nil }
            guard isPlayable else { return failed() }
            duration = length.seconds
            let video = tracks.first { $0.mediaType == .video }
            size = try await video?.load(.naturalSize)
        } catch {
            return Task.isCancelled || error is CancellationError ? nil : failed()
        }
        guard !Task.isCancelled else { return nil }

        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        // Reaching the end stops there, and Space plays again from the start.
        player.actionAtItemEnd = .pause
        releasePlayer()
        self.player = player
        self.file = file
        let panel = self.panel ?? makePanel(videoSize: size)
        panel.title = title
        playerView?.player = player
        setPausedNote(visible: !plays)
        // Whichever control starts it (Space, the play button) takes the sentence away: "Paused" would be false.
        playbackWatch = PlaybackWatch(player: player) { [weak self] in
            Task { @MainActor in self?.setPausedNote(visible: false) }
        }
        show(panel)

        let target = CMTime(seconds: RecordingPlayerRules.openingMoment(moment, duration: duration), preferredTimescale: 600)
        let landed = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        guard !Task.isCancelled, landed, self.player === player else { return nil }
        let time = player.currentTime().seconds
        if plays { player.play() }
        return time
    }

    private func failed() -> TimeInterval? {
        Log.recording.error("a recording could not be played in the player window")
        onFailure?()
        return nil
    }

    // MARK: The window

    private func makePanel(videoSize: CGSize?) -> RecordingPlayerPanel {
        let screen = screenUnderThePointer()
        let size = RecordingPlayerRules.windowSize(
            remembered: settings.recordingPlayerSize,
            videoSize: videoSize,
            available: screen?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        )
        let panel = RecordingPlayerPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = false
        panel.contentMinSize = RecordingPlayerRules.minimumSize
        panel.collectionBehavior = [.fullScreenNone, .moveToActiveSpace]
        panel.backgroundColor = .black
        panel.delegate = self
        panel.onKeyDown = { [weak self] event in self?.handle(event) ?? false }

        let view = AVPlayerView(frame: NSRect(origin: .zero, size: size))
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = false
        view.allowsPictureInPicturePlayback = false
        // The frames are not looked at: Live Text would read the text of a screen recording.
        view.allowsVideoFrameAnalysis = false
        view.videoGravity = .resizeAspect
        panel.contentView = view
        playerView = view

        let button = NSButton(
            image: NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: RecordingPlayerRules.defaultPlayerHelp) ?? NSImage(),
            target: self, action: #selector(openInDefaultPlayer)
        )
        button.isBordered = false
        button.toolTip = RecordingPlayerRules.defaultPlayerHelp
        button.setAccessibilityLabel(RecordingPlayerRules.defaultPlayerHelp)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .trailing
        // The button sits in a view of its own, sized by its frame. As the accessory's view itself it
        // made a release build fail to lay the window out as it came on screen (a debug build did not).
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 28))
        button.frame = NSRect(x: 3, y: 2, width: 34, height: 24)
        container.addSubview(button)
        accessory.view = container
        panel.addTitlebarAccessoryViewController(accessory)

        if let screen { panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - panel.frame.width / 2, y: screen.visibleFrame.midY - panel.frame.height / 2)) }
        self.panel = panel
        return panel
    }

    /// The sentence over the top of the picture, under the controls.
    private func makePausedNote(in view: AVPlayerView) -> NSView? {
        guard let overlay = view.contentOverlayView else { return nil }
        let label = NSTextField(wrappingLabelWithString: RecordingPlayerRules.pausedForMeeting)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.maximumNumberOfLines = 3
        label.translatesAutoresizingMaskIntoConstraints = false
        let box = NSVisualEffectView()
        box.material = .hudWindow
        box.blendingMode = .withinWindow
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = 8
        box.layer?.masksToBounds = true
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        overlay.addSubview(box)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 7),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -7),
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            box.topAnchor.constraint(equalTo: overlay.topAnchor, constant: 14),
            box.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            box.leadingAnchor.constraint(greaterThanOrEqualTo: overlay.leadingAnchor, constant: 14),
            box.trailingAnchor.constraint(lessThanOrEqualTo: overlay.trailingAnchor, constant: -14)
        ])
        return box
    }

    /// Made the first time it is needed, when the player has been given to the view: the overlay
    /// view is the player view's to hand out.
    private func setPausedNote(visible: Bool) {
        if visible, pausedNote == nil, let playerView { pausedNote = makePausedNote(in: playerView) }
        pausedNote?.isHidden = !visible
    }

    private func show(_ panel: RecordingPlayerPanel) {
        // The person asked for it with a click, so the window comes forward and takes the keyboard.
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func screenUnderThePointer() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
    }

    // MARK: Keys

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let action = RecordingPlayerRules.action(
            forKeyCode: event.keyCode,
            shift: flags.contains(.shift),
            hasOtherModifiers: !flags.intersection([.command, .option, .control]).isEmpty
        ) else { return false }
        // Holding Space or Escape must not flip playback back and forth or reach the next window.
        switch action {
        case .seek: break
        case .togglePlayback, .close: if event.isARepeat { return true }
        }
        perform(action)
        return true
    }

    /// What a key does. Also what a developer command presses, since it cannot press keys.
    func perform(_ action: RecordingPlayerRules.KeyAction) {
        guard let player else { return }
        switch action {
        case .togglePlayback:
            if player.timeControlStatus == .paused {
                // At the end, Space plays it again from the start.
                if let duration = player.currentItem?.duration.seconds, duration.isFinite, player.currentTime().seconds >= duration - 0.05 {
                    player.seek(to: .zero)
                }
                player.play()
            } else {
                player.pause()
            }
        case .seek(let delta):
            let duration = player.currentItem?.duration.seconds
            let target = RecordingPlayerRules.seekTarget(
                current: player.currentTime().seconds, delta: delta, duration: duration?.isFinite == true ? duration : nil
            )
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        case .close:
            close()
        }
    }

    @objc private func openInDefaultPlayer() {
        guard let file else { return }
        player?.pause()
        NSWorkspace.shared.open(file)
    }

    // MARK: Closing

    /// Closes the window and lets go of everything: the file, the player and the window.
    func close() {
        let panel = self.panel
        release()
        panel?.orderOut(nil)
        panel?.close()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        rememberSize()
    }

    func windowWillClose(_ notification: Notification) {
        release()
    }

    private func rememberSize() {
        guard let size = contentSize, size.width >= RecordingPlayerRules.minimumSize.width else { return }
        settings.recordingPlayerSize = size
    }

    private func releasePlayer() {
        playbackWatch?.cancel()
        playbackWatch = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        playerView?.player = nil
        player = nil
        file = nil
    }

    /// Nothing is held after this: no file, no player, no window, no pending work.
    private func release() {
        readyTask?.cancel()
        readyTask = nil
        rememberSize()
        releasePlayer()
        if let panel {
            panel.delegate = nil
            panel.onKeyDown = nil
            panel.contentView = nil
        }
        playerView = nil
        pausedNote = nil
        panel = nil
    }
}

/// Tells when the player starts playing, from whichever control did it. Made outside the actor: the
/// observation is called on whatever thread the player changes state on, and the handler it is given
/// hops to the main actor itself.
private final class PlaybackWatch: @unchecked Sendable {
    private var observation: NSKeyValueObservation?

    init(player: AVPlayer, onPlay: @escaping @Sendable () -> Void) {
        observation = player.observe(\.timeControlStatus, options: [.new]) { player, _ in
            if player.timeControlStatus == .playing { onPlay() }
        }
    }

    func cancel() {
        observation?.invalidate()
        observation = nil
    }
}

/// The player's window. It hears keys before anything inside it does, so that Space, the arrows and
/// Escape mean the same wherever the focus is.
final class RecordingPlayerPanel: NSPanel {
    var onKeyDown: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKeyDown?(event) == true { return }
        super.sendEvent(event)
    }
}
