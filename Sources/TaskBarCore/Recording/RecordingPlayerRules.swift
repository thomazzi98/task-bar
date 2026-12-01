import CoreGraphics
import Foundation

/// The rules of the small window that plays a screen recording from a line of a meeting's transcript.
///
/// No public way tells QuickTime Player or the default player to open a file at a moment without
/// automation permission, and a new permission prompt for this is not acceptable, so the recording is
/// played inside TaskBar. The window is plain AppKit; what it does with a key, where it seeks, how big
/// it opens and what it is called are decided here, as values, so they can be tested.
public enum RecordingPlayerRules {
    /// The smallest the window may be made, in points of its content.
    public static let minimumSize = CGSize(width: 320, height: 200)

    /// An arrow key seeks this far, and with Shift a longer way.
    public static let seekStep: TimeInterval = 5
    public static let longSeekStep: TimeInterval = 30

    /// What a key does in the player.
    public enum KeyAction: Equatable, Sendable {
        case togglePlayback
        /// Seek this many seconds from where it is, backwards when negative.
        case seek(TimeInterval)
        case close
    }

    /// The virtual key codes the player answers to (`kVK_*` of the Carbon header, which the core does
    /// not import).
    public enum KeyCode {
        public static let space: UInt16 = 49
        public static let escape: UInt16 = 53
        public static let leftArrow: UInt16 = 123
        public static let rightArrow: UInt16 = 124
    }

    /// What `keyCode` does, or nil for a key the player leaves alone. A key with Command, Option or
    /// Control is the system's (Command-W closes a window, say), so it is not answered here.
    public static func action(forKeyCode keyCode: UInt16, shift: Bool, hasOtherModifiers: Bool) -> KeyAction? {
        guard !hasOtherModifiers else { return nil }
        switch keyCode {
        case KeyCode.space: return .togglePlayback
        case KeyCode.escape: return .close
        case KeyCode.leftArrow: return .seek(-(shift ? longSeekStep : seekStep))
        case KeyCode.rightArrow: return .seek(shift ? longSeekStep : seekStep)
        default: return nil
        }
    }

    /// Where a seek of `delta` from `current` lands: never before the start, and never past the end
    /// when its length is known.
    public static func seekTarget(current: TimeInterval, delta: TimeInterval, duration: TimeInterval?) -> TimeInterval {
        let wanted = (current.isFinite ? current : 0) + (delta.isFinite ? delta : 0)
        var target = max(wanted, 0)
        if let duration, duration.isFinite, duration >= 0 { target = min(target, duration) }
        return target
    }

    /// The moment to open at: the line's moment, kept within the video. A moment at or past the end
    /// opens at the last instant, which is as near as it can be.
    public static func openingMoment(_ moment: TimeInterval, duration: TimeInterval?) -> TimeInterval {
        guard moment.isFinite else { return 0 }
        var opening = max(moment, 0)
        if let duration, duration.isFinite, duration > 0 { opening = min(opening, max(duration - 0.1, 0)) }
        return opening
    }

    /// The size the window opens at, in points of its content: the size the person last gave it, kept
    /// within the display; else one that suits the video, at about 60% of the display's width.
    ///
    /// - Parameters:
    ///   - remembered: The size left by the last window, if any.
    ///   - videoSize: The video's size in pixels, when it is known.
    ///   - available: The usable size of the display it opens on.
    public static func windowSize(remembered: CGSize?, videoSize: CGSize?, available: CGSize) -> CGSize {
        let room = CGSize(width: max(available.width * 0.95, minimumSize.width), height: max(available.height * 0.9, minimumSize.height))
        func clamped(_ size: CGSize) -> CGSize {
            CGSize(
                width: min(max(size.width, minimumSize.width), room.width),
                height: min(max(size.height, minimumSize.height), room.height)
            )
        }
        if let remembered, remembered.width.isFinite, remembered.height.isFinite, remembered.width > 0, remembered.height > 0 {
            return clamped(remembered)
        }
        let aspect: CGFloat = {
            guard let videoSize, videoSize.width > 0, videoSize.height > 0 else { return 16.0 / 10.0 }
            return videoSize.width / videoSize.height
        }()
        var width = min(available.width * 0.6, 960)
        var height = width / aspect
        // A tall video would not fit at that width.
        let tallest = available.height * 0.7
        if height > tallest {
            height = tallest
            width = height * aspect
        }
        return clamped(CGSize(width: width.rounded(), height: height.rounded()))
    }

    /// What the window is called: the transcript line, on one line and no longer than a title bar
    /// can show. Without any text it says what it is.
    public static func title(forLine text: String) -> String {
        let oneLine = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard !oneLine.isEmpty else { return "Screen recording" }
        let limit = 90
        guard oneLine.count > limit else { return oneLine }
        return String(oneLine.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// What the button in the title bar says, and its tooltip.
    public static let defaultPlayerHelp = "Open in the default player"
    /// Said when the recording the line points at is not there any more.
    public static let fileMissing = "The recording is not in the meeting's folder any more"
    /// Said when the file could not be played.
    public static let cannotPlay = "This recording could not be played here"
    /// The tooltip of the control that appears on a transcript line.
    public static let lineControlHelp = "Play the screen recording from here"

    /// Whether the player starts playing as it opens, given the phase of the meeting assistant.
    ///
    /// Not while a meeting is being recorded or prepared: the meeting listens to what the Mac plays,
    /// and TaskBar's own sound is left out of that only when TaskBar already had an audio object of
    /// its own at the moment the tap was built, so a video played aloud could be heard by the meeting
    /// and written into its transcript as the other side. The person's own Space, or the play button,
    /// is their choice and still works.
    public static func startsPlaying(whileMeeting phase: MeetingPhase) -> Bool {
        !(phase.isLive || phase == .preparing)
    }

    /// What the window says when it opened paused for a meeting.
    public static let pausedForMeeting = "Paused: a meeting is recording, and playing this aloud would be heard by it."
}
