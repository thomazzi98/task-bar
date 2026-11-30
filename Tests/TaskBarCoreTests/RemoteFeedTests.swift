import Foundation
import Testing
@testable import TaskBarCore

@Suite("Remote view: answers and what the page is told")
struct RemoteFeedTests {
    private func answer(
        _ id: String, text: String = "", state: RemoteAnswer.State = .streaming, activity: String? = nil, kind: String = "Answer"
    ) -> RemoteAnswer {
        RemoteAnswer(id: id, kind: kind, asked: "What about renewals?", at: "12:47", text: text, state: state, activity: activity)
    }

    private func object(_ json: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    // MARK: From a card

    @Test func aCardBecomesAnAnswerWithOnlyWhatThePhoneNeeds() throws {
        var card = AnswerCard(action: .answerLastQuestion, question: "  What is the price?  ", askedAt: 767)
        card.apply(.answer("**Yes**: we can do it."))
        let answer = RemoteAnswer(card: card)
        #expect(answer.id == card.id.uuidString)
        #expect(answer.kind == "Answer")
        #expect(answer.isSpoken)
        #expect(answer.asked == "What is the price?")
        #expect(answer.at == "12:47")
        #expect(answer.text == "Yes: we can do it.")
        #expect(answer.state == .streaming)

        // Nothing else of the card is in what is sent: no usage, no screenshot path, no model.
        var full = card
        full.screenshotPath = "screenshots/secret-name.jpg"
        full.model = "claude-haiku-5-5"
        full.usage = ClaudeTurnUsage(inputTokens: 1, outputTokens: 1, cacheReadTokens: 0, cacheWriteTokens: 0, costUSD: 0.01)
        let json = RemoteEvent.answer(RemoteAnswer(card: full)).json
        #expect(!json.contains("secret-name"))
        #expect(!json.contains("haiku"))
        #expect(!json.contains("usage"))
    }

    @Test func onlyAnswerAndSayNextAreSetApartAsSpoken() {
        func spoken(_ action: MeetingAction) -> Bool { RemoteAnswer(card: AnswerCard(action: action, askedAt: 0)).isSpoken }
        #expect(spoken(.answerLastQuestion))
        #expect(spoken(.whatToSayNow))
        #expect(!spoken(.recap(minutes: 5)))
        #expect(!spoken(.explain))
        #expect(!spoken(.actionItemsSoFar))
        #expect(!spoken(.question("Why?")))
        #expect(!spoken(.screenshot(question: nil)))
        #expect(RemoteAnswer(card: AnswerCard(action: .whatToSayNow, askedAt: 0)).kind == "Say next")
    }

    @Test func aFailureIsOneOfAFewFixedSentencesAndAnActivityOnlyWhileItRuns() {
        var failing = AnswerCard(action: .explain, askedAt: 5)
        failing.apply(.activity("Reading a file"))
        #expect(RemoteAnswer(card: failing).activity == "Reading a file")
        failing.fail("Claude Code is not signed in. Run `claude` in a terminal and sign in.")
        let failed = RemoteAnswer(card: failing)
        #expect(failed.state == .failed)
        #expect(failed.failure == "Claude Code is not signed in on the Mac.")
        #expect(failed.activity == nil)
    }

    @Test func theMacsOwnWordsAboutAFailureNeverReachThePhone() {
        // What the command-line tool says can hold a request id, a path or an error from the system.
        let details = [
            "Claude Code stopped unexpectedly: spawn /Users/rafael/bin/claude ENOENT (req_011CXyz)",
            "API Error: 400 {\"request_id\":\"req_abc123\"} while reading /Users/rafael/Documents/contract.pdf",
            "Could not read screenshots/secret-name.jpg",
            ""
        ]
        for detail in details {
            var card = AnswerCard(action: .explain, askedAt: 0)
            card.fail(detail)
            let answer = RemoteAnswer(card: card)
            #expect(answer.failure == "The assistant could not answer.")
            let json = RemoteEvent.answer(answer).json
            for secret in ["req_", "/Users", "secret-name", "ENOENT"] { #expect(!json.contains(secret), "\(secret)") }
        }
    }

    @Test func eachCaseThatHelpsThePersonHasItsOwnFixedSentence() {
        func sentence(_ message: String) -> String { RemoteAnswer.failureSentence(for: message) }
        // The words the Mac's own code writes for these two (the sign-in message is the session's).
        #expect(sentence("Claude Code is not signed in. Run `claude` in a terminal and sign in.") == "Claude Code is not signed in on the Mac.")
        #expect(sentence(ClaudeSessionError.notLoggedIn.errorDescription ?? "") == "Claude Code is not signed in on the Mac.")
        #expect(sentence(ClaudeSessionError.rateLimited(resetsAt: nil).errorDescription ?? "") == "Claude's usage limit is reached.")
        // The time the limit resets at stays on the Mac.
        let resets = ClaudeSessionError.rateLimited(resetsAt: Date(timeIntervalSince1970: 1_800_000_000)).errorDescription ?? ""
        #expect(sentence(resets) == "Claude's usage limit is reached.")
        // Everything else, whatever it says.
        let others: [ClaudeSessionError] = [.overloaded, .interrupted, .timedOut, .processFailed("exit 1"), .failed("model not found: claude-x")]
        for error in others { #expect(sentence(error.errorDescription ?? "") == "The assistant could not answer.") }
        #expect(sentence("Claude Code is not installed on this Mac. The meeting is still transcribed.") == "The assistant could not answer.")
        // Case does not matter, and a detail that happens to mention a case does not leak into the sentence.
        #expect(sentence("NOT SIGNED IN") == "Claude Code is not signed in on the Mac.")
        #expect(!sentence("Usage limit hit for key sk-ant-123").contains("sk-ant"))
    }

    @Test func aBlankQuestionIsNoQuestion() {
        #expect(RemoteAnswer(card: AnswerCard(action: .question(" "), question: "   ", askedAt: 0)).asked == nil)
        #expect(RemoteAnswer(card: AnswerCard(action: .recap(minutes: nil), askedAt: 0)).asked == nil)
    }

    @Test func aRunawayAnswerIsCutAndAPrefixStaysAPrefix() {
        var card = AnswerCard(action: .explain, askedAt: 0)
        card.apply(.answer(String(repeating: "a", count: RemoteAnswer.maxCharacters + 500)))
        let long = RemoteAnswer(card: card)
        #expect(long.text.count == RemoteAnswer.maxCharacters)
        card.apply(.answer(String(repeating: "a", count: RemoteAnswer.maxCharacters + 900)))
        #expect(RemoteAnswer(card: card).text == long.text)
    }

    // MARK: Markdown as plain text

    @Test func markdownBecomesPlainTextThatKeepsItsShape() {
        let markdown = """
        ## Where we are

        The **renewal** is on `15 December`, see [the terms](https://example.com/terms).

        - Acme asked for 10%
        - We offered 5%
          - and a longer term
        1. First
        - [ ] **Rafael**: send the quote
        - [x] done

        ---
        > quoted
        """
        #expect(RemoteText.plain(markdown) == """
        Where we are

        The renewal is on 15 December, see the terms.

        \u{2022} Acme asked for 10%
        \u{2022} We offered 5%
          \u{2022} and a longer term
        1. First
        \u{2610} Rafael: send the quote
        \u{2611} done

        quoted
        """)
    }

    @Test func codeIsKeptAsItWasWritten() {
        #expect(RemoteText.plain("Run:\n```sh\n  make  install\n```\nDone") == "Run:\n  make  install\nDone")
    }

    @Test func blankRunsCollapseAndTheEndsAreTrimmed() {
        #expect(RemoteText.plain("\n\nOne\n\n\n\nTwo\n\n") == "One\n\nTwo")
        #expect(RemoteText.plain("") == "")
    }

    @Test func markupInAnAnswerIsLeftAsTextForThePageToShowAsText() {
        let hostile = "<img src=x onerror=alert(1)> <script>alert(2)</script>"
        #expect(RemoteText.plain(hostile) == hostile)
    }

    // MARK: What changed, as events

    @Test func aFirstUpdateIsAnEventPerAnswerAndTheSnapshotHasThemAll() {
        var feed = RemoteFeed()
        let events = feed.update(with: [answer("a", text: "One", state: .done), answer("b", text: "Two")])
        #expect(events == [.answer(answer("a", text: "One", state: .done)), .answer(answer("b", text: "Two"))])
        #expect(feed.snapshot == .snapshot(feed.answers))
        #expect(feed.answers.count == 2)
    }

    @Test func textThatOnlyGrowsIsADelta() {
        var feed = RemoteFeed()
        _ = feed.update(with: [answer("a", text: "Hello")])
        let events = feed.update(with: [answer("a", text: "Hello, world")])
        #expect(events == [.delta(id: "a", from: 5, text: ", world")])
    }

    @Test func aChangeInStateOrActivityIsTheWholeAnswer() {
        var feed = RemoteFeed()
        _ = feed.update(with: [answer("a", text: "Hello")])
        #expect(feed.update(with: [answer("a", text: "Hello", activity: "Reading a file")]) == [.answer(answer("a", text: "Hello", activity: "Reading a file"))])
        // The text grew and the state changed at once: whole, not a delta that would lose the state.
        #expect(feed.update(with: [answer("a", text: "Hello!", state: .done)]) == [.answer(answer("a", text: "Hello!", state: .done))])
    }

    @Test func textThatDidNotJustGrowIsTheWholeAnswer() {
        var feed = RemoteFeed()
        _ = feed.update(with: [answer("a", text: "Searching the files for it")])
        // The visible text restarts after a tool turn.
        #expect(feed.update(with: [answer("a", text: "Found it")]) == [.answer(answer("a", text: "Found it"))])
        // Text that got shorter (an unfinished emphasis marker went away).
        #expect(feed.update(with: [answer("a", text: "Found")]) == [.answer(answer("a", text: "Found"))])
        // Text that is longer but did not start the same way.
        #expect(feed.update(with: [answer("a", text: "Looked it up")]) == [.answer(answer("a", text: "Looked it up"))])
    }

    @Test func nothingChangedIsNothingToSend() {
        var feed = RemoteFeed()
        _ = feed.update(with: [answer("a", text: "Hello")])
        #expect(feed.update(with: [answer("a", text: "Hello")]).isEmpty)
        var empty = RemoteFeed()
        #expect(empty.update(with: []).isEmpty)
    }

    @Test func aNewAnswerAfterAChangeIsBothInOrder() {
        var feed = RemoteFeed()
        _ = feed.update(with: [answer("a", text: "Hello")])
        let events = feed.update(with: [answer("a", text: "Hello", state: .done), answer("b")])
        #expect(events == [.answer(answer("a", text: "Hello", state: .done)), .answer(answer("b"))])
    }

    @Test func aListThatDoesNotJustGrowIsAFreshSnapshot() {
        var feed = RemoteFeed()
        _ = feed.update(with: [answer("a"), answer("b")])
        #expect(feed.update(with: [answer("b")]) == [.snapshot([answer("b")])])
        #expect(feed.update(with: []) == [.snapshot([])])
        _ = feed.update(with: [answer("a"), answer("b")])
        #expect(feed.update(with: [answer("b"), answer("a")]) == [.snapshot([answer("b"), answer("a")])])
    }

    @Test func onlyTheLatestAnswersAreKept() {
        var feed = RemoteFeed()
        let many = (0..<(RemoteFeed.maxAnswers + 5)).map { answer("id\($0)", state: .done) }
        _ = feed.update(with: many)
        #expect(feed.answers.count == RemoteFeed.maxAnswers)
        #expect(feed.answers.last?.id == "id\(RemoteFeed.maxAnswers + 4)")
    }

    // MARK: The first thing a connection is sent

    private func long(_ id: String, count: Int = RemoteAnswer.maxCharacters, character: Character = "x") -> RemoteAnswer {
        let text = String(repeating: character, count: count)
        return RemoteAnswer(id: id, kind: "Answer", asked: text, text: text, state: .done)
    }

    @Test func aSnapshotOfALongMeetingFitsItsBudgetAndKeepsTheNewestAnswers() throws {
        // Forty answers, each a full-length question and a full-length answer: about 1.6 MB.
        let all = (0..<RemoteFeed.maxAnswers).map { long("id\($0)") }
        var feed = RemoteFeed()
        _ = feed.update(with: all)
        #expect(feed.answers.count == RemoteFeed.maxAnswers)

        let event = feed.snapshot
        guard case .snapshot(let sent) = event else { Issue.record("not a snapshot"); return }
        #expect(event.frame.count <= RemoteFeed.snapshotByteBudget)
        // The oldest are the ones left out, and nothing that would have fit was.
        #expect(!sent.isEmpty)
        #expect(sent.count < all.count)
        #expect(sent == Array(all.suffix(sent.count)))
        #expect(RemoteEvent.snapshot(Array(all.suffix(sent.count + 1))).frame.count > RemoteFeed.snapshotByteBudget)
        // The Mac keeps all of them for the readers who were there.
        #expect(feed.answers == all)
    }

    @Test func aMeetingThatFitsIsSentWhole() {
        let few = (0..<10).map { RemoteAnswer(id: "id\($0)", kind: "Answer", asked: "Why?", text: "Because.", state: .done) }
        var feed = RemoteFeed()
        _ = feed.update(with: few)
        #expect(feed.snapshot == .snapshot(few))
        #expect(RemoteFeed().snapshot == .snapshot([]))
    }

    @Test func theListThatReplacesWhatThePageHadIsHeldToTheSameBudget() throws {
        // The forty-first answer pushes the oldest out, which the page is told as a new snapshot to
        // every reader at once: not the place to send more than the first one.
        var feed = RemoteFeed()
        _ = feed.update(with: (0..<RemoteFeed.maxAnswers).map { long("id\($0)") })
        let events = feed.update(with: (1...RemoteFeed.maxAnswers).map { long("id\($0)") })
        let event = try #require(events.first)
        #expect(events.count == 1)
        guard case .snapshot(let sent) = event else { Issue.record("not a snapshot"); return }
        #expect(event.frame.count <= RemoteFeed.snapshotByteBudget)
        #expect(sent.last?.id == "id\(RemoteFeed.maxAnswers)")
    }

    @Test func theNewestAnswerIsKeptEvenWhenItAloneIsOverTheBudgetAndStillFitsWhatAConnectionMayHold() {
        // The page needs the answer being written to apply the words that follow, so it is never
        // left out. Most that one can be: both fields at the cap, every character a control
        // character that JSON writes as six bytes. That is below what `MeetingRemoteServer` lets a
        // connection have waiting (256 KB), with the head and the opening, so it is not cut for it.
        let worst = long("worst", character: "\u{01}")
        var feed = RemoteFeed()
        _ = feed.update(with: [long("older"), worst])
        guard case .snapshot(let sent) = feed.snapshot else { Issue.record("not a snapshot"); return }
        #expect(sent == [worst])
        let bytes = feed.snapshot.frame.count + RemoteResponse.eventStreamHead().count + RemoteEventStream.opening.count
        #expect(bytes > RemoteFeed.snapshotByteBudget)
        #expect(bytes < 256 * 1024)
    }

    @Test func aDeltaIsMeasuredInTheUnitsThePageCounts() {
        // The page's strings count UTF-16 units: an emoji is two.
        var feed = RemoteFeed()
        _ = feed.update(with: [answer("a", text: "Great \u{1F44D}")])
        let events = feed.update(with: [answer("a", text: "Great \u{1F44D} job \u{00E9}")])
        #expect(events == [.delta(id: "a", from: 8, text: " job \u{00E9}")])
        #expect("Great \u{1F44D}".utf16.count == 8)
    }

    @Test func appliedInOrderTheEventsRebuildTheAnswers() {
        // What the page does with them, done here, must give back exactly what the Mac has.
        var feed = RemoteFeed()
        var page: [RemoteAnswer] = []
        func apply(_ events: [RemoteEvent]) {
            for event in events {
                switch event {
                case .snapshot(let all): page = all
                case .answer(let one):
                    if let index = page.firstIndex(where: { $0.id == one.id }) { page[index] = one } else { page.append(one) }
                case .delta(let id, let from, let text):
                    guard let index = page.firstIndex(where: { $0.id == id }), page[index].text.utf16.count == from else {
                        Issue.record("a delta that does not fit")
                        return
                    }
                    page[index].text += text
                case .ended, .ping: break
                }
            }
        }
        let steps: [[RemoteAnswer]] = [
            [answer("a", state: .thinking)],
            [answer("a", text: "The", state: .streaming)],
            [answer("a", text: "The price", state: .streaming)],
            [answer("a", text: "The price is 10 \u{20AC}.", state: .done)],
            [answer("a", text: "The price is 10 \u{20AC}.", state: .done), answer("b", state: .thinking)],
            [answer("a", text: "The price is 10 \u{20AC}.", state: .done), answer("b", text: "\u{1F600} ok", state: .streaming)],
            [answer("a", text: "The price is 10 \u{20AC}.", state: .done), answer("b", text: "\u{1F600} ok then", state: .done)]
        ]
        for step in steps {
            apply(feed.update(with: step))
            #expect(page == step)
        }
    }

    // MARK: The events as sent

    @Test func eachEventHasAFixedNameAndShape() throws {
        let one = answer("a", text: "Hi", state: .done)
        #expect(RemoteEvent.snapshot([one]).name == "snapshot")
        #expect(RemoteEvent.answer(one).name == "answer")
        #expect(RemoteEvent.delta(id: "a", from: 1, text: "x").name == "delta")
        #expect(RemoteEvent.ended(.turnedOff).name == "ended")
        #expect(RemoteEvent.ping.name == "ping")

        let snapshot = try object(RemoteEvent.snapshot([one]).json)
        #expect((snapshot["answers"] as? [[String: Any]])?.count == 1)
        let delta = try object(RemoteEvent.delta(id: "a", from: 5, text: "xyz").json)
        #expect(delta["id"] as? String == "a")
        #expect(delta["from"] as? Int == 5)
        #expect(delta["text"] as? String == "xyz")
        let ended = try object(RemoteEvent.ended(.newLink).json)
        #expect(ended["reason"] as? String == "new-link")
        #expect(ended["message"] as? String == RemoteEndReason.newLink.message)
        let answerJSON = try object(RemoteEvent.answer(one).json)
        #expect(answerJSON["spoken"] as? Bool == false)
        #expect(answerJSON["kind"] as? String == "Answer")
        #expect(answerJSON["state"] as? String == "done")
        #expect(answerJSON["activity"] == nil)
    }

    @Test func hostileTextStaysDataInsideTheFrame() throws {
        // Words said by another person, or written by a model: line breaks that look like the end
        // of an event, markup, a closing script tag.
        let hostile = "a\n\nevent: ended\ndata: {}\n\n</script><img src=x onerror=alert(1)>\u{2028}"
        let frame = String(decoding: RemoteEvent.answer(answer("a", text: hostile)).frame, as: UTF8.self)
        // One event: one blank line, at the end, and exactly one event field.
        #expect(frame.components(separatedBy: "\n\n").count == 2)
        #expect(frame.components(separatedBy: "\n").filter { $0.hasPrefix("event:") }.count == 1)
        // And what the page parses is what was written.
        let json = frame.components(separatedBy: "\n").filter { $0.hasPrefix("data: ") }.map { String($0.dropFirst(6)) }.joined(separator: "\n")
        #expect(try object(json)["text"] as? String == hostile)
    }

    @Test func everyFrameIsOneEventEndingInABlankLine() {
        let events: [RemoteEvent] = [
            .snapshot([answer("a", text: "x\ny")]), .answer(answer("a")), .delta(id: "a", from: 0, text: "a\nb"),
            .ended(.sleep), .ping
        ]
        for event in events {
            let frame = String(decoding: event.frame, as: UTF8.self)
            #expect(frame.hasPrefix("event: \(event.name)\n"))
            #expect(frame.hasSuffix("\n\n"))
            #expect(!frame.dropLast(2).contains("\n\n"))
        }
    }

    @Test func everyEndReasonSaysSomething() {
        for reason in [RemoteEndReason.meetingEnded, .turnedOff, .newLink, .sleep, .networkChanged, .failed] {
            #expect(!reason.message.isEmpty)
        }
    }
}
