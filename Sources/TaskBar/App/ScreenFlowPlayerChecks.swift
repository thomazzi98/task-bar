import AppKit
import Darwin
import Foundation
import TaskBarCore

/// What `--screen-flow --player-at` checks of the window that plays a recording from a transcript
/// line: that it opens at the moment it was asked for, plays, pauses and seeks with the keys' own
/// actions, remembers the size it was given, and, once it is closed, holds no file open and has no
/// window and no player left.
///
/// It is run on the recording the flow just made of the test pattern window, so nothing private is
/// played. The keys are not pressed (the shell cannot press any); what each key does is what
/// `RecordingPlayerController.perform` does, which is what the window calls for the key.
extension ScreenFlowRun {
    func playerCheck(file: URL, at moment: TimeInterval, player: RecordingPlayerController, settings: SettingsStore) async throws {
        print("\n== The player, opened at \(String(format: "%.1f", moment)) s ==")
        let path = file.resolvingSymlinksInPath().path
        // The analysis of the file a moment ago may not have let go of it yet.
        let settleBy = ContinuousClock.now.advanced(by: .seconds(3))
        while OpenFiles.count(at: path) > 0, ContinuousClock.now < settleBy { try await Task.sleep(for: .milliseconds(100)) }
        check("no file is held open before the player opens", OpenFiles.count(at: path) == 0)
        check("no window exists before it opens", !player.isOpen)

        let line = "Does the same key cover refunds too?"
        settings.recordingPlayerSize = nil
        player.open(file: file, at: moment, title: RecordingPlayerRules.title(forLine: line))
        let asked = ContinuousClock.now
        let ready = await player.whenReady()
        let took = ContinuousClock.now - asked
        let tookSeconds = Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
        guard let ready else {
            check("the player was ready", false)
            player.close()
            return
        }
        print("player:            ready after \(String(format: "%.2f", tookSeconds)) s, at \(String(format: "%.3f", ready)) s (\(String(format: "%.1f", moment)) s asked for); window \(player.contentSize.map { "\(Int($0.width)) x \(Int($0.height))" } ?? "none") points, called \"\(player.windowTitle ?? "")\"")
        check("the window is open and it is called by the line", player.isOpen && player.windowTitle == line)
        check("it is at the moment it was asked for", abs(ready - moment) < 0.1)
        print("                   \(player.isKey ? "the window has the keyboard" : "the window does not have the keyboard (this run is not the active app)"); holds \(OpenFiles.count(at: path)) descriptor(s) on the file while open")

        try await Task.sleep(for: .milliseconds(900))
        let playing = player.currentSeconds ?? 0
        let length = (try? await MovieAnalysis.facts(of: file).seconds) ?? 0
        if moment + 1.2 < length {
            check("it plays: the time moved on from where it opened", player.isPlaying && playing > ready + 0.4)
        } else {
            note("the moment is too near the end to hear it play for a second: not checked")
        }

        player.perform(.togglePlayback)
        let paused = player.currentSeconds ?? 0
        try await Task.sleep(for: .milliseconds(400))
        check("Space pauses: the time stands still", !player.isPlaying && abs((player.currentSeconds ?? 0) - paused) < 0.05)
        player.perform(.seek(-RecordingPlayerRules.seekStep))
        try await Task.sleep(for: .milliseconds(300))
        let back = player.currentSeconds ?? -1
        check("the left arrow seeks back, and never before the start", abs(back - max(paused - RecordingPlayerRules.seekStep, 0)) < 0.1)
        player.perform(.seek(RecordingPlayerRules.longSeekStep))
        try await Task.sleep(for: .milliseconds(300))
        let forward = player.currentSeconds ?? -1
        check("a long seek forward stops at the end of the video", forward <= length + 0.05 && forward > length - 0.3)

        player.perform(.close)
        check("Escape closes it: no window, no player, no file", !player.isOpen && player.currentSeconds == nil && player.file == nil)
        try await Task.sleep(for: .milliseconds(200))
        let held = OpenFiles.count(at: path)
        print("player:            \(held) descriptor(s) on the file after it was closed")
        check("it holds no file open after it closes", held == 0)
        let remembered = settings.recordingPlayerSize
        print("player:            remembered size \(remembered.map { "\(Int($0.width)) x \(Int($0.height))" } ?? "none")")
        check("it remembered the size of its window", remembered != nil)

        // Opened again, it opens at the size the person gave it.
        let given = CGSize(width: 700, height: 420)
        settings.recordingPlayerSize = given
        player.open(file: file, at: 0, title: "Second line")
        _ = await player.whenReady()
        let again = player.contentSize
        check("it opens at the size it was given last", again.map { abs($0.width - given.width) < 1 && abs($0.height - given.height) < 1 } == true)
        player.close()
        try await Task.sleep(for: .milliseconds(200))
        check("closed again, nothing is held", !player.isOpen && OpenFiles.count(at: path) == 0)

        try await playerSecondLineChecks(file: file, at: moment, player: player)
        try await playerWhileAMeetingRecordsChecks(file: file, at: moment, player: player)
    }

    /// A second line clicked while the first video is still loading cancels the first load, which is not a
    /// file that cannot be played: no "could not be played" may be said for it, nor for a window closed
    /// while its video loads, and the window ends up on the second line.
    private func playerSecondLineChecks(file: URL, at moment: TimeInterval, player: RecordingPlayerController) async throws {
        var failures = 0
        player.onFailure = { failures += 1 }
        // The second click comes at different moments of the first load: before it began, and while it ran.
        for delay in [0, 2, 6, 15, 40] {
            player.open(file: file, at: 0, title: "First line")
            if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
            player.open(file: file, at: moment, title: "Second line")
            let ready = await player.whenReady()
            try await Task.sleep(for: .milliseconds(150))
            print("player:            second line \(delay) ms into the first load: ready at \(ready.map { String(format: "%.3f", $0) } ?? "never") s, window called \"\(player.windowTitle ?? "")\", \(failures) failure(s) said so far")
            check("the window is on the second line, at its moment (\(delay) ms)", ready.map { abs($0 - moment) < 0.1 } == true && player.windowTitle == "Second line")
            player.close()
            try await Task.sleep(for: .milliseconds(100))
        }
        check("no \"could not be played\" was said for a load that was cancelled", failures == 0)

        for delay in [0, 2, 6, 15] {
            player.open(file: file, at: moment, title: "Closed while it loads")
            if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
            player.close()
            try await Task.sleep(for: .milliseconds(300))
            check("a window closed \(delay) ms into its video's load says nothing either, and leaves nothing", failures == 0 && !player.isOpen)
        }
        player.onFailure = nil
    }

    /// While a meeting is being recorded the video opens paused at its moment and says why; Space plays it.
    private func playerWhileAMeetingRecordsChecks(file: URL, at moment: TimeInterval, player: RecordingPlayerController) async throws {
        player.open(file: file, at: moment, title: "While a meeting records", plays: false)
        let ready = await player.whenReady()
        guard let ready else {
            check("the player was ready, opened paused", false)
            player.close()
            return
        }
        try await Task.sleep(for: .milliseconds(900))
        let after = player.currentSeconds ?? -1
        print("player:            opened paused at \(String(format: "%.3f", ready)) s; \(String(format: "%.3f", after)) s 0.9 s later; sentence shown \(player.showsPausedNote)")
        check("it opened paused, at the moment, and stayed there", !player.isPlaying && abs(after - ready) < 0.05)
        check("the window says why", player.showsPausedNote)
        if let folder = options.out, let image = player.renderContent(), let png = image.representation(using: .png, properties: [:]) {
            try? png.write(to: folder.appendingPathComponent("player-paused-for-a-meeting.png"))
        }
        player.perform(.togglePlayback)
        try await Task.sleep(for: .milliseconds(500))
        check("Space plays it, and the sentence goes away", player.isPlaying && !player.showsPausedNote)
        player.close()
        try await Task.sleep(for: .milliseconds(200))
        check("closed, it holds nothing", !player.isOpen && player.currentSeconds == nil)
    }

    /// The same through the interface's own entry, with the meeting assistant really recording: the
    /// view model asks the meeting what it is doing, and a line of a finished transcript opens paused. With
    /// no meeting recording it plays as it opens.
    func playerThroughTheInterface(screen: ScreenRecordingViewModel, folder: MeetingFolder, meetingIsRecording: Bool) async throws {
        let items = ScreenRecordingLibrary.recordings(inFolder: folder.recordingsDirectory)
        guard let item = items.first else {
            check("there is a recording to play", false)
            return
        }
        screen.play(TranscriptVideoMoment(recordingID: item.id, seconds: 1), among: items, line: "A line of a transcript")
        let ready = await screen.player.whenReady()
        try await Task.sleep(for: .milliseconds(600))
        print("player:            opened from a transcript line, meeting \(meetingIsRecording ? "recording" : "not recording"): ready \(ready != nil), playing \(screen.player.isPlaying), sentence \(screen.player.showsPausedNote)")
        if meetingIsRecording {
            check("a line played while a meeting records opens paused and says why", ready != nil && !screen.player.isPlaying && screen.player.showsPausedNote)
        } else {
            check("a line played with no meeting recording plays as it opens", ready != nil && screen.player.isPlaying && !screen.player.showsPausedNote)
        }
        screen.player.close()
        try await Task.sleep(for: .milliseconds(200))
    }
}

extension ScreenFlowRun {
    /// `--player-file`: the player on a file, with nothing recorded and nothing asked of macOS.
    func playerOnly(file: URL) async throws {
        guard FileManager.default.isReadableFile(atPath: file.path) else { throw ScreenFlowError("cannot read \(file.path)") }
        let suite = "taskbar.screenflow.player.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
        let player = RecordingPlayerController(settings: settings)
        try await playerCheck(file: file, at: options.playerAt ?? 2, player: player, settings: settings)
        if !problems.isEmpty { throw ScreenFlowError("\(problems.count) problem(s): " + problems.joined(separator: "; ")) }
        print("\nEverything checked held.")
    }
}

/// How many descriptors this process holds on a file, from the kernel's own list.
enum OpenFiles {
    static func count(at path: String) -> Int {
        let pid = getpid()
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return 0 }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride)
        let filled = descriptors.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, size) }
        guard filled > 0 else { return 0 }
        var found = 0
        for descriptor in descriptors.prefix(Int(filled) / MemoryLayout<proc_fdinfo>.stride)
        where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let read = proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size))
            guard read > 0 else { continue }
            let held = withUnsafePointer(to: &info.pvip.vip_path) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if URL(fileURLWithPath: held).resolvingSymlinksInPath().path == path { found += 1 }
        }
        return found
    }
}
