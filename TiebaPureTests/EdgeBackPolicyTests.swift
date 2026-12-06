import CoreGraphics
import UIKit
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
        // 75 pt by default (less on a narrow pane) without pulling back.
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

final class EdgeBackWidthTests: XCTestCase {
    func testLeftAndRightStripsHaveTheirOwnWidth() {
        XCTAssertEqual(EdgeBackPolicy.direction(x: 38, width: 900, left: 39, right: 28), 1)
        XCTAssertNil(EdgeBackPolicy.direction(x: 900 - 38, width: 900, left: 39, right: 28))
        XCTAssertEqual(EdgeBackPolicy.direction(x: 900 - 27, width: 900, left: 39, right: 28), -1)
    }

    func testInnerAndOuterScreens() {
        XCTAssertEqual(EdgeBackScreen.of(size: CGSize(width: 466, height: 1010)), .outer)
        XCTAssertEqual(EdgeBackScreen.of(size: CGSize(width: 951, height: 669)), .inner)
        XCTAssertEqual(EdgeBackScreen.of(size: CGSize(width: 669, height: 951)), .inner)
    }

    func testDefaultsKeepTheOldWidthAndWidenTheInnerLeftEdge() {
        let defaults = UserDefaults(suiteName: "EdgeBackWidthTests")!
        defaults.removePersistentDomain(forName: "EdgeBackWidthTests")
        XCTAssertEqual(EdgeBackPreferences.width(.outer, .left, defaults: defaults), 28)
        XCTAssertEqual(EdgeBackPreferences.width(.outer, .right, defaults: defaults), 28)
        XCTAssertEqual(EdgeBackPreferences.width(.inner, .right, defaults: defaults), 28)
        XCTAssertEqual(EdgeBackPreferences.width(.inner, .left, defaults: defaults), 39)
        // A width set before the per-edge settings carries over.
        defaults.set(40.0, forKey: EdgeBackPreferences.legacyWidthKey)
        XCTAssertEqual(EdgeBackPreferences.width(.outer, .right, defaults: defaults), 40)
        XCTAssertEqual(EdgeBackPreferences.width(.inner, .left, defaults: defaults), 56)
        defaults.set(20.0, forKey: EdgeBackPreferences.widthKey(.inner, .left))
        XCTAssertEqual(EdgeBackPreferences.width(.inner, .left, defaults: defaults), 20)
        defaults.removePersistentDomain(forName: "EdgeBackWidthTests")
    }
}

final class EdgeBackTriggerTests: XCTestCase {
    func testDefaultTriggerIsThreeQuartersOfTheOldDistance() {
        XCTAssertEqual(EdgeBackPolicy.defaultTrigger, 75)
        XCTAssertEqual(EdgeBackPolicy.threshold(width: 669), 75)
        XCTAssertFalse(EdgeBackPolicy.armed(distance: 74, width: 669))
        XCTAssertTrue(EdgeBackPolicy.armed(distance: 75, width: 669))
        // A narrow pane scales the same way: 300 pt wide needs 56.25 pt.
        XCTAssertEqual(EdgeBackPolicy.threshold(width: 300), 56.25)
    }

    func testTriggerSettingMovesTheCommitPoint() {
        XCTAssertFalse(EdgeBackPolicy.completes(distance: 100, speed: 0, width: 900, trigger: 120))
        XCTAssertTrue(EdgeBackPolicy.completes(distance: 120, speed: 0, width: 900, trigger: 120))
        XCTAssertTrue(EdgeBackPolicy.armed(distance: 40, width: 900, trigger: 40))
    }

    @MainActor
    func testEdgeBackDoesNotFallThroughToRefreshWhileNavigationStackIsTransitioning() {
        let previousGoHome = EdgeBackRoot.goHome
        let previousRefresh = EdgeBackRoot.refreshHome
        defer {
            EdgeBackRoot.goHome = previousGoHome
            EdgeBackRoot.refreshHome = previousRefresh
        }
        EdgeBackRoot.goHome = nil
        EdgeBackRoot.refreshHome = {}

        let rootVC = UIViewController()
        let childVC = UIViewController()
        let nav = UINavigationController(rootViewController: rootVC)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = nav
        window.makeKeyAndVisible()
        nav.pushViewController(childVC, animated: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        // Start an animated pop so nav.transitionCoordinator is active.
        nav.popViewController(animated: true)
        if nav.transitionCoordinator != nil {
            let step = EdgeBackStep.resolve(in: window, at: CGPoint(x: 10, y: 200))
            XCTAssertNil(step, "导航栈正在切换过渡时，边缘返回不应穿透触发首页刷新")
        }
        window.isHidden = true
    }

    @MainActor
    func testEdgeBackLeftEdgeClosesSplitDetailAndRightEdgePopsDetailStackFirst() {
        let previousCloseDetail = EdgeBackRoot.closeDetail
        let previousGoHome = EdgeBackRoot.goHome
        let previousRefresh = EdgeBackRoot.refreshHome
        defer {
            EdgeBackRoot.closeDetail = previousCloseDetail
            EdgeBackRoot.goHome = previousGoHome
            EdgeBackRoot.refreshHome = previousRefresh
        }
        EdgeBackRoot.goHome = nil
        EdgeBackRoot.refreshHome = nil

        var closeCount = 0
        EdgeBackRoot.closeDetail = { closeCount += 1 }

        let container = UIViewController()
        let leftNav = UINavigationController(rootViewController: UIViewController())
        let rightNav = UINavigationController(rootViewController: UIViewController())
        rightNav.pushViewController(UIViewController(), animated: false)

        container.addChild(leftNav)
        container.addChild(rightNav)
        container.view.addSubview(leftNav.view)
        container.view.addSubview(rightNav.view)
        leftNav.didMove(toParent: container)
        rightNav.didMove(toParent: container)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 900, height: 669))
        window.rootViewController = container
        window.makeKeyAndVisible()
        container.view.frame = window.bounds
        leftNav.view.frame = CGRect(x: 0, y: 0, width: 360, height: 669)
        rightNav.view.frame = CGRect(x: 360, y: 0, width: 540, height: 669)
        container.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        // Left edge immediately closes the reading pane even when the right stack has sub-pages.
        let leftStep = EdgeBackStep.resolve(in: window, at: CGPoint(x: 10, y: 200))
        XCTAssertNotNil(leftStep)
        XCTAssertEqual(leftStep?.isPop, false)
        leftStep?.perform()
        XCTAssertEqual(closeCount, 1)

        // Right edge pops a sub-page inside the reading pane first.
        let rightSubStep = EdgeBackStep.resolve(in: window, at: CGPoint(x: 890, y: 200))
        XCTAssertEqual(rightSubStep?.isPop, true)

        // Once the right stack is at its root, right edge closes the reading pane too.
        rightNav.popToRootViewController(animated: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let rightRootStep = EdgeBackStep.resolve(in: window, at: CGPoint(x: 890, y: 200))
        XCTAssertNotNil(rightRootStep)
        XCTAssertEqual(rightRootStep?.isPop, false)
        rightRootStep?.perform()
        XCTAssertEqual(closeCount, 2)

        window.isHidden = true
    }
}
