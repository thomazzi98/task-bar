import Foundation

/// Names that appear in more than one place, kept in one so they cannot drift apart.
public enum MeetingLabels {
    /// What Stop is called, which says what will happen to the recording: it follows the setting
    /// "Summarize when I stop". Buttons, the panel's menu and tooltips use this.
    public static func stop(summarizes: Bool) -> String {
        summarizes ? "Stop and summarize" : "Stop and save"
    }

    /// The same label as a menu bar item, which macOS writes in title case.
    public static func stopMenuBarItem(summarizes: Bool) -> String {
        summarizes ? "Stop and Summarize" : "Stop and Save"
    }

    public static let showPanel = "Show Meeting Panel"
    public static let hidePanel = "Hide Meeting Panel"
    public static let catchUpOnTheWholeMeeting = "Catch up on the whole meeting"

    /// The two lines the microphone being off is named by, in the panel's menu: it stops the
    /// transcription of the person's own side, not the call, which the old "Mute microphone" suggested.
    public static func microphoneTranscription(isOff: Bool) -> String {
        isOff ? "Transcribe my microphone again" : "Stop transcribing my microphone"
    }
    public static let microphoneOff = "Mic off"
}

/// Whether a request is a repeated press of the key that sent the one still being answered.
public enum RepeatedRequest {
    /// A second press of the same key while its request is in flight, with nothing new said since
    /// it was sent, would only restart the same work: the answer cannot be different. It is
    /// ignored, which is what makes a double tap harmless. Once something was said, or the earlier
    /// request ended, pressing again asks again.
    ///
    /// - Parameters:
    ///   - sentAtRevision: How much had been transcribed (final and in progress) when the request in flight was sent.
    ///   - currentRevision: The same measure now.
    public static func shouldIgnore(
        _ action: MeetingAction,
        inFlight: MeetingAction?,
        sentAtRevision: Int,
        currentRevision: Int
    ) -> Bool {
        inFlight == action && sentAtRevision == currentRevision
    }
}

/// What TaskBar's own notifications may do while a meeting is being recorded. On a shared screen a
/// banner is seen by everyone, and its sound goes into the call and into the capture.
public struct NotificationPolicy: Equatable, Sendable {
    /// Agents asking for attention post a banner with a sound.
    public var postsAgentAttention: Bool
    /// A calendar reminder plays its sound and appears as a banner. Without it the reminder is
    /// delivered to Notification Center only, where it waits to be read after the call.
    public var remindersAreLoud: Bool

    /// - Parameter meetingIsLive: A meeting is being recorded, possibly paused.
    public init(meetingIsLive: Bool) {
        postsAgentAttention = !meetingIsLive
        remindersAreLoud = !meetingIsLive
    }
}
