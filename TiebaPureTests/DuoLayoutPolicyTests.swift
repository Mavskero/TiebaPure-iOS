import CoreGraphics
import SwiftUI
import UIKit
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

    func testZeroOrNonPositiveSizePreservesFallbackOrientation() {
        XCTAssertTrue(DuoLayoutPolicy.usesSingleColumn(size: .zero, fallback: true))
        XCTAssertFalse(DuoLayoutPolicy.usesSingleColumn(size: .zero, fallback: false))
        XCTAssertFalse(DuoLayoutPolicy.usesSingleColumn(size: .zero, fallback: nil))
        XCTAssertTrue(DuoLayoutPolicy.usesSingleColumn(size: CGSize(width: 0, height: 900), fallback: true))
        XCTAssertFalse(DuoLayoutPolicy.usesSingleColumn(size: landscape.size, fallback: true))
        XCTAssertTrue(DuoLayoutPolicy.usesSingleColumn(size: portrait.size, fallback: false))
    }

    func testDetailPaneStaysCollapsedUntilDetailIsOpened() {
        XCTAssertFalse(DuoLayoutPolicy.showsDetailPane(isSplit: true, hasDetail: false))
        XCTAssertTrue(DuoLayoutPolicy.showsDetailPane(isSplit: true, hasDetail: true))
        XCTAssertFalse(DuoLayoutPolicy.showsDetailPane(isSplit: false, hasDetail: true))
        XCTAssertFalse(DuoLayoutPolicy.showsDetailPane(isSplit: false, hasDetail: false))

        XCTAssertNotNil(DuoLayoutPolicy.splitAnimation(reduceMotion: false))
        XCTAssertNotNil(DuoLayoutPolicy.splitAnimation(reduceMotion: true))
        XCTAssertNil(DuoLayoutPolicy.splitAnimation(reduceMotion: false, disablesAnimations: true))
    }

    @MainActor
    func testDuoSplitEdgeBackCoordinatorTracksActiveTabCloser() {
        defer { DuoSplitEdgeBackCoordinator.resetForTesting() }
        DuoSplitEdgeBackCoordinator.resetForTesting()

        var homeClosed = 0
        var forumsClosed = 0
        DuoSplitEdgeBackCoordinator.setDetailCloser({ homeClosed += 1 }, for: .home)
        DuoSplitEdgeBackCoordinator.setSelectedTab(.home)
        XCTAssertNotNil(EdgeBackRoot.closeDetail)
        EdgeBackRoot.closeDetail?()
        XCTAssertEqual(homeClosed, 1)

        // Switching to a tab without an open detail clears EdgeBackRoot.closeDetail.
        DuoSplitEdgeBackCoordinator.setSelectedTab(.forums)
        XCTAssertNil(EdgeBackRoot.closeDetail)

        DuoSplitEdgeBackCoordinator.setDetailCloser({ forumsClosed += 1 }, for: .forums)
        XCTAssertNotNil(EdgeBackRoot.closeDetail)
        EdgeBackRoot.closeDetail?()
        XCTAssertEqual(forumsClosed, 1)

        // Switching back to Home restores Home's detail closer.
        DuoSplitEdgeBackCoordinator.setSelectedTab(.home)
        XCTAssertNotNil(EdgeBackRoot.closeDetail)
        EdgeBackRoot.closeDetail?()
        XCTAssertEqual(homeClosed, 2)

        // Closing Home's detail clears it cleanly.
        DuoSplitEdgeBackCoordinator.setDetailCloser(nil, for: .home)
        XCTAssertNil(EdgeBackRoot.closeDetail)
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

    @MainActor
    func testReaderSplitListColumnInsetsStripsTrailingSafeAreaForPushedDestination() {
        final class WidthRecorder {
            var contentWidth: CGFloat = 0
        }
        let recorder = WidthRecorder()

        struct ProbeHost: View {
            @State private var path: [Int] = [1]
            let ignoresTrailing: Bool
            let recorder: WidthRecorder

            var body: some View {
                NavigationStack(path: $path) {
                    Color.clear
                        .readerSplitListColumnInsets()
                        .navigationDestination(for: Int.self) { _ in
                            GeometryReader { proxy in
                                Color.clear
                                    .onAppear { recorder.contentWidth = proxy.size.width }
                                    .onChange(of: proxy.size.width) { recorder.contentWidth = $0 }
                            }
                            .readerSplitListColumnInsets()
                        }
                }
                .ignoresSafeArea(.container, edges: ignoresTrailing ? .trailing : [])
                .environment(\.ignoresTrailingInsetInListColumn, ignoresTrailing)
            }
        }

        let container = UIViewController()
        container.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)
        let host = UIHostingController(rootView: ProbeHost(ignoresTrailing: true, recorder: recorder))
        container.addChild(host)
        container.view.addSubview(host.view)
        host.didMove(toParent: container)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 346, height: 669))
        window.rootViewController = container
        window.makeKeyAndVisible()
        container.view.frame = window.bounds
        host.view.frame = container.view.bounds
        container.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))

        let expectedLeftWidth = window.bounds.width - container.view.safeAreaInsets.left
        XCTAssertEqual(
            recorder.contentWidth,
            expectedLeftWidth,
            accuracy: 2,
            "左侧分栏推入的页面应占满整栏宽度，不应再保留右侧 84pt 悬浮栏安全区空白"
        )

        // Contrast: when ignoresTrailing is false (e.g. detail column or single-column),
        // the trailing safe area inset stays intact.
        let detailRecorder = WidthRecorder()
        let detailHost = UIHostingController(rootView: ProbeHost(ignoresTrailing: false, recorder: detailRecorder))
        let detailContainer = UIViewController()
        detailContainer.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)
        detailContainer.addChild(detailHost)
        detailContainer.view.addSubview(detailHost.view)
        detailHost.didMove(toParent: detailContainer)
        window.rootViewController = detailContainer
        detailContainer.view.frame = window.bounds
        detailHost.view.frame = detailContainer.view.bounds
        detailContainer.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))

        let expectedDetailWidth = window.bounds.width
            - detailHost.view.safeAreaInsets.left
            - detailHost.view.safeAreaInsets.right
        XCTAssertEqual(
            detailRecorder.contentWidth,
            expectedDetailWidth,
            accuracy: 6,
            "未启用左栏忽略时，页面仍应避让右侧安全区"
        )
        XCTAssertGreaterThan(
            recorder.contentWidth - detailRecorder.contentWidth,
            80,
            "启用左栏忽略应完整收回 84pt 的右侧安全区"
        )
        window.isHidden = true
    }
}
