import CoreGraphics
import XCTest
@testable import TiebaPure

final class EdgeBackPolicyTests: XCTestCase {
    func testEitherEdgeStartsBackInward() {
        XCTAssertEqual(EdgeBackPolicy.direction(x: 10, width: 400, edge: 28), 1)
        XCTAssertEqual(EdgeBackPolicy.direction(x: 390, width: 400, edge: 28), -1)
        XCTAssertNil(EdgeBackPolicy.direction(x: 200, width: 400, edge: 28))
        XCTAssertNil(EdgeBackPolicy.direction(x: -1, width: 400, edge: 28))
    }

    func testNarrowPaneReservesAtMostAQuarterPerSide() {
        XCTAssertEqual(EdgeBackPolicy.direction(x: 24, width: 100, edge: 64), 1)
        XCTAssertNil(EdgeBackPolicy.direction(x: 30, width: 100, edge: 64))
    }

    func testOnlyMostlySidewaysInwardMovementStartsBack() {
        XCTAssertTrue(EdgeBackPolicy.isInward(dx: 20, dy: 5, direction: 1))
        XCTAssertFalse(EdgeBackPolicy.isInward(dx: 20, dy: 15, direction: 1))
        XCTAssertFalse(EdgeBackPolicy.isInward(dx: 20, dy: 0, direction: -1))
        XCTAssertTrue(EdgeBackPolicy.isInward(dx: -20, dy: 0, direction: -1))
    }

    func testCompletesByDistanceOrFlick() {
        // 100 pt (or a quarter of a narrow pane) without pulling back.
        XCTAssertTrue(EdgeBackPolicy.completes(distance: 100, speed: 0, width: 669))
        XCTAssertFalse(EdgeBackPolicy.completes(distance: 100, speed: -300, width: 669))
        XCTAssertFalse(EdgeBackPolicy.completes(distance: 60, speed: 0, width: 669))
        // A quick flick goes back early.
        XCTAssertTrue(EdgeBackPolicy.completes(distance: 30, speed: 800, width: 669))
        XCTAssertFalse(EdgeBackPolicy.completes(distance: 10, speed: 800, width: 669))
        XCTAssertTrue(EdgeBackPolicy.armed(distance: 80, width: 300))
    }
}

final class EdgeBackPolicySidesAndSwipeTests: XCTestCase {
    func testSidesSettingTurnsOneEdgeOff() {
        XCTAssertEqual(EdgeBackPolicy.direction(x: 10, width: 400, edge: 28, sides: .left), 1)
        XCTAssertNil(EdgeBackPolicy.direction(x: 390, width: 400, edge: 28, sides: .left))
        XCTAssertNil(EdgeBackPolicy.direction(x: 10, width: 400, edge: 28, sides: .right))
        XCTAssertEqual(EdgeBackPolicy.direction(x: 390, width: 400, edge: 28, sides: .right), -1)
    }

    func testSmallJitterIsStillATapButAMoveIsASwipe() {
        XCTAssertFalse(EdgeBackPolicy.isSwipe(dx: 6, dy: 8))
        XCTAssertTrue(EdgeBackPolicy.isSwipe(dx: 20, dy: 0))
        XCTAssertTrue(EdgeBackPolicy.isSwipe(dx: 0, dy: -18))
    }
}
