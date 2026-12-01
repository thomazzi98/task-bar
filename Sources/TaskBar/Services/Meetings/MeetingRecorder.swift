import Foundation
import TaskBarCore

/// What the live view draws, rebuilt a few times a second while a meeting records.
struct MeetingSnapshot: Sendable, Equatable {
    var elapsed: TimeInterval
    /// Echo-filtered and assembled; turns whose echo decision is not settled are included, flagged.
    var turns: [SpeakerTurn]
    var volatile: [MeetingSpeaker: String]
    /// Smoothed display level of each source, 0...1.
    var levels: [MeetingSpeaker: Float]
    var sourceStatus: [MeetingSpeaker: String]
    /// Only what is wrong, unlike `sourceStatus`, which also carries device names and progress.
    var sourceProblems: SourceProblems
    var isPaused: Bool
    var isMicrophoneMuted: Bool
    /// Any audio above the silence threshold has come from the system source so far. A meeting
    /// where this stays false is almost always a missing permission or a muted output.
    var heardThem: Bool
    /// Seconds of audio the Mac's output source has delivered so far, silent or not. A quiet Mac
    /// delivers none, because macOS calls a process tap back only while something plays, so this is
    /// what tells "nothing is playing" from "a capture that was blocked and delivers silence".
    var macAudioSeconds: TimeInterval
    /// How sure the recogniser has been of what it wrote since the language was last set.
    var recognition: RecognitionConfidence
}

/// Everything a meeting recorder needs to know about the meeting it records.
struct MeetingRecorderSetup: Sendable {
    var folder: MeetingFolder
    var id: UUID
    /// Only used as the heading of `transcript.md`.
    var title: String
    var startedAt: Date
    var languages: [MeetingSpeaker: MeetingLanguage]
    var names: SpeakerNames
    var timeZone: TimeZone
    var transcription: TranscriptionSpeed
    /// A second recogniser that rewrites each finished segment a moment later. Nil leaves the
    /// transcript to the live recogniser, and copies no audio.
    var refiner: (any SpeechRefining)?
    /// The preset's glossary, which goes to the second recogniser as the terms to spell right.
    var glossary: String

    init(
        folder: MeetingFolder,
        id: UUID = UUID(),
        title: String = "",
        startedAt: Date = Date(),
        languages: [MeetingSpeaker: MeetingLanguage],
        names: SpeakerNames = SpeakerNames(),
        timeZone: TimeZone = .current,
        transcription: TranscriptionSpeed = .faster,
        refiner: (any SpeechRefining)? = nil,
        glossary: String = ""
    ) {
        self.folder = folder
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.languages = languages
        self.names = names
        self.timeZone = timeZone
        self.transcription = transcription
        self.refiner = refiner
        self.glossary = glossary
    }
}

/// The one object the UI talks to for capture. Ungated so the view model can hold it; the real
/// implementation needs macOS 26 and is reached through `MeetingRecorderFactory`.
protocol MeetingRecording: Sendable {
    func start() async throws
    /// A stream of snapshots, newest only, at most about four a second. The first arrives at once.
    func snapshots() async -> AsyncStream<MeetingSnapshot>
    /// Everything the agent needs to compute what changed since it last looked.
    func transcriptState() async -> (filtered: [FilteredSegment], partials: [MeetingSpeaker: String])
    /// Seconds since the recording started, on the clock the transcript's times use. A pause
    /// does not stop it.
    func elapsed() async -> TimeInterval
    /// The same time without waiting for the recorder, for stamping what the session records
    /// (answer cards, screenshots). Zero before the recording starts.
    nonisolated func elapsedNow() -> TimeInterval
    /// A number that changes whenever something new is transcribed, final or still in progress.
    /// A request records it when it is sent, so a second press of the same key can tell whether
    /// anything was said since. A line rewritten by the second recogniser is not something new
    /// said, and does not change it.
    nonisolated func transcriptRevision() -> Int
    /// Returns when every source has run out by itself, which only a file source does. For the
    /// developer commands; a live meeting ends with `stop()`.
    func waitUntilSourcesFinish() async
    /// `nil` changes both sources. Returns whether every source ended up listening for `language`:
    /// a model that could not be prepared leaves the old language in force and says so here.
    @discardableResult
    func setLanguage(_ language: MeetingLanguage, for speaker: MeetingSpeaker?) async -> Bool
    /// Asks for the recorder to be paused or resumed and returns once it has settled where the
    /// latest request wants it, with whether it is paused. A request made while another is being
    /// carried out is not lost: the last one wins.
    @discardableResult
    func setPaused(_ paused: Bool) async -> Bool
    func setMicrophoneMuted(_ muted: Bool) async
    /// Puts a line in the transcript at `time`, which may be earlier than now: a screen recording
    /// is noted where its video begins. Ignored once the recording has ended.
    func addNote(_ text: String, at time: TimeInterval) async
    /// Starts one source again without stopping the meeting: after the microphone gave up, or the
    /// Mac's audio could not be opened (a permission granted since, say).
    func restartSource(_ speaker: MeetingSpeaker) async
    /// Finalizes both sources, writes everything and closes the journal. Idempotent.
    func stop() async
    /// Synchronous best effort for app termination: stops the sources and closes the journal.
    nonisolated func stopImmediately()
    /// Whether a second recogniser rewrites this meeting's finished segments, which is what makes
    /// the assistant's updates remember what they sent before the rewrite.
    nonisolated var refinesSpeech: Bool { get }
    /// What the second recogniser did, segment by segment. Nil when there is none.
    func refinementReport() async -> RefinementReport?
}

enum MeetingRecorderFactory {
    /// Nil below macOS 26, where the on-device recogniser this depends on does not exist.
    /// A nil source is allowed: with no system audio the meeting records your side only.
    static func make(
        setup: MeetingRecorderSetup,
        me: (any AudioSource)?,
        them: (any AudioSource)?
    ) -> (any MeetingRecording)? {
        guard #available(macOS 26.0, *) else { return nil }
        return MeetingRecorder(setup: setup, me: me, them: them)
    }
}

/// Records one meeting: runs a `SourceTranscriber` per source, keeps the journal, the echo-filtered
/// view and `transcript.md` up to date, and publishes snapshots for the live view.
///
/// The journal is the source of truth and is written as things happen. `transcript.md` is a view
/// of it, rewritten at most every 15 s while recording and once at the end.
@available(macOS 26.0, *)
actor MeetingRecorder: MeetingRecording {
    /// Called with every event from either source and the meeting time it arrived at. For the
    /// developer commands, which measure latencies from the outside; the app does not use it.
    typealias Observer = @Sendable (MeetingSpeaker, SourceTranscriberEvent, TimeInterval) -> Void

    private enum Phase { case idle, recording, paused, stopping, stopped }

    private static let snapshotInterval: TimeInterval = 0.25
    private static let transcriptInterval: TimeInterval = 15
    private static let volatileInterval: TimeInterval = 5
    private static let journalSyncInterval: TimeInterval = 2

    private let setup: MeetingRecorderSetup
    private let sources: [MeetingSpeaker: any AudioSource]
    private let observer: Observer?
    /// What `stopImmediately` may touch from any thread.
    private nonisolated let lifeline: Lifeline

    private var phase = Phase.idle
    private var clock = MeetingClock.startingNow()
    private var journal: MeetingJournalWriter?
    private var transcribers: [MeetingSpeaker: SourceTranscriber] = [:]
    private var pumps: [MeetingSpeaker: Task<Void, Never>] = [:]
    /// Counts every start and stop of the pumps, so a waiter can tell a pause from the end.
    private var pumpGeneration = 0
    /// Sides whose source `restartSource` is stopping and starting again right now.
    private var restarting: Set<MeetingSpeaker> = []
    private var languages: [MeetingSpeaker: MeetingLanguage]
    /// What the last `setPaused` asked for. A pause or resume takes seconds (finalizing the
    /// recognisers, or loading them again), so a request that arrives meanwhile only updates this,
    /// and the transition that is running carries it out when it ends.
    private var wantsPaused = false
    private var reconciler: Task<Void, Never>?
    /// `stop()` has begun. Nothing may start a source from here on.
    private var stopRequested = false

    private var segments: [TranscriptSegment] = []
    /// Where each segment is in `segments`, by id, so that a rewrite finds it at once.
    private var segmentIndex: [String: Int] = [:]
    private var markers: [MeetingMarker] = []

    // The second recogniser. All of it is idle, and none of it holds anything, when `refiner` is nil.
    private let refiner: (any SpeechRefining)?
    nonisolated let refinesSpeech: Bool
    /// The refiner agreed to run for this meeting.
    private var refinementIsOn = false
    /// Requests in flight, by segment id, which Stop waits for, briefly.
    private var refinementTasks: [String: Task<Void, Never>] = [:]
    private var refinementRecords: [RefinementRecord] = []
    /// Stop stopped waiting: an answer that arrives from here on is not used.
    private var refinementsClosed = false
    private var prompts: [MeetingLanguage: String] = [:]
    private var volatile: [MeetingSpeaker: String] = [:]
    private var meters: [MeetingSpeaker: LevelMeter] = [:]
    private var sourceStatus: [MeetingSpeaker: String] = [:]
    /// What the sources and recognisers report, and what the recorder itself knows: a source that
    /// would not start, a language that would not switch. The first wins for a side.
    private var reportedProblems = SourceProblems()
    private var recorderProblems = SourceProblems()
    private var finalizedThrough: [MeetingSpeaker: TimeInterval] = [:]
    /// What the echo filter was last told "Them" is settled through; see `settledThrough()`.
    private var themSettledThrough: TimeInterval = 0
    private var themEnded = false
    private var heardThem = false
    private var macAudioSeconds: TimeInterval = 0
    private var recognition = RecognitionConfidence()
    private var isMicrophoneMuted = false

    private var filtered: [FilteredSegment] = []
    private var turns: [SpeakerTurn] = []
    private var filterIsStale = true

    private var transcriptIsDirty = true
    private var volatileIsDirty = false
    private var lastTranscriptWrite: ContinuousClock.Instant?
    private var lastVolatileWrite: ContinuousClock.Instant?
    private var lastJournalSync = ContinuousClock.now
    private var journalFailureLogged = false
    private var maintenance: Task<Void, Never>?

    private var subscribers: [UUID: AsyncStream<MeetingSnapshot>.Continuation] = [:]
    private var snapshotTask: Task<Void, Never>?
    private var lastSnapshot: ContinuousClock.Instant?
    private var snapshotIsDirty = false

    /// A source may be nil: with no `them` the meeting records the microphone only.
    init(setup: MeetingRecorderSetup, me: (any AudioSource)?, them: (any AudioSource)?, observer: Observer? = nil) {
        self.setup = setup
        var sources: [MeetingSpeaker: any AudioSource] = [:]
        if let me { sources[.me] = me }
        if let them { sources[.them] = them }
        self.sources = sources
        self.observer = observer
        refiner = setup.refiner
        refinesSpeech = setup.refiner != nil
        languages = setup.languages
        lifeline = Lifeline(sources: Array(sources.values), journalURL: setup.folder.journalFile)
    }

    // MARK: Starting

    func start() async throws {
        guard phase == .idle else { return }
        // Cancelled while it was still getting ready: nothing has been opened yet.
        try Task.checkCancellation()
        clock = MeetingClock.startingNow()

        let writer = try MeetingJournalWriter(url: setup.folder.journalFile)
        journal = writer
        lifeline.begin(clock: clock)
        try writer.append(.started(MeetingJournalHeader(
            id: setup.id,
            startedAt: setup.startedAt,
            languages: Dictionary(uniqueKeysWithValues: sources.keys.map { ($0, language(for: $0)) })
        )))
        phase = .recording
        for speaker in MeetingSpeaker.allCases {
            meters[speaker] = LevelMeter()
        }
        writeTranscript(final: false)
        // Before the sources: they keep audio only when the second recogniser is on.
        if let refiner { refinementIsOn = await refiner.begin() }

        let failures = await startTranscribers()
        // `stop()` ran while the sources were starting: it has closed everything already.
        guard phase == .recording else { return }
        if Task.isCancelled {
            // The person cancelled while the speech model was loading. The sources were stopped
            // by `stopImmediately()`; what finished starting meanwhile is wound down here.
            await stopTranscribers()
            await refiner?.end()
            phase = .stopped
            append(.ended(at: elapsed(), reason: "cancelled"))
            journal?.close()
            journal = nil
            lifeline.finish()
            throw CancellationError()
        }
        if failures.count == sources.count, let first = failures.values.first {
            // Nothing is recording: say so in the journal, so the folder is not left looking live.
            await refiner?.end()
            phase = .stopped
            append(.ended(at: elapsed(), reason: "failed to start"))
            journal?.close()
            journal = nil
            lifeline.finish()
            throw first
        }
        for (speaker, error) in failures {
            // The meeting goes on with what works; the view shows why one side is missing.
            let line = noteFailure(of: error, for: speaker)
            record(MeetingMarker(
                at: elapsed(),
                kind: .note,
                text: "\(setup.names.name(for: speaker)) audio is not available: \(line)"
            ))
        }

        maintenance = Task { await self.maintain() }
        Log.meeting.info("recording started with \(self.transcribers.count, privacy: .public) source(s)")
        changed()
    }

    /// Says in the panel why a source could not be started, in a line a person understands, and
    /// leaves the system's own text to the log. Returns the line.
    @discardableResult
    private func noteFailure(of error: any Error, for speaker: MeetingSpeaker) -> String {
        Log.meeting.error("\(speaker.rawValue, privacy: .public): the source did not start: \(Log.describe(error), privacy: .public)")
        let line = SourceFailure(error).line(for: speaker)
        sourceStatus[speaker] = line
        recorderProblems.set(line, for: speaker)
        return line
    }

    private func language(for speaker: MeetingSpeaker) -> MeetingLanguage {
        languages[speaker] ?? setup.languages.values.first ?? .englishUS
    }

    /// Starts every source at once, so that one side's model load does not delay the other's
    /// capture. Returns what failed, by speaker.
    private func startTranscribers() async -> [MeetingSpeaker: any Error] {
        await withTaskGroup(of: (MeetingSpeaker, (any Error)?).self) { group in
            for speaker in MeetingSpeaker.allCases where sources[speaker] != nil {
                group.addTask {
                    do {
                        try await self.startTranscriber(for: speaker)
                        return (speaker, nil)
                    } catch {
                        return (speaker, error)
                    }
                }
            }
            var failures: [MeetingSpeaker: any Error] = [:]
            for await (speaker, error) in group {
                if let error { failures[speaker] = error }
            }
            return failures
        }
    }

    private func startTranscriber(for speaker: MeetingSpeaker) async throws {
        guard let source = sources[speaker] else { return }
        let transcriber = transcribers[speaker]
            ?? SourceTranscriber(speaker: speaker, clock: clock, speed: setup.transcription, keepsAudio: refinementIsOn)
        if speaker == .me { await transcriber.setMuted(isMicrophoneMuted) }

        let events = try await transcriber.start(source: source, language: language(for: speaker))
        guard phase == .recording else {
            // Starting can take minutes (a first model download). If the recording was stopped or
            // paused meanwhile, nothing else knows this source is running, so it ends here.
            await transcriber.stop()
            return
        }
        transcribers[speaker] = transcriber
        recorderProblems.set(nil, for: speaker)
        pumps[speaker] = Task { await self.pump(events, from: speaker) }
        pumpGeneration += 1
    }

    // MARK: Events

    private func pump(_ events: AsyncStream<SourceTranscriberEvent>, from speaker: MeetingSpeaker) async {
        for await event in events {
            handle(event, from: speaker)
        }
        // A finished source will never produce another word, so nothing waits on it any more. A
        // pump that was cancelled belongs to a transcriber that was given up on or replaced, and
        // says nothing about the one running now.
        if speaker == .them, phase == .recording, !Task.isCancelled {
            themEnded = true
            filterIsStale = true
            changed()
        }
    }

    private func handle(_ event: SourceTranscriberEvent, from speaker: MeetingSpeaker) {
        observer?(speaker, event, elapsed())
        switch event {
        case .volatile(let text):
            guard volatile[speaker] != text else { return }
            volatile[speaker] = text
            volatileIsDirty = true
            lifeline.noteTranscribed()
        case .segment(let segment):
            lifeline.noteTranscribed()
            segmentIndex[segment.id] = segments.count
            segments.append(segment)
            append(.segment(segment))
            filterIsStale = true
            transcriptIsDirty = true
        case .speech(let speech):
            scheduleRefinement(speech, from: speaker)
        case .speechSkipped(let sequence, let reason):
            noteNotSent(sequence: sequence, speaker: speaker, reason: reason.rawValue)
        case .finalizedThrough(let time):
            finalizedThrough[speaker] = max(finalizedThrough[speaker] ?? 0, time)
            // A "Me" segment waiting on this can now turn out to be an echo, which changes the file.
            filterIsStale = true
            transcriptIsDirty = true
        case .level(let peak, let deliveredSeconds):
            meters[speaker, default: LevelMeter()].feed(peak: peak, at: elapsed())
            if speaker == .them {
                macAudioSeconds += deliveredSeconds
                if AudioLevel.isAudible(peak: peak) { heardThem = true }
            }
        case .marker(let marker):
            record(marker)
        case .status(let text):
            sourceStatus[speaker] = text
        case .problem(let reason):
            reportedProblems.set(reason, for: speaker)
        case .confidence(let seconds, let mean, let characters):
            recognition.add(speechSeconds: seconds, confidence: mean, characters: characters)
        }
        changed()
    }

    /// Keeps a marker in memory and in the journal, and schedules `transcript.md` to show it.
    private func record(_ marker: MeetingMarker) {
        markers.append(marker)
        append(.marker(marker))
        transcriptIsDirty = true
        changed()
    }

    private func append(_ event: MeetingJournalEvent) {
        do {
            try journal?.append(event)
        } catch {
            // Losing the journal must not stop the meeting: the transcript is still being kept
            // in memory and rewritten. It is logged once, not per event.
            guard !journalFailureLogged else { return }
            journalFailureLogged = true
            Log.meeting.error("writing the journal failed: \(Log.describe(error), privacy: .public)")
        }
    }

    // MARK: The filtered view

    /// The echo filter and the assembler only run when something they read has changed: a snapshot
    /// is built several times a second and a segment arrives every few seconds. `atRequest` also
    /// counts time passing, which is what settles a "Me" segment while "Them" says nothing; it is
    /// for the one caller that is not driven by events, a request to the assistant.
    private func refreshFiltered(atRequest: Bool = false) {
        guard filterIsStale || atRequest else { return }
        filterIsStale = false
        // With no system source, or once it has finished, nothing can still turn a "Me" segment
        // into an echo, and `nil` tells the filter everything is settled.
        let themIsOpen = transcribers[.them] != nil && !themEnded && phase != .stopping && phase != .stopped
        let themSettled = themIsOpen ? settledThrough() : nil
        filtered = EchoFilter().apply(to: segments, themFinalizedThrough: themSettled)
        turns = TranscriptAssembler.turns(from: filtered)
    }

    /// How far "Them" is settled, which only ever grows: a segment that was settled stays so when
    /// the other side starts speaking again, because that speech is too recent to be its echo.
    private func settledThrough() -> TimeInterval {
        let settled = ThemSettling.finalizedThrough(
            reported: finalizedThrough[.them] ?? 0,
            hasUnfinishedText: !(volatile[.them] ?? "").isEmpty,
            now: elapsed()
        )
        themSettledThrough = max(themSettledThrough, settled)
        return themSettledThrough
    }

    private func makeSnapshot() -> MeetingSnapshot {
        refreshFiltered()
        return MeetingSnapshot(
            elapsed: elapsed(),
            turns: turns,
            volatile: volatile,
            levels: meters.mapValues(\.level),
            sourceStatus: sourceStatus,
            sourceProblems: reportedProblems.filling(from: recorderProblems),
            isPaused: phase == .paused,
            isMicrophoneMuted: isMicrophoneMuted,
            heardThem: heardThem,
            macAudioSeconds: macAudioSeconds,
            recognition: recognition
        )
    }

    // MARK: The second recogniser

    /// Sends a finished segment's audio to the second recogniser. The segment is already in the
    /// transcript, the journal and the panel as the live recogniser wrote it: nothing waits for
    /// this, and a request that fails or is given up leaves it as it is.
    private func scheduleRefinement(_ speech: SegmentSpeech, from speaker: MeetingSpeaker) {
        guard let refiner, refinementIsOn, !refinementsClosed else { return }
        let id = "\(speaker.rawValue)-\(speech.sequence)"
        guard let index = segmentIndex[id] else { return }
        let segment = segments[index]

        // The filter has already seen this one as an echo of the other side: its audio is the
        // other side's, and a request for it would only be spent. One that is not yet known to be
        // an echo is sent, and if it turns out to be one it is hidden whatever it says.
        if speaker == .me, transcribers[.them] != nil {
            refreshFiltered(atRequest: true)
            if filtered.first(where: { $0.segment.id == id })?.isHidden == true {
                note(.notSent("echo"), for: segment)
                return
            }
        }

        let job = RefinementJob(
            speaker: speaker, sequence: speech.sequence, language: speech.language, pieces: speech.pieces,
            prompt: prompt(for: speech.language), live: segment.recognizedText
        )
        refinementTasks[id] = Task { [weak self] in
            let outcome = await refiner.refine(job)
            await self?.refinementArrived(id: id, outcome: outcome)
        }
    }

    private func prompt(for language: MeetingLanguage) -> String? {
        if let known = prompts[language] { return known.isEmpty ? nil : known }
        let made = WhisperPrompt.make(glossary: setup.glossary, language: language) ?? ""
        prompts[language] = made
        return made.isEmpty ? nil : made
    }

    private func noteNotSent(sequence: Int, speaker: MeetingSpeaker, reason: String) {
        guard refinementIsOn, let index = segmentIndex["\(speaker.rawValue)-\(sequence)"] else { return }
        note(.notSent(reason), for: segments[index])
    }

    private func note(_ disposition: RefinementRecord.Disposition, for segment: TranscriptSegment, whisper: String? = nil) {
        refinementRecords.append(RefinementRecord(
            id: segment.id, speaker: segment.speaker, live: segment.recognizedText, whisper: whisper,
            disposition: disposition, segmentStart: segment.start, segmentEnd: segment.end,
            arrivedAt: whisper == nil ? nil : elapsed()
        ))
    }

    /// An answer came back. It replaces the segment's text when the guards agree that it is the same
    /// speech better written, in the transcript, the journal, `transcript.md` and the panel, which
    /// shows the line change where it stands: the segment's id, its place and its times are the same.
    private func refinementArrived(id: String, outcome: RefinementOutcome) {
        refinementTasks[id] = nil
        guard !refinementsClosed, let index = segmentIndex[id] else { return }
        let segment = segments[index]

        switch outcome {
        case .text(let text):
            let verdict = RefinementGuard.judge(
                live: segment.recognizedText, whisper: text, audioSeconds: segment.end - segment.start
            )
            switch verdict {
            case .use(let better):
                note(.replaced, for: segment, whisper: better)
                segments[index] = segment.replacingText(with: better, by: SegmentRefinement.whisper)
                append(.revision(SegmentRevision(
                    speaker: segment.speaker, sequence: segment.sequence, text: better,
                    engine: SegmentRefinement.whisper, at: elapsed()
                )))
                filterIsStale = true
                transcriptIsDirty = true
                changed()
            case .keepLive(let reason):
                note(.kept(reason), for: segment, whisper: text)
            }
        case .dropped:
            note(.dropped, for: segment)
        case .failed(let reason):
            note(.failed(reason), for: segment)
        case .cancelled:
            note(.timedOut, for: segment)
        }
    }

    /// How long Stop waits for the requests still out: the text is worth a moment, the meeting's end
    /// is not worth more than a few.
    private static let refinementWait: Duration = .seconds(4)

    /// Waits, briefly, for what the second recogniser still owes, so that the transcript and the
    /// summary are written from its text; what is not back by then stays as the live recogniser wrote it.
    private func finishRefinements() async {
        guard refiner != nil else { return }
        let outstanding = Array(refinementTasks.values)
        if !outstanding.isEmpty {
            _ = await TimeLimit.run(within: Self.refinementWait) { () -> Bool in
                for task in outstanding { await task.value }
                return true
            }
        }
        refinementsClosed = true
        for (id, task) in refinementTasks {
            task.cancel()
            if let index = segmentIndex[id] { note(.timedOut, for: segments[index]) }
        }
        refinementTasks = [:]
        await refiner?.end()
    }

    func refinementReport() async -> RefinementReport? {
        guard let refiner, refinementIsOn || !refinementRecords.isEmpty else { return nil }
        return RefinementReport(
            records: refinementRecords, statistics: await refiner.statistics(), pending: refinementTasks.count
        )
    }

    // MARK: MeetingRecording

    func snapshots() -> AsyncStream<MeetingSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: MeetingSnapshot.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        continuation.yield(makeSnapshot())
        return stream
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers[id] = nil
    }

    func transcriptState() -> (filtered: [FilteredSegment], partials: [MeetingSpeaker: String]) {
        refreshFiltered(atRequest: true)
        return (filtered, volatile.filter { !$0.value.isEmpty })
    }

    @discardableResult
    func setLanguage(_ language: MeetingLanguage, for speaker: MeetingSpeaker?) async -> Bool {
        var applied = true
        for target in speaker.map({ [$0] }) ?? MeetingSpeaker.allCases where sources[target] != nil {
            guard languages[target] != language else { continue }
            if let transcriber = transcribers[target], phase == .recording {
                do {
                    try await transcriber.setLanguage(language)
                } catch {
                    // The old language stays in force; say why the switch did not happen.
                    Log.meeting.error("\(target.rawValue, privacy: .public): switching language failed: \(Log.describe(error), privacy: .public)")
                    let reason = SourceFailure(error).languageSwitchLine
                    sourceStatus[target] = reason
                    recorderProblems.set(reason, for: target)
                    changed()
                    applied = false
                    continue
                }
                recorderProblems.set(nil, for: target)
            } else {
                // Paused: the new language applies when the source starts again.
                record(MeetingMarker(at: elapsed(), kind: .language, speaker: target, language: language))
            }
            languages[target] = language
        }
        // Confidence in the old language says nothing about the new one.
        if applied { recognition = RecognitionConfidence() }
        return applied
    }

    @discardableResult
    func setPaused(_ paused: Bool) async -> Bool {
        guard !stopRequested else { return phase == .paused }
        wantsPaused = paused
        if reconciler == nil {
            reconciler = Task { await self.reconcilePause() }
        }
        await reconciler?.value
        return phase == .paused
    }

    /// Carries out transitions until the recorder is where the latest request wants it. One at a
    /// time: a pause and a resume never overlap, and a request made in between is picked up by the
    /// next pass of the loop instead of being dropped.
    private func reconcilePause() async {
        while !stopRequested,
              let step = PauseStep.next(wantsPaused: wantsPaused, isRecording: phase == .recording, isPaused: phase == .paused) {
            switch step {
            case .pause: await pauseRecording()
            case .resume: await resumeRecording()
            }
        }
        reconciler = nil
        changed()
    }

    private func pauseRecording() async {
        phase = .paused
        record(MeetingMarker(at: elapsed(), kind: .paused))
        // What was said just before is still sent; the server goes if the pause goes on.
        if refinementIsOn { await refiner?.pause() }
        // Both analyzer sessions are finished here, so what was said just before the pause is
        // in the transcript. The timeline's long-gap rule starts a fresh one on resume.
        await stopTranscribers()
        transcriptIsDirty = true
        changed()
    }

    private func resumeRecording() async {
        record(MeetingMarker(at: elapsed(), kind: .resumed))
        phase = .recording
        themEnded = false
        // Before the sources, so that the server loads while they start.
        if refinementIsOn { await refiner?.resume() }
        let failures = await startTranscribers()
        for (speaker, error) in failures { noteFailure(of: error, for: speaker) }
        if !sources.isEmpty, failures.count == sources.count {
            // Nothing came back (the audio devices after a wake may still be settling). Say so and
            // stay paused, rather than showing a recording that hears nothing; the person resumes.
            phase = .paused
            wantsPaused = true
            record(MeetingMarker(at: elapsed(), kind: .paused))
            if refinementIsOn { await refiner?.pause() }
        }
        changed()
    }

    func setMicrophoneMuted(_ muted: Bool) async {
        guard muted != isMicrophoneMuted else { return }
        isMicrophoneMuted = muted
        await transcribers[.me]?.setMuted(muted)
        record(MeetingMarker(at: elapsed(), kind: muted ? .microphoneMuted : .microphoneUnmuted))
    }

    func addNote(_ text: String, at time: TimeInterval) {
        guard phase == .recording || phase == .paused else { return }
        record(MeetingMarker(at: time, kind: .note, text: text))
    }

    func restartSource(_ speaker: MeetingSpeaker) async {
        // A pause or a resume in flight is carrying the sources through the same steps. So is an
        // earlier restart of this side: the notice stays up for as long as one takes, and a second
        // click would stop the capture the first has just opened and leave a recording that
        // transcribes nothing.
        guard phase == .recording, !stopRequested, reconciler == nil, sources[speaker] != nil,
              !restarting.contains(speaker) else { return }
        // Before the first `await`, or a second call could still pass the guard.
        restarting.insert(speaker)
        defer { restarting.remove(speaker) }
        if transcribers[speaker] != nil {
            await windDown(speaker)
            pumpGeneration += 1
        }
        guard phase == .recording, !stopRequested else { return }
        record(MeetingMarker(at: elapsed(), kind: .restart, speaker: speaker))
        do {
            try await startTranscriber(for: speaker)
            // The old pump ended on its way out and said this side had finished. It is back, which
            // `startTranscriber` shows by having started a pump (it starts none when a stop or a
            // pause overtook it).
            if speaker == .them, pumps[.them] != nil {
                themEnded = false
                filterIsStale = true
            }
        } catch {
            noteFailure(of: error, for: speaker)
        }
        changed()
    }

    func stop() async {
        guard phase == .recording || phase == .paused, !stopRequested else { return }
        stopRequested = true
        // A pause or resume in flight ends first: a resume that finished after this had stopped
        // the sources would leave the microphone and the tap running with nobody to stop them.
        await reconciler?.value
        guard phase == .recording || phase == .paused else { return }
        phase = .stopping
        maintenance?.cancel()
        maintenance = nil
        await stopTranscribers()
        // The last segments were finalized just now; their rewrites are a second or two away.
        await finishRefinements()
        snapshotTask?.cancel()
        snapshotTask = nil

        // End of the recording: everything is settled, so the filter runs without a deadline.
        filterIsStale = true
        volatile = [:]
        let endTime = max(elapsed(), segments.map(\.end).max() ?? 0, markers.map(\.at).max() ?? 0)
        append(.ended(at: endTime, reason: "stopped"))
        journal?.synchronize()
        journal?.close()
        journal = nil
        writeTranscript(final: true)
        try? FileManager.default.removeItem(at: setup.folder.volatileFile)

        phase = .stopped
        lifeline.finish()
        snapshotIsDirty = true
        publishSnapshot()
        for continuation in subscribers.values { continuation.finish() }
        subscribers = [:]
        Log.meeting.info("recording stopped: \(self.segments.count, privacy: .public) segment(s)")
    }

    nonisolated func stopImmediately() {
        lifeline.stopImmediately()
    }

    nonisolated func elapsedNow() -> TimeInterval {
        lifeline.elapsed()
    }

    nonisolated func transcriptRevision() -> Int {
        lifeline.revision
    }

    /// Waits until every source has run out by itself, which only a file source does. A pause is
    /// not the end. For the developer commands; a live meeting ends with `stop()`.
    func waitUntilSourcesFinish() async {
        while phase == .recording || phase == .paused {
            guard phase == .recording, !pumps.isEmpty else {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            let generation = pumpGeneration
            for pump in Array(pumps.values) { await pump.value }
            if generation == pumpGeneration, phase == .recording { return }
        }
    }

    /// How long Stop, Pause and a restart wait for one source to wind down. A healthy one takes a
    /// second or two (its recogniser has its own ten-second limit); a source whose capture never
    /// ends its stream would otherwise hold Stop for ever and keep `transcript.md` from being written.
    private static let windDownLimit: Duration = .seconds(15)

    private func stopTranscribers() async {
        let late = await withTaskGroup(of: MeetingSpeaker?.self) { group in
            for (speaker, transcriber) in transcribers {
                group.addTask { await Self.stopWithinLimit(transcriber) ? nil : speaker }
            }
            var late: Set<MeetingSpeaker> = []
            for await speaker in group {
                if let speaker { late.insert(speaker) }
            }
            return late
        }
        // The pumps end when each transcriber's stream does, after the last result is handled.
        for (speaker, pump) in pumps { await finish(pump, of: speaker, abandoned: late.contains(speaker)) }
        pumps = [:]
        pumpGeneration += 1
    }

    /// Stops one transcriber and lets its pump drain, for a restart.
    private func windDown(_ speaker: MeetingSpeaker) async {
        guard let transcriber = transcribers[speaker] else { return }
        let stopped = await Self.stopWithinLimit(transcriber)
        if let pump = pumps.removeValue(forKey: speaker) { await finish(pump, of: speaker, abandoned: !stopped) }
    }

    /// Whether the transcriber stopped within `windDownLimit`.
    private static func stopWithinLimit(_ transcriber: SourceTranscriber) async -> Bool {
        await TimeLimit.run(within: windDownLimit) { () -> Bool in
            await transcriber.stop()
            return true
        } ?? false
    }

    /// Waits for a pump to run dry. One whose transcriber did not stop never will, so it is
    /// cancelled instead, which ends its loop; what it had not yet handled is lost.
    private func finish(_ pump: Task<Void, Never>, of speaker: MeetingSpeaker, abandoned: Bool) async {
        if !abandoned {
            let drained = await TimeLimit.run(within: Self.windDownLimit) { () -> Bool in
                await pump.value
                return true
            }
            if drained != nil { return }
        }
        Log.meeting.error("\(speaker.rawValue, privacy: .public): the source did not stop in \(Self.windDownLimit.components.seconds, privacy: .public) s, so it was abandoned")
        pump.cancel()
    }

    // MARK: Snapshots

    func elapsed() -> TimeInterval {
        clock.seconds(atTicks: mach_absolute_time())
    }

    /// Notes that something visible changed and makes sure a snapshot follows, but never more than
    /// four a second: level readings alone arrive ten times a second per source.
    private func changed() {
        snapshotIsDirty = true
        guard snapshotTask == nil, !subscribers.isEmpty else { return }
        let wait = lastSnapshot.map { Self.snapshotInterval - $0.duration(to: .now).seconds } ?? 0
        snapshotTask = Task {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            self.snapshotTask = nil
            self.publishSnapshot()
        }
    }

    private func publishSnapshot() {
        guard snapshotIsDirty, !subscribers.isEmpty else { return }
        snapshotIsDirty = false
        lastSnapshot = .now
        let snapshot = makeSnapshot()
        for continuation in subscribers.values { continuation.yield(snapshot) }
    }

    // MARK: Files

    /// Keeps the files in step with memory: the journal flushed every couple of seconds,
    /// `transcript.md` every 15, and the unfinished text every 5 so a crash loses little of it.
    private func maintain() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard phase == .recording || phase == .paused else { return }
            let now = ContinuousClock.now

            if now - lastJournalSync >= .seconds(Self.journalSyncInterval) {
                journal?.synchronize()
                lastJournalSync = now
            }
            if transcriptIsDirty, lastTranscriptWrite.map({ now - $0 >= .seconds(Self.transcriptInterval) }) ?? true {
                writeTranscript(final: false)
            }
            if volatileIsDirty, lastVolatileWrite.map({ now - $0 >= .seconds(Self.volatileInterval) }) ?? true {
                writeVolatile()
            }
        }
    }

    private func writeTranscript(final: Bool) {
        refreshFiltered()
        let text = TranscriptMarkdown.document(
            title: setup.title,
            startedAt: setup.startedAt,
            timeZone: setup.timeZone,
            turns: turns,
            markers: markers,
            names: setup.names
        )
        do {
            try MeetingFolderWriter.write(text, to: setup.folder.transcriptFile)
            transcriptIsDirty = false
            lastTranscriptWrite = .now
        } catch {
            Log.meeting.error("writing transcript.md failed: \(Log.describe(error), privacy: .public)")
        }
    }

    /// `{"at": seconds, "me": "...", "them": "..."}`: the text that is not final yet, for whoever
    /// reads the folder while the meeting records.
    private func writeVolatile() {
        volatileIsDirty = false
        lastVolatileWrite = .now
        let document: [String: Any] = [
            "at": (elapsed() * 1000).rounded() / 1000,
            "me": volatile[.me] ?? "",
            "them": volatile[.them] ?? ""
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: document, options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8)
        else { return }
        do {
            try MeetingFolderWriter.write(text + "\n", to: setup.folder.volatileFile)
        } catch {
            Log.meeting.error("writing volatile.json failed: \(Log.describe(error), privacy: .public)")
        }
    }
}

private extension Duration {
    var seconds: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

/// What `stopImmediately` needs, behind a lock so it can run on any thread while the recorder is
/// busy: the sources to stop and a way to close the journal.
private final class Lifeline: @unchecked Sendable {
    private let sources: [any AudioSource]
    private let journalURL: URL
    private let lock = NSLock()
    private var clock: MeetingClock?
    private var isActive = false
    private var transcribedCount = 0

    init(sources: [any AudioSource], journalURL: URL) {
        self.sources = sources
        self.journalURL = journalURL
    }

    func begin(clock: MeetingClock) {
        lock.lock()
        self.clock = clock
        isActive = true
        lock.unlock()
    }

    /// Counts what has been transcribed so far, in pieces: see `MeetingRecording.transcriptRevision()`.
    var revision: Int {
        lock.lock()
        defer { lock.unlock() }
        return transcribedCount
    }

    func noteTranscribed() {
        lock.lock()
        transcribedCount += 1
        lock.unlock()
    }

    /// Seconds on the meeting clock, or zero before it has begun.
    func elapsed() -> TimeInterval {
        lock.lock()
        let clock = clock
        lock.unlock()
        return clock?.seconds(atTicks: mach_absolute_time()) ?? 0
    }

    /// The recorder has closed the journal itself; a later `stopImmediately` has nothing to do.
    func finish() {
        lock.lock()
        isActive = false
        lock.unlock()
    }

    func stopImmediately() {
        lock.lock()
        let clock = clock
        let wasActive = isActive
        isActive = false
        lock.unlock()
        guard wasActive else { return }

        for source in sources { source.stop() }
        // Words still being recognised are lost, but everything finalized is already in the
        // journal, and an end line makes the meeting read as ended rather than as a crash.
        guard let writer = try? MeetingJournalWriter(url: journalURL) else { return }
        let at = clock?.seconds(atTicks: mach_absolute_time()) ?? 0
        try? writer.append(.ended(at: at, reason: "terminated"))
        writer.synchronize()
        writer.close()
    }
}
