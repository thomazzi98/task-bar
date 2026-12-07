import Foundation
import Testing
@testable import TaskBarCore

@Suite("Applying and undoing a rewrite")
struct RewriteRulesTests {
    @Test func aProposalAppliesOnlyToTheTextItWasMadeFrom() {
        #expect(RewriteRules.canApply(original: "fix login", current: "fix login"))
        // One more character, typed while the model worked or while the proposal was shown.
        #expect(!RewriteRules.canApply(original: "fix login", current: "fix login!"))
        #expect(!RewriteRules.canApply(original: "fix login", current: "fix logi"))
        // Words dictated into the field since.
        #expect(!RewriteRules.canApply(original: "fix", current: "fix the login"))
        // Spaces count: the comparison does not guess which changes the person meant.
        #expect(!RewriteRules.canApply(original: "fix login", current: "fix login "))
    }

    @Test func aFieldThatWasClearedDoesNotTakeTheProposal() {
        #expect(!RewriteRules.canApply(original: "fix login", current: ""))
    }

    @Test func aRewriteIsUndoneOnlyWhileTheFieldHoldsWhatItWrote() {
        let applied = RewriteRules.Applied(before: "fix login", after: "Fix the login")
        #expect(RewriteRules.canRevert(applied, current: "Fix the login"))
        // Typed after the rewrite: putting the old text back would erase it.
        #expect(!RewriteRules.canRevert(applied, current: "Fix the login page"))
        #expect(!RewriteRules.canRevert(applied, current: "fix login"))
        #expect(!RewriteRules.canRevert(applied, current: ""))
    }

    @Test func thereIsNothingToUndoWithoutARewrite() {
        #expect(!RewriteRules.canRevert(nil, current: "anything"))
        #expect(!RewriteRules.canRevert(nil, current: ""))
    }

    @Test func theWandIsOffWhileAnotherFieldIsBeingRewrittenAndSaysWhy() {
        let elsewhere = RewriteRules.wand(
            style: .meetingContext, isRewritingHere: false, isRewritingElsewhere: true, isDictatingHere: false
        )
        #expect(!elsewhere.isEnabled)
        #expect(elsewhere.help.contains("running"))
        #expect(elsewhere.help.contains("another field"))
        // The same for a title, which has its own tooltip when nothing is running.
        let title = RewriteRules.wand(style: .title, isRewritingHere: false, isRewritingElsewhere: true, isDictatingHere: false)
        #expect(!title.isEnabled)
        #expect(title.help == elsewhere.help)
    }

    @Test func theWandWorksWhenNothingIsRunning() {
        for style in PolishStyle.allCases {
            let idle = RewriteRules.wand(style: style, isRewritingHere: false, isRewritingElsewhere: false, isDictatingHere: false)
            #expect(idle.isEnabled, "\(style)")
            #expect(!idle.help.contains("running"), "\(style)")
        }
        // A title is fixed, not shortened or reorganised: its tooltip does not say otherwise.
        let title = RewriteRules.wand(style: .title, isRewritingHere: false, isRewritingElsewhere: false, isDictatingHere: false)
        #expect(!title.help.localizedCaseInsensitiveContains("shorten"))
    }

    @Test func theWandIsOffWhileThisFieldIsBeingRewrittenOrDictatedInto() {
        let working = RewriteRules.wand(style: .note, isRewritingHere: true, isRewritingElsewhere: true, isDictatingHere: false)
        #expect(!working.isEnabled)
        // It is this field's own rewrite that runs: the button is not telling it to wait for another.
        #expect(!working.help.contains("another field"))
        let dictating = RewriteRules.wand(style: .note, isRewritingHere: false, isRewritingElsewhere: false, isDictatingHere: true)
        #expect(!dictating.isEnabled)
    }
}
