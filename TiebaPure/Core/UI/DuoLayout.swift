import SwiftUI
import UIKit

/// iPhone Duo support.
///
/// - Inner screen, landscape: the system reports a regular horizontal size
///   class, so the reader uses its iPad two-column layout. `NavigationSplitView`
///   does not follow the fold, so on a Duo the two columns are laid out
///   directly: list on the leading half, thread on the trailing half, split at
///   the fold when the device is half open (nothing drawn on the crease), in
///   the iPad proportions when it lies flat.
/// - Inner screen, portrait: one column, exactly like a regular iPhone. An
///   open thread stays open; with none, the list shows. (The reader is told
///   the width is compact; the views' own size-class bridging moves the open
///   thread between the detail column and the stack.)
/// - Outer screen and every other device: upstream behavior.
enum DuoDevice {
    /// iPhone Duo hardware or simulator (iPhone19,4).
    static let isDuoHardware: Bool = {
        let environment = ProcessInfo.processInfo.environment
        if environment["TIEBAPURE_FORCE_DUO"] == "1" { return true }
        #if targetEnvironment(simulator)
        let identifier = environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
        #else
        var systemInfo = utsname()
        uname(&systemInfo)
        let identifier = withUnsafeBytes(of: &systemInfo.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        #endif
        return identifier == "iPhone19,4"
    }()
}

/// A fold running top to bottom (book posture), in the reader's coordinates.
struct DuoFold: Equatable {
    var frame: CGRect
    var isActive: Bool
}

/// List leading, thread trailing, separated by `gap` points (the fold band).
struct DuoSplitPlan: Equatable {
    var listWidth: CGFloat
    var gap: CGFloat
}

enum DuoLayoutPolicy {
    /// Panes narrower than this are not worth splitting into.
    static let minimumPane: CGFloat = 260
    /// A fold band is long and thin.
    private static let foldAspect: CGFloat = 2

    /// Portrait shows one column, like a regular iPhone.
    /// Non-positive sizes (e.g. a transient zero-size layout pass) preserve
    /// `fallback` instead of flipping a single-column stack into split mode.
    static func usesSingleColumn(size: CGSize, fallback: Bool? = nil) -> Bool {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else {
            return fallback ?? false
        }
        return size.height > size.width
    }

    /// On the Duo inner screen, the right detail column stays collapsed until
    /// a thread (or split search) is actually opened, letting the list fill
    /// the full screen — matching HupuX's on-demand reading pane.
    static func showsDetailPane(isSplit: Bool, hasDetail: Bool) -> Bool {
        isSplit && hasDetail
    }

    /// Matches HupuX's split reading-pane curve (`TabLayout.splitAnimation`).
    static func splitAnimation(
        reduceMotion: Bool,
        disablesAnimations: Bool = false
    ) -> Animation? {
        guard disablesAnimations == false else { return nil }
        if reduceMotion {
            return .easeInOut(duration: 0.2)
        }
        if #available(iOS 17.0, *) {
            return .smooth(duration: 0.34)
        }
        return .easeInOut(duration: 0.34)
    }

    /// The vertical fold band within `bounds`, if `frame` is one.
    static func fold(from frame: CGRect, isActive: Bool, in bounds: CGRect) -> DuoFold? {
        let band = frame.standardized.intersection(bounds)
        guard band.isNull == false, band.width > 0,
              band.height >= band.width * foldAspect else { return nil }
        return DuoFold(frame: band, isActive: isActive)
    }

    static func plan(size: CGSize, fold: DuoFold?) -> DuoSplitPlan {
        if let fold, fold.frame.minX >= minimumPane, size.width - fold.frame.maxX >= minimumPane {
            return DuoSplitPlan(listWidth: fold.frame.minX, gap: fold.frame.width)
        }
        return DuoSplitPlan(
            listWidth: ReaderSplitColumnWidthPolicy.preferredWidth(containerWidth: size.width),
            gap: 0
        )
    }
}

extension DuoLayoutPolicy {
    /// The fold inside `geometry`, from the system's division regions
    /// (iOS 27.1 and later; reported only while the device is half open).
    /// Debug builds can fake one with `TIEBAPURE_FOLD=book`.
    static func fold(in geometry: GeometryProxy) -> DuoFold? {
        let bounds = CGRect(origin: .zero, size: geometry.size)
        #if DEBUG
        if ProcessInfo.processInfo.environment["TIEBAPURE_FOLD"] == "book" {
            let frame = CGRect(x: bounds.midX - 20, y: 0, width: 40, height: bounds.height)
            return DuoFold(frame: frame, isActive: true)
        }
        #endif
        if #available(iOS 27.1, *) {
            let regions = geometry.reservedRegions(kind: .division)
            // Prefer the fold the device is actually bent along.
            let ordered = regions.filter(\.isActive) + regions.filter { $0.isActive == false }
            for region in ordered {
                if let fold = fold(from: region.frame, isActive: region.isActive, in: bounds) {
                    return fold
                }
            }
        }
        return nil
    }
}

/// Places the Duo reader's three pieces — list column, fold separator and
/// detail column, always in that order — according to a `DuoSplitPlan`.
/// The same children in the same order keep their identity, so neither
/// navigation stack is rebuilt (and an open thread does not reload) when
/// the device folds or unfolds.
struct DuoSplitColumnsLayout: Layout {
    var plan: DuoSplitPlan

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if subviews.count == 1 {
            place(subviews[0], bounds)
            return
        }
        guard subviews.count == 3 else { return }
        let list = subviews[0], separator = subviews[1], detail = subviews[2]
        let listWidth = min(max(plan.listWidth, 0), bounds.width)
        let gap = min(plan.gap, bounds.width - listWidth)
        place(list, CGRect(x: bounds.minX, y: bounds.minY, width: listWidth, height: bounds.height))
        // Without a fold band the hairline straddles the boundary.
        let separatorWidth = max(gap, 1)
        let separatorX = gap > 0 ? bounds.minX + listWidth : bounds.minX + listWidth - separatorWidth / 2
        place(separator, CGRect(x: separatorX, y: bounds.minY, width: separatorWidth, height: bounds.height))
        let detailX = bounds.minX + listWidth + gap
        place(detail, CGRect(x: detailX, y: bounds.minY, width: bounds.maxX - detailX, height: bounds.height))
    }

    private func place(_ subview: LayoutSubview, _ frame: CGRect) {
        subview.place(
            at: frame.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: max(frame.width, 0), height: max(frame.height, 0))
        )
    }
}

/// On a Duo held in portrait, tells the reader its width is compact, so it
/// shows one column like a regular iPhone instead of the iPad split the
/// inner screen's regular size class would give it.
private struct DuoPortraitSingleColumnModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var lastUsesSingleColumn: Bool?

    func body(content: Content) -> some View {
        if DuoDevice.isDuoHardware {
            GeometryReader { geometry in
                let usesSingleColumn = DuoLayoutPolicy.usesSingleColumn(
                    size: geometry.size,
                    fallback: lastUsesSingleColumn
                )
                content
                    .environment(
                        \.horizontalSizeClass,
                        usesSingleColumn ? .compact : horizontalSizeClass
                    )
                    .onAppear {
                        recordOrientationIfMeasured(geometry.size)
                    }
                    .onChange(of: geometry.size) { newSize in
                        recordOrientationIfMeasured(newSize)
                    }
            }
        } else {
            content
        }
    }

    private func recordOrientationIfMeasured(_ size: CGSize) {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return }
        let singleColumn = size.height > size.width
        if lastUsesSingleColumn != singleColumn {
            lastUsesSingleColumn = singleColumn
        }
    }
}

extension View {
    func duoPortraitSingleColumn() -> some View {
        modifier(DuoPortraitSingleColumnModifier())
    }
}

/// Coordinates per-tab split detail close handlers with `EdgeBackRoot.closeDetail`
/// so switching tabs never invokes a hidden tab's detail closer.
@MainActor
enum DuoSplitEdgeBackCoordinator {
    private static var selectedTab: RootTab = .home
    private static var detailClosers: [RootTab: () -> Void] = [:]

    static func setSelectedTab(_ tab: RootTab) {
        selectedTab = tab
        syncEdgeBackRoot()
    }

    static func setDetailCloser(_ closer: (() -> Void)?, for tab: RootTab) {
        if let closer {
            detailClosers[tab] = closer
        } else {
            detailClosers.removeValue(forKey: tab)
        }
        syncEdgeBackRoot()
    }

    static func resetForTesting() {
        selectedTab = .home
        detailClosers.removeAll()
        EdgeBackRoot.closeDetail = nil
    }

    private static func syncEdgeBackRoot() {
        EdgeBackRoot.closeDetail = detailClosers[selectedTab]
    }
}

/// Keeps the tapped (or currently selected) thread row at the same on-screen
/// vertical position when opening or closing the Duo reading pane changes the
/// list column's width (modeled after HupuX's `SplitTapAnchor`).
@MainActor
enum SplitTapAnchor {
    private static weak var marker: UIView?
    private static weak var selectedMarker: UIView?
    private static var windowY: CGFloat = 0
    private static var wasAtTop = false
    private static var restoreGeneration = 0

    static func capture(_ view: UIView?) {
        guard let view, view.window != nil else { return }
        restoreGeneration &+= 1
        marker = view
        windowY = view.convert(CGPoint.zero, to: nil).y
        if let scroll = verticalScrollView(around: view) {
            wasAtTop = scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 2
        } else {
            wasAtTop = false
        }
    }

    static func registerSelectedMarker(_ view: UIView?) {
        selectedMarker = view
    }

    static func captureSelectedIfNeeded() {
        guard let view = selectedMarker, view.window != nil else { return }
        capture(view)
    }

    /// The list settles over a few layout passes while contracting or expanding;
    /// re-check through the end of the 0.34s transition so the anchor row stays
    /// put without a jump.
    static func restoreSoon() {
        guard marker != nil else { return }
        let generation = restoreGeneration
        DispatchQueue.main.async {
            guard restoreGeneration == generation else { return }
            restore()
        }
        for delay in [0.08, 0.22] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard restoreGeneration == generation else { return }
                restore()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) {
            guard restoreGeneration == generation else { return }
            restore()
            marker = nil
            wasAtTop = false
        }
    }

    private static func restore() {
        guard let view = marker, view.window != nil,
              let scroll = verticalScrollView(around: view) else { return }
        let top = -scroll.adjustedContentInset.top
        if wasAtTop {
            if abs(scroll.contentOffset.y - top) > 1 {
                var offset = scroll.contentOffset
                offset.y = top
                scroll.setContentOffset(offset, animated: false)
            }
            return
        }
        let delta = view.convert(CGPoint.zero, to: nil).y - windowY
        guard abs(delta) > 1 else { return }
        let bottom = max(
            top,
            scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
        )
        var offset = scroll.contentOffset
        offset.y = min(max(offset.y + delta, top), bottom)
        scroll.setContentOffset(offset, animated: false)
    }

    private static func verticalScrollView(around view: UIView) -> UIScrollView? {
        var current = view.superview
        while let candidate = current {
            if let scroll = candidate as? UIScrollView,
               scroll.contentSize.width <= scroll.bounds.width + 1 {
                return scroll
            }
            current = candidate.superview
        }
        return nil
    }
}

/// Lightweight zero-cost anchor installed inside rows on Duo inner screen so
/// `SplitTapAnchor` can locate the row's enclosing `UIScrollView`.
struct SplitTapAnchorMarker: UIViewRepresentable {
    final class Box {
        weak var view: UIView?
    }

    let box: Box

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        box.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        box.view = view
    }
}
