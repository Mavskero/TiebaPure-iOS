import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// Android-style Back, as in the other Mavskero forks (LiLite, NeoFreeBird,
// YTKACE): a swipe inward from either the left or the right edge of the
// screen goes back one step, in Android's order —
//
//   1. put the keyboard away;
//   2. close the picture viewer;
//   3. go back one page (the page slides away under the finger; in the
//      two-column layout the column the swipe started in goes back first);
//   4. close a sheet or full-screen page (as a pull-down would; sheets that
//      refuse, such as an unsent reply, stay);
//   5. on 进吧 / 我的, go to 首页.
//
// It is one recognizer on the window that wins over scrolling, paging and
// the system's own Back so the edge always means Back.

enum EdgeBackPreferences {
    static let enabledKey = "edgeBack.enabled"
    static let widthKey = "edgeBack.edgeWidth"
    static let hapticsKey = "edgeBack.haptics"
    static let defaultWidth: Double = 28
    static let widths: ClosedRange<Double> = 12...64

    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var haptics: Bool { UserDefaults.standard.object(forKey: hapticsKey) as? Bool ?? true }
    static var width: Double {
        let stored = (UserDefaults.standard.object(forKey: widthKey) as? NSNumber)?.doubleValue ?? defaultWidth
        return min(max(stored, widths.lowerBound), widths.upperBound)
    }
}

/// The swipe's geometry, kept free of UIKit for tests.
enum EdgeBackPolicy {
    /// 1 from the left edge, -1 from the right one, nil away from both. A
    /// narrow pane reserves at most a quarter of its width per side.
    static func direction(x: CGFloat, width: CGFloat, edge: CGFloat) -> CGFloat? {
        guard width.isFinite, width > 0, (0...width).contains(x) else { return nil }
        let strip = min(width / 4, edge)
        if x <= strip { return 1 }
        if x >= width - strip { return -1 }
        return nil
    }

    /// Mostly sideways and inward.
    static func isInward(dx: CGFloat, dy: CGFloat, direction: CGFloat) -> Bool {
        dx * direction > 1.75 * abs(dy)
    }

    static func threshold(width: CGFloat) -> CGFloat { min(100, width / 4) }

    /// Far enough that letting go goes back, whatever the speed.
    static func armed(distance: CGFloat, width: CGFloat) -> Bool {
        distance >= threshold(width: width)
    }

    static func completes(distance: CGFloat, speed: CGFloat, width: CGFloat) -> Bool {
        (distance >= threshold(width: width) && speed > -200) || (distance >= 24 && speed > 500)
    }
}

/// A controller that closes itself its own way (the picture viewer, with its
/// zoom back into the post).
@MainActor protocol EdgeBackClosable: AnyObject {
    func edgeBackClose()
}

/// What 首页 Back does on the other tabs; set by the tab view.
@MainActor enum EdgeBackHome {
    static var action: (() -> Void)?
}

/// Stacks whose Back is switched off for a moment (a write in progress).
@MainActor enum EdgeBackSuspension {
    private static let suspended = NSHashTable<UINavigationController>.weakObjects()
    static func set(_ isSuspended: Bool, for navigationController: UINavigationController) {
        if isSuspended { suspended.add(navigationController) } else { suspended.remove(navigationController) }
    }
    static func contains(_ navigationController: UINavigationController) -> Bool {
        suspended.contains(navigationController)
    }
}

@MainActor enum EdgeBackStep {
    case keyboard(UIResponder)
    case close(EdgeBackClosable)
    case pop(UINavigationController)
    case dismiss(UIViewController)
    case home(() -> Void)

    var isPop: Bool {
        if case .pop = self { return true }
        return false
    }

    /// The step Back takes in `window` for a swipe that went down at `point`.
    static func resolve(in window: UIWindow, at point: CGPoint) -> EdgeBackStep? {
        if let responder = UIResponder.edgeBackFirstResponder(), responder is UITextInput,
           let view = responder as? UIView, view.window === window {
            return .keyboard(responder)
        }
        guard let root = window.rootViewController else { return nil }
        var top = root
        while let next = top.presentedViewController, next.isBeingDismissed == false { top = next }
        guard top.isBeingPresented == false, top.transitionCoordinator == nil,
              (top is UIAlertController) == false else { return nil }
        if let closable = top as? EdgeBackClosable { return .close(closable) }

        let stacks = visibleStacks(in: top)
        // A stack in the middle of a write keeps the whole screen where it is.
        guard stacks.contains(where: EdgeBackSuspension.contains) == false else { return nil }
        let poppable = stacks.filter(canPop)
        // The column the finger is in first; otherwise the rightmost (the
        // open thread in the two-column layout).
        if let stack = poppable.first(where: { frame(of: $0, in: window).contains(point) })
            ?? poppable.max(by: { frame(of: $0, in: window).maxX < frame(of: $1, in: window).maxX }) {
            return .pop(stack)
        }

        if top !== root {
            if top.isModalInPresentation { return nil }
            if let sheet = top.presentationController,
               sheet.delegate?.presentationControllerShouldDismiss?(sheet) == false { return nil }
            return .dismiss(top)
        }
        if let home = EdgeBackHome.action { return .home(home) }
        return nil
    }

    private static func canPop(_ nav: UINavigationController) -> Bool {
        guard nav.viewControllers.count > 1, let top = nav.topViewController,
              nav.visibleViewController === top, top.navigationItem.hidesBackButton == false,
              nav.presentedViewController == nil, nav.transitionCoordinator == nil else { return false }
        return true
    }

    private static func frame(of nav: UINavigationController, in window: UIWindow) -> CGRect {
        nav.view.convert(nav.view.bounds, to: window)
    }

    /// Navigation stacks on screen under `controller`, innermost included.
    private static func visibleStacks(in controller: UIViewController) -> [UINavigationController] {
        var found: [UINavigationController] = []
        func visit(_ controller: UIViewController) {
            guard let view = controller.viewIfLoaded, view.window != nil, view.isHidden == false,
                  view.alpha > 0.01 else { return }
            if let nav = controller as? UINavigationController { found.append(nav) }
            for child in controller.children { visit(child) }
        }
        visit(controller)
        return found
    }

    func perform() {
        switch self {
        case let .keyboard(responder):
            responder.resignFirstResponder()
        case let .close(closable):
            closable.edgeBackClose()
        case let .pop(nav):
            nav.popViewController(animated: true)
        case let .dismiss(controller):
            // Close it the way a pull-down does, so SwiftUI resets the state
            // that presented it.
            let sheet = controller.presentationController
            if let sheet { sheet.delegate?.presentationControllerWillDismiss?(sheet) }
            controller.dismiss(animated: true) {
                if let sheet { sheet.delegate?.presentationControllerDidDismiss?(sheet) }
            }
        case let .home(action):
            action()
        }
    }
}

/// Installs Back on the window that hosts it.
struct EdgeBackInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ view: Marker, context: Context) {}

    final class Marker: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }
        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { WindowEdgeBack.install(on: window) }
        }
    }
}

@MainActor final class WindowEdgeBack: NSObject {
    private static var key: UInt8 = 0
    private weak var window: UIWindow?
    private var step: EdgeBackStep?
    private var transition: EdgeBackPopTransition?
    private var indicator: EdgeBackIndicator?
    private var armed = false
    private let haptics = UIImpactFeedbackGenerator(style: .medium)

    static func install(on window: UIWindow) {
        guard objc_getAssociatedObject(window, &key) == nil else { return }
        let back = WindowEdgeBack(window: window)
        let pan = EdgeBackPan(
            canStart: { [weak back] point in back?.prepare(at: point) == true },
            handle: { [weak back] pan in back?.drag(pan) }
        )
        window.addGestureRecognizer(pan)
        objc_setAssociatedObject(window, &key, back, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private init(window: UIWindow) { self.window = window }

    private func prepare(at point: CGPoint) -> Bool {
        // A pop whose transition ended without calling back would leave its
        // driver behind and Back off for good: let it go.
        if let transition, transition.isFinished { self.transition = nil }
        guard transition == nil, let window else { return false }
        step = EdgeBackStep.resolve(in: window, at: point)
        return step != nil
    }

    private func drag(_ pan: EdgeBackPan) {
        guard let host = pan.view else { return }
        let width = host.bounds.width
        let translation = pan.translation(in: host)
        let distance = translation.x * pan.inward
        switch pan.state {
        case .began:
            armed = false
            if EdgeBackPreferences.haptics { haptics.prepare() }
            guard let step, let start = pan.start else { return }
            if case let .pop(nav) = step, UIAccessibility.isReduceMotionEnabled == false {
                let driver = EdgeBackPopTransition()
                transition = driver
                driver.begin(in: nav, fromRight: pan.inward < 0) { [weak self] in self?.transition = nil }
            } else {
                let arrow = EdgeBackIndicator(fromRight: pan.inward < 0)
                host.addSubview(arrow)
                arrow.place(edgeX: pan.inward > 0 ? 0 : width, y: start.y)
                indicator = arrow
            }
        case .changed:
            let nowArmed = EdgeBackPolicy.armed(distance: distance, width: width)
            if nowArmed, armed == false, EdgeBackPreferences.haptics { haptics.impactOccurred() }
            armed = nowArmed
            transition?.update(min(1, max(0, distance / max(1, width))))
            indicator?.update(distance: distance, armed: nowArmed)
        case .ended:
            let completed = EdgeBackPolicy.completes(
                distance: distance, speed: pan.velocity(in: host).x * pan.inward, width: width)
            if let transition {
                transition.end(finish: completed)
            } else if completed {
                step?.perform()
            }
            finishIndicator()
        case .cancelled, .failed:
            transition?.end(finish: false)
            finishIndicator()
        default:
            break
        }
    }

    private func finishIndicator() {
        indicator?.dismiss()
        indicator = nil
        step = nil
        armed = false
    }
}

/// Resolves the edge swipe at the UIKit level, before scroll views, paging
/// and the system's own Back start.
private final class EdgeBackPan: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    private let canStart: (CGPoint) -> Bool
    private let handle: (EdgeBackPan) -> Void
    private(set) var inward: CGFloat = 1
    private(set) var start: CGPoint?
    private weak var startTouch: UITouch?

    init(canStart: @escaping (CGPoint) -> Bool, handle: @escaping (EdgeBackPan) -> Void) {
        self.canStart = canStart
        self.handle = handle
        super.init(target: nil, action: nil)
        delegate = self
        maximumNumberOfTouches = 1
        addTarget(self, action: #selector(changed))
    }

    @objc private func changed() { handle(self) }

    /// Others cannot keep Back from beginning.
    override func canBePrevented(by preventing: UIGestureRecognizer) -> Bool { false }

    override func reset() {
        super.reset()
        start = nil
        startTouch = nil
    }

    /// A touch sequence UIKit cut short (a rotation, a fold, a cover) can end
    /// without `reset`; a stale start would make every later touch count as
    /// the same swipe.
    private var stale: Bool {
        guard start != nil else { return false }
        guard let finger = startTouch else { return true }
        return finger.phase == .ended || finger.phase == .cancelled
    }

    private func direction(at point: CGPoint) -> CGFloat? {
        guard let host = view else { return nil }
        return EdgeBackPolicy.direction(
            x: point.x - host.bounds.minX, width: host.bounds.width, edge: EdgeBackPreferences.width)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard EdgeBackPreferences.enabled, let host = view else { return false }
        if stale {
            start = nil
            startTouch = nil
            if state != .possible {
                // Stuck mid-gesture: switching it off and on makes UIKit reset it.
                DispatchQueue.main.async { [weak self] in
                    self?.isEnabled = false
                    self?.isEnabled = true
                }
                return false
            }
        }
        if start != nil { return true }
        let position = touch.location(in: host)
        guard direction(at: position) != nil, canStart(position) else { return false }
        start = position
        startTouch = touch
        return true
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let host = view, let start, let direction = direction(at: start) else { return false }
        let movement = translation(in: host)
        let sample = movement == .zero ? velocity(in: host) : movement
        guard EdgeBackPolicy.isInward(dx: sample.x, dy: sample.y, direction: direction) else { return false }
        inward = direction
        return true
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard let host = view, let otherView = other.view else { return false }
        return otherView.isDescendant(of: host)
    }
}

/// Drives a pop with the finger: the page slides off toward the side the
/// finger moves to. The navigation controller's own delegate (SwiftUI's,
/// which keeps the path binding in step) gets every other callback.
@MainActor private final class EdgeBackPopTransition: NSObject, UINavigationControllerDelegate {
    private let interaction = UIPercentDrivenInteractiveTransition()
    private weak var original: UINavigationControllerDelegate?
    private weak var nav: UINavigationController?
    private var animator: EdgeBackSlideAnimator?
    private(set) var isFinished = false

    func begin(in nav: UINavigationController, fromRight: Bool, completion: @escaping () -> Void) {
        self.nav = nav
        original = nav.delegate
        animator = EdgeBackSlideAnimator(fromRight: fromRight)
        interaction.completionCurve = .easeOut
        nav.delegate = self
        let popped = nav.popViewController(animated: true)
        let finish = { [weak self] in
            guard let self else { return }
            if let nav = self.nav, nav.delegate === self { nav.delegate = self.original }
            self.isFinished = true
            completion()
        }
        if popped != nil, let coordinator = nav.transitionCoordinator,
           coordinator.animate(alongsideTransition: nil, completion: { _ in finish() }) {
            return
        }
        finish()
    }

    func update(_ progress: CGFloat) { interaction.update(progress) }

    func end(finish: Bool) {
        if finish { interaction.finish() } else { interaction.cancel() }
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        if original?.responds(to: selector) == true { return original }
        return super.forwardingTarget(for: selector)
    }

    func navigationController(_ nav: UINavigationController,
                              animationControllerFor operation: UINavigationController.Operation,
                              from fromVC: UIViewController,
                              to toVC: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        if operation == .pop { return animator }
        return original?.navigationController?(nav, animationControllerFor: operation, from: fromVC, to: toVC)
    }

    func navigationController(_ nav: UINavigationController,
                              interactionControllerFor animation: UIViewControllerAnimatedTransitioning)
        -> UIViewControllerInteractiveTransitioning? {
        if animation === animator { return interaction }
        return original?.navigationController?(nav, interactionControllerFor: animation)
    }
}

/// The page leaves toward the side the finger moves to; the one below comes
/// back from a little way off that side, out of a light dimming.
private final class EdgeBackSlideAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let fromRight: Bool
    init(fromRight: Bool) { self.fromRight = fromRight }

    func transitionDuration(using context: UIViewControllerContextTransitioning?) -> TimeInterval { 0.32 }

    func animateTransition(using context: UIViewControllerContextTransitioning) {
        guard let fromView = context.view(forKey: .from), let toView = context.view(forKey: .to),
              let toController = context.viewController(forKey: .to) else {
            context.completeTransition(false)
            return
        }
        let container = context.containerView
        toView.frame = context.finalFrame(for: toController)
        container.insertSubview(toView, belowSubview: fromView)
        let width = container.bounds.width
        let outward: CGFloat = fromRight ? -1 : 1
        let dim = UIView(frame: toView.frame)
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.12)
        container.insertSubview(dim, aboveSubview: toView)
        toView.transform = CGAffineTransform(translationX: -outward * width * 0.3, y: 0)
        fromView.layer.shadowColor = UIColor.black.cgColor
        fromView.layer.shadowOpacity = 0.12
        fromView.layer.shadowRadius = 8
        UIView.animate(withDuration: transitionDuration(using: context), delay: 0,
                       options: context.isInteractive ? .curveLinear : .curveEaseOut) {
            fromView.transform = CGAffineTransform(translationX: outward * width, y: 0)
            toView.transform = .identity
            dim.alpha = 0
        } completion: { _ in
            let cancelled = context.transitionWasCancelled
            fromView.transform = .identity
            toView.transform = .identity
            fromView.layer.shadowOpacity = 0
            dim.removeFromSuperview()
            if cancelled { toView.removeFromSuperview() }
            context.completeTransition(cancelled == false)
        }
    }
}

/// Android's Back arrow: comes in from the edge with the finger and fills
/// in once letting go will go back.
private final class EdgeBackIndicator: UIView {
    private let fromRight: Bool
    private let arrow = UIImageView()
    private let size: CGFloat = 40
    private var edgeX: CGFloat = 0

    init(fromRight: Bool) {
        self.fromRight = fromRight
        super.init(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        isUserInteractionEnabled = false
        layer.cornerRadius = size / 2
        backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.95)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 2)
        arrow.image = UIImage(systemName: fromRight ? "chevron.right" : "chevron.left",
                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold))
        arrow.tintColor = .secondaryLabel
        arrow.contentMode = .center
        arrow.frame = bounds
        addSubview(arrow)
        alpha = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func place(edgeX: CGFloat, y: CGFloat) {
        self.edgeX = edgeX
        center = CGPoint(x: edgeX - (fromRight ? -size / 2 : size / 2), y: y)
    }

    func update(distance: CGFloat, armed: Bool) {
        let travel = min(max(distance, 0) * 0.5, size + 8)
        let inward: CGFloat = fromRight ? -1 : 1
        center.x = edgeX - inward * size / 2 + inward * travel
        alpha = min(1, max(0, distance) / 40)
        let tint: UIColor = armed ? .tintColor : .secondaryLabel
        if arrow.tintColor != tint {
            UIView.animate(withDuration: 0.12) {
                self.arrow.tintColor = tint
                self.transform = armed ? CGAffineTransform(scaleX: 1.1, y: 1.1) : .identity
            }
        }
    }

    func dismiss() {
        UIView.animate(withDuration: 0.18, animations: { self.alpha = 0 }) { _ in self.removeFromSuperview() }
    }
}

@MainActor private weak var edgeBackFoundResponder: UIResponder?
extension UIResponder {
    @objc private func edgeBackCaptureFirstResponder(_ sender: Any?) { edgeBackFoundResponder = self }
    /// The app's current first responder, if any.
    @MainActor static func edgeBackFirstResponder() -> UIResponder? {
        edgeBackFoundResponder = nil
        UIApplication.shared.sendAction(#selector(edgeBackCaptureFirstResponder(_:)), to: nil, from: nil, for: nil)
        return edgeBackFoundResponder
    }
}
