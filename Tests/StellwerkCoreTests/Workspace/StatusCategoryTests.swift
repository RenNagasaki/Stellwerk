import Foundation
import Testing
@testable import StellwerkCore

@Suite struct StatusCategoryTests {
    @Test func endedIsTheLastCategory() {
        #expect(StatusCategory.allCases == [.waiting, .error, .limit, .running, .done, .paused, .ended])
        #expect(StatusCategory.paused < .ended)
        #expect(StatusCategory(.ended) == .ended)
        #expect(StatusCategory(.done) == .done)
    }

    @Test func countsKeepEndedApartFromDone() {
        let counts = StatusCounts([.ended, .done, .ended, .running])
        #expect(counts[.ended] == 2)
        #expect(counts[.done] == 1)
        #expect(counts.total == 4)
        #expect(counts.nonEmpty.map(\.category) == [.running, .done, .ended])
        #expect(counts.nonEmpty.map(\.count) == [1, 1, 2])
    }
}
