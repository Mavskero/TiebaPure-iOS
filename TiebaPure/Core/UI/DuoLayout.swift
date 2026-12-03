import SwiftUI

/// iPhone Duo support. The inner screen (669 x 951 pt) reports a regular
/// horizontal size class, so the reader already switches to its iPad
/// two-column layout there. `NavigationSplitView` does not follow the fold,
/// though, so on a Duo the two columns are laid out directly and their
/// boundary is lined up with it:
///
/// - book posture (vertical fold): list on the leading half, thread on the
///   trailing half, nothing drawn under the fold;
/// - tabletop posture (horizontal fold): thread on the upright half, list on
///   the half lying flat;
/// - opened flat: side by side, split at the fold when the system reports it.
///
/// The outer screen (compact) and every other device keep upstream behavior.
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

struct DuoFold: Equatable {
    enum Axis: Equatable {
        /// Fold runs top to bottom: panes sit left and right.
        case book
        /// Fold runs left to right: panes sit above and below.
        case tabletop
    }

    var frame: CGRect
    var axis: Axis
    var isActive: Bool
}

enum DuoSplitPlan: Equatable {
    /// List leading, thread trailing, separated by `gap` points.
    case sideBySide(listWidth: CGFloat, gap: CGFloat)
    /// Thread above, list below, separated by `gap` points.
    case stacked(detailHeight: CGFloat, gap: CGFloat)
}

enum DuoLayoutPolicy {
    /// Panes narrower than this are not worth splitting into.
    static let minimumPane: CGFloat = 260
    /// A fold band is long and thin.
    private static let foldAspect: CGFloat = 2

    static func fold(from frame: CGRect, isActive: Bool, in bounds: CGRect) -> DuoFold? {
        let band = frame.standardized.intersection(bounds)
        guard band.isNull == false, band.width > 0 || band.height > 0 else { return nil }
        if band.height >= max(band.width, 1) * foldAspect {
            return DuoFold(frame: band, axis: .book, isActive: isActive)
        }
        if band.width >= max(band.height, 1) * foldAspect {
            return DuoFold(frame: band, axis: .tabletop, isActive: isActive)
        }
        return nil
    }

    static func plan(size: CGSize, fold: DuoFold?) -> DuoSplitPlan {
        if let fold {
            switch fold.axis {
            case .book:
                let listWidth = fold.frame.minX
                if listWidth >= minimumPane, size.width - fold.frame.maxX >= minimumPane {
                    return .sideBySide(listWidth: listWidth, gap: fold.frame.width)
                }
            case .tabletop where fold.isActive:
                let detailHeight = fold.frame.minY
                if detailHeight >= minimumPane, size.height - fold.frame.maxY >= minimumPane {
                    return .stacked(detailHeight: detailHeight, gap: fold.frame.height)
                }
            case .tabletop:
                // Opened flat in landscape: a horizontal fold does not get in
                // the way of side-by-side columns.
                break
            }
        }
        return .sideBySide(listWidth: defaultListWidth(containerWidth: size.width), gap: 0)
    }

    /// Without a fold to follow: half and half on the portrait inner screen
    /// (the crease runs down its middle), the iPad proportions when wider.
    static func defaultListWidth(containerWidth: CGFloat) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else { return 320 }
        if containerWidth < 760 {
            return (containerWidth / 2).rounded()
        }
        return ReaderSplitColumnWidthPolicy.preferredWidth(containerWidth: containerWidth)
    }
}

extension DuoLayoutPolicy {
    /// The fold inside `geometry`, from the system's division regions
    /// (iOS 27.1 and later). Debug builds can fake one with
    /// `TIEBAPURE_FOLD=book|tabletop`.
    static func fold(in geometry: GeometryProxy) -> DuoFold? {
        let bounds = CGRect(origin: .zero, size: geometry.size)
        #if DEBUG
        switch ProcessInfo.processInfo.environment["TIEBAPURE_FOLD"] {
        case "book":
            let frame = CGRect(x: bounds.midX - 10, y: 0, width: 20, height: bounds.height)
            return DuoFold(frame: frame, axis: .book, isActive: true)
        case "tabletop":
            let frame = CGRect(x: 0, y: bounds.midY - 10, width: bounds.width, height: 20)
            return DuoFold(frame: frame, axis: .tabletop, isActive: true)
        default:
            break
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
/// Keeping the same children in the same order across postures preserves
/// their identity, so neither navigation stack is rebuilt by a fold.
struct DuoSplitColumnsLayout: Layout {
    var plan: DuoSplitPlan

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let list = subviews[0], separator = subviews[1], detail = subviews[2]
        switch plan {
        case let .sideBySide(listWidth, gap):
            let listWidth = min(max(listWidth, 0), bounds.width)
            let gap = min(gap, bounds.width - listWidth)
            place(list, CGRect(x: bounds.minX, y: bounds.minY, width: listWidth, height: bounds.height))
            // Without a fold band the hairline straddles the boundary.
            let separatorWidth = max(gap, 1)
            let separatorX = gap > 0 ? bounds.minX + listWidth : bounds.minX + listWidth - separatorWidth / 2
            place(separator, CGRect(x: separatorX, y: bounds.minY, width: separatorWidth, height: bounds.height))
            let detailX = bounds.minX + listWidth + gap
            place(detail, CGRect(x: detailX, y: bounds.minY, width: bounds.maxX - detailX, height: bounds.height))
        case let .stacked(detailHeight, gap):
            let detailHeight = min(max(detailHeight, 0), bounds.height)
            let gap = min(gap, bounds.height - detailHeight)
            place(detail, CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: detailHeight))
            let separatorHeight = max(gap, 1)
            let separatorY = gap > 0 ? bounds.minY + detailHeight : bounds.minY + detailHeight - separatorHeight / 2
            place(separator, CGRect(x: bounds.minX, y: separatorY, width: bounds.width, height: separatorHeight))
            let listY = bounds.minY + detailHeight + gap
            place(list, CGRect(x: bounds.minX, y: listY, width: bounds.width, height: bounds.maxY - listY))
        }
    }

    private func place(_ subview: LayoutSubview, _ frame: CGRect) {
        subview.place(
            at: frame.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: max(frame.width, 0), height: max(frame.height, 0))
        )
    }
}
