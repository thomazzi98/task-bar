@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import Speech
import TaskBarCore

enum SourceTranscriberEvent: Sendable {
    /// The current unfinished text; empty when it was finalized.
    case volatile(String)
    /// A final result, in meeting time, with its words.
    case segment(TranscriptSegment)
    /// Meeting time up to which no more results will come from this source.
    case finalizedThrough(TimeInterval)
    /// Peak 0...1 of the recent audio, at most about ten times a second, with how much audio the
    /// source delivered since the previous one, silent or not.
    case level(Float, deliveredSeconds: TimeInterval)
    /// A restart or a hole in the audio (language changes are announced here too).
    case marker(MeetingMarker)
    /// "Downloading the speech model…", device names, errors.
    case status(String)
    /// What is wrong with this source, if anything: the capture gave up, or the recogniser could
    /// not start. Sent whenever it changes; nil means it is working again. Ordinary status is not
    /// a problem and does not come through here.
    case problem(String?)
    /// How sure the recogniser was of one final result: the speech it covers, the mean confidence
    /// over its text and the characters that text has.
    case confidence(speechSeconds: TimeInterval, mean: Double, characters: Int)
    /// The audio of the segment that was just announced, for a second recogniser. Only sent when the
    /// source was started to keep audio, and always right after its `segment`.
    case speech(SegmentSpeech)
    /// The segment just announced has no audio to send, and why. Sent in place of `speech`.
    case speechSkipped(sequence: Int, reason: SegmentAudio.Refusal)
}

/// One finished segment's audio, cut out of what the source kept of the last seconds it heard.
struct SegmentSpeech: Sendable {
    var sequence: Int
    var language: MeetingLanguage
    /// 16 kHz mono pieces of at most ten seconds, in order.
    var pieces: [[Int16]]
}

/// Turns one audio source into transcript segments with one `SpeechAnalyzer`.
///
/// Rules that come from measuring this on a Mac, and are easy to break:
/// - The analyzer is fed strictly contiguous audio and never given start times. A timestamp jump
///   makes it emit garbage for everything after, so a short hole is filled with zeros and a long
///   one ends the session and begins a new one (`SourceTimeline` makes that decision).
/// - `finalize(through:)` is never called. It can hang or corrupt what follows. The only
///   finalization is `finalizeAndFinishThroughEndOfInput()` when a session ends.
/// - Results can be slow to finalize, especially in Portuguese, so a final result can hold a long
///   stretch of speech. The volatile text is published as it changes so nothing is invisible.
///
/// Session changes (a new language, a restart after a long hole or an error) all happen in the one
/// task that reads the source, so two of them can never overlap.
@available(macOS 26.0, *)
actor SourceTranscriber {
    private let speaker: MeetingSpeaker
    private let clock: MeetingClock
    private let configuration: AnalyzerPipeline.Configuration

    private var language = MeetingLanguage.englishUS
    private var source: (any AudioSource)?
    private var events: AsyncStream<SourceTranscriberEvent>.Continuation?
    private var consumer: Task<Void, Never>?
    /// The call to `start` that is getting the source ready, which is the one allowed to touch
    /// `events` and `source` until it hands the stream over. Nil when none is.
    private var startToken: Int?
    private var startCount = 0
    private var background: [Task<Void, Never>] = []

    /// The last seconds of this source's audio, for a second recogniser. Nil unless the source was
    /// created to keep it: with the second pass off, no audio is copied and no buffer exists.
    private var audioRing: AudioRing?
    private var ringConverter: AudioBufferConverter?

    private var session: Session?
    private var prepared: PreparedSession?
    private var timeline = SourceTimeline(sampleRate: 16_000)
    private var sequence = 0
    private var isMuted = false
    private var languageChangePending = false
    private var retryNotBefore: TimeInterval = 0
    private var hasReportedConversionFailure = false

    private var levelPeak: Float = 0
    /// Audio delivered since the last level event went out.
    private var unreportedSeconds: TimeInterval = 0
    private var lastLevelTime: TimeInterval?
    private var lastFinalizedThrough: TimeInterval = 0

    /// Why the source stopped capturing, and why the recogniser is not running. Kept apart so that
    /// one coming back does not hide the other still being wrong.
    private var captureProblem: String? { didSet { announceProblem() } }
    private var recognitionProblem: String? { didSet { announceProblem() } }
    private var announcedProblem: String?

    /// - Parameter keepsAudio: Keep the last seconds of audio in memory so that each finished segment's
    ///   audio can be handed on (`SourceTranscriberEvent.speech`). Nothing is written anywhere.
    init(speaker: MeetingSpeaker, clock: MeetingClock, speed: TranscriptionSpeed = .faster, keepsAudio: Bool = false) {
        self.speaker = speaker
        self.clock = clock
        configuration = speed == .faster ? .meeting : .meetingAccurate
        if keepsAudio {
            audioRing = AudioRing()
            ringConverter = PCM16.makeConverter()
        }
    }

    // MARK: Public

    /// Starts the source, prepares the recogniser (downloading its model if needed) and returns
    /// the stream of events. Ends when the source ends or `stop()` is called. May be called again
    /// after that, which is how a pause is resumed; numbering and mute state carry over.
    func start(source: any AudioSource, language: MeetingLanguage) async throws -> AsyncStream<SourceTranscriberEvent> {
        // `consumer` is only set once preparing is over, which can take minutes, so a second call
        // arriving meanwhile is turned away by the mark made here, before the first `await`.
        guard consumer == nil, startToken == nil else { throw AudioCaptureError.alreadyRunning }
        startCount += 1
        let token = startCount
        startToken = token
        defer { if startToken == token { startToken = nil } }

        let (stream, continuation) = AsyncStream<SourceTranscriberEvent>.makeStream()
        events = continuation
        self.language = language
        languageChangePending = false
        retryNotBefore = 0
        lastLevelTime = nil
        levelPeak = 0
        unreportedSeconds = 0
        captureProblem = nil
        recognitionProblem = nil

        // The source starts first. Preparing can take seconds (a cold model load) or minutes (a
        // first download), and what is said meanwhile waits in the source's buffer, not nowhere.
        let audio: AsyncStream<AudioSourceEvent>
        do {
            audio = try source.start()
        } catch {
            giveUpStart(token, continuation)
            throw error
        }
        self.source = source
        do {
            prepared = try await prepare(language)
        } catch {
            source.stop()
            if startToken == token { self.source = nil }
            giveUpStart(token, continuation)
            throw error
        }
        consumer = Task { await self.run(audio) }
        return stream
    }

    /// A start that failed ends its own stream, and clears the shared state only while it is the
    /// call that set it: what a later call put there is not this one's to take away.
    private func giveUpStart(_ token: Int, _ continuation: AsyncStream<SourceTranscriberEvent>.Continuation) {
        continuation.finish()
        if startToken == token { events = nil }
    }

    /// Switches the recognition language. The model is prepared (and downloaded, if needed) first,
    /// so a failure throws here and leaves the current session untouched. The session itself is
    /// swapped when the next chunk arrives.
    func setLanguage(_ newLanguage: MeetingLanguage) async throws {
        guard newLanguage != language else { return }
        let ready = try await prepare(newLanguage)
        // `stop()` or another call may have run while the model was being prepared.
        guard newLanguage != language else { return }
        prepared = ready
        language = newLanguage
        if consumer != nil {
            languageChangePending = true
            emit(.marker(MeetingMarker(at: now(), kind: .language, speaker: speaker, language: newLanguage)))
        }
    }

    /// Feeds silence instead of what was captured. The timeline keeps running, so the audio that
    /// follows lands at the right time.
    func setMuted(_ muted: Bool) {
        isMuted = muted
    }

    /// Stops the source, lets the recogniser finish what it has heard, and ends the stream.
    func stop() async {
        source?.stop()
        await consumer?.value
    }

    // MARK: Reading the source

    private func run(_ audio: AsyncStream<AudioSourceEvent>) async {
        for await event in audio {
            switch event {
            case .chunk(let chunk):
                await handle(chunk)
            case .status(let status):
                emit(.status(Self.text(for: status)))
                switch status {
                case .failed(let reason): captureProblem = reason
                case .running: captureProblem = nil
                case .restarting, .finished: break
                }
            }
        }

        // The source ended: by `stop()`, by reaching the end of a file, or for good.
        if let session {
            self.session = nil
            emit(.volatile(""))
            await end(session, endsAt: timeline.nextFrameTime)
        }
        for task in background { await task.value }
        background = []
        events?.finish()
        events = nil
        source = nil
        consumer = nil
    }

    private static func text(for status: AudioSourceStatus) -> String {
        switch status {
        case .running(let name): name
        case .restarting(let name): "Restarting \(name)…"
        case .failed(let reason): reason
        case .finished: "Stopped"
        }
    }

    private func handle(_ chunk: AudioChunk) async {
        let captureTime = clock.seconds(atTicks: chunk.hostTime)
        unreportedSeconds += AudioBuffers.seconds(of: chunk.buffer)
        reportLevel(isMuted ? 0 : AudioBuffers.peak(of: chunk.buffer), at: captureTime)
        keepAudio(of: chunk, at: captureTime)

        if languageChangePending {
            languageChangePending = false
            if let old = session {
                session = nil
                retire(old, endsAt: timeline.nextFrameTime)
            }
        }

        // At most twice: a long hole ends the session, and the second pass starts the next one.
        for pass in 0..<2 {
            if session == nil {
                guard await beginSession(at: captureTime) else { return }
            }
            guard let current = session, let buffer = analyzerBuffer(for: chunk, session: current) else { return }
            let frames = Int(buffer.frameLength)
            let previousEnd = timeline.nextFrameTime

            switch timeline.place(captureTime: captureTime, frames: frames) {
            case .contiguous:
                feed(buffer, to: current)
                return
            case .padSilence(let padding):
                let seconds = Double(padding) / timeline.sampleRate
                if seconds > 1 {
                    emit(.marker(MeetingMarker(at: previousEnd, kind: .dropped, speaker: speaker, seconds: seconds)))
                }
                feedSilence(frames: padding, format: current.format, to: current)
                feed(buffer, to: current)
                return
            case .restart:
                // The timeline has moved on to the new epoch. The old session keeps its own
                // epoch, which is what its remaining results are converted with.
                session = nil
                retire(current, endsAt: previousEnd)
                emit(.marker(MeetingMarker(at: captureTime, kind: .restart, speaker: speaker)))
                if pass == 1 { return }
            }
        }
    }

    /// Remembers the chunk for the second recogniser. A muted microphone is remembered as silence,
    /// so that what was said while it was off never leaves the Mac in a request.
    private func keepAudio(of chunk: AudioChunk, at captureTime: TimeInterval) {
        guard audioRing != nil else { return }
        if isMuted {
            audioRing?.appendSilence(seconds: AudioBuffers.seconds(of: chunk.buffer), at: captureTime)
        } else if let converted = ringConverter?.convert(chunk.buffer) {
            audioRing?.append(PCM16.samples(of: converted), at: captureTime)
        }
    }

    /// The chunk in the analyzer's format, or zeros of the same length while muted.
    private func analyzerBuffer(for chunk: AudioChunk, session: Session) -> AVAudioPCMBuffer? {
        if isMuted {
            let frames = Int((AudioBuffers.seconds(of: chunk.buffer) * session.format.sampleRate).rounded())
            return AudioBuffers.silence(format: session.format, frames: frames)
        }
        guard let converted = session.converter.convert(chunk.buffer) else {
            // Dropped, and the timeline fills the hole. Said once: it would otherwise repeat for
            // every chunk if the format simply cannot be converted.
            if !hasReportedConversionFailure {
                hasReportedConversionFailure = true
                Log.meeting.error("\(self.speaker.rawValue, privacy: .public): could not convert \(AudioBuffers.describe(chunk.buffer.format), privacy: .public)")
                emit(.status("This audio format could not be converted for recognition."))
                captureProblem = "This audio format could not be converted for recognition."
            }
            return nil
        }
        return converted
    }

    private func feed(_ buffer: AVAudioPCMBuffer, to session: Session) {
        session.input.yield(AnalyzerInput(buffer: buffer))
    }

    /// Zeros in pieces of at most a second, so no single buffer is enormous.
    private func feedSilence(frames: Int, format: AVAudioFormat, to session: Session) {
        var remaining = frames
        let piece = Int(format.sampleRate)
        while remaining > 0 {
            let count = min(remaining, piece)
            if let silence = AudioBuffers.silence(format: format, frames: count) { feed(silence, to: session) }
            remaining -= count
        }
    }

    private func reportLevel(_ peak: Float, at time: TimeInterval) {
        levelPeak = max(levelPeak, peak)
        if let last = lastLevelTime, time - last < 0.1 { return }
        emit(.level(levelPeak, deliveredSeconds: unreportedSeconds))
        levelPeak = 0
        unreportedSeconds = 0
        lastLevelTime = time
    }

    // MARK: Sessions

    /// What `prepare` produced, tagged with the language it was prepared for.
    private struct PreparedSession {
        let language: MeetingLanguage
        let value: AnalyzerPipeline.Prepared
    }

    /// One analyzer's life: from its first buffer to `finalizeAndFinishThroughEndOfInput`.
    /// Only ever touched on the actor.
    private final class Session {
        let language: MeetingLanguage
        let analyzer: SpeechAnalyzer
        let transcriber: SpeechTranscriber
        let converter: AudioBufferConverter
        let format: AVAudioFormat
        let input: AsyncStream<AnalyzerInput>.Continuation
        /// Meeting time of this session's first frame; result times are relative to it.
        let epochStart: TimeInterval
        var resultsTask: Task<Void, Never>?
        var hasFailed = false

        init(
            language: MeetingLanguage,
            prepared: AnalyzerPipeline.Prepared,
            input: AsyncStream<AnalyzerInput>.Continuation,
            epochStart: TimeInterval
        ) {
            self.language = language
            analyzer = prepared.analyzer
            transcriber = prepared.transcriber
            converter = AudioBufferConverter(outputFormat: prepared.format)
            format = prepared.format
            self.input = input
            self.epochStart = epochStart
        }
    }

    private func prepare(_ language: MeetingLanguage) async throws -> PreparedSession {
        let continuation = events
        let value = try await AnalyzerPipeline.prepare(locale: language.locale, configuration: configuration) { status in
            continuation?.yield(.status(status))
        }
        return PreparedSession(language: language, value: value)
    }

    /// Starts a session whose first frame is the chunk now being handled. Returns false when it
    /// could not, in which case the chunk is dropped and the next one tries again after a pause.
    private func beginSession(at captureTime: TimeInterval) async -> Bool {
        guard captureTime >= retryNotBefore else { return false }
        do {
            let ready: PreparedSession
            if let stash = prepared, stash.language == language {
                ready = stash
                prepared = nil
            } else {
                ready = try await prepare(language)
            }

            let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
            let session = Session(language: ready.language, prepared: ready.value, input: input, epochStart: captureTime)
            try await session.analyzer.start(inputSequence: stream)
            session.resultsTask = Task { await self.collect(session) }

            timeline = SourceTimeline(sampleRate: session.format.sampleRate)
            timeline.beginEpoch(at: captureTime)
            self.session = session
            Log.meeting.info("\(self.speaker.rawValue, privacy: .public): analyzer session started")
            recognitionProblem = nil
            return true
        } catch {
            Log.meeting.error("\(self.speaker.rawValue, privacy: .public): analyzer failed to start: \(Log.describe(error), privacy: .public)")
            let line = SourceFailure(error, otherwise: .recognitionWouldNotStart).line(for: speaker)
            emit(.status(line))
            recognitionProblem = line
            retryNotBefore = captureTime + 2
            return false
        }
    }

    /// Finishes a session in the background while the next one starts.
    private func retire(_ session: Session, endsAt: TimeInterval) {
        // Its unfinished text is about to arrive as a final segment; showing it meanwhile would
        // leave it on screen after the new session starts.
        emit(.volatile(""))
        background.append(Task { await self.end(session, endsAt: endsAt) })
    }

    /// How long a session may take to flush and deliver its last results once its input has ended.
    /// Normally a second or two; if the speech framework hangs, Stop and Pause would otherwise wait
    /// for it forever, with the interface stuck on "stopping".
    private static let finishTimeout: Duration = .seconds(10)

    /// Ends the input, lets the recogniser flush, and waits for its last results. Once they are in,
    /// everything the session was fed is final, and that is announced. A session that does not
    /// finish in time is abandoned: what it had already delivered is kept, and the rest is lost.
    private func end(_ session: Session, endsAt: TimeInterval) async {
        session.input.finish()
        if !session.hasFailed {
            let analyzer = session.analyzer
            let results = session.resultsTask
            let outcome = await TimeLimit.run(within: Self.finishTimeout) { () -> Bool in
                do {
                    try await analyzer.finalizeAndFinishThroughEndOfInput()
                } catch {
                    Log.meeting.error("\(self.speaker.rawValue, privacy: .public): finishing a session failed: \(Log.describe(error), privacy: .public)")
                    return false
                }
                await results?.value
                return true
            }
            if outcome != true {
                session.hasFailed = true
                session.resultsTask?.cancel()
                if outcome == nil {
                    Log.meeting.error("\(self.speaker.rawValue, privacy: .public): a session did not finish in \(Self.finishTimeout.components.seconds, privacy: .public) s, so it was abandoned")
                    Task { await analyzer.cancelAndFinishNow() }
                }
            }
        }
        if !session.hasFailed { emitFinalizedThrough(endsAt) }
    }

    // MARK: Results

    /// A result reduced to plain values, so it can be read without the framework's types.
    private struct Recognized {
        let text: String
        let isFinal: Bool
        let rangeStart: TimeInterval?
        let rangeEnd: TimeInterval?
        let words: [TimedWord]
        /// Mean confidence over the text, weighted by characters, and the characters it covers.
        let confidence: (mean: Double, characters: Int)?

        init(_ result: SpeechTranscriber.Result) {
            text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            isFinal = result.isFinal

            let start = result.range.start.seconds
            let end = result.range.end.seconds
            rangeStart = start.isFinite ? start : nil
            rangeEnd = end.isFinite ? end : nil

            var weighted = 0.0
            var covered = 0
            for run in result.text.runs {
                guard let value = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] else { continue }
                let count = result.text[run.range].characters.count
                weighted += value * Double(count)
                covered += count
            }
            confidence = covered > 0 ? (weighted / Double(covered), covered) : nil

            var words: [TimedWord] = []
            for run in result.text.runs {
                guard let range = run.audioTimeRange else { continue }
                let piece = String(result.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                let wordStart = range.start.seconds
                let wordEnd = range.end.seconds
                guard !piece.isEmpty, wordStart.isFinite, wordEnd.isFinite else { continue }
                words.append(TimedWord(start: wordStart, end: wordEnd, text: piece))
            }
            self.words = words
        }
    }

    private func collect(_ session: Session) async {
        do {
            for try await result in session.transcriber.results {
                receive(Recognized(result), from: session)
            }
        } catch is CancellationError {
            // The session was ended on purpose.
        } catch {
            fail(session, error)
        }
    }

    private func receive(_ result: Recognized, from session: Session) {
        let isCurrent = session === self.session
        guard result.isFinal else {
            if isCurrent { emit(.volatile(result.text)) }
            return
        }

        // Times in a result are relative to its own session.
        let epoch = session.epochStart
        let words = result.words.map {
            TimedWord(start: epoch + $0.start, end: epoch + $0.end, text: $0.text)
        }
        let rangeEnd = result.rangeEnd.map { epoch + $0 }
        defer {
            if isCurrent { emit(.volatile("")) }
        }

        guard !result.text.isEmpty else {
            if let rangeEnd { emitFinalizedThrough(rangeEnd) }
            return
        }

        // The words say when speech really started and ended; the result's range can also take in
        // the silence around it, and the transcript is ordered by when people actually spoke.
        let start = words.first?.start ?? result.rangeStart.map { epoch + $0 } ?? timeline.nextFrameTime
        let end = max(words.last?.end ?? rangeEnd ?? start, start)
        let segment = TranscriptSegment(
            speaker: speaker,
            sequence: sequence,
            start: start,
            end: end,
            text: result.text,
            language: session.language,
            words: words
        )
        sequence += 1
        emit(.segment(segment))
        offerSpeech(of: segment)
        if let confidence = result.confidence {
            emit(.confidence(speechSeconds: end - start, mean: confidence.mean, characters: confidence.characters))
        }
        emitFinalizedThrough(max(rangeEnd ?? end, end))
    }

    /// Cuts the segment's audio out of the ring and announces it, or says why it cannot.
    private func offerSpeech(of segment: TranscriptSegment) {
        guard let ring = audioRing else { return }
        switch SegmentAudio.cut(from: ring, start: segment.start, end: segment.end) {
        case .success(let audio):
            emit(.speech(SegmentSpeech(sequence: segment.sequence, language: segment.language, pieces: audio.pieces)))
        case .failure(let refusal):
            emit(.speechSkipped(sequence: segment.sequence, reason: refusal))
        }
    }

    /// An analyzer error ends that session, not the meeting: the next chunk starts a new one.
    private func fail(_ session: Session, _ error: any Error) {
        guard !session.hasFailed else { return }
        session.hasFailed = true
        session.input.finish()
        let analyzer = session.analyzer
        Task { await analyzer.cancelAndFinishNow() }
        if session === self.session { self.session = nil }
        retryNotBefore = now() + 1
        Log.meeting.error("\(self.speaker.rawValue, privacy: .public): analyzer error: \(Log.describe(error), privacy: .public)")
        let line = SourceFailure(error, otherwise: .recognitionStopped).line(for: speaker)
        emit(.status(line))
        recognitionProblem = line
        emit(.marker(MeetingMarker(at: now(), kind: .restart, speaker: speaker)))
    }

    // MARK: Events

    private func announceProblem() {
        let current = recognitionProblem ?? captureProblem
        guard current != announcedProblem else { return }
        announcedProblem = current
        emit(.problem(current))
    }

    private func emit(_ event: SourceTranscriberEvent) {
        events?.yield(event)
    }

    /// Only ever moves forward, because sessions can finish out of order.
    private func emitFinalizedThrough(_ time: TimeInterval) {
        guard time > lastFinalizedThrough else { return }
        lastFinalizedThrough = time
        emit(.finalizedThrough(time))
    }

    private func now() -> TimeInterval {
        clock.seconds(atTicks: mach_absolute_time())
    }
}
