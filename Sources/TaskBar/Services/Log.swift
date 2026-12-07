import Foundation
import os

/// Unified-logging channels. Read them with Console.app or:
///
///     log stream --predicate 'subsystem == "io.github.thomazzi98.taskbar"' --level debug
///
/// Only states and counts are logged as public values. Anything typed by the user, such as
/// task titles, note text or prompts, is never logged.
enum Log {
    private static let subsystem = "io.github.thomazzi98.taskbar"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let agents = Logger(subsystem: subsystem, category: "agents")
    static let storage = Logger(subsystem: subsystem, category: "storage")
    static let voice = Logger(subsystem: subsystem, category: "voice")
    static let meeting = Logger(subsystem: subsystem, category: "meeting")
    static let recording = Logger(subsystem: subsystem, category: "recording")

    /// An error as `NSCocoaErrorDomain 260`: where it comes from and which one, and nothing else.
    /// The description of a file error carries the file's name, and a meeting's folder and its
    /// attachments are named after what the person typed, so it is never logged as a public value.
    static func describe(_ error: Error) -> String {
        // Which Core Audio call and which status: that is what finds it in the headers, and it
        // carries nothing the person typed.
        if let capture = error as? AudioCaptureError { return capture.logDescription }
        let bridged = error as NSError
        return "\(bridged.domain) \(bridged.code)"
    }
}
