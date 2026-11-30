import Foundation
import TaskBarCore

/// What `--screen-record --pause` prints after reading the file back: whether the cuts are where the
/// pauses were, whether the pictures jump across them, and whether the sound still lines up with
/// the picture after each one.
///
/// The test pattern flashes once a second at known moments of the host clock, so where each flash
/// belongs in a file with the pauses taken out is known: its moment, minus the time paused before it.
/// The flashes found in the pictures are compared with that. A cut that put a picture in the wrong
/// place, or left one frozen, moves them; a keyframe is expected at every resume.
@available(macOS 15.0, *)
enum RecordingPauseCheck {
    static func report(
        scans: (video: VideoScan, audio: AudioScan?), recorder: ScreenRecorder, firstFlashDue: TimeInterval?, flashesShown: Int
    ) {
        let pauses = recorder.pauseHistory
        print("")
        guard let origin = recorder.originHostSeconds else {
            print("pause check:       no picture was written, so there is nothing to check")
            return
        }
        func fileTime(_ host: TimeInterval) -> TimeInterval { pauses.recordedSeconds(at: host, since: origin) }

        print("pause check:       \(pauses.count) cut\(pauses.count == 1 ? "" : "s") in the timeline (file time of each, in seconds from the first picture)")
        var resumes: [TimeInterval] = []
        for (index, cut) in pauses.cuts.enumerated() {
            let from = fileTime(cut.start)
            if let end = cut.end {
                resumes.append(fileTime(end))
                print("                   cut \(index + 1): paused \(String(format: "%.3f", end - cut.start)) s, at \(String(format: "%.3f", from)) s in the file")
            } else {
                print("                   cut \(index + 1): paused until the recording ended, from \(String(format: "%.3f", from)) s in the file")
            }
        }

        // A keyframe is where a viewer can jump to, and the first picture after a pause is one.
        let keyframes = scans.video.keyframes.times
        for (index, resume) in resumes.enumerated() {
            let next = keyframes.first { $0 >= resume - 0.002 }
            let found = next.map { String(format: "%.3f s (%+.0f ms)", $0, ($0 - resume) * 1000) } ?? "NONE"
            let ok = next.map { $0 - resume < 0.1 } ?? false
            print("                   resume \(index + 1) at \(String(format: "%.3f", resume)) s: next keyframe at \(found)   \(ok ? "ok" : "NOT A KEYFRAME AT THE CUT")")
        }
        print("                   keyframes in the file: \(keyframes.map { String(format: "%.2f", $0) }.joined(separator: " "))")

        guard let due = firstFlashDue, flashesShown > 0 else { return }
        // Every flash that was shown outside a pause, where it should be in the file.
        var expected: [TimeInterval] = []
        var insidePauses = 0
        for index in 0..<flashesShown {
            let host = due + Double(index)
            if host < origin { continue }
            if pauses.contains(host) {
                insidePauses += 1
            } else {
                expected.append(fileTime(host))
            }
        }
        let found = scans.video.flashes
        var deviations: [TimeInterval] = []
        var matched: [(expected: TimeInterval, deviation: TimeInterval)] = []
        for time in expected {
            guard let nearest = found.min(by: { abs($0 - time) < abs($1 - time) }), abs(nearest - time) < 0.3 else { continue }
            deviations.append(nearest - time)
            matched.append((time, nearest - time))
        }
        print("")
        print("flashes:           \(flashesShown) shown, \(insidePauses) of them inside a pause (not in the file), \(expected.count) expected, \(found.count) found in the pictures, \(deviations.count) matched to where the cuts put them")
        if let low = deviations.min(), let high = deviations.max() {
            let mean = deviations.reduce(0, +) / Double(deviations.count)
            print("                   found - expected: mean \(String(format: "%+.1f", mean * 1000)) ms, from \(String(format: "%+.1f", low * 1000)) to \(String(format: "%+.1f", high * 1000)) ms, spread \(String(format: "%.1f", (high - low) * 1000)) ms (the display and capture add a constant of a few frames; the spread is what a wrong cut would widen)")
        }
        let spread = (deviations.max() ?? 0) - (deviations.min() ?? 0)
        let allFound = found.count == expected.count && deviations.count == expected.count
        print("                   \(allFound && spread < 0.08 ? "PASS" : "CHECK"): every flash outside a pause is in the file, once, where the timeline puts it\(allFound ? "" : "; counts differ")")
        print("                   longest gap between pictures in the whole file: \(String(format: "%.3f", scans.video.longestGap)) s (a picture frozen across a cut would show here)")

        // Sound against picture, in each stretch between cuts.
        guard let audio = scans.audio else { return }
        let report = MovieAnalysis.pair(flashes: found, clicks: audio.clicks)
        var edges = [0.0] + resumes + [.infinity]
        edges.sort()
        var lines: [String] = []
        for index in 0..<(edges.count - 1) {
            let offsets = report.offsets.filter { $0.flash >= edges[index] && $0.flash < edges[index + 1] }.map(\.offset)
            guard !offsets.isEmpty else { continue }
            let mean = offsets.reduce(0, +) / Double(offsets.count)
            lines.append("part \(index + 1): \(String(format: "%+.1f", mean * 1000)) ms over \(offsets.count)")
        }
        print("audio vs picture:  \(lines.joined(separator: "; ")) (offset of the click after the flash; the same in every part means the cuts moved sound and picture together)")
    }
}
