import Foundation
import Testing
@testable import TaskBarCore

@Suite("The Ready card's height")
struct ReadyCardHeightTests {
    private let usual = 246.0
    private let screenRow = 64.0

    private func height(offers: Bool = true, extras: Double = 0, status: Double = 0) -> Double {
        ReadyCardHeight.total(usual: usual, screenRow: screenRow, offersScreenRow: offers, extras: extras, status: status)
    }

    @Test func theScreenRowTakesRoomOnlyOnAMacThatDrawsIt() {
        #expect(height(offers: true) == usual + screenRow)
        #expect(height(offers: false) == usual, "no empty band where the row is not drawn")
    }

    @Test func aStatusUnderTheTitleAddsItsOwnHeightAndTheGapBeforeIt() {
        #expect(ReadyCardHeight.statusTerm(measured: 48) == 48 + ReadyCardHeight.rowSpacing)
        #expect(height(status: 84) == usual + screenRow + 84 + ReadyCardHeight.rowSpacing)
    }

    @Test func noStatusAddsNothingNotEvenTheGap() {
        #expect(ReadyCardHeight.statusTerm(measured: 0) == 0)
        #expect(ReadyCardHeight.statusTerm(measured: -3) == 0)
        #expect(height(status: 0) == height())
    }

    @Test func theTermsAddUpIndependently() {
        let both = height(offers: false, extras: 70, status: 34)
        #expect(both == usual + 70 + 34 + ReadyCardHeight.rowSpacing)
        #expect(height(offers: false, extras: 70) < both)
    }
}
