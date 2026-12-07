import AppKit
import CoreGraphics
import Foundation
import TaskBarCore

/// `--screen-flow`: the whole screen recording feature without a click, the way the interface drives
/// it. It builds the real view model, joins it to the real meetings view model, starts a recording
/// of a chosen target as the picker would have, presses the stop icon, and prints what happened: the
/// phase changes, the menu bar icon appearing and going, the file, the list, and, with `--meeting`,
/// a recording made during a simulated meeting that lands in the meeting's folder and document and
/// stops when the meeting does.
///
/// A recording of the real screen is private: the file is read back by code (tracks, durations,
/// whether every picture decodes) and the folder is deleted at the end.
enum ScreenFlowCommand: Sendable {
    case run(ScreenFlowOptions)
    /// A flag that is ours but was given wrong. Reported instead of falling through to the GUI.
    case usageError(String)

    static let flag = "--screen-flow"

    static func parse(options: [String]) -> ScreenFlowCommand {
        func value(_ flag: String) -> String? {
            guard let index = options.firstIndex(of: flag), options.indices.contains(index + 1),
                  !options[index + 1].hasPrefix("--")
            else { return nil }
            return options[index + 1]
        }
        func seconds(_ flag: String, default fallback: TimeInterval) throws -> TimeInterval {
            guard options.contains(flag) else { return fallback }
            guard let text = value(flag), let number = Double(text), number >= 0, number <= 600 else {
                throw ScreenFlowError("\(flag) takes a number of seconds, such as \(flag) 5.")
            }
            return number
        }
        do {
            var parsed = ScreenFlowOptions()
            let chosen = ["--display", "--window", "--region"].filter(options.contains)
            if chosen.count > 1 { throw ScreenFlowError("Choose one of --display, --window and --region.") }
            if options.contains("--pattern") {
                if !chosen.isEmpty { throw ScreenFlowError("--pattern is the target: leave out --display, --window and --region.") }
                parsed.target = .pattern
            } else if options.contains("--window") {
                guard let text = value("--window"), let id = UInt32(text) else {
                    throw ScreenFlowError("--window takes a window id from --screen-targets.")
                }
                parsed.target = .window(id)
            } else if options.contains("--region") {
                let parts = (value("--region") ?? "").split(separator: ",").compactMap { Double($0) }
                guard parts.count == 4, parts[2] > 0, parts[3] > 0 else {
                    throw ScreenFlowError("--region takes x,y,width,height in points of the main display, such as --region 0,40,640,360.")
                }
                parsed.target = .region(CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3]))
            }
            parsed.seconds = try seconds("--seconds", default: 4)
            parsed.idleSeconds = try seconds("--idle", default: 5)
            parsed.meeting = value("--meeting").map { URL(fileURLWithPath: $0) }
            parsed.them = value("--them").map { URL(fileURLWithPath: $0) }
            parsed.recovers = value("--recover").map { URL(fileURLWithPath: $0) }
            if options.contains("--recover"), parsed.recovers == nil {
                throw ScreenFlowError("--recover takes the *.recording.mov file a killed recording left.")
            }
            parsed.stopsScreenFirst = options.contains("--stop-screen-first")
            if options.contains("--close-at") {
                guard options.contains("--pattern") else { throw ScreenFlowError("--close-at goes with --pattern.") }
                parsed.closesPatternAt = try seconds("--close-at", default: 2)
            }
            parsed.hungRecorder = options.contains("--hung-recorder")
            if parsed.hungRecorder, parsed.meeting == nil || parsed.stopsScreenFirst {
                throw ScreenFlowError("--hung-recorder goes with --meeting <audio-file>, and not with --stop-screen-first.")
            }
            parsed.stopsForSleep = options.contains("--sleep")
            if parsed.stopsForSleep, parsed.meeting != nil || parsed.closesPatternAt != nil {
                throw ScreenFlowError("--sleep is for a recording on its own, and not with --meeting or --close-at.")
            }
            if options.contains("--pause-at") {
                parsed.pausesAt = try seconds("--pause-at", default: 1.5)
                parsed.pauseFor = try seconds("--pause-for", default: 2)
                guard parsed.pauseFor > 0, (parsed.pausesAt ?? 0) + parsed.pauseFor < parsed.seconds else {
                    throw ScreenFlowError("--pause-at plus --pause-for must be less than --seconds, with something left to record after.")
                }
                if parsed.closesPatternAt != nil || options.contains("--sleep") {
                    throw ScreenFlowError("--pause-at is not for --close-at or --sleep.")
                }
            } else if options.contains("--pause-for") {
                throw ScreenFlowError("--pause-for goes with --pause-at.")
            }
            if options.contains("--countdown") {
                guard let text = value("--countdown"), let number = Int(text), number > 0,
                      let length = RecordingCountdown(rawValue: number) else {
                    throw ScreenFlowError("--countdown takes 3 or 5.")
                }
                parsed.countdown = length
                if parsed.meeting != nil {
                    throw ScreenFlowError("--countdown is for a recording on its own: one started with a meeting does not count down.")
                }
                if options.contains("--cancel-countdown-at") {
                    parsed.cancelsCountdownAt = try seconds("--cancel-countdown-at", default: 1.5)
                    guard (parsed.cancelsCountdownAt ?? 0) < Double(length.rawValue) else {
                        throw ScreenFlowError("--cancel-countdown-at must be before the countdown ends.")
                    }
                }
            } else if options.contains("--cancel-countdown-at") {
                throw ScreenFlowError("--cancel-countdown-at goes with --countdown.")
            }
            if options.contains("--player-file") {
                guard let path = value("--player-file") else { throw ScreenFlowError("--player-file takes a video file.") }
                parsed.playerFile = URL(fileURLWithPath: path)
            }
            if options.contains("--player-at") {
                parsed.playerAt = try seconds("--player-at", default: 2)
                if parsed.meeting != nil || parsed.closesPatternAt != nil || parsed.stopsForSleep {
                    throw ScreenFlowError("--player-at is for a recording on its own that is stopped, not with --meeting, --close-at or --sleep.")
                }
            }
            parsed.startsTogether = options.contains("--start-together")
            if parsed.startsTogether, parsed.meeting == nil || parsed.hungRecorder {
                throw ScreenFlowError("--start-together goes with --meeting <audio-file>, and not with --hung-recorder.")
            }
            parsed.stopsWhilePaused = options.contains("--stop-while-paused")
            if parsed.stopsWhilePaused, parsed.pausesAt == nil || parsed.meeting != nil {
                throw ScreenFlowError("--stop-while-paused goes with --pause-at, for a recording on its own.")
            }
            parsed.closesWhilePaused = options.contains("--close-while-paused")
            if parsed.closesWhilePaused {
                guard case .pattern = parsed.target, parsed.pausesAt != nil, parsed.meeting == nil, !parsed.stopsWhilePaused else {
                    throw ScreenFlowError("--close-while-paused goes with --pattern and --pause-at, for a recording on its own, and not with --stop-while-paused.")
                }
            }
            parsed.pausesDuringStart = options.contains("--pause-during-start")
            if parsed.pausesDuringStart {
                guard parsed.meeting == nil, parsed.pausesAt == nil, parsed.closesPatternAt == nil, !parsed.stopsForSleep,
                      parsed.playerAt == nil, !parsed.countdown.isOn else {
                    throw ScreenFlowError("--pause-during-start is for a recording on its own, and not with --pause-at, --close-at, --sleep, --countdown or --player-at.")
                }
            }
            if options.contains("--slow-finish") {
                guard parsed.meeting != nil, !parsed.hungRecorder, !parsed.stopsScreenFirst else {
                    throw ScreenFlowError("--slow-finish goes with --meeting <audio-file>, and not with --hung-recorder or --stop-screen-first.")
                }
                parsed.slowFinish = try seconds("--slow-finish", default: 8)
            }
            parsed.withoutMicrophone = options.contains("--no-mic")
            parsed.withoutAudio = options.contains("--no-audio")
            parsed.keeps = options.contains("--keep")
            parsed.out = value("--out").map { URL(fileURLWithPath: $0, isDirectory: true) }
            if parsed.meeting == nil, parsed.them != nil || parsed.stopsScreenFirst {
                throw ScreenFlowError("--them and --stop-screen-first go with --meeting <audio-file>.")
            }
            return .run(parsed)
        } catch let problem as ScreenFlowError {
            return .usageError(problem.message)
        } catch {
            return .usageError(error.localizedDescription)
        }
    }
}

struct ScreenFlowOptions: Sendable {
    enum Target: Sendable {
        case display
        case window(UInt32)
        case region(CGRect)
        /// A small window of this app that moves and flashes, which is recorded instead of the
        /// person's screen: nothing private is in it, and its pictures can be checked.
        case pattern
    }

    var target = Target.display
    /// How long the recording runs before the stop.
    var seconds: TimeInterval = 4
    /// How long the app is left idle at the end, to see that it does nothing.
    var idleSeconds: TimeInterval = 5
    /// An audio file for a simulated meeting the recording is made during.
    var meeting: URL?
    var them: URL?
    /// Stops the screen recording by itself first, and checks the meeting goes on.
    var stopsScreenFirst = false
    /// Closes the test window this many seconds in, so that the recording ends by itself.
    var closesPatternAt: TimeInterval?
    /// Stops the recording as the app does when the Mac is going to sleep, and checks what is said.
    var stopsForSleep = false
    /// With a meeting: the screen recorder is one whose stop takes far longer than the meeting waits.
    var hungRecorder = false
    /// The partial recording a killed process left: finished at "launch" in two folders.
    var recovers: URL?
    var withoutMicrophone = false
    var withoutAudio = false
    var keeps = false
    var out: URL?
    /// Pauses the recording this many seconds in, for `pauseFor` seconds, and checks what the interface
    /// and the file say of it.
    var pausesAt: TimeInterval?
    var pauseFor: TimeInterval = 2
    /// Stops from the paused state with a left click on the icon, instead of resuming first.
    var stopsWhilePaused = false
    /// A number counts down this long before the recording starts, as it does after the picker when
    /// Settings asks for it.
    var countdown = RecordingCountdown.off
    /// Gives the countdown up this many seconds in, as Esc does.
    var cancelsCountdownAt: TimeInterval?
    /// Opens the player on the recording the run made, at this many seconds, and checks it.
    var playerAt: TimeInterval?
    /// Opens the player on this file instead of recording anything, which needs no permission: for a
    /// recording of the test pattern that an earlier run kept (`--keep`).
    var playerFile: URL?
    /// With a meeting: starts both with one Start, "Also record the screen" on, first with the picker
    /// closed and then with it choosing the run's target.
    var startsTogether = false
    /// Closes the test window while the recording is paused, so that it ends by itself in that state.
    var closesWhilePaused = false
    /// Asks for a pause while the recorder starts, and checks that the recording begins paused.
    var pausesDuringStart = false
    /// With a meeting: the screen recording is a real one whose result arrives this long after its file
    /// is final, so that it concludes after the meeting was saved, as a long recording's does.
    var slowFinish: TimeInterval?
}

struct ScreenFlowError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum ScreenFlowReports {
    @MainActor
    static func run(_ command: ScreenFlowCommand) async throws {
        switch command {
        case .run(let options):
            // Kept until the run is over: its closures hold it weakly.
            let run = ScreenFlowRun(options: options)
            try await run.run()
            withExtendedLifetime(run) {}
        case .usageError(let message): throw DeveloperUsageError(message: message)
        }
    }
}

/// One `--screen-flow` run.
@MainActor
final class ScreenFlowRun {
    let options: ScreenFlowOptions
    private let started = ContinuousClock.now
    var problems: [String] = []
    private var pattern: RecordingPatternWindow?
    /// What the model asked to be said with a banner.
    var banners: [(title: String, body: String)] = []
    /// What had been recorded when the pause was asked for, to check where the file says it was.
    var recordedBeforePause: TimeInterval?
    /// What a countdown run saw when the recorder started: whether its window was still listed, and
    /// whether Escape was still held.
    var countdownWindowNumber: Int?
    var countdownWindowListedAtStart: Bool?
    var escapeHeldAtStart: Bool?
    /// Every phase the model went through, in order.
    var phases: [ScreenRecordingPhase] = []
    /// What the model asked to be said with a banner, less the one thing every recording of the test window
    /// says: TaskBar's own sound is left out of what a window records, so the window's app is silent, and the
    /// notice says so (and so does a microphone that heard nothing). A banner that is anything else is a surprise.
    var surprisingBanners: [(title: String, body: String)] {
        let expected = ["No sound from this app reached the recording.", "No sound from the microphone reached the recording."]
        return banners.filter { banner in
            expected.reduce(banner.body) { $0.replacingOccurrences(of: $1, with: "") }.trimmingCharacters(in: .whitespaces) != ""
        }
    }
    var togetherAskedAt: ContinuousClock.Instant?
    var escapeIsHeld = false
    var countdownStartedAt: ContinuousClock.Instant?
    var startingBeganAt: ContinuousClock.Instant?
    /// What the model asked to be shown in Finder.
    var revealed: [URL] = []
    /// The menu bar's windows before anything was recorded.
    private var baseline: Set<Int> = []
    /// The number the window server gave the stop icon while it was shown.
    private var iconWindow: Int?
    /// Every menu bar window that arrived while recording: the icon, and macOS's own indicator.
    private var arrivedWindows: Set<Int> = []
    /// What the stop icon said about where it is, once its window existed.
    private var reportedOnScreen: Bool?

    init(options: ScreenFlowOptions) {
        self.options = options
    }

    func run() async throws {
        // Line by line, so that what a run printed is not lost if it ends in a crash.
        setvbuf(stdout, nil, _IOLBF, 0)
        if let file = options.playerFile {
            try await playerOnly(file: file)
            return
        }
        try ScreenRecordingReports.requireBundle("--screen-flow")
        guard ScreenRecorders.isSupported else { throw ScreenFlowError("Screen recording needs macOS 15 or later.") }
        print("screen recording:  \(ScreenCapturer.isPermitted ? "allowed" : "not allowed")")
        try ScreenCapturer.requestAccessIfNeeded()

        let root = options.out ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("taskbar-screen-flow-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { if !options.keeps { try? FileManager.default.removeItem(at: root) } }

        let live = AppPaths.live()
        let paths = AppPaths(
            supportDirectory: root.appendingPathComponent("support", isDirectory: true),
            claudeDirectory: live.claudeDirectory,
            meetingsDirectory: root.appendingPathComponent("meetings", isDirectory: true),
            recordingsDirectory: root.appendingPathComponent("recordings", isDirectory: true)
        )
        let suite = "taskbar.screenflow.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
        settings.summarizesOnStop = false
        let appState = AppState()
        let meetings = MeetingsViewModel(settings: settings, paths: paths, appState: appState)
        let screen = ScreenRecordingViewModel(settings: settings, paths: paths, appState: appState)
        screen.connect(to: meetings)

        // What the app environment does with the phase: the stop icon follows it. A click on the icon
        // is the model's toggle, as in the app.
        let icon = ScreenRecordingStatusItem()
        icon.onClick = { [weak screen] in screen?.toggle() }
        icon.onPauseToggle = { [weak screen] in screen?.togglePause() }
        icon.elapsed = { [weak screen] in screen?.elapsed() ?? 0 }
        // The app environment puts a mark on its own icon when this says the icon has no room.
        icon.onPlacement = { [weak self] isOnScreen in
            self?.note("stop icon placement: \(isOnScreen ? "on a screen" : "NOT on a screen")")
            self?.reportedOnScreen = isOnScreen
        }
        screen.onPhaseChange = { [weak self] phase in
            icon.update(for: phase)
            self?.phases.append(phase)
            self?.note("phase -> \(phase)")
            self?.phaseChangedDuringCountdownRun(phase, screen: screen, icon: icon)
        }
        // Finder is not opened over the person's screen by a check: what would be shown is noted.
        screen.revealInFinder = { [weak self] file in
            self?.revealed.append(file)
            self?.note("would show it in Finder: \(file.lastPathComponent)")
        }
        screen.notify = { [weak self] title, body in
            self?.banners.append((title, body))
            self?.note("would post a banner: \(title): \(body)")
        }

        print("recordings folder: \(paths.recordingsDirectory.path)")
        print("model:             available \(screen.isAvailable), phase \(screen.phase), stop icon shown \(icon.isShown)")
        if let partial = options.recovers {
            try await recoveryFlow(partial: partial, screen: screen, paths: paths)
            if !problems.isEmpty { throw ScreenFlowError("\(problems.count) problem(s): " + problems.joined(separator: "; ")) }
            print("\nEverything checked held.")
            return
        }
        if case .pattern = options.target {
            let window = RecordingPatternWindow()
            await window.showAndWait()
            window.startMarking(after: 0.5)
            pattern = window
        }
        defer { pattern?.close() }
        // A locked, sleeping display is listed by ScreenCaptureKit as no display at all, and a window
        // on it is delivered as no pictures: say so, instead of a recording that is empty.
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
            print("display:           ASLEEP")
            if case .display = options.target { throw ScreenFlowError("the display is asleep, so there is nothing to record. Wake it, or use --pattern.") }
            if case .region = options.target { throw ScreenFlowError("the display is asleep, so there is nothing to record. Wake it, or use --pattern.") }
        }
        let choice = try makeChoice()
        print("target:          \(choice.target) as \"\(choice.name)\", microphone \(choice.capturesMicrophone ? "on" : "off"), Mac audio \(choice.capturesSystemAudio ? "on" : "off")")
        let before = MenuBarWindows.census()
        baseline = Set(before.windows.map(\.number))
        print("menu bar windows:  \(before.summary) before")

        if let audio = options.meeting {
            try await meetingFlow(audio: audio, choice: choice, meetings: meetings, screen: screen, icon: icon, paths: paths)
        } else {
            try await ownFlow(choice: choice, screen: screen, icon: icon, paths: paths)
        }

        if !options.hungRecorder, options.cancelsCountdownAt == nil { try await listing(screen: screen, paths: paths) }
        // The test window animates and plays a click: it is gone before the app is left idle.
        pattern?.stopMarking()
        pattern?.close()
        pattern = nil
        await idleCheck(icon: icon, screen: screen)
        if !problems.isEmpty { throw ScreenFlowError("\(problems.count) problem(s): " + problems.joined(separator: "; ")) }
        print("\nEverything checked held.")
    }

    // MARK: A recording on its own

    private func ownFlow(
        choice: CaptureChoice, screen: ScreenRecordingViewModel, icon: ScreenRecordingStatusItem, paths: AppPaths
    ) async throws {
        try await cancelledStarts(choice: choice, screen: screen, icon: icon, paths: paths)
        if options.pausesDuringStart {
            try await pauseDuringStartFlow(choice: choice, screen: screen, icon: icon, paths: paths)
            return
        }
        print("\n== A recording on its own ==")
        if options.countdown.isOn {
            guard try await countdownBeforeStart(choice: choice, screen: screen, icon: icon, paths: paths) else { return }
        } else {
            screen.record(choice)
        }
        try await wait("the recording to start", until: { screen.phase == .recording || screen.phase == .idle })
        guard screen.phase == .recording else {
            throw ScreenFlowError("the recording did not start: \(screen.problem?.message ?? "no reason given")")
        }
        check("it belongs to no meeting", !screen.belongsToMeeting)
        // The icon's window is placed and sized a moment after it is made.
        try await Task.sleep(for: .milliseconds(500))
        await checkIcon(icon, during: true)

        // Another start while one runs changes nothing.
        screen.record(choice)
        screen.showPicker()
        check("a second start while one runs is ignored", screen.phase == .recording)

        if options.pausesAt != nil {
            try await pausedStretch(screen: screen, icon: icon)
        } else {
            try await Task.sleep(for: .seconds(options.closesPatternAt ?? options.seconds))
        }
        note("elapsed text: \(screen.timerText())")
        check("the icon reported, a moment after it was made, that it is on a screen", reportedOnScreen == true)

        let closesWindow = options.closesPatternAt != nil || options.closesWhilePaused
        if options.stopsForSleep {
            // What the app does when the Mac is going to sleep: stop and save, as a stop the person did not make.
            note("the Mac is going to sleep")
            screen.stopForSleep()
            try await wait("the file to be finished", timeout: .seconds(60), until: { screen.phase == .idle })
        } else if closesWindow {
            // The recording ends by itself: nobody presses anything.
            note("closing the recorded window")
            pattern?.close()
            if options.closesWhilePaused { check("it is still paused as the window closes", screen.phase == .paused) }
            try await wait("the recording to end by itself", timeout: .seconds(30), until: { screen.phase == .idle })
        } else {
            note("clicking the stop icon")
            icon.performClick()
            var progress: [Double] = []
            try await wait("the file to be finished", timeout: .seconds(60), until: {
                if let fraction = screen.finishingProgress { progress.append(fraction) }
                return screen.phase == .idle
            })
            print("finishing:         \(progress.isEmpty ? "no progress was reported: the file was made in a moment" : "progress seen from \(Int((progress.first ?? 0) * 100))% to \(Int((progress.last ?? 0) * 100))% in \(progress.count) reads")")
        }
        await checkIcon(icon, during: false)

        guard let outcome = screen.lastOutcome else { throw ScreenFlowError("no result was kept") }
        let file = try describe(outcome)
        check("the file is in the recordings folder", file?.deletingLastPathComponent().resolvingSymlinksInPath().path
            == paths.recordingsDirectory.resolvingSymlinksInPath().path)
        check("it is an MP4", file?.pathExtension == "mp4")
        check("no partial file is left behind", !hasLeftovers(in: paths.recordingsDirectory))
        if options.stopsForSleep {
            check("it is reported as ended by itself, with the sentence about sleep",
                outcome.endedByItself && outcome.notices.first == ScreenRecordingLabels.stoppedForSleep)
            check("the person was told once, with a banner", banners.count == 1 && banners.first?.title == "Screen recording ended")
            check("Finder was not asked to show it: that is for a stop the person made", revealed.isEmpty)
            check("the file is saved", file != nil)
            if let file {
                screen.showList()
                try await wait("the list to be read", until: { !screen.isLoadingItems })
                check("its row keeps the sentence until the list is next opened", screen.rowNotes[file.standardizedFileURL.path] == ScreenRecordingLabels.stoppedForSleep)
                screen.hideList()
            }
        } else if closesWindow {
            check("it ended by itself, and says why", outcome.endedByItself && outcome.notices.first == ScreenRecordingEndReason.windowClosed.sentence)
            check("the person was told once, with a banner", banners.count == 1 && banners.first?.title == "Screen recording ended")
            check("Finder was not asked to show it: that is for a stop the person made", revealed.isEmpty)
            if options.closesWhilePaused { checkClosedWhilePaused(outcome, file: file) }
        } else {
            if options.pausesAt != nil {
                var fileSeconds: TimeInterval?
                if let file { fileSeconds = try? await MovieAnalysis.facts(of: file).seconds }
                checkPausedResult(outcome, fileSeconds: fileSeconds)
            }
            if options.countdown.isOn {
                var fileSeconds: TimeInterval?
                if let file { fileSeconds = try? await MovieAnalysis.facts(of: file).seconds }
                checkCountdownResult(outcome, fileSeconds: fileSeconds)
            }
            check("it ended as the person's stop", !outcome.endedByItself)
            check("no banner for a stop that went as asked", surprisingBanners.isEmpty)
            check("Finder was asked to show the file, once", revealed.count == 1 && revealed.first == file)
        }
        if let file { try await inspect(file) }
        if let at = options.playerAt, let file {
            try await playerCheck(file: file, at: at, player: screen.player, settings: screen.settings)
        }
    }

    /// The shortcut, the menu and the card all give a start up the same way: `toggle()` while it starts.
    /// Once with nothing under way yet, and once with the recorder asking macOS what it can share. Nothing
    /// is kept, nothing is said, and nothing is left on the disk.
    private func cancelledStarts(
        choice: CaptureChoice, screen: ScreenRecordingViewModel, icon: ScreenRecordingStatusItem, paths: AppPaths
    ) async throws {
        print("\n== A start given up ==")
        for delay in [Duration.zero, .milliseconds(60)] {
            screen.record(choice)
            check("the recorder is starting", screen.phase == .starting)
            if delay > .zero { try await Task.sleep(for: delay) }
            let stillStarting = screen.phase == .starting
            screen.toggle()
            screen.toggle()
            try await wait("the start to be given up", timeout: .seconds(30), until: { screen.phase == .idle })
            // A start that finished in the moment before the press is a recording, stopped: say so and clear it.
            guard stillStarting else {
                note("it had started by the time of the press, so this was an ordinary stop (\(delay))")
                try? FileManager.default.removeItem(at: paths.recordingsDirectory)
                screen.dismissOutcome()
                banners = []
                revealed = []
                continue
            }
            let left = (try? FileManager.default.contentsOfDirectory(atPath: paths.recordingsDirectory.path)) ?? []
            note("given up after \(delay): result \(screen.lastOutcome == nil ? "none" : "kept"), problem \(screen.problem == nil ? "none" : "shown"), files left \(left.count)")
            check("a start given up leaves no result, no problem, no banner and no Finder window",
                screen.lastOutcome == nil && screen.problem == nil && banners.isEmpty && revealed.isEmpty)
            check("it leaves no file, partial or final", left.isEmpty)
            check("no stop icon appeared", !icon.isShown)
            check("a new recording can start at once: the phase is idle and free", screen.phase == .idle)
        }
    }

    // MARK: A recording during a meeting

    private func meetingFlow(
        audio: URL, choice: CaptureChoice, meetings: MeetingsViewModel, screen: ScreenRecordingViewModel,
        icon: ScreenRecordingStatusItem, paths: AppPaths
    ) async throws {
        guard #available(macOS 26.0, *) else { throw ScreenFlowError("Meetings need macOS 26 or later.") }
        guard FileManager.default.isReadableFile(atPath: audio.path) else { throw ScreenFlowError("cannot read \(audio.path)") }
        print("\n== A recording during a simulated meeting ==")
        // The assistant is a stand-in that exits at once: nothing is sent to Claude and no tokens are spent.
        setenv(ClaudeCLILocator.overrideVariable, "/usr/bin/true", 1)
        note("assistant: \(ClaudeCLILocator.locate()?.path ?? "none")")

        let them = options.them
        meetings.capture = MeetingCapture(
            requestMicrophone: { true },
            makeSources: { (FileAudioSource(url: audio, realtime: true), them.map { FileAudioSource(url: $0, realtime: true) }) }
        )
        meetings.draft.title = "Screen flow meeting"
        if options.startsTogether {
            try await declinedStartTogether(meetings: meetings, screen: screen, icon: icon, paths: paths)
            meetings.draft.title = "Screen flow meeting"
            startTogether(choice: choice, meetings: meetings, screen: screen)
            // The meeting is idle until the picker has answered.
            try await wait("the picker to be answered", timeout: .seconds(10), until: { !meetings.isChoosingScreen })
        } else {
            meetings.startRecording()
        }
        try await wait("the meeting to start", timeout: .seconds(90), until: { meetings.phase == .recording || meetings.phase == .idle })
        guard meetings.phase == .recording, let session = meetings.session else {
            throw ScreenFlowError("the meeting did not start: \(meetings.startProblem?.message ?? "no reason given")")
        }
        let folder = session.folder
        note("meeting folder: \(folder.name)")

        if options.hungRecorder {
            screen.makeRecorder = { _, _, destination in HungRecorder(destination: destination, stopTakes: .seconds(14)) }
        }
        if let extra = options.slowFinish {
            // This flow already needs macOS 26, which has the recorder.
            screen.makeRecorder = { target, options, destination in
                SlowFinishingRecorder(ScreenRecorder(target: target, options: options, destination: destination), extra: .seconds(extra))
            }
        }
        if !options.startsTogether { screen.record(choice) }
        try await wait("the recording to start", until: { screen.phase == .recording || screen.phase == .idle })
        guard screen.phase == .recording else {
            throw ScreenFlowError("the recording did not start: \(screen.problem?.message ?? "no reason given")")
        }
        if options.startsTogether { checkTogetherStarted(meetings: meetings, screen: screen) }
        check("it belongs to the meeting", screen.belongsToMeeting)
        // The icon's window is placed and sized a moment after it is made.
        try await Task.sleep(for: .milliseconds(500))
        await checkIcon(icon, during: true)
        if options.pausesAt != nil {
            try await pausedStretch(screen: screen, icon: icon, meetings: meetings)
        } else {
            try await Task.sleep(for: .seconds(options.seconds))
        }
        check("the icon reported, a moment after it was made, that it is on a screen", reportedOnScreen == true)

        if options.hungRecorder {
            try await hungRecorderFlow(meetings: meetings, screen: screen, folder: folder, paths: paths)
            return
        }
        if options.slowFinish != nil {
            try await slowFinishFlow(meetings: meetings, screen: screen, folder: folder, paths: paths)
            return
        }
        if options.stopsScreenFirst {
            note("clicking the stop icon while the meeting goes on")
            icon.performClick()
            try await wait("the file to be finished", timeout: .seconds(60), until: { screen.phase == .idle })
            check("stopping the screen recording did not stop the meeting", meetings.phase == .recording)
            try await playerThroughTheInterface(screen: screen, folder: folder, meetingIsRecording: true)
            await checkIcon(icon, during: false)
            note("stopping the meeting")
            meetings.stopRecording()
        } else {
            note("stopping the meeting only")
            meetings.stopRecording()
        }
        let stoppedAt = ContinuousClock.now
        try await wait("the meeting to be saved", timeout: .seconds(90), until: { meetings.phase == .done && !meetings.isFinalizing })
        let waited = ContinuousClock.now - stoppedAt
        let waitedSeconds = Double(waited.components.seconds) + Double(waited.components.attoseconds) / 1e18
        print("stop to saved:     \(String(format: "%.2f", waitedSeconds)) s (the bound on waiting for the screen recording is \(ScreenRecordingLimits.meetingStopWait))")
        // The recording stopped with the meeting, before it was saved.
        check("the screen recording stopped with the meeting", screen.phase == .idle)
        await checkIcon(icon, during: false)
        check("the meeting was kept, not discarded as nothing said", FileManager.default.fileExists(atPath: folder.meetingFile.path))

        let store = MeetingStore(root: paths.meetingsDirectory)
        guard let meeting = store.load(folder) else { throw ScreenFlowError("the meeting could not be read back") }
        print("meeting.json:      state \(meeting.state.rawValue), \(meeting.transcript.words) words, \(Int(meeting.transcript.durationSeconds)) s of transcript, \(meeting.screenRecordings.count) screen recording(s)")
        check("meeting.json records the recording", meeting.screenRecordings.count == 1)
        if let entry = meeting.screenRecordings.first {
            print("entry:             \(entry.file), \(entry.subject), \(String(format: "%.2f", entry.durationSeconds)) s, \(entry.bytes) bytes, microphone \(entry.microphone.rawValue), Mac audio \(entry.systemAudio.rawValue), note \(entry.endNote ?? "none")")
            let url = folder.resolve(relativePath: entry.file)
            if options.pausesAt != nil {
                checkPausedMeetingEntry(entry, folder: folder)
                // What the transcript's lines are mapped with is what the meeting's screen reads back from the folder.
                let listed = MeetingDetail.load(folder: folder, meeting: meeting).screenRecordings.first
                check("the meeting's screen has the recording at the same place on the transcript, pauses included",
                      entry.timeline != nil && listed?.timeline == entry.timeline)
            }
            if options.startsTogether {
                print("offset:            the video begins \(entry.offsetSeconds.map { String(format: "%.2f", $0) } ?? "at an unknown time") s into the meeting")
                check("the video begins with the meeting, a few seconds in at most", entry.offsetSeconds.map { $0 < 6 } == true)
            }
            check("the file is in the meeting's recordings folder", FileManager.default.fileExists(atPath: url.path))
            check("the file is final and nothing partial is left", !hasLeftovers(in: folder.recordingsDirectory))
            try await inspect(url)
        }
        if let outcome = screen.lastOutcome { _ = try describe(outcome) }
        check("Finder was not asked to show it: nothing pops up over a call", revealed.isEmpty)
        if options.stopsScreenFirst { try await playerThroughTheInterface(screen: screen, folder: folder, meetingIsRecording: false) }
    }

    /// The meeting's Stop while the screen recording it holds takes far longer than the meeting is willing
    /// to wait. The meeting must be saved after the bound and not after the recording, must not be thrown
    /// away as "nothing said" while its folder holds the recording's file, and the recording must be
    /// left to finish.
    private func hungRecorderFlow(
        meetings: MeetingsViewModel, screen: ScreenRecordingViewModel, folder: MeetingFolder, paths: AppPaths
    ) async throws {
        print("\n== The meeting stops while the screen recording is slow to stop ==")
        note("stopping the meeting only; the recorder's stop takes 14 s, the meeting waits \(ScreenRecordingLimits.meetingStopWait)")
        let stoppedAt = ContinuousClock.now
        meetings.stopRecording()
        try await wait("the meeting to be saved", timeout: .seconds(60), until: { meetings.phase == .done && !meetings.isFinalizing })
        let waited = ContinuousClock.now - stoppedAt
        let seconds = Double(waited.components.seconds) + Double(waited.components.attoseconds) / 1e18
        print("stop to saved:     \(String(format: "%.2f", seconds)) s")
        check("the meeting was saved after the bound, not after the recording (about 5 s, not 14)", seconds > 4.5 && seconds < 9)
        check("the screen recording is still being finished", screen.phase == .finishing)
        check("the meeting is kept, though little was said, because its folder holds a recording",
            FileManager.default.fileExists(atPath: folder.meetingFile.path) && MeetingRecordingsHeld.filesCount(in: folder) == 1)

        try await wait("the slow stop to end", timeout: .seconds(30), until: { screen.phase == .idle })
        check("the recording was left to finish, and did", screen.phase == .idle)
        check("the folder still holds the recording's file", MeetingRecordingsHeld.filesCount(in: folder) == 1)
        let store = MeetingStore(root: paths.meetingsDirectory)
        check("the meeting is still there to be listed", store.load(folder) != nil)
    }

    // MARK: What a crash leaves

    /// What the app does at launch: a partial recording in the recordings folder and another in the
    /// folder of a meeting are finished in the background, and the person is told once. The partial
    /// is one a recording left when its process was killed (`--screen-record --kill-after`).
    private func recoveryFlow(partial: URL, screen: ScreenRecordingViewModel, paths: AppPaths) async throws {
        guard FileManager.default.isReadableFile(atPath: partial.path), ScreenRecordingFileNames.isPartial(partial.lastPathComponent) else {
            throw ScreenFlowError("--recover takes the *.recording.mov file a killed recording left.")
        }
        print("\n== What a crash leaves, finished at launch ==")
        let store = MeetingStore(root: paths.meetingsDirectory)
        let folder = try store.createMeeting(Meeting(title: "Interrupted by a crash", state: .interrupted))
        try store.prepareRecordingsDirectory(of: folder)
        try FileManager.default.createDirectory(at: paths.recordingsDirectory, withIntermediateDirectories: true)
        let own = paths.recordingsDirectory.appendingPathComponent(partial.lastPathComponent)
        let inMeeting = folder.recordingsDirectory.appendingPathComponent(partial.lastPathComponent)
        try FileManager.default.copyItem(at: partial, to: own)
        try FileManager.default.copyItem(at: partial, to: inMeeting)
        let found = ScreenRecordingLibrary.foldersNeedingRecovery(recordingsFolder: paths.recordingsDirectory, meetingsRoot: paths.meetingsDirectory)
        print("found:             \(found.count) folder(s) with an unfinished recording")
        check("both folders are found", found.count == 2)

        screen.recoverAtLaunch()
        try await wait("the partial files to be finished", timeout: .seconds(60), until: {
            !self.hasLeftovers(in: paths.recordingsDirectory) && !self.hasLeftovers(in: folder.recordingsDirectory)
        })
        try await Task.sleep(for: .milliseconds(300))
        check("each partial became an MP4", ScreenRecordingLibrary.recordings(inFolder: paths.recordingsDirectory).count == 1
            && ScreenRecordingLibrary.recordings(inFolder: folder.recordingsDirectory).count == 1)
        check("the person was told once", banners.count == 1 && banners.first?.body.contains("2 recordings") == true)
        if let banner = banners.first { print("banner:            \(banner.title): \(banner.body)") }

        screen.showList()
        try await wait("the list to be read", until: { !screen.isLoadingItems })
        for item in screen.items { await screen.loadDuration(of: item) }
        for item in screen.items {
            print("row:               \(item.name)  \(item.detailLine(duration: screen.duration(of: item)))\(item.owner.map { "  in meeting \"\($0.title)\"" } ?? "")")
        }
        check("the list has both, and says which belongs to the meeting", screen.items.count == 2 && screen.items.filter { $0.owner != nil }.count == 1)
        if let file = ScreenRecordingLibrary.recordings(inFolder: paths.recordingsDirectory).first?.file { try await inspect(file) }
    }

    // MARK: Pieces

    private func makeChoice() throws -> CaptureChoice {
        let displays = CaptureCatalog.displays()
        let main = displays.first { $0.frame.origin == .zero } ?? displays.first
        guard let main else { throw ScreenFlowError("there is no display to record") }
        let target: CaptureTarget
        let name: String
        switch options.target {
        case .display:
            target = .display(id: main.id)
            name = main.name
        case .window(let id):
            target = .window(id: id)
            name = "Window"
        case .region(let rect):
            target = .region(displayID: main.id, rect: rect)
            name = "Region"
        case .pattern:
            guard let pattern else { throw ScreenFlowError("the test window was not shown") }
            target = .window(id: pattern.windowID)
            name = "TaskBar"
        }
        return CaptureChoice(
            target: target, name: name, capturesSystemAudio: !options.withoutAudio, capturesMicrophone: !options.withoutMicrophone
        )
    }

    /// What the result says, and the file it names.
    func describe(_ outcome: ScreenRecordingOutcome) throws -> URL? {
        print("result:            \(outcome.file == nil ? "no file" : "saved"), \(String(format: "%.2f", outcome.duration)) s, \(outcome.bytes) bytes, microphone \(outcome.microphone), Mac audio \(outcome.systemAudio), ended by itself \(outcome.endedByItself)")
        for line in outcome.notices { print("notice:            \(line)") }
        guard let file = outcome.file else {
            problems.append("nothing was saved")
            return nil
        }
        check("the recording has a length", outcome.duration > 0)
        return file
    }

    func inspect(_ file: URL) async throws {
        print("file:              \(file.lastPathComponent) (the pictures are decoded by code and never shown)")
        let facts = try await MovieAnalysis.facts(of: file)
        check("the file plays", facts.isPlayable)
        check("it is a regular MP4 with its index first and is not truncated", facts.layout.hasMovieHeaderFirst && !facts.layout.isTruncated && !facts.layout.isFragmented)
        print("                   \(facts.bytes) bytes, \(String(format: "%.2f", facts.seconds)) s, tracks: \(facts.tracks.map { "\($0.kind) \($0.codec) \(String(format: "%.2f", $0.seconds)) s" }.joined(separator: ", "))")
        let scan = await MovieAnalysis.scanVideo(of: file, patch: nil)
        print("                   decoded \(scan.framesDecoded) of \(scan.framesInTrack) pictures\(scan.error.map { ", ERROR \($0)" } ?? "")")
        check("every picture decodes", scan.error == nil && scan.framesDecoded > 0 && scan.framesDecoded == scan.framesInTrack)
    }

    /// The icon is in the menu bar while recording, and nowhere after.
    ///
    /// The window server lists the menu bar's items, but not under the number our own process gives
    /// the icon's window, so ours is found among the windows that arrived by where it is and how wide
    /// it is. macOS shows an indicator of its own while the screen is captured, which is another
    /// window that arrives and stays a moment longer: the counts alone cannot tell the two apart.
    private func checkIcon(_ icon: ScreenRecordingStatusItem, during: Bool) async {
        var census = MenuBarWindows.census()
        if during {
            // Windows on screen only: the window server keeps listing a status item's window for a
            // while after it was removed, but no longer shows it.
            let arrived = census.windows.filter { window in !baseline.contains(window.number) && window.isOnScreen }
            // A status item is a small window in the menu bar, at the top of the screen. The one that sits
            // where the icon's own window says it is, when it says: macOS's capture indicator is another
            // small window that arrives with it.
            let placed = icon.windowBounds.flatMap { bounds in
                arrived.first { abs($0.bounds.minX - bounds.minX) < 2 && abs($0.bounds.width - bounds.width) < 2 }
            }
            let ours = placed ?? arrived.first { $0.bounds.minY < 40 && $0.bounds.width < 60 }
            print("menu bar windows:  \(census.summary) during; \(arrived.count) arrived on screen since before")
            for window in arrived {
                print("                   arrived: window \(window.number) owned by \(window.owner) at x \(Int(window.bounds.minX)) y \(Int(window.bounds.minY)), \(Int(window.bounds.width)) x \(Int(window.bounds.height))\(window.number == ours?.number ? "   <- taken as the stop icon" : "")")
            }
            print("                   the icon: shown \(icon.isShown), window visible \(icon.isWindowVisible), on a screen \(icon.isOnScreen), symbol \(icon.symbolName ?? "none"), template \(icon.isTemplateImage)")
            check("the stop icon is a window in the menu bar", icon.isShown && icon.isWindowVisible && ours != nil)
            check("it is a template symbol, never red", icon.isTemplateImage)
            iconWindow = ours?.number
            arrivedWindows = Set(arrived.map(\.number))
        } else {
            // The window server lets go of a removed status item's window a moment after the item is
            // gone, so it is given a few seconds to.
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while let number = iconWindow, census.windows.contains(where: { $0.number == number && $0.isOnScreen }), ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
                census = MenuBarWindows.census()
            }
            let showing = Set(census.windows.filter(\.isOnScreen).map(\.number))
            let gone = arrivedWindows.subtracting(showing)
            print("menu bar windows:  \(census.summary) after; our icon \(icon.isShown ? "exists" : "is gone"); of the \(arrivedWindows.count) window(s) that arrived with it, \(gone.count) no longer on screen\(iconWindow.map { ", its own \($0) \(gone.contains($0) ? "among them" : "NOT among them")" } ?? "")")
            let stillThere = iconWindow.map { showing.contains($0) } ?? false
            check("the stop icon is gone", !icon.isShown && !stillThere)
        }
    }

    func hasLeftovers(in folder: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.contains { ScreenRecordingFileNames.isPartial($0) || ScreenRecordingFileNames.isScratch($0) }
    }

    private func listing(screen: ScreenRecordingViewModel, paths: AppPaths) async throws {
        print("\n== The list ==")
        screen.showList()
        try await wait("the list to be read", until: { !screen.isLoadingItems })
        // The rows that are on screen read the length of their file.
        for item in screen.items { await screen.loadDuration(of: item) }
        for item in screen.items {
            print("row:               \(item.name)  \(item.detailLine(duration: screen.duration(of: item)))\(item.owner.map { "  in meeting \"\($0.title)\"" } ?? "")")
        }
        check("the list has the recording", screen.items.count == 1)
        if options.closesPatternAt != nil, let item = screen.items.first {
            check("its row keeps why it ended until the list is next opened", screen.rowNotes[item.id] == ScreenRecordingEndReason.windowClosed.sentence)
            screen.hideList()
            screen.showList()
            check("and the next time the list is opened the note is gone", screen.rowNotes[item.id] == nil)
        }
        check(options.meeting == nil ? "it belongs to no meeting" : "it says which meeting it belongs to", (screen.items.first?.owner != nil) == (options.meeting != nil))
        screen.hideList()
    }

    // MARK: Idle

    /// With nothing recording the app does nothing: no timer, no polling. Measured as the CPU time and
    /// the wake-ups this process spends while it sits idle.
    private func idleCheck(icon: ScreenRecordingStatusItem, screen: ScreenRecordingViewModel) async {
        guard options.idleSeconds > 0 else { return }
        print("\n== Idle for \(Int(options.idleSeconds)) s, nothing recording ==")
        check("nothing is recording and no icon is shown", screen.phase == .idle && !icon.isShown)
        try? await Task.sleep(for: .seconds(1))
        let before = ProcessActivity.read()
        try? await Task.sleep(for: .seconds(options.idleSeconds))
        let after = ProcessActivity.read()
        let cpu = after.cpuSeconds - before.cpuSeconds
        let wakeups = after.interruptWakeups - before.interruptWakeups
        let timerWakeups = after.timerWakeups - before.timerWakeups
        print("cpu:               \(String(format: "%.1f", cpu * 1000)) ms in \(Int(options.idleSeconds)) s (\(String(format: "%.2f", cpu / options.idleSeconds * 100))% of one core)")
        print("wake-ups:          \(wakeups) interrupt wake-ups, \(timerWakeups) of them from timers, in \(Int(options.idleSeconds)) s")
        check("idle costs next to nothing", cpu / options.idleSeconds < 0.005)
    }

    // MARK: Helpers

    func check(_ what: String, _ holds: Bool) {
        print("check:             \(holds ? "ok  " : "FAIL") \(what)")
        if !holds { problems.append(what) }
    }

    func note(_ text: String) {
        let elapsed = ContinuousClock.now - started
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        print(String(format: "[%6.2f s] ", seconds) + text)
        fflush(stdout)
    }

    func wait(_ what: String, timeout: Duration = .seconds(20), until condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw ScreenFlowError("timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(40))
        }
    }
}

/// The menu bar's items as the window server lists them: on this macOS every one is a window on
/// layer 25, owned by Control Center. Counting them before, during and after a recording shows the
/// stop icon arrive and go.
enum MenuBarWindows {
    static let layer = 25

    struct Window {
        var number: Int
        var owner: String
        var layer: Int
        var bounds: CGRect
        var isOnScreen: Bool

    }

    struct Census {
        var windows: [Window]
        var summary: String {
            let controlCenter = windows.filter { $0.owner == "Control Center" }.count
            return "\(windows.count) on layer \(MenuBarWindows.layer) (\(controlCenter) owned by Control Center)"
        }
    }

    static func census() -> Census {
        let list = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]) ?? []
        let windows = list.compactMap { entry -> Window? in
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == Self.layer,
                  let number = entry[kCGWindowNumber as String] as? Int
            else { return nil }
            let bounds = (entry[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero
            return Window(
                number: number,
                owner: entry[kCGWindowOwnerName as String] as? String ?? "",
                layer: layer,
                bounds: bounds,
                isOnScreen: entry[kCGWindowIsOnscreen as String] as? Bool ?? false
            )
        }
        return Census(windows: windows)
    }
}

/// What this process has used, to see that it does nothing while idle.
enum ProcessActivity {
    struct Reading {
        var cpuSeconds: Double
        var interruptWakeups: UInt64
        var timerWakeups: UInt64
    }

    static func read() -> Reading {
        var info = task_power_info()
        var count = mach_msg_type_number_t(MemoryLayout<task_power_info>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return Reading(cpuSeconds: OwnProcessUsage.cpuSeconds(), interruptWakeups: 0, timerWakeups: 0) }
        return Reading(
            cpuSeconds: OwnProcessUsage.cpuSeconds(),
            interruptWakeups: info.task_interrupt_wakeups,
            timerWakeups: info.task_timer_wakeups_bin_1 + info.task_timer_wakeups_bin_2
        )
    }
}

/// A screen recorder whose start is instant and whose stop takes `stopTakes`, with a file in the
/// destination's folder from the start, as the real one has: what a meeting's Stop must not wait for
/// without limit. A developer command's stand-in; nothing is recorded.
private final class HungRecorder: ScreenRecording, @unchecked Sendable {
    private let partial: URL
    private let stopTakes: Duration
    var onEnded: (@MainActor @Sendable (ScreenRecordingResult) -> Void)?
    var onEnding: (@MainActor @Sendable () -> Void)?
    private(set) var startedAt: Date?
    var finishingProgress: Double? { nil }
    var isPaused: Bool { false }
    var recordedSeconds: TimeInterval { startedAt.map { Date().timeIntervalSince($0) } ?? 0 }
    func pause() async {}
    func resume() async {}

    init(destination: URL, stopTakes: Duration) {
        partial = destination.deletingLastPathComponent()
            .appendingPathComponent(ScreenRecordingFileNames.partialName(forFinal: destination.lastPathComponent))
        self.stopTakes = stopTakes
    }

    func start() async throws(ScreenRecordingFailure) {
        try? Data(count: 16).write(to: partial)
        startedAt = Date()
    }

    func stop() async -> ScreenRecordingResult {
        try? await Task.sleep(for: stopTakes)
        return ScreenRecordingResult(
            file: nil, duration: 0, bytes: 0, size: RecordingPixelSize(width: 2, height: 2),
            systemAudio: .notRequested, microphone: .notRequested, reason: .stoppedByPerson, isLeftForRecovery: true
        )
    }
}
