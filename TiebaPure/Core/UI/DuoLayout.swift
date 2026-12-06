import SwiftUI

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
