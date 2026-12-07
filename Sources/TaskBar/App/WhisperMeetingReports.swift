import Foundation
import TaskBarCore

private struct WhisperRunError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Whisper for a developer run of the meeting commands, set up from the same files the app looks for.
@MainActor
enum WhisperDeveloper {
    static func refiner() throws -> WhisperRefiner {
        let availability = WhisperAvailability(
            server: WhisperLocator.locateServer(),
            model: WhisperLocator.locateModel(modelsDirectory: AppPaths.live().modelsDirectory)
        )
        guard case .ready(let server, let model) = availability else {
            throw WhisperRunError(
                "--whisper needs whisper-server and a model. \(availability.missingText ?? "") TASKBAR_WHISPER_SERVER and TASKBAR_WHISPER_MODEL name them."
            )
        }
        // How long a paused meeting keeps the server (five minutes in the app), for a run that must
        // see it stop without waiting that long.
        let pauseLinger = ProcessInfo.processInfo.environment[pauseLingerVariable].flatMap(TimeInterval.init)
            ?? WhisperServerLifetime.defaultPauseLinger
        return WhisperRefiner(service: WhisperService(pauseLinger: pauseLinger), server: server, model: model)
    }

    static let pauseLingerVariable = "TASKBAR_WHISPER_PAUSE_LINGER"
}

/// What the server cost over a run: its processor time and memory, read from `ps` every two seconds.
/// Only while a developer run is going; the app does not sample anything.
@MainActor
final class WhisperUsageSampler {
    struct Usage {
        var firstCPUSeconds: TimeInterval
        var lastCPUSeconds: TimeInterval
        var firstAt: ContinuousClock.Instant
        var lastAt: ContinuousClock.Instant
        var peakMegabytes: Int
        var samples: Int

        /// Processor time spent between the first sample and the last, as a share of one core.
        var busyShare: Double {
            let wall = (lastAt - firstAt).seconds
            return wall > 0 ? (lastCPUSeconds - firstCPUSeconds) / wall : 0
        }
    }

    private let service: WhisperService?
    private var task: Task<Void, Never>?
    private var usage: Usage?

    init(service: WhisperService?) {
        self.service = service
    }

    func start() {
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sampleNow()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func sampleNow() async {
        guard let service, let pid = await service.statistics().serverProcessIdentifier else { return }
        guard let (cpu, megabytes) = await Self.fields(pid: pid) else { return }
        let now = ContinuousClock.now
        if var existing = usage {
            existing.lastCPUSeconds = cpu
            existing.lastAt = now
            existing.peakMegabytes = max(existing.peakMegabytes, megabytes)
            existing.samples += 1
            usage = existing
        } else {
            usage = Usage(firstCPUSeconds: cpu, lastCPUSeconds: cpu, firstAt: now, lastAt: now, peakMegabytes: megabytes, samples: 1)
        }
    }

    func finish() -> Usage? {
        task?.cancel()
        return usage
    }

    /// `ps` processor time (`1:02.34` or `1:02:03`) and resident memory of a process.
    private static func fields(pid: Int32) async -> (cpu: TimeInterval, megabytes: Int)? {
        guard let result = try? await ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/ps"), arguments: ["-o", "time=,rss=", "-p", String(pid)], timeout: 5
        ) else { return nil }
        let parts = String(decoding: result.standardOutput, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ").map(String.init)
        guard parts.count == 2, let kilobytes = Int(parts[1]) else { return nil }
        let pieces = parts[0].split(separator: ":").compactMap { Double($0) }
        guard !pieces.isEmpty else { return nil }
        return (pieces.reduce(0) { $0 * 60 + $1 }, kilobytes / 1024)
    }
}

private extension Duration {
    var seconds: TimeInterval { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}

/// The report of the second pass over a recorded meeting: per segment what each recogniser wrote,
/// what was kept and why, and the totals.
@MainActor
enum RefinementReporting {
    /// What the corrections would have cost the assistant if it had been asked something every
    /// `interval` seconds of the meeting: the transcript is replayed through the same formatter and
    /// cursor the session uses, each segment as it stood at that moment (rewritten only if its
    /// rewrite had arrived), and the bytes of what is sent are counted, corrections apart. A token is
    /// taken as four bytes.
    static func correctionCost(_ report: RefinementReport, filtered: [FilteredSegment], askingEvery interval: TimeInterval) -> String {
        let arrivals = Dictionary(
            report.records.compactMap { record in record.arrivedAt.map { (record.id, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        let finals = filtered.filter { !$0.isHidden }.map(\.segment)
        guard let last = finals.map(\.end).max() else { return "correction cost: nothing was said" }

        var cursor = TranscriptCursor()
        var total = 0
        var corrections = 0
        var correctionLines = 0
        var time = interval
        while time <= last + interval {
            let known = finals.filter { $0.end + 1 <= time }.map { segment -> FilteredSegment in
                var seen = segment
                // A rewrite that had not arrived by then is not in what was sent.
                if segment.refinement != nil, (arrivals[segment.id] ?? .infinity) > time {
                    seen.text = segment.recognizedText
                    seen.refinement = nil
                }
                return FilteredSegment(segment: seen, disposition: .kept)
            }
            let update = MeetingTranscriptFormatter.update(
                segments: known, cursor: cursor, partials: [:], names: SpeakerNames(), now: time, tracksRefinement: true
            )
            cursor = update.cursor
            let lines = (update.text ?? "").split(separator: "\n", omittingEmptySubsequences: true)
            total += (update.text ?? "").utf8.count
            for line in lines where line.contains(MeetingTranscriptFormatter.correctionNote) {
                corrections += line.utf8.count + 1
                correctionLines += 1
            }
            time += interval
        }
        guard total > 0 else { return "correction cost: nothing was sent" }
        return String(
            format: "correction cost, asked every %.0f s: %d correction line(s), %d bytes (about %d tokens) of %d bytes sent in all (%.1f%%)",
            interval, correctionLines, corrections, corrections / 4, total, Double(corrections) / Double(total) * 100
        )
    }

    static func print(
        _ report: RefinementReport,
        filtered: [FilteredSegment],
        expectedTerms: [String],
        usage: WhisperUsageSampler.Usage?,
        stopSeconds: TimeInterval
    ) {
        func err(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
        func quote(_ text: String?) -> String { text.map { "\"\($0)\"" } ?? "-" }

        err("")
        err("second pass (Whisper), per segment:")
        for record in report.records.sorted(by: { ($0.segmentStart, $0.id) < ($1.segmentStart, $1.id) }) {
            var line = String(format: "  %@ [%.1f-%.1f] ", record.id, record.segmentStart, record.segmentEnd)
            line += record.disposition.text
            if let delay = record.delay { line += String(format: ", %.2f s after the speech ended", delay) }
            if let ratio = record.lengthRatio { line += String(format: ", length ratio %.2f", ratio) }
            err(line)
            err("      Apple:   \(quote(record.live))")
            if record.whisper != nil { err("      Whisper: \(quote(record.whisper))") }
        }

        let records = report.records
        func count(_ matches: (RefinementRecord.Disposition) -> Bool) -> Int { records.filter { matches($0.disposition) }.count }
        let replaced = count { $0 == .replaced }
        let kept = count { if case .kept = $0 { true } else { false } }
        let notSent = count { if case .notSent = $0 { true } else { false } }
        let failed = count { if case .failed = $0 { true } else { false } }
        err("")
        err("segments \(records.count): replaced \(replaced), kept Apple's \(kept), not sent \(notSent), dropped \(count { $0 == .dropped }), failed \(failed), unfinished at stop \(count { $0 == .timedOut })")
        var reasons: [String: Int] = [:]
        for record in records {
            switch record.disposition {
            case .kept(let reason): reasons["kept: \(reason.rawValue)", default: 0] += 1
            case .notSent(let reason): reasons["not sent: \(reason)", default: 0] += 1
            default: break
            }
        }
        for (reason, number) in reasons.sorted(by: { $0.key < $1.key }) { err("  \(reason): \(number)") }

        let statistics = report.statistics
        err(String(
            format: "requests %d (mean %.2f s each), dropped %d, failed %d, silent pieces left out of an answer %d",
            statistics.requests, statistics.meanRequestSeconds, statistics.dropped, statistics.failed,
            statistics.silentPiecesLeftOut
        ))
        let delays = records.compactMap(\.delay).sorted()
        if !delays.isEmpty {
            err(String(
                format: "delay from the end of the speech to the rewritten text: median %.2f s, p90 %.2f s, max %.2f s",
                delays[delays.count / 2], delays[min(delays.count - 1, Int(Double(delays.count) * 0.9))], delays.last ?? 0
            ))
        }
        let ratios = records.compactMap(\.lengthRatio).sorted()
        if !ratios.isEmpty {
            err(String(
                format: "length ratio (Whisper / Apple) over %d answers: min %.2f, median %.2f, max %.2f",
                ratios.count, ratios.first ?? 0, ratios[ratios.count / 2], ratios.last ?? 0
            ))
        }
        if let usage {
            err(String(
                format: "server: %.1f s of processor time after the first sample (%.1f%% of one core over the run; %.1f s in all, with its start), peak memory %d MB, %d samples",
                usage.lastCPUSeconds - usage.firstCPUSeconds, usage.busyShare * 100, usage.lastCPUSeconds, usage.peakMegabytes, usage.samples
            ))
        }
        err(String(format: "Stop took %.2f s (it waits for outstanding rewrites, up to 4 s)", stopSeconds))

        let visible = filtered.filter { !$0.isHidden }
        let refined = visible.filter { $0.segment.refinement != nil }.count
        err("transcript: \(visible.count) visible segment(s), \(refined) written by Whisper")
        for interval in [10.0, 30.0] { err(correctionCost(report, filtered: filtered, askingEvery: interval)) }

        guard !expectedTerms.isEmpty else { return }
        let apple = visible.map(\.segment.recognizedText).joined(separator: " ")
        let final = visible.map(\.segment.text).joined(separator: " ")
        var appleFound = 0
        var finalFound = 0
        var appleMissed: [String] = []
        var finalMissed: [String] = []
        for term in expectedTerms {
            let before = SpeechText.occurrences(of: term, in: apple)
            let after = SpeechText.occurrences(of: term, in: final)
            appleFound += before
            finalFound += after
            if before == 0 { appleMissed.append(term) }
            if after == 0 { finalMissed.append(term) }
        }
        err("terms written right, every occurrence counted (\(expectedTerms.count) distinct terms asked for): Apple's text \(appleFound), final text \(finalFound)")
        err("  distinct terms absent from Apple's text: \(appleMissed.isEmpty ? "none" : appleMissed.joined(separator: ", "))")
        err("  distinct terms absent from the final text: \(finalMissed.isEmpty ? "none" : finalMissed.joined(separator: ", "))")
    }
}
