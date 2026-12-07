import AppKit
import Foundation
import TaskBarCore

/// Sample meetings for the snapshot scenes of the Meetings tab. Everything goes through the view
/// model's own entry points and the scratch folders of the renderer, never the real home folder.
extension DemoData {
    /// The presets of the preset scenes and the setup form. Saved through the real intent, into the
    /// renderer's scratch support folder.
    static func installMeetingPresets(in environment: AppEnvironment) {
        let meetings = environment.meetings
        meetings.savePreset(MeetingPreset(
            id: Self.clientCallPresetID,
            name: "Client call",
            instructions: "I am the product lead on this account. Keep answers in the client's own words. Flag anything that sounds like a commitment on price or dates.",
            answerStyle: "Two short sentences, the number first. Bullets only when I ask for a list.",
            glossary: "ARR: annual recurring revenue\nSLA: service level agreement\nAcme: our largest client",
            userName: "Rafael",
            userRole: "Product lead",
            otherPartyName: "Marina Costa",
            files: [PresetFile(name: "Acme pricing.pdf", storedPath: "Meeting Presets/preview/Acme pricing.pdf")]
        ))
        meetings.savePreset(MeetingPreset(
            name: "1:1 with my manager",
            instructions: "Help me remember what was agreed and what I owe. Do not draft messages unless I ask.",
            language: .portugueseBrazil,
            otherPartyName: "Camila"
        ))
        meetings.savePreset(MeetingPreset(
            name: "Design review",
            instructions: "Note every decision about the flow, and who has to change what.",
            allowsWebSearch: true
        ))
    }

    static let clientCallPresetID = UUID(uuidString: "5A1C0E00-0000-4000-8000-000000000001") ?? UUID()

    /// The link the remote view's scenes show: a made-up address and token.
    static let remoteLink = RemoteLink.url(address: "192.168.0.12", port: 51234, token: "7wd3mk0pq8vz1hy4nbxte5gfja")

    /// A Mac that has never recorded: the microphone is allowed, and everything else is still to be
    /// asked, downloaded or signed in.
    static let firstRunPreflight = PreflightInputs(
        microphone: .allowed, macAudio: .untested, speechModel: .notInstalled, language: .portugueseBrazil,
        claudePath: "~/.local/bin/claude", screen: .notAllowed, claudeSignIn: .signedOut
    )

    /// The same Mac a moment later, with the speech model on its way.
    static let downloadingPreflight = PreflightInputs(
        microphone: .allowed, macAudio: .untested, speechModel: .downloading(0.42), language: .portugueseBrazil,
        claudePath: "~/.local/bin/claude", screen: .notAllowed, claudeSignIn: .signedIn
    )

    /// The height the card needs for the rows of `inputs`.
    static func preflightHeight(_ inputs: PreflightInputs) -> CGFloat {
        CGFloat(MeetingPreflight.height(of: MeetingPreflight.items(for: inputs)))
    }

    /// The tab's list: four meetings over four days, one in Portuguese and one cut short.
    func installMeetingLibrary(in environment: AppEnvironment, now: Date = Date()) {
        let entries = Self.sampleMeetings(in: environment, now: now)
        resetScreenRecording(in: environment)
        environment.meetings.applyPreview(phase: .idle, title: "", elapsed: 0)
        environment.meetings.applyPreviewHistory(entries)
        environment.meetings.recoveredMeetingIDs = []
        environment.meetings.applyPreviewDetail(Self.designReviewDetail(for: entries[0], in: environment), for: entries[0])
        environment.meetings.applyPreviewDetail(Self.interruptedDetail(), for: entries[1])
        environment.meetings.draft.title = "Client call: Acme renewal"
        showMeetingsHome(in: environment)
    }

    /// The list, with nothing opened.
    func showMeetingsHome(in environment: AppEnvironment) {
        environment.meetings.applyPreviewNavigation()
        environment.meetings.selectMeeting(nil)
    }

    /// The detail of a sample meeting (the first unless `index` says otherwise), on one of its segments.
    func showMeetingDetail(
        in environment: AppEnvironment,
        index: Int = 0,
        segment: MeetingDetailSegment,
        choosingItems: Bool = false
    ) {
        let history = environment.meetings.history
        guard history.indices.contains(index) else { return }
        environment.meetings.applyPreviewNavigation(segment: segment, choosingItems: choosingItems)
        environment.meetings.selectMeeting(history[index].id)
    }

    /// The start card with its setup open and filled in, the way someone preparing a client call
    /// would leave it.
    func showMeetingSetup(in environment: AppEnvironment) {
        let meetings = environment.meetings
        showMeetingsHome(in: environment)
        meetings.applyPreviewNavigation(setupExpanded: true)
        meetings.draft = MeetingDraft(
            title: "Client call: Acme renewal",
            presetID: Self.clientCallPresetID,
            language: .englishUS,
            otherParty: "Marina Costa (Acme)",
            extraContext: "The renewal is due on 15 December. They asked for 10% off last time and we offered 5%.",
            continuesFrom: environment.meetings.history.first { $0.meeting.title == "Client call: Acme kickoff" }.map {
                MeetingContinuation.reference(to: $0.meeting, folderName: $0.folder.name)
            }
        )
        meetings.addDraftFiles([
            URL(fileURLWithPath: "/tmp/preview/Acme pricing.pdf"),
            URL(fileURLWithPath: "/tmp/preview/Renewal terms.docx")
        ])
    }

    // MARK: Sample meetings

    private static func sampleMeetings(in environment: AppEnvironment, now: Date) -> [MeetingEntry] {
        let calendar = Calendar.current
        func start(daysAgo: Int, _ hour: Int, _ minute: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        let root = environment.paths.supportDirectory.appendingPathComponent("preview-meetings", isDirectory: true)
        func folder(_ name: String) -> MeetingFolder {
            MeetingFolder(url: root.appendingPathComponent(name, isDirectory: true))
        }

        var kickoff = Meeting(
            title: "Design review: kickoff",
            startedAt: start(daysAgo: 9, 11, 0),
            state: .summarized,
            otherPartyName: "Ana",
            transcript: MeetingTranscriptStats(segments: 52, words: 1_700, durationSeconds: 35 * 60)
        )
        kickoff.summary = MeetingSummaryInfo(
            generatedAt: now,
            preview: "The team scoped the new onboarding flow: three screens, one API change. Ana owns the copy.",
            actionItemCount: 2
        )
        let acme = Meeting(
            title: "Client call: Acme kickoff",
            startedAt: start(daysAgo: 12, 14, 0),
            state: .summarized,
            otherPartyName: "Marina Costa",
            transcript: MeetingTranscriptStats(segments: 70, words: 2_400, durationSeconds: 44 * 60),
            summary: MeetingSummaryInfo(
                generatedAt: now,
                preview: "Acme wants the renewal on 15 December with a 10% discount. We offered 5% and a longer term.",
                actionItemCount: 3
            )
        )

        var designReview = Meeting(
            title: "Design review: onboarding",
            startedAt: start(daysAgo: 0, 10, 0),
            state: .summarized,
            otherPartyName: "Ana",
            preset: MeetingPresetReference(id: UUID(), name: "Design review"),
            continuesFrom: MeetingContinuation.reference(to: kickoff, folderName: "2026-11-19 1100 Design review kickoff"),
            agent: MeetingAgentInfo(sessionID: "11111111-2222-4333-8444-555555555555"),
            transcript: MeetingTranscriptStats(segments: 64, words: 2_150, durationSeconds: 42 * 60),
            usage: MeetingUsage(inputTokens: 8_900, outputTokens: 3_500)
        )
        designReview.summary = MeetingSummaryInfo(
            generatedAt: now,
            model: "claude-sonnet-5-5",
            preview: "The team agreed to scope idempotency keys per customer and to keep them for 24 hours. Ana will confirm whether refunds are covered, and the rollout waits for her answer.",
            actionItemCount: 3
        )

        var weekly = Meeting(
            title: "Weekly sync",
            startedAt: start(daysAgo: 5, 15, 0),
            state: .summarized,
            transcript: MeetingTranscriptStats(segments: 40, words: 1_300, durationSeconds: 31 * 60)
        )
        weekly.summary = MeetingSummaryInfo(
            generatedAt: now,
            preview: "December's roadmap is set: payments first, then onboarding. Hiring for the second backend role opens next week.",
            actionItemCount: 2
        )

        var planning = Meeting(
            title: "Planejamento do trimestre",
            startedAt: start(daysAgo: 3, 9, 30),
            state: .summarized,
            spokenLanguage: .portugueseBrazil,
            otherPartyName: "Marina",
            transcript: MeetingTranscriptStats(segments: 88, words: 3_020, durationSeconds: 58 * 60)
        )
        planning.summary = MeetingSummaryInfo(
            generatedAt: now,
            preview: "A equipe fechou as prioridades do trimestre: primeiro a renovação dos contratos, depois o painel de cobrança. Marina fica de validar o orçamento até sexta.",
            actionItemCount: 4
        )

        let interrupted = Meeting(
            title: "1:1 with Bruno",
            startedAt: start(daysAgo: 1, 16, 0),
            state: .interrupted,
            transcript: MeetingTranscriptStats(segments: 30, words: 760, durationSeconds: 24 * 60)
        )

        return [
            MeetingEntry(folder: folder("2026-11-28 1000 Design review"), meeting: designReview),
            MeetingEntry(folder: folder("2026-11-27 1600 1-1 with Bruno"), meeting: interrupted),
            MeetingEntry(folder: folder("2026-11-25 0930 Planejamento do trimestre"), meeting: planning),
            MeetingEntry(folder: folder("2026-11-23 1500 Weekly sync"), meeting: weekly),
            MeetingEntry(folder: folder("2026-11-19 1100 Design review kickoff"), meeting: kickoff),
            MeetingEntry(folder: folder("2026-11-16 1400 Client call Acme kickoff"), meeting: acme)
        ]
    }

    /// What the detail of the first meeting reads from its folder: a summary with action items, a
    /// short conversation, and three questions, one with a screenshot.
    static func designReviewDetail(for entry: MeetingEntry, in environment: AppEnvironment) -> MeetingDetail {
        let body = """
        ## Summary

        The team reviewed the new onboarding flow with Ana and agreed to scope idempotency keys per customer and keep them for 24 hours. Refund handling is still open, and the rollout waits for Ana's answer.

        ## Decisions

        - Idempotency keys are unique per customer, not global.
        - Keys expire after 24 hours; a retry after that creates a new charge.
        - The web checkout is the only client that sends keys at launch.

        ## Action items

        - [ ] **Me**: Send the revised onboarding spec to Ana (due: 2026-12-04) [12:34]
        - [ ] **Ana**: Confirm whether refunds are covered by the same key [31:05]
        - [ ] **Me**: Add the 24-hour expiry to the API docs [38:20]

        ## Open questions

        - Does the key also cover refunds?
        - Who owns the retry policy of the mobile apps?

        ## Insights and risks

        - A client that retries after a day can double charge if it assumes the key never expires.
        """
        let document = MeetingSummaryParser.document(
            title: entry.meeting.title, startedAt: entry.meeting.startedAt, timeZone: .current, body: body
        )

        func turn(_ speaker: MeetingSpeaker, _ start: TimeInterval, _ text: String) -> SpeakerTurn {
            SpeakerTurn(
                speaker: speaker, start: start, end: start + 6, text: text,
                segmentIDs: ["\(speaker.rawValue)-\(Int(start))"], isPending: false, id: "\(speaker.rawValue)-\(Int(start))"
            )
        }
        let turns = [
            turn(.them, 12, "Thanks for joining. Let's start with the onboarding flow, I only have thirty minutes."),
            turn(.me, 20, "Sure. The main change is the idempotency key on the charge request."),
            turn(.them, 65, "So the key is scoped per customer, right?"),
            turn(.me, 72, "Yes, per customer, not global."),
            turn(.them, 160, "And what happens if the client retries after a day?"),
            turn(.me, 168, "Good question, let me check. I believe it creates a new charge after 24 hours."),
            turn(.them, 245, "Okay. Does the same key cover refunds too?"),
            turn(.me, 255, "I don't know yet. I'll find out and send it to you."),
            turn(.them, 330, "Perfect. Then we can ship the web checkout first and wait on refunds.")
        ]

        let screenshot = writeSampleScreenshot(in: entry.folder)
        let answers = [
            MeetingQAItem(
                id: "qa-0", askedAt: 68, title: "Answer",
                text: "**Yes: a retry with the same key returns the original charge for 24 hours.**\n\n- Keys are unique per customer, not global.\n- After 24 h the same key creates a new charge."
            ),
            MeetingQAItem(
                id: "qa-1", askedAt: 190, title: "Question", question: "Which customers use keys today?",
                text: "**Only the web checkout, since March.** The mobile apps do not send a key yet."
            ),
            MeetingQAItem(
                id: "qa-2", askedAt: 2_467, title: "Screen", question: "What does this chart show?",
                screenshotPath: screenshot,
                text: "**Retries per day, which peak on Mondays.**\n\n- About 4% of charges are retried.\n- Most retries come from the mobile apps."
            )
        ]
        return MeetingDetail(
            summaryDocument: document,
            actionItems: MeetingSummaryParser.actionItems(in: body),
            turns: turns,
            names: SpeakerNames(me: "Me", them: "Ana"),
            answers: answers
        )
    }

    /// A meeting that was cut short: its transcript up to then, and no summary.
    private static func interruptedDetail() -> MeetingDetail {
        func turn(_ speaker: MeetingSpeaker, _ start: TimeInterval, _ text: String) -> SpeakerTurn {
            SpeakerTurn(
                speaker: speaker, start: start, end: start + 6, text: text,
                segmentIDs: ["\(speaker.rawValue)-\(Int(start))"], isPending: false, id: "\(speaker.rawValue)-\(Int(start))"
            )
        }
        return MeetingDetail(
            turns: [
                turn(.them, 8, "How did the on-call week go?"),
                turn(.me, 14, "Quiet, mostly. One alert on Tuesday that turned out to be a flaky check."),
                turn(.them, 40, "Good. Let's talk about the promotion packet next.")
            ],
            names: SpeakerNames(me: "Me", them: "Them")
        )
    }

    /// Draws a small bar chart into the meeting's `screenshots` folder and returns its relative path.
    private static func writeSampleScreenshot(in folder: MeetingFolder) -> String? {
        let relative = "screenshots/001-00h41m07.jpg"
        let size = NSSize(width: 640, height: 400)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor(calibratedWhite: 0.97, alpha: 1).setFill()
            rect.fill()
            let heights: [CGFloat] = [120, 150, 310, 180, 140, 90, 60]
            for (index, height) in heights.enumerated() {
                NSColor.systemBlue.withAlphaComponent(index == 2 ? 1 : 0.55).setFill()
                NSBezierPath(
                    roundedRect: NSRect(x: 60 + CGFloat(index) * 78, y: 50, width: 52, height: height),
                    xRadius: 4, yRadius: 4
                ).fill()
            }
            return true
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder.screenshotsDirectory, withIntermediateDirectories: true)
            try jpeg.write(to: folder.resolve(relativePath: relative))
            return relative
        } catch {
            return nil
        }
    }
}
