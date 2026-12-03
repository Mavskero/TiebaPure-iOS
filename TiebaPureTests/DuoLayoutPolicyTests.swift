import CoreGraphics
import XCTest
@testable import TiebaPure

final class DuoLayoutPolicyTests: XCTestCase {
    private let landscape = CGRect(x: 0, y: 0, width: 867, height: 635)
    private let portrait = CGRect(x: 0, y: 0, width: 669, height: 786)

    func testBookFoldSplitsColumnsAtTheFold() throws {
        // Measured on the iPhone Duo simulator, half open in landscape.
        let fold = try XCTUnwrap(DuoLayoutPolicy.fold(
            from: CGRect(x: 455.5, y: 0, width: 40, height: 669),
            isActive: true,
            in: landscape
        ))
        XCTAssertEqual(
            DuoLayoutPolicy.plan(size: landscape.size, fold: fold),
            DuoSplitPlan(listWidth: 455.5, gap: 40)
        )
    }

    func testFlatLandscapeUsesIPadProportions() {
        XCTAssertEqual(
            DuoLayoutPolicy.plan(size: landscape.size, fold: nil),
            DuoSplitPlan(
                listWidth: ReaderSplitColumnWidthPolicy.preferredWidth(containerWidth: 867),
                gap: 0
            )
        )
    }

    func testPortraitIsSingleColumnAndLandscapeIsSplit() {
        XCTAssertTrue(DuoLayoutPolicy.usesSingleColumn(size: portrait.size))
        XCTAssertFalse(DuoLayoutPolicy.usesSingleColumn(size: landscape.size))
    }

    func testFoldTooCloseToAnEdgeFallsBackToDefaultColumns() {
        let fold = DuoFold(frame: CGRect(x: 100, y: 0, width: 20, height: 635), isActive: true)
        XCTAssertEqual(
            DuoLayoutPolicy.plan(size: landscape.size, fold: fold).gap,
            0
        )
    }

    func testOnlyTallThinBandsAreFolds() {
        // A horizontal band (tabletop) or a square region is not a book fold.
        XCTAssertNil(DuoLayoutPolicy.fold(
            from: CGRect(x: 0, y: 380, width: 669, height: 40),
            isActive: true,
            in: portrait
        ))
        XCTAssertNil(DuoLayoutPolicy.fold(
            from: CGRect(x: 10, y: 10, width: 40, height: 40),
            isActive: true,
            in: landscape
        ))
        XCTAssertNil(DuoLayoutPolicy.fold(
            from: CGRect(x: 2000, y: 0, width: 40, height: 669),
            isActive: true,
            in: landscape
        ))
    }
}
