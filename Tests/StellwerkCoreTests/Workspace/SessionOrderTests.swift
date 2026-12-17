import Testing
@testable import StellwerkCore

@Suite struct SessionOrderTests {
    @Test func tabFromTheLeftLandsAfterTheTarget() {
        #expect(SessionOrder.placement(dropping: "a", onto: "c", bar: ["a", "b", "c"]) == .after("c"))
    }

    @Test func tabFromTheRightLandsBeforeTheTarget() {
        #expect(SessionOrder.placement(dropping: "c", onto: "a", bar: ["a", "b", "c"]) == .before("a"))
    }

    @Test func tabFromOutsideTheBarLandsBeforeTheTarget() {
        #expect(SessionOrder.placement(dropping: "x", onto: "b", bar: ["a", "b", "c"]) == .before("b"))
    }

    @Test func moveAfterKeepsOtherSessionsInPlace() {
        #expect(SessionOrder.moving("a", to: .after("c"), in: ["a", "x", "b", "c", "y"]) == ["x", "b", "c", "a", "y"])
    }

    @Test func moveBefore() {
        #expect(SessionOrder.moving("c", to: .before("a"), in: ["x", "a", "b", "c"]) == ["x", "c", "a", "b"])
    }

    @Test func moveToTheLastPosition() {
        #expect(SessionOrder.moving("a", to: .after("c"), in: ["a", "b", "c"]) == ["b", "c", "a"])
    }

    @Test func unchangedOrderIsNil() {
        #expect(SessionOrder.moving("a", to: .before("b"), in: ["a", "b", "c"]) == nil)
        #expect(SessionOrder.moving("b", to: .after("a"), in: ["a", "b", "c"]) == nil)
    }

    @Test func selfUnknownTokenAndUnknownAnchorAreNil() {
        #expect(SessionOrder.moving("a", to: .after("a"), in: ["a", "b"]) == nil)
        #expect(SessionOrder.moving("z", to: .after("a"), in: ["a", "b"]) == nil)
        #expect(SessionOrder.moving("a", to: .before("z"), in: ["a", "b"]) == nil)
        #expect(SessionOrder.moving("a", to: .before("b"), in: []) == nil)
    }
}
