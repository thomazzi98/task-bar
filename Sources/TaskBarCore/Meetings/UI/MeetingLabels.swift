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

    /// What the Screen key does, for its tooltip after its name: it sends a picture of the screen
    /// together with the question, which a name alone does not say.
    public static let screenKeyHelp = "send a picture of your screen with the question"

    /// The switch that makes the assistant answer the other side's questions by itself: the same name
    /// in Settings, on a preset and in the panel's menu.
    public static let answerQuestionsAutomatically = "Answer questions automatically"

    /// What the switch costs and when it holds back. Settings and the panel's menu show it.
    public static let answerQuestionsAutomaticallyHelp = "When the other side asks a question, the assistant answers it by itself once they stop talking. It uses the live model, so every question that gets an answer uses your Claude usage."

    public static let showPanel = "Show Meeting Panel"
    public static let hidePanel = "Hide Meeting Panel"
    public static let catchUpOnTheWholeMeeting = "Catch up on the whole meeting"

    /// The two lines the microphone being off is named by, in the panel's menu: it stops the
    /// transcription of the person's own side, not the call, which the old "Mute microphone" suggested.
    public static func microphoneTranscription(isOff: Bool) -> String {
        isOff ? "Transcribe my microphone again" : "Don't transcribe my microphone"
    }

    /// The badge for the same state. It says what TaskBar stopped doing, not what the call hears:
    /// "Mic off" read as "I am muted", which is not true, and the tooltip says so.
    public static let microphoneOff = "Not transcribing me"

    /// What a screen recording does not stop doing when the microphone is not transcribed.
    public static let screenRecordingKeepsTheMicrophone = "A screen recording that is running still records it if its microphone is on."

    /// The tooltip of the badge. The call still hears the person, and so does a screen recording
    /// that is running, which has a microphone switch of its own.
    public static func microphoneOffHelp(screenRecordingRuns: Bool) -> String {
        let help = "TaskBar is not transcribing your microphone, so what you say is not in the transcript. The call still hears you."
        return screenRecordingRuns ? "\(help) \(screenRecordingKeepsTheMicrophone)" : help
    }

    /// The tooltip of the microphone's meter in the panel's header.
    public static func microphoneMeterHelp(isOff: Bool, screenRecordingRuns: Bool) -> String {
        guard isOff else { return "Your microphone" }
        let help = "Your microphone is not being transcribed. The call still hears you."
        return screenRecordingRuns ? "\(help) \(screenRecordingKeepsTheMicrophone)" : help
    }

    /// The panel's line while the meeting is paused and the screen is still being recorded: pausing
    /// the meeting stops its transcript, and does nothing to the other recording.
    public static let pausedWhileRecordingTheScreen = "The meeting is paused. The screen recording is still running."

    /// The panel's line after the Mac slept and that ended a screen recording made during a meeting.
    /// Notifications are silenced during a meeting, so this is the only place that says it.
    public static let screenRecordingStoppedForSleep = "The screen recording stopped when the Mac slept."

    /// The tooltip of the Ready card's microphone row. The call app's mute is out of TaskBar's sight.
    public static let microphoneRowHelp = "TaskBar listens to your microphone even when the call app has you muted. 'Don't transcribe my microphone' stops the transcript; a screen recording has its own microphone switch."

    /// The tooltip of the calendar's Record pill: what pressing it will do, which is also what the
    /// Ready card would have started with.
    public static func recordPillHelp(language: MeetingLanguage, presetName: String?) -> String {
        let preset = presetName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "Record this meeting in \(LanguageSuspicion.plainName(language))" + (preset.isEmpty ? "" : ", preset \(preset)")
    }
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
    /// A screen recording that ended by itself, or without something it was asked to record, says
    /// so with a banner. During a meeting the same is written next to the recording instead.
    public var postsRecordingEnd: Bool

    /// - Parameter meetingIsLive: A meeting is being recorded, possibly paused.
    public init(meetingIsLive: Bool) {
        postsAgentAttention = !meetingIsLive
        remindersAreLoud = !meetingIsLive
        postsRecordingEnd = !meetingIsLive
    }
}
