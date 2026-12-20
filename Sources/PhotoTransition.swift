import UIKit

/// 사진 칸이 있어서 사진 전환이 시작하고 돌아올 수 있는 화면 (격자 · 검색 결과)
protocol PhotoGridSource: UIViewController {
    /// 그 사진 칸의 그림 판과 썸네일. near 는 보기 화면의 지금 차례, reveal 이면 먼저 그 칸이 보이게 스크롤
    func transitionSource(forAssetID id: String, near hint: Int?, reveal: Bool) -> (view: UIView, image: UIImage?)?
    /// 사진이 마저 날아가는 동안 사용자가 움직였는지 볼 스크롤
    var transitionScrollView: UIScrollView? { get }
}

/// 격자 ↔ 사진 보기 화면 사이의 우리 전환 (순정 사진 앱처럼).
/// 움직이는 건 사진 하나뿐: 격자의 정사각형 썸네일 자리에서 화면에 맞춘 자리로 커지며 잘린 정사각형이 사진 전체로 펴짐.
/// 뒤의 격자는 제자리에 그대로 있고, 보기 화면의 흰 바탕·썸네일 줄·배지만 제자리에서 서서히 나타나고 사라짐.
/// 위·아래 막대와 탭 막대는 건드리지 않음 (두 화면이 평소의 시스템 호출로 숨기고 보임)
/// (시스템 확대 전환은 보기 화면 전체를 둥근 카드처럼 키우고 줄여서 이 화면에는 쓰지 않음)
enum PhotoTransition {
    static let duration: TimeInterval = 0.3   // 사진 스프링 (springAnimationDuration)
    /// 열 때 사진이 커지는 스프링 길이 (감쇠 1, 앞쪽에 몰리지 않게 springDuration 으로)
    static let openFlightDuration: TimeInterval = 0.3
    /// 열 때 뒤 격자가 사라지기 시작하는 때와 걸리는 시간
    // 순정 PUTilingViewSettings: transitionDuration 0.2, transitionChromeDelay 0, 진행은 시간에 linear
    // (녹화 60fps 측정: 누르자마자 일정한 속도로 바뀜)
    // 화면에 보이는 건 순정 녹화 60fps 측정: 약 0.03초 뒤 시작해 0.13초 동안 일정한 속도
    static let openFadeDelay: TimeInterval = 0.03
    static let openFadeDuration: TimeInterval = 0.13
    /// 이때부터 손가락을 받음 (전환이 끝날 때까지 iOS 가 화면 입력을 막음).
    /// 순정은 사진이 커지는 도중에도 넘기기·확대가 되므로, 바탕이 다 바뀌면 전환은 끝내고 사진만 마저 날아가게 함
    static let interactiveAfter: TimeInterval = 0.17

    /// 우리 전환을 쓰는 경우: 격자에서 보기 화면을 열 때와 보기 화면에서 격자로 닫을 때만
    static func handles(_ operation: UINavigationController.Operation, from: UIViewController, to: UIViewController) -> Bool {
        switch operation {
        case .push:
            return from is PhotoGridSource && to is ViewerViewController
        case .pop:
            return from is ViewerViewController && to is PhotoGridSource
        default:
            return false
        }
    }
}

/// 네 탭의 내비게이션이 함께 쓰는 delegate. 격자 ↔ 보기 화면만 우리 전환을 돌려주고,
/// 나머지(앨범 카드 ↔ 앨범 화면의 확대 전환, 폴더가 옆에서 밀려 들어오는 것 등)는 nil 을 돌려줘서 지금 동작 그대로 둠
final class PhotoNavigationDelegate: NSObject, UINavigationControllerDelegate {
    /// 내비게이션의 delegate 는 약하게 잡히므로 여기서 붙잡아 둠
    static let shared = PhotoNavigationDelegate()

    /// 사진을 열고 닫을 때만 내비게이션에 붙어 있을지. 전환을 정하는 delegate 가 붙어 있으면
    /// 시스템이 '쓸어서 뒤로'(가장자리·가운데)를 아예 시작하지 않아서, 폴더·앨범에서 막힘
    static var attachesOnDemand = false

    /// 보기 화면을 엶 (우리 전환이 쓰이게 먼저 붙임)
    static func push(_ viewer: ViewerViewController, on nav: UINavigationController?, animated: Bool) {
        nav?.delegate = shared
        nav?.pushViewController(viewer, animated: animated)
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        guard Self.attachesOnDemand, navigationController.delegate === self,
              !navigationController.viewControllers.contains(where: { $0 is ViewerViewController }) else { return }
        navigationController.delegate = nil
    }

    /// 끌어서 닫기를 시작하며 pop 을 부르는 사이에만 들고 있는 전환
    private var pendingInteractive: PhotoTransitionAnimator?

    func navigationController(_ navigationController: UINavigationController,
                              animationControllerFor operation: UINavigationController.Operation,
                              from fromVC: UIViewController,
                              to toVC: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        guard PhotoTransition.handles(operation, from: fromVC, to: toVC) else {
            pendingInteractive = nil
            return nil
        }
        if operation == .pop, let pending = pendingInteractive {
            pendingInteractive = nil
            return pending
        }
        return PhotoTransitionAnimator(operation: operation, interactive: false)
    }

    func navigationController(_ navigationController: UINavigationController,
                              interactionControllerFor animationController: UIViewControllerAnimatedTransitioning)
        -> UIViewControllerInteractiveTransitioning? {
        guard let animator = animationController as? PhotoTransitionAnimator, animator.isInteractive else { return nil }
        return animator
    }

    /// 보기 화면을 아래로 끌기 시작함: 손가락을 따라가는 닫기를 시작하고 그 전환을 돌려줌.
    /// 우리 전환으로 닫을 수 없으면(바로 아래 화면이 격자가 아님 등) nil. touch 는 창 좌표
    func beginInteractiveClose(of viewer: ViewerViewController, touch: CGPoint) -> PhotoTransitionAnimator? {
        guard let nav = viewer.navigationController, nav.delegate === self, nav.topViewController === viewer,
              nav.transitionCoordinator == nil,
              let index = nav.viewControllers.firstIndex(of: viewer), index > 0,
              nav.viewControllers[index - 1] is PhotoGridSource else { return nil }
        let animator = PhotoTransitionAnimator(operation: .pop, interactive: true)
        animator.touchInWindow = touch
        pendingInteractive = animator
        nav.popViewController(animated: true)
        // pop 이 전환을 묻지 않았으면 다음 차례에 버림 (다른 pop 이 이걸 잘못 집어 가지 않게)
        DispatchQueue.main.async { [weak self, weak animator] in
            guard let self, let animator, self.pendingInteractive === animator else { return }
            self.pendingInteractive = nil
        }
        return animator
    }
}

/// 사진만 날아가는 전환. 열기·닫기(버튼), 그리고 끌어서 닫기(손가락을 따라감)를 맡음
final class PhotoTransitionAnimator: NSObject, UIViewControllerAnimatedTransitioning, UIViewControllerInteractiveTransitioning {
    let operation: UINavigationController.Operation
    let isInteractive: Bool
    /// 끌기를 시작한 자리 (창 좌표)
    var touchInWindow: CGPoint = .zero

    private var context: UIViewControllerContextTransitioning?
    private weak var grid: PhotoGridSource?
    private weak var viewer: ViewerViewController?

    /// 날아가는 사진: 바깥 판이 자리(썸네일 ↔ 화면에 맞춘 자리)를, 안의 그림이 잘림(정사각형 채움 ↔ 전체)을 맡음
    private var flight: UIView?
    private var flightImage: UIImageView?
    private weak var sourceView: UIView?
    private var mediaSize: CGSize = .zero
    private var fittedRect: CGRect = .zero
    private var thumbRect: CGRect?

    // 끌어서 닫기
    private var started = false
    private var ending = false
    private var translation: CGPoint = .zero
    /// 마지막으로 끈 진행 (0 ~ 1). 손 뗀 뒤 바탕이 남은 만큼 걸리는 시간에 씀
    private var lastProgress: CGFloat = 0
    private var touchInContainer: CGPoint = .zero
    private var pendingEnd: Bool?

    /// 막대 전환의 시계. UIKit 은 내비게이션 막대(제목·버튼)를 바꾸는 애니메이션을 이 진행도에 붙여 돌림.
    /// 없으면 끌어 닫을 때 막대가 손가락을 못 따라가고 처음부터 격자의 막대로 바뀌거나, 애니메이션이 멈춘 채 남음
    private var barAnimator: UIViewPropertyAnimator?
    private let barClock = UIView()

    init(operation: UINavigationController.Operation, interactive: Bool) {
        self.operation = operation
        self.isInteractive = interactive
        super.init()
    }

    private var opening: Bool { operation == .push }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        isInteractive ? PhotoTransition.duration : PhotoTransition.interactiveAfter
    }

    func interruptibleAnimator(using transitionContext: UIViewControllerContextTransitioning) -> UIViewImplicitlyAnimating {
        if let barAnimator { return barAnimator }
        // 보이지 않는 점 하나만 움직임 (진행도만 필요)
        let clock = barClock
        clock.isUserInteractionEnabled = false
        clock.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        clock.alpha = 0
        if clock.superview == nil { transitionContext.containerView.addSubview(clock) }
        let animator = UIViewPropertyAnimator(duration: transitionDuration(using: transitionContext), curve: .linear) {
            clock.frame.origin.x = 1
        }
        animator.addCompletion { _ in clock.removeFromSuperview() }
        barAnimator = animator
        return animator
    }

    // MARK: - 버튼으로 열고 닫기

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        context = transitionContext
        guard setUp(transitionContext) else {
            transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
            return
        }
        let opening = self.opening
        interruptibleAnimator(using: transitionContext).startAnimation()
        UIView.performWithoutAnimation {
            apply(progress: opening ? 0 : 1)
            placeFlight(opening ? (thumbRect ?? fittedRect) : fittedRect, cropped: opening && thumbRect != nil)
        }
        if opening, flight != nil {
            animateOpening(transitionContext)
            return
        }
        // 순정처럼 짧게 (움직임이 보이는 건 0.2초 남짓), 튀지 않게 감쇠 1
        // 순정: 사진은 스프링 0.3초(감쇠 1), 바탕·막대는 0.2초 linear
        UIView.animate(withDuration: PhotoTransition.openFadeDuration, delay: 0, options: [.curveLinear], animations: {
            self.apply(progress: opening ? 1 : 0)
        })
        UIView.animate(springDuration: PhotoTransition.duration, bounce: 0, initialSpringVelocity: 0, delay: 0, options: [], animations: {
            if opening {
                self.placeFlight(self.fittedRect, cropped: false)
            } else if let thumb = self.thumbRect {
                self.placeFlight(thumb, cropped: true)
            } else {
                self.flight?.alpha = 0
            }
        }, completion: { _ in self.land() })
        completeSoon(transitionContext)
    }

    /// 바탕이 다 바뀌면 전환을 끝내 손가락을 받음. 사진은 그 위에서 마저 날아감
    private func completeSoon(_ transitionContext: UIViewControllerContextTransitioning) {
        DispatchQueue.main.asyncAfter(deadline: .now() + PhotoTransition.interactiveAfter) {
            self.complete(!transitionContext.transitionWasCancelled)
            self.watchTouches()
        }
    }

    /// 격자에서 사진을 열 때 (iOS 27 순정 녹화와 맞춤):
    /// 사진은 앞쪽에 몰리지 않는 스프링으로 0.2초 남짓에 걸쳐 커지고,
    /// 뒤의 격자는 처음엔 그대로 보이다가 0.1초 뒤부터 사라짐 (바탕·막대가 함께 나타남)
    private func animateOpening(_ transitionContext: UIViewControllerContextTransitioning) {
        UIView.animate(springDuration: PhotoTransition.openFlightDuration, bounce: 0, initialSpringVelocity: 0,
                       delay: 0, options: [], animations: {
            self.placeFlight(self.fittedRect, cropped: false)
        }, completion: { _ in self.land() })
        UIView.animate(withDuration: PhotoTransition.openFadeDuration, delay: PhotoTransition.openFadeDelay,
                       options: [.curveLinear], animations: {
            self.apply(progress: 1)
        })
        completeSoon(transitionContext)
    }

    /// 마저 날아가는 동안 사용자가 넘기거나 확대·스크롤하면 바로 제자리에 앉힘
    private func watchTouches() {
        guard flight != nil else { return }
        let scrolls = opening ? (viewer?.transitionScrollViews ?? []) : [grid?.transitionScrollView].compactMap { $0 }
        touchWatch = scrolls.map { scroll in
            scroll.observe(\.contentOffset) { [weak self] scroll, _ in
                if scroll.isTracking || scroll.isDragging || scroll.isZooming { self?.land() }
            }
        }
    }
    private var touchWatch: [NSKeyValueObservation] = []
    /// 전환은 끝났는데 사진이 아직 날아가는 중인 것 (바로 또 열거나 닫으면 먼저 앉힘)
    private static weak var flying: PhotoTransitionAnimator?

    // MARK: - 끌어서 닫기 (손가락을 따라감)

    func startInteractiveTransition(_ transitionContext: UIViewControllerContextTransitioning) {
        context = transitionContext
        guard setUp(transitionContext) else {
            transitionContext.cancelInteractiveTransition()
            transitionContext.completeTransition(false)
            return
        }
        touchInContainer = transitionContext.containerView.convert(touchInWindow, from: nil)
        interruptibleAnimator(using: transitionContext).pauseAnimation()
        started = true
        UIView.performWithoutAnimation {
            apply(progress: 1)
            placeFlight(fittedRect, cropped: false)
        }
        update(translation: translation)
        if let finish = pendingEnd {
            pendingEnd = nil
            end(finish: finish)
        }
    }

    /// 끈 거리(보기 화면 좌표의 이동량). 사진은 손가락을 따라 움직이며 줄고, 바탕은 거리만큼 천천히,
    /// 줄·배지·아래 막대·제목은 훨씬 빨리 (순정처럼 20pt 까지는 그대로, 80pt 에서 다 사라짐). 손가락을 되돌리면 다시 보임
    func update(translation move: CGPoint) {
        translation = move
        guard started, !ending, let context else { return }
        // 순정 PXSwipeDownTracker: 아래로는 1:1, 옆·위로는 100·ln(1+|d|/100) 로 버팀.
        // 크기 0.5·(1 + 200/√(200²+y²)) (200pt 0.854, 400pt 0.724), 진행 y/400, 화면 버튼은 100pt 에서 다 사라짐
        let down = max(0, move.y)
        func resist(_ d: CGFloat) -> CGFloat { (d < 0 ? -1 : 1) * 100 * log(1 + abs(d) / 100) }
        let progress = min(1, down / 400)
        let scale = 0.5 * (1 + 200 / (200 * 200 + down * down).squareRoot())
        let dy = move.y >= 0 ? move.y : resist(move.y)
        let dx = resist(move.x)
        let finger = CGPoint(x: touchInContainer.x + dx, y: touchInContainer.y + dy)
        let rect = fittedRect
        // 처음 잡은 사진 위의 점이 손가락 아래에 그대로 남게 줄임
        let moved = CGRect(x: finger.x + (rect.minX - touchInContainer.x) * scale,
                           y: finger.y + (rect.minY - touchInContainer.y) * scale,
                           width: rect.width * scale, height: rect.height * scale)
        placeFlight(moved, cropped: false)
        let chrome = 1 - min(1, down / 100)
        apply(backdrop: 1 - progress, chrome: chrome)
        if chrome < 0.5 { viewer?.borrowBarItems(from: grid) } else { viewer?.returnBarItems() }
        // 탭 막대는 보기 화면의 막대와 반대로 손가락을 따라 나타남 (순정처럼). 애니메이션 없이 바로
        if let bar = tabBar {
            UIView.performWithoutAnimation { bar.alpha = 1 - chrome }
        }
        // 아이패드: 위 단추들이 격자의 것으로 바로 바뀜 (순정). 화면 버튼이 사라지는 것과 같은 빠르기로
        let pad = viewer?.traitCollection.userInterfaceIdiom == .pad && viewer?.traitCollection.isWide == true
        let bars = pad ? 1 - chrome : progress
        barAnimator?.fractionComplete = bars
        lastProgress = progress
        context.updateInteractiveTransition(bars)
    }

    /// 손을 뗌: finish 면 썸네일로 줄어들며 닫히고, 아니면 제자리로 돌아감.
    /// 순정: 사진은 0.3초 튕김 없는 스프링으로 손가락 속도를 이어받고, 바탕·버튼은 남은 만큼 0.2초에 맞춰 선형으로
    func end(finish: Bool, velocity: CGPoint = .zero) {
        guard started, let context else {
            pendingEnd = finish
            return
        }
        guard !ending else { return }
        ending = true
        // 막대는 남은 만큼 마저 (닫힘) 또는 되돌아감 (취소). 사진 애니메이션(0.3초 남짓) 안에 끝남
        if let barAnimator {
            barAnimator.isReversed = !finish
            barAnimator.continueAnimation(withTimingParameters: UICubicTimingParameters(animationCurve: .easeOut),
                                          durationFactor: 0.9)
        }
        // 손가락 속도를 스프링 처음 속도로 (남은 거리에 대한 비율)
        let current = flight?.center ?? .zero
        let goal: CGPoint
        if finish, let thumb = thumbRect { goal = CGPoint(x: thumb.midX, y: thumb.midY) }
        else { goal = CGPoint(x: fittedRect.midX, y: fittedRect.midY) }
        let distance = hypot(goal.x - current.x, goal.y - current.y)
        let along = distance > 1 ? (velocity.x * (goal.x - current.x) + velocity.y * (goal.y - current.y)) / distance : 0
        let springVelocity = distance > 1 ? max(0, along) / distance : 0
        // 바탕·버튼: 남은 진행만큼 0.2초에 맞춰 선형
        let remaining = finish ? lastProgress : (1 - lastProgress)
        let fadeDuration = max(0.05, 0.2 * Double(remaining))
        let group = DispatchGroup()
        if finish {
            context.finishInteractiveTransition()
        } else {
            context.cancelInteractiveTransition()
        }
        group.enter()
        UIView.animate(springDuration: 0.3, bounce: 0, initialSpringVelocity: springVelocity, delay: 0, options: [], animations: {
            if finish {
                if let thumb = self.thumbRect {
                    self.placeFlight(thumb, cropped: true)
                } else {
                    self.flight?.alpha = 0
                }
            } else {
                self.placeFlight(self.fittedRect, cropped: false)
            }
        }, completion: { _ in group.leave() })
        group.enter()
        UIView.animate(withDuration: fadeDuration, delay: 0, options: [.curveLinear], animations: {
            self.apply(progress: finish ? 0 : 1)
        }, completion: { _ in group.leave() })
        group.notify(queue: .main) {
            self.finish(completed: finish)
        }
    }

    // MARK: - 준비 · 진행 · 정리

    /// 화면을 놓고 날아갈 사진을 만듦. 격자·보기 화면이 아니면 false
    private func setUp(_ context: UIViewControllerContextTransitioning) -> Bool {
        guard let fromVC = context.viewController(forKey: .from), let toVC = context.viewController(forKey: .to),
              let grid = (opening ? fromVC : toVC) as? PhotoGridSource,
              let viewer = (opening ? toVC : fromVC) as? ViewerViewController else { return false }
        PhotoTransitionAnimator.flying?.land()
        self.grid = grid
        self.viewer = viewer
        let container = context.containerView

        // 화면은 크기를 바꾸지 않고 제자리에 겹쳐 놓기만 함 (보기 화면이 위)
        if opening {
            viewer.view.frame = context.finalFrame(for: viewer)
            if viewer.view.superview !== container { container.addSubview(viewer.view) }
        } else {
            grid.view.frame = context.finalFrame(for: grid)
            if grid.view.superview !== container { container.insertSubview(grid.view, belowSubview: viewer.view) }
        }
        grid.view.layoutIfNeeded()
        viewer.view.layoutIfNeeded()
        viewer.prepareForPhotoTransition()

        let id = viewer.visibleAssetID
        fittedRect = container.convert(viewer.zoomAlignmentRect(), from: viewer.view)
        mediaSize = viewer.transitionMediaSize
        if mediaSize.width <= 0 || mediaSize.height <= 0 { mediaSize = fittedRect.size }

        // 닫을 때는 지금 보고 있는 사진의 칸으로 (화면 밖이면 격자가 먼저 그 칸이 보이게 스크롤)
        let source = grid.transitionSource(forAssetID: id, near: viewer.visibleAssetIndex, reveal: !opening)
        if let source {
            let rect = source.view.convert(source.view.bounds, to: container)
            if rect.width > 1, rect.height > 1, rect.intersects(container.bounds) {
                thumbRect = rect
                sourceView = source.view
            }
        }
        var image = opening ? (source?.image ?? viewer.transitionImage) : (viewer.transitionImage ?? source?.image)
        // 켠 직후의 칸에는 정사각형으로 잘린 작은 그림만 있음: 그대로 쓰면 원래 비율로 늘어나 보이므로 온전한 작은 그림으로
        if let square = image, !hasMediaRatio(square) { image = viewer.quickWholeImage() ?? square }

        // 열 때 썸네일이 없으면 날아갈 사진 없이 보기 화면 전체가 서서히 (닫을 때는 사진이 그 자리에서 사라짐)
        if let image, fittedRect.width > 1, fittedRect.height > 1, !(opening && thumbRect == nil) {
            let flight = UIView()
            flight.clipsToBounds = true
            flight.isUserInteractionEnabled = false
            let imageView = UIImageView(image: image)
            imageView.contentMode = .scaleToFill   // 비율은 자리 계산이 지킴
            flight.addSubview(imageView)
            container.addSubview(flight)
            self.flight = flight
            flightImage = imageView
            sourceView?.isHidden = true
            PhotoTransitionAnimator.flying = self
            viewer.setTransitionMediaHidden(true)
        }
        return true
    }

    /// progress 1: 보기 화면이 다 보임, 0: 격자만. 보기 화면 자신의 view 만 바꿈 (막대는 건드리지 않음)
    private func apply(progress: CGFloat) {
        apply(backdrop: progress, chrome: progress)
    }

    /// 바탕과 줄·막대를 따로 (끌어 닫을 때). 버튼으로 열고 닫을 때는 apply(progress:) 로 같이
    private func apply(backdrop: CGFloat, chrome: CGFloat) {
        guard let viewer else { return }
        viewer.setTransitionAppearance(backdrop: backdrop, chrome: chrome)
        if flight == nil { viewer.view.alpha = backdrop }
    }

    /// 그림의 비율이 사진의 비율과 같은지 (잘린 썸네일이 아닌지)
    private func hasMediaRatio(_ image: UIImage) -> Bool {
        guard image.size.width > 0, image.size.height > 0, mediaSize.width > 0, mediaSize.height > 0 else { return true }
        let ratio = (image.size.width / image.size.height) / (mediaSize.width / mediaSize.height)
        return abs(ratio - 1) < 0.05
    }

    /// 날아가는 사진을 rect 에. cropped 면 정사각형 썸네일처럼 가운데를 꽉 채워 자르고, 아니면 사진 전체
    private func placeFlight(_ rect: CGRect, cropped: Bool) {
        guard let flight, let flightImage else { return }
        flight.frame = rect
        let bounds = CGRect(origin: .zero, size: rect.size)
        // 온전한 그림을 못 구했으면(잘린 썸네일) 늘이지 않고 꽉 채움
        if let image = flightImage.image, !hasMediaRatio(image) {
            flightImage.frame = Geo.fill(image.size, in: bounds)
            return
        }
        flightImage.frame = cropped ? Geo.fill(mediaSize, in: bounds) : Geo.screen(mediaSize, in: bounds)
    }

    private func finish(completed: Bool) {
        viewerStays = opening == completed
        viewer?.returnBarItems()
        land()
        complete(completed)
    }

    private var viewerStays: Bool?

    /// 날던 사진을 치우고 진짜 사진·칸을 보임
    private func land() {
        touchWatch = []
        guard flight != nil else { return }
        let flownImage = flightImage?.image
        flight?.removeFromSuperview()
        flight = nil
        flightImage = nil
        sourceView?.isHidden = false
        viewer?.setTransitionMediaHidden(false, placeholder: (viewerStays ?? opening) ? flownImage : nil)
    }

    private func complete(_ completed: Bool) {
        let viewerShown = opening == completed
        if let viewer {
            viewer.view.alpha = 1
            let shown: CGFloat = viewerShown ? 1 : 0
            viewer.setTransitionAppearance(backdrop: shown, chrome: shown)
        }
        if !completed && !opening {
            // 닫기를 취소함: 밑에 깔았던 격자를 치움
            grid?.view.removeFromSuperview()
        }
        let context = self.context
        self.context = nil
        context?.completeTransition(completed)
        settleBars(closed: completed)
    }

    /// 끌어 닫은 뒤 막대 정리. 손가락 전환 중에 시작된 막대 애니메이션(탭 막대 투명도, 내비게이션 막대 위치·크기)이
    /// 끝나지 않고 멈춘 채 남는 일이 있어 지우고 다시 맞춤
    private var tabBar: UITabBar? {
        guard isInteractive, !opening else { return nil }
        return grid?.tabBarController?.tabBar
    }

    private func settleBars(closed: Bool) {
        guard let bar = tabBar else { return }
        // 내비게이션 막대도 같은 일을 겪음 (위치·크기 애니메이션이 멈춘 채 남아 막대가 전환 중으로 남고 버튼이 안 눌림)
        if let navigationBar = grid?.navigationController?.navigationBar {
            navigationBar.layer.removeAllAnimations()
        }
        bar.layer.removeAnimation(forKey: "opacity")
        if closed {
            // 닫힘: 남은 만큼 짧게 나타남
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                bar.alpha = 1
            }
        } else {
            // 취소: 보기 화면이 탭 막대를 다시 숨김. 다음에 보일 때 투명하지 않게 투명도만 되돌림
            bar.alpha = 1
        }
    }
}
