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

    @Test func aStatusUnderTheTitleAddsWhatTheCardMeasuredForIt() {
        #expect(height(status: 84) == usual + screenRow + 84)
        #expect(height(offers: false, status: 48) == usual + 48)
    }

    @Test func noStatusAddsNothing() {
        #expect(height(status: 0) == height())
        #expect(height(status: -3) == height(), "a measurement below zero is none")
    }

    @Test func theTermsAddUpIndependently() {
        #expect(height(offers: false, extras: 70, status: 34) == usual + 70 + 34)
        #expect(height(offers: true, extras: 70) == usual + screenRow + 70)
        #expect(height(offers: false, extras: 70) < height(offers: false, extras: 70, status: 34))
    }
}
