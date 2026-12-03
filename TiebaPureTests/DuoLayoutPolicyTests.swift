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
        XCTAssertEqual(fold.axis, .book)
        XCTAssertEqual(
            DuoLayoutPolicy.plan(size: landscape.size, fold: fold),
            .sideBySide(listWidth: 455.5, gap: 40)
        )
    }

    func testTabletopFoldStacksThreadAboveList() throws {
        let fold = try XCTUnwrap(DuoLayoutPolicy.fold(
            from: CGRect(x: 0, y: 380, width: 669, height: 40),
            isActive: true,
            in: portrait
        ))
        XCTAssertEqual(fold.axis, .tabletop)
        XCTAssertEqual(
            DuoLayoutPolicy.plan(size: portrait.size, fold: fold),
            .stacked(detailHeight: 380, gap: 40)
        )
    }

    func testFlatTabletopFoldKeepsSideBySideColumns() {
        let fold = DuoFold(
            frame: CGRect(x: 0, y: 380, width: 669, height: 40),
            axis: .tabletop,
            isActive: false
        )
        XCTAssertEqual(
            DuoLayoutPolicy.plan(size: portrait.size, fold: fold),
            .sideBySide(listWidth: 335, gap: 0)
        )
    }

    func testWithoutAFoldPortraitSplitsInHalfAndLandscapeUsesIPadProportions() {
        XCTAssertEqual(
            DuoLayoutPolicy.plan(size: portrait.size, fold: nil),
            .sideBySide(listWidth: 335, gap: 0)
        )
        XCTAssertEqual(
            DuoLayoutPolicy.plan(size: landscape.size, fold: nil),
            .sideBySide(
                listWidth: ReaderSplitColumnWidthPolicy.preferredWidth(containerWidth: 867),
                gap: 0
            )
        )
    }

    func testFoldTooCloseToAnEdgeFallsBackToDefaultColumns() {
        let fold = DuoFold(
            frame: CGRect(x: 100, y: 0, width: 20, height: 635),
            axis: .book,
            isActive: true
        )
        XCTAssertEqual(
            DuoLayoutPolicy.plan(size: landscape.size, fold: fold),
            .sideBySide(listWidth: ReaderSplitColumnWidthPolicy.preferredWidth(containerWidth: 867), gap: 0)
        )
    }

    func testSquareOrEmptyRegionsAreNotFolds() {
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
