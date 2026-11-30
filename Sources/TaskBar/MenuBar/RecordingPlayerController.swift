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
    /// The size of the window's content, in points.
    var contentSize: CGSize? { panel.map { $0.contentRect(forFrameRect: $0.frame).size } }
    /// The window took the keyboard, which it needs for Space, the arrows and Escape.
    var isKey: Bool { panel?.isKeyWindow == true }

    // MARK: Opening

    /// Opens `file` at `moment` seconds and plays, under `title`. A second call while the window is
    /// open plays the new moment in the same window, where the person left it.
    ///
    /// The window appears once the file is known to play: a file that cannot be read says so and
    /// shows nothing, instead of an empty window.
    func open(file: URL, at moment: TimeInterval, title: String) {
        readyTask?.cancel()
        let asset = AVURLAsset(url: file)
        readyTask = Task { [weak self] in
            await self?.prepare(asset: asset, file: file, moment: moment, title: title)
        }
    }

    /// Returns once the player is at the moment it was opened at, with what its time said then.
    /// Nil when the file could not be played or the player was closed first.
    func whenReady() async -> TimeInterval? {
        await readyTask?.value
    }

    private func prepare(asset: AVURLAsset, file: URL, moment: TimeInterval, title: String) async -> TimeInterval? {
        let duration: TimeInterval
        let size: CGSize?
        do {
            let (isPlayable, length, tracks) = try await asset.load(.isPlayable, .duration, .tracks)
            guard isPlayable else { return failed() }
            duration = length.seconds
            let video = tracks.first { $0.mediaType == .video }
            size = try await video?.load(.naturalSize)
        } catch {
            return failed()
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
        show(panel)

        let target = CMTime(seconds: RecordingPlayerRules.openingMoment(moment, duration: duration), preferredTimescale: 600)
        let landed = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        guard !Task.isCancelled, landed, self.player === player else { return nil }
        let time = player.currentTime().seconds
        player.play()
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
        panel = nil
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
