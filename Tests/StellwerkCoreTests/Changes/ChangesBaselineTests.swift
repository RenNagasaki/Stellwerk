import Foundation
import Testing
@testable import StellwerkCore

@Suite struct ChangesBaselineTests {
    private let tree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    @Test func roundTripKeepsTakenAt() throws {
        let baseline = ChangesBaseline(
            snapshotID: "snap-1", tree: tree, workingRoot: "/work/shop", takenAt: Date(timeIntervalSince1970: 1_800_000_123)
        )
        let data = try JSONEncoder().encode(baseline)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["takenAt"] as? Double == Date(timeIntervalSince1970: 1_800_000_123).timeIntervalSinceReferenceDate)
        #expect(try JSONDecoder().decode(ChangesBaseline.self, from: data) == baseline)
    }

    @Test func roundTripWithoutTakenAtWritesNoKey() throws {
        let baseline = ChangesBaseline(snapshotID: "snap-1", tree: tree, workingRoot: "/work/shop")
        let data = try JSONEncoder().encode(baseline)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["snapshotID", "tree", "workingRoot"])
        let decoded = try JSONDecoder().decode(ChangesBaseline.self, from: data)
        #expect(decoded == baseline)
        #expect(decoded.takenAt == nil)
    }

    @Test func recordWrittenBeforeTakenAtDecodesWithNil() throws {
        let json = #"{"snapshotID":"old","tree":"\#(tree)","workingRoot":"/work/old"}"#
        let decoded = try JSONDecoder().decode(ChangesBaseline.self, from: Data(json.utf8))
        #expect(decoded == ChangesBaseline(snapshotID: "old", tree: tree, workingRoot: "/work/old", takenAt: nil))
    }

    @Test func unreadableTakenAtKeepsTheBaseline() throws {
        let json = #"{"snapshotID":"odd","tree":"\#(tree)","workingRoot":"/work/odd","takenAt":"yesterday"}"#
        let decoded = try JSONDecoder().decode(ChangesBaseline.self, from: Data(json.utf8))
        #expect(decoded == ChangesBaseline(snapshotID: "odd", tree: tree, workingRoot: "/work/odd"))
    }

    @Test func takenAtTakesPartInEquality() {
        let early = ChangesBaseline(snapshotID: "s", tree: tree, workingRoot: "/w", takenAt: Date(timeIntervalSince1970: 1))
        let late = ChangesBaseline(snapshotID: "s", tree: tree, workingRoot: "/w", takenAt: Date(timeIntervalSince1970: 2))
        #expect(early != late)
    }

    @Test func recordInTheArchiveKeepsItsBaselineTime() throws {
        let baseline = ChangesBaseline(
            snapshotID: "snap-2", tree: tree, workingRoot: "/work/api", takenAt: Date(timeIntervalSince1970: 1_800_000_500)
        )
        let record = SessionRecord(
            id: "r", resumeSessionID: "s", folder: "/work/api", name: "api", lastActivity: nil, outcome: .done,
            startedAt: Date(timeIntervalSince1970: 1_800_000_000), endedAt: Date(timeIntervalSince1970: 1_800_000_900),
            baseline: baseline
        )
        let archive = SessionArchive(history: [record], currentRun: [], restoreOffer: [])
        let decoded = try JSONDecoder().decode(SessionArchive.self, from: JSONEncoder().encode(archive))
        #expect(decoded.history.first?.baseline?.takenAt == Date(timeIntervalSince1970: 1_800_000_500))
    }
}
