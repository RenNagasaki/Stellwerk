import Testing
@testable import StellwerkCore

private func writer(_ token: String, root: String? = "/work/app", live: Bool = true,
                    wrote: Bool = true) -> ConflictInput {
    ConflictInput(token: token, workingRoot: root, isLive: live, hadWriteCall: wrote)
}

@Suite struct WriteConflictsTests {
    @Test func twoLiveWritersInOneRootNameEachOther() {
        #expect(WriteConflicts.detect([writer("a"), writer("b")]) == ["a": ["b"], "b": ["a"]])
    }

    @Test func aReadOnlySessionIsNoConflict() {
        #expect(WriteConflicts.detect([writer("a"), writer("b", wrote: false)]) == [:])
    }

    @Test func anEndedSessionIsNoConflict() {
        #expect(WriteConflicts.detect([writer("a"), writer("b", live: false)]) == [:])
    }

    @Test func differentRootsAreNoConflict() {
        #expect(WriteConflicts.detect([writer("a", root: "/work/app"), writer("b", root: "/work/web")]) == [:])
    }

    @Test func anUnknownRootIsNoConflict() {
        #expect(WriteConflicts.detect([writer("a", root: nil), writer("b", root: nil)]) == [:])
        #expect(WriteConflicts.detect([writer("a"), writer("b", root: nil)]) == [:])
    }

    @Test func threeWritersNameTheTwoOthersInStartOrder() {
        let result = WriteConflicts.detect([writer("c"), writer("a"), writer("x", root: "/work/web"), writer("b")])
        #expect(result == ["c": ["a", "b"], "a": ["c", "b"], "b": ["c", "a"]])
    }

    @Test func noSessionsNoConflicts() {
        #expect(WriteConflicts.detect([]) == [:])
    }
}
