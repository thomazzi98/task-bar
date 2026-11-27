import Foundation
import Testing
@testable import TaskBarCore

@Suite("Meeting summary")
struct MeetingSummaryTests {
    private let utc = TimeZone(identifier: "UTC") ?? .gmt

    private let english = """
    ## Summary

    The team agreed to ship on Friday.

    ## Decisions
    - Ship on Friday

    ## Action items
    - [ ] **Me**: Send the revised contract (due: 2026-12-04) [12:34]
    - [ ] **Ana**: Book the demo room [1:02:03]
    - [x] Update the roadmap
    - [ ] **Bob**: Check the invoice with **finance** (due: next week)

    ## Open questions
    - [ ] Who owns the migration?

    ## Insights and risks
    - Timeline is tight
    """

    // MARK: Headings

    @Test func theHeadingsExistInBothLanguagesInOrder() {
        #expect(MeetingSummaryHeadings.headings(for: .englishUS) == [
            "Summary", "Decisions", "Action items", "Open questions", "Insights and risks", "Approach and next steps"
        ])
        #expect(MeetingSummaryHeadings.headings(for: .portugueseBrazil) == [
            "Resumo", "Decisões", "Itens de ação", "Perguntas em aberto", "Insights e riscos", "Abordagem e próximos passos"
        ])
        for language in MeetingLanguage.allCases {
            #expect(MeetingSummaryHeadings.headings(for: language).count == 6)
        }
    }

    // MARK: Action items

    @Test func readsEveryPartOfAnActionItem() {
        let items = MeetingSummaryParser.actionItems(in: english)
        #expect(items.count == 4)
        #expect(items[0] == MeetingActionItem(
            owner: "Me", title: "Send the revised contract", due: "2026-12-04", time: "12:34", isMine: true
        ))
        #expect(items[1] == MeetingActionItem(owner: "Ana", title: "Book the demo room", due: nil, time: "1:02:03", isMine: false))
    }

    @Test func aLineWithoutAnOwnerOrExtrasIsJustATitle() {
        let item = MeetingSummaryParser.actionItems(in: english)[2]
        #expect(item == MeetingActionItem(owner: nil, title: "Update the roadmap", due: nil, time: nil, isMine: false))
    }

    @Test func inlineMarkdownIsStrippedFromTheTitle() {
        let item = MeetingSummaryParser.actionItems(in: english)[3]
        #expect(item.owner == "Bob")
        #expect(item.title == "Check the invoice with finance")
        #expect(item.due == "next week")

        let formatted = MeetingSummaryParser.actionItems(in: """
        ## Action items
        - [ ] **Ana**: Review `config.yml` and the [spec](https://example.com/spec)
        """)
        #expect(formatted.first?.title == "Review config.yml and the spec")
    }

    @Test func itStopsAtTheNextLevelTwoHeading() {
        let items = MeetingSummaryParser.actionItems(in: english)
        #expect(!items.contains { $0.title.contains("migration") })
    }

    @Test func readsTheHeadingInPortuguese() {
        let items = MeetingSummaryParser.actionItems(in: """
        ## Resumo

        Reunião curta.

        ## Itens de ação
        - [ ] **Eu**: Enviar a proposta (due: 2026-12-04) [05:10]
        - [ ] **Carla**: Marcar a demonstração

        ## Perguntas em aberto
        - [ ] Quem cuida da migração?
        """)
        #expect(items.count == 2)
        #expect(items[0].isMine)
        #expect(items[0].owner == "Eu")
        #expect(items[0].time == "05:10")
        #expect(items[0].due == "2026-12-04")
        #expect(items[1].owner == "Carla")
        #expect(!items[1].isMine)
    }

    @Test func theHeadingMatchIgnoresCaseAndAccents() {
        for heading in ["ITENS DE AÇÃO", "itens de acao", "Action Items", "action ITEMS", "**Action items**", "Action items:"] {
            let items = MeetingSummaryParser.actionItems(in: "# Title\n\n## Other\n- [ ] not mine\n\n## \(heading)\n- [ ] counted\n")
            #expect(items.map(\.title) == ["counted"], "heading: \(heading)")
        }
    }

    @Test func withoutTheHeadingEveryCheckboxCounts() {
        let items = MeetingSummaryParser.actionItems(in: """
        Notes from the call.

        - [ ] **Me**: first
        - a plain bullet
        - [x] second
        """)
        #expect(items.map(\.title) == ["first", "second"])
        #expect(items[0].isMine)
    }

    @Test func aWrappingCodeFenceIsIgnored() {
        let fenced = "```markdown\n" + english + "\n```"
        #expect(MeetingSummaryParser.actionItems(in: fenced) == MeetingSummaryParser.actionItems(in: english))
        #expect(MeetingSummaryParser.actionItems(in: fenced).count == 4)
    }

    @Test func aLoneDashUnderTheHeadingMeansNothing() {
        #expect(MeetingSummaryParser.actionItems(in: "## Action items\n-\n\n## Open questions\n- [ ] A question?").isEmpty)
        #expect(MeetingSummaryParser.actionItems(in: "## Itens de ação\n- \n").isEmpty)
        #expect(MeetingSummaryParser.actionItems(in: "## Action items\n\n").isEmpty)
        // Under the heading, only that section counts, even if a checkbox appears elsewhere.
        #expect(MeetingSummaryParser.actionItems(in: "## Action items\n-\n\n## Decisions\n- [ ] stray").isEmpty)
    }

    @Test func aLineThatIgnoresTheFormatBecomesTheTitleWhole() {
        let items = MeetingSummaryParser.actionItems(in: """
        ## Action items
        - [ ] Ana will think about it, maybe: no deadline
        - [ ] Follow up (due soon) with the team
        - [ ] Call back [soon]
        """)
        #expect(items.map(\.title) == [
            "Ana will think about it, maybe: no deadline",
            "Follow up (due soon) with the team",
            "Call back [soon]"
        ])
        #expect(items.allSatisfy { $0.owner == nil && $0.due == nil && $0.time == nil && !$0.isMine })
    }

    @Test func theOwnerMayCarryItsColonInsideTheBold() {
        let item = MeetingSummaryParser.actionItems(in: "## Action items\n- [ ] **Ana:** book the room").first
        #expect(item?.owner == "Ana")
        #expect(item?.title == "book the room")
    }

    @Test func theDueDateAndTheTimeMayComeInEitherOrder() {
        let items = MeetingSummaryParser.actionItems(in: """
        ## Action items
        - [ ] **Ana**: ship it [12:34] (due: Friday)
        - [ ] **Ana**: ship it (prazo: sexta) [12:34]
        """)
        #expect(items[0].due == "Friday" && items[0].time == "12:34" && items[0].title == "ship it")
        #expect(items[1].due == "sexta" && items[1].time == "12:34" && items[1].title == "ship it")
    }

    @Test func aTimeThatIsNotAtTheEndIsPartOfTheTitle() {
        let item = MeetingSummaryParser.actionItems(in: "## Action items\n- [ ] Revisit what was said at [12:34] about pricing").first
        #expect(item?.time == nil)
        #expect(item?.title == "Revisit what was said at [12:34] about pricing")
    }

    @Test func ownersAreMineOnlyForMeOrEu() {
        let items = MeetingSummaryParser.actionItems(in: """
        ## Action items
        - [ ] **me**: a
        - [ ] **EU**: b
        - [ ] **Mel**: c
        - [ ] **Emerson**: d
        """)
        #expect(items.map(\.isMine) == [true, true, false, false])
    }

    @Test func emptyInputHasNoItems() {
        #expect(MeetingSummaryParser.actionItems(in: "").isEmpty)
        #expect(MeetingSummaryParser.actionItems(in: "Just a paragraph.").isEmpty)
    }

    // MARK: Preview

    @Test func thePreviewIsTheFirstParagraphUnderTheFirstHeading() {
        #expect(MeetingSummaryParser.preview(of: english) == "The team agreed to ship on Friday.")
    }

    @Test func thePreviewIsPlainText() {
        let text = "## Summary\n\nWe **agreed** to use `Postgres` and read the [plan](https://x.test/plan)."
        #expect(MeetingSummaryParser.preview(of: text) == "We agreed to use Postgres and read the plan.")
    }

    @Test func aMultilineParagraphJoinsIntoOneLine() {
        #expect(MeetingSummaryParser.preview(of: "## Resumo\n\nPrimeira linha\nsegunda linha.\n") == "Primeira linha segunda linha.")
    }

    @Test func thePreviewIsCutAtTheLimitWithAnEllipsis() {
        let long = "## Summary\n\n" + String(repeating: "word ", count: 100)
        let preview = MeetingSummaryParser.preview(of: long)
        #expect(preview.count <= 240)
        #expect(preview.hasSuffix("\u{2026}"))
        #expect(MeetingSummaryParser.preview(of: long, limit: 20).count <= 20)
        #expect(MeetingSummaryParser.preview(of: "## S\n\nshort", limit: 240) == "short")
    }

    @Test func aDocumentTitleAndDateAreNotThePreview() {
        let document = MeetingSummaryParser.document(title: "Weekly sync", startedAt: referenceDate, timeZone: utc, body: english)
        #expect(MeetingSummaryParser.preview(of: document) == "The team agreed to ship on Friday.")
    }

    @Test func aSectionWithoutTextGivesAnEmptyPreviewInsteadOfBorrowingTheNext() {
        #expect(MeetingSummaryParser.preview(of: "## Summary\n\n## Decisions\n\nShip it.\n") == "")
        #expect(MeetingSummaryParser.preview(of: "") == "")
    }

    @Test func aBulletUnderTheHeadingWillDoWhenThereIsNoParagraph() {
        #expect(MeetingSummaryParser.preview(of: "## Resumo\n- Fechamos o escopo\n- Outro ponto") == "Fechamos o escopo")
    }

    @Test func thePreviewWorksWithoutAnyHeading() {
        #expect(MeetingSummaryParser.preview(of: "Just some text.\n\nMore.") == "Just some text.")
    }

    // MARK: Document

    @Test func theDocumentHasATitleADateAndTheBody() {
        let document = MeetingSummaryParser.document(
            title: "Weekly sync", startedAt: referenceDate, timeZone: utc, body: "## Summary\n\nAll good.\n\n"
        )
        #expect(document == "# Weekly sync\n\n_2026-11-18 11:06_\n\n## Summary\n\nAll good.\n")
    }

    @Test func theDocumentStripsAFenceTheModelWrappedItIn() {
        let document = MeetingSummaryParser.document(
            title: "T", startedAt: referenceDate, timeZone: utc, body: "```markdown\n## Summary\n\nAll good.\n```"
        )
        #expect(document == "# T\n\n_2026-11-18 11:06_\n\n## Summary\n\nAll good.\n")
    }

    @Test func theDocumentTitleIsOneLine() {
        let document = MeetingSummaryParser.document(
            title: "Line one\nline two", startedAt: referenceDate, timeZone: utc, body: "x"
        )
        #expect(document.hasPrefix("# Line one line two\n\n"))
        #expect(MeetingSummaryParser.document(title: " ", startedAt: referenceDate, timeZone: utc, body: "x").hasPrefix("# Meeting\n"))
    }

    @Test func theActionItemsSurviveTheRoundTripThroughTheDocument() {
        let document = MeetingSummaryParser.document(title: "Weekly sync", startedAt: referenceDate, timeZone: utc, body: english)
        #expect(MeetingSummaryParser.actionItems(in: document) == MeetingSummaryParser.actionItems(in: english))
    }
}
