import AVFoundation
import CoreLocation
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// 그림 자리 계산
enum Geo {
    /// size 를 rect 안에 다 보이게 (남는 곳은 비움)
    static func fit(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, rect.width > 0, rect.height > 0 else { return rect }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let width = size.width * scale, height = size.height * scale
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

    /// size 로 rect 를 꽉 채우게 (넘치는 곳은 잘림)
    static func fill(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, rect.width > 0, rect.height > 0 else { return rect }
        let scale = max(rect.width / size.width, rect.height / size.height)
        let width = size.width * scale, height = size.height * scale
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

    /// 화면에 놓는 자리. 순정: 1.1배까지만 키우면 화면이 꽉 차는 사진은 채우고(가장자리 조금 잘림), 아니면 다 보이게
    /// (아이패드 시뮬레이터에서 비율을 바꿔 가며 확인: 1.095배는 채우고 1.105배는 안 채움)
    static func screen(_ size: CGSize, in rect: CGRect) -> CGRect {
        let whole = fit(size, in: rect), full = fill(size, in: rect)
        return whole.width > 0 && full.width / whole.width <= 1.1 ? full : whole
    }

    static func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * t,
               y: a.minY + (b.minY - a.minY) * t,
               width: a.width + (b.width - a.width) * t,
               height: a.height + (b.height - a.height) * t)
    }
}

/// 영상 그림판 (AVPlayerLayer 를 그대로 씀)
final class PlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// 사진 한 장 (확대 가능). Live Photo 는 길게 눌러 재생, 영상은 이 안에서 바로 재생.
/// 정보를 열면 사진이 위쪽을 꽉 채우고 그 아래에 정보 카드가 이어져 한 장처럼 위아래로 스크롤됨.
/// (이 화면의 맨 바깥 view 는 움직이지 않음. 움직이는 건 안쪽의 우리 view 들뿐)
final class AssetPageViewController: UIViewController, UIScrollViewDelegate {
    private(set) var asset: PHAsset
    var onSingleTap: (() -> Void)?
    /// 확대가 시작될 때 (순정: 확대하면 막대가 숨고 바탕이 검게)
    var onZoomIn: (() -> Void)?
    /// 확대했다가 원래 크기로 돌아옴 (순정: 확대하며 숨긴 화면 버튼이 다시 나타남)
    var onZoomOut: (() -> Void)?
    /// 정보 카드 안의 버튼·줄을 눌렀을 때
    var onInfoAction: ((InfoAction) -> Void)?
    /// 같은 사진의 값이 바뀌었을 때 (날짜 조정 등)
    var onAssetReplaced: ((PHAsset) -> Void)?
    /// 정보를 연 채 맨 위에서 아래로 당겼을 때 (정보 닫기)
    var onInfoPullDown: (() -> Void)?
    /// 영상 상태가 바뀜 (불러옴 · 재생 · 멈춤 · 끝)
    var onPlaybackChange: (() -> Void)?
    /// 영상 소리 끔 (보기 화면을 닫아도 앱이 켜져 있는 동안 기억)
    /// 순정처럼 처음엔 소리 없이 재생. 한 번 켜면 앱을 끌 때까지 켜진 채로
    static var videoMuted = true {
        didSet { observeBackgroundForMute() }
    }
    /// 순정 PXVideoMuteController: 앱이 뒤로 가면 음소거 상태를 처음으로 되돌림
    private static var muteObserver: NSObjectProtocol?
    private static func observeBackgroundForMute() {
        guard muteObserver == nil else { return }
        muteObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                              object: nil, queue: .main) { _ in
            videoMuted = true
        }
    }

    private let pageScroll = UIScrollView()   // 정보 모드에서 사진 + 정보를 한 장으로 세로 스크롤
    private let mediaClip = UIView()          // 사진이 보이는 영역 (정보 모드에서 위쪽으로 줄어듦)
    private let zoomScroll = ZoomScrollView()   // 두 손가락 확대
    private let mediaView = UIView()          // 확대되는 것. 사진·Live·영상이 다 이 안에
    /// 이번 핀치에서 커졌다고 알렸는지, 원래 크기에서 시작해 작아지면 모서리를 둥글게 할지
    private var zoomInReported = false
    private var roundsWhenSmall = false
    private let imageView = UIImageView()
    private var livePhotoView: PHLivePhotoView?
    private var playerView: PlayerView?
    /// 받는 중 표시 (가운데 큰 동글이 + 퍼센트). 페이지 배치와 따로 놀게 프레임으로만 놓음
    private let loadingBadge = LoadingBadge()
    /// 진행 콜백은 아주 자주 옴: 퍼센트가 바뀔 때만 메인으로 보냄 (메인이 막히면 좌우 넘기기가 안 먹음)
    private let progressLock = NSLock()
    private var lastPercent = -1
    /// iCloud 에서 받는 중·실패 표시 (가운데 아래)
    private let cloudLabel = PaddedLabel()
    private var infoPanel: InfoPanelView?
    private var panelHeight: CGFloat?
    private(set) var infoProgress: CGFloat = 0

    private var requestID: PHImageRequestID = PHInvalidImageRequestID
    /// 화면 크기 그림 요청 (이웃을 미리 받아 둔 캐시에서 바로 옴)
    private var screenRequestID: PHImageRequestID = PHInvalidImageRequestID

    /// 순정: 먼저 화면 크기 × 배율로 받음. 넘기기 전에 이웃도 같은 크기로 미리 받아 둠
    static func screenTarget(_ size: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }
    static let screenOptions: PHImageRequestOptions = {
        let options = PHImageRequestOptions()
        // iCloud 에만 있는 사진: 높은 화질만 기다리면 원본을 다 받을 때까지 빈 화면 → 빠른 미리보기 먼저, 받는 대로 선명하게
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return options
    }()
    private var liveRequestID: PHImageRequestID = PHInvalidImageRequestID
    private var videoRequestID: PHImageRequestID = PHInvalidImageRequestID
    private var loadedSize: CGSize = .zero
    private var layoutSize: CGSize = .zero
    private var isActive = false      // 지금 보고 있는 사진인지 (viewDidAppear ~ viewWillDisappear)
    private var hintPlayed = false
    private var liveEnabled: Bool
    private(set) var player: AVPlayer?
    private var videoFailed = false
    private var statusObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?

    /// 확대해서 보는 중인지 (이때는 아래로 쓸어 닫기·정보 열기를 안 함)
    var isZoomed: Bool { zoomScroll.zoomScale > 1.01 }
    var isVideo: Bool { asset.mediaType == .video }
    var isLivePhoto: Bool { asset.mediaType == .image && asset.mediaSubtypes.contains(.photoLive) }
    var isPlaying: Bool { (player?.rate ?? 0) != 0 }

    init(asset: PHAsset, liveEnabled: Bool) {
        self.asset = asset
        self.liveEnabled = liveEnabled
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        let manager = PHImageManager.default()
        for id in [requestID, liveRequestID, videoRequestID] where id != PHInvalidImageRequestID {
            manager.cancelImageRequest(id)
        }
        if screenRequestID != PHInvalidImageRequestID { Thumbs.viewerManager.cancelImageRequest(screenRequestID) }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        player?.pause()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        pageScroll.frame = view.bounds
        pageScroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pageScroll.contentInsetAdjustmentBehavior = .never
        pageScroll.showsVerticalScrollIndicator = false
        pageScroll.showsHorizontalScrollIndicator = false
        pageScroll.alwaysBounceVertical = true
        pageScroll.isScrollEnabled = false
        pageScroll.scrollsToTop = false
        pageScroll.delegate = self
        if #available(iOS 26.0, *) {
            pageScroll.topEdgeEffect.isHidden = true
            zoomScroll.topEdgeEffect.isHidden = true
        }
        view.addSubview(pageScroll)

        mediaClip.clipsToBounds = true
        pageScroll.addSubview(mediaClip)

        zoomScroll.delegate = self
        zoomScroll.minimumZoomScale = 1
        zoomScroll.maximumZoomScale = 5
        zoomScroll.showsVerticalScrollIndicator = false
        zoomScroll.showsHorizontalScrollIndicator = false
        zoomScroll.contentInsetAdjustmentBehavior = .never
        zoomScroll.scrollsToTop = false
        // 순정: 확대한 사진을 끌면 빨리 멈춤
        zoomScroll.decelerationRate = .fast
        mediaClip.addSubview(zoomScroll)

        zoomScroll.addSubview(mediaView)
        imageView.contentMode = .scaleAspectFit
        imageView.frame = mediaView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mediaView.addSubview(imageView)

        cloudLabel.font = .systemFont(ofSize: 13, weight: .medium)
        cloudLabel.textColor = .white
        cloudLabel.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        cloudLabel.layer.cornerRadius = 12
        cloudLabel.clipsToBounds = true
        cloudLabel.numberOfLines = 0
        cloudLabel.textAlignment = .center
        cloudLabel.isHidden = true
        cloudLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cloudLabel)
        NSLayoutConstraint.activate([
            cloudLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cloudLabel.topAnchor.constraint(equalTo: view.centerYAnchor, constant: 28),
            cloudLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
        ])
        loadingBadge.frame = CGRect(x: 0, y: 0, width: LoadingBadge.side, height: LoadingBadge.side)
        loadingBadge.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        loadingBadge.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        view.addSubview(loadingBadge)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        zoomScroll.addGestureRecognizer(doubleTap)
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(singleTapped))
        singleTap.require(toFail: doubleTap)
        zoomScroll.addGestureRecognizer(singleTap)

        NotificationCenter.default.addObserver(self, selector: #selector(appWillResignActive),
                                               name: UIApplication.willResignActiveNotification, object: nil)

        // 손쉬운 사용: 사진 한 장이 하나의 요소 (두 번 탭 = 단추 보이기/숨기기, 확대·축소 지원)
        zoomScroll.isAccessibilityElement = true
        zoomScroll.accessibilityTraits = [.image, .supportsZoom]
        zoomScroll.accessibilityLabel = AssetCell.spoken(asset)
        zoomScroll.onActivate = { [weak self] in self?.singleTapped() }
        zoomScroll.onZoom = { [weak self] larger in
            guard let self, self.infoProgress <= 0 else { return }
            let scale = min(self.zoomScroll.maximumZoomScale, max(1, self.zoomScroll.zoomScale * (larger ? 2 : 0.5)))
            self.zoomScroll.setZoomScale(scale, animated: true)
            self.loadFullResolutionIfNeeded()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        if size != layoutSize {
            layoutSize = size
            if zoomScroll.zoomScale != 1 {
                zoomScroll.zoomScale = 1
                updateLiveVisibility()
                // 돌려서 원래 크기로 돌아온 것도 줄인 것과 같음 (확대하며 숨긴 단추가 다시 나오게)
                DispatchQueue.main.async { [weak self] in self?.onZoomOut?() }
            }
            panelHeight = nil
        }
        applyLayout()
        loadImageIfNeeded()
        loadLiveIfNeeded()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        loadVideoIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isActive = true
        if isVideo {
            if player != nil {
                play()
            } else {
                loadVideoIfNeeded()
            }
        }
        playHintIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isActive = false
        if isPlaying { pausePlayback() }
        livePhotoView?.stopPlayback()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isZoomed { zoomScroll.setZoomScale(1, animated: false) }
    }

    @objc private func appWillResignActive() {
        if isPlaying { pausePlayback() }
    }

    // MARK: - 배치

    private var mediaSize: CGSize {
        if asset.pixelWidth > 0 && asset.pixelHeight > 0 {
            return CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
        }
        return view.bounds.size
    }

    /// 정보를 다 열었을 때 사진 자리 (순정 PUOneUpViewControllerSpec prefersSquareImageInDetails:
    /// 세로 화면은 폭만큼의 정사각형, 높이의 절반까지 (squareImageCapToHalfHeight). 가로 화면은 위 30%)
    private var infoMediaRect: CGRect {
        let b = view.bounds
        let height = b.height >= b.width ? min(b.width, b.height / 2) : (b.height * 0.3)
        return CGRect(x: 0, y: 0, width: b.width, height: height.rounded())
    }

    /// 정보 진행도(0: 사진만 ~ 1: 사진은 위쪽을 꽉, 아래에 정보)에 맞춰 자리를 잡음
    private func applyLayout() {
        let bounds = CGRect(origin: .zero, size: view.bounds.size)
        guard bounds.width > 0, bounds.height > 0 else { return }
        let progress = infoProgress
        let top = infoMediaRect
        let clip = Geo.lerp(bounds, top, progress)
        // 변형(아래로 끌어 닫기)이 걸려 있어도 안전하게 크기와 중심으로 놓음
        mediaClip.bounds = CGRect(origin: .zero, size: clip.size)
        mediaClip.center = CGPoint(x: clip.midX, y: clip.midY)
        let clipBounds = mediaClip.bounds
        if zoomScroll.frame != clipBounds {
            if zoomScroll.zoomScale != 1 { zoomScroll.zoomScale = 1 }
            zoomScroll.frame = clipBounds
        }
        if !isZoomed {
            if progress <= 0 {
                // 순정: 사진 자체만 확대 대상 (검은 여백으로 끌려 들어가지 않게). 가운데 맞춤은 여백(inset)으로
                let fit = Geo.screen(mediaSize, in: clipBounds)
                mediaView.frame = CGRect(origin: .zero, size: fit.size)
                zoomScroll.contentSize = fit.size
                updateMaximumZoom(fit: fit.size)
                centerZoomContent(resetOffset: true)
            } else {
                zoomScroll.contentInset = .zero
                // 화면에 맞춘 크기(aspect fit)에서 위쪽을 꽉 채운 크기(aspect fill)로
                let fit = Geo.screen(mediaSize, in: bounds)
                let fill = Geo.fill(mediaSize, in: top)
                mediaView.frame = Geo.lerp(fit, fill, progress).offsetBy(dx: -clip.minX, dy: -clip.minY)
                zoomScroll.contentSize = clipBounds.size
            }
        }

        var contentHeight = bounds.height
        if let panel = infoPanel {
            let height = panelHeight ?? measurePanel(width: bounds.width)
            let finalY = top.maxY + InfoPanelView.cardSpacing
            let y = bounds.height + (finalY - bounds.height) * progress
            panel.frame = CGRect(x: 0, y: y, width: bounds.width, height: height)
            panel.alpha = min(1, progress * 1.4)
            contentHeight = max(bounds.height, finalY + height + view.safeAreaInsets.bottom + 20)
        }
        let contentSize = CGSize(width: bounds.width, height: contentHeight)
        if pageScroll.contentSize != contentSize {
            pageScroll.contentSize = contentSize
        }
    }

    private func measurePanel(width: CGFloat) -> CGFloat {
        guard let panel = infoPanel else { return 0 }
        let size = panel.systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                                                 withHorizontalFittingPriority: .required,
                                                 verticalFittingPriority: .fittingSizeLevel)
        panelHeight = size.height
        return size.height
    }

    /// 사진이 실제로 보이는 자리 (확대 전환이 맞출 곳)
    func mediaFrame(in target: UIView) -> CGRect {
        let fit = Geo.fit(mediaSize, in: mediaView.bounds)
        let rect = mediaView.convert(fit, to: target)
        let clip = mediaClip.convert(mediaClip.bounds, to: target)
        let visible = rect.intersection(clip)
        return (visible.isNull || visible.isEmpty) ? rect : visible
    }

    // MARK: - 정보

    /// 0: 사진만, 1: 사진이 위를 꽉 채우고 아래에 정보 (애니메이션 블록 안에서 불러도 됨)
    func setInfoProgress(_ value: CGFloat) {
        let progress = min(1, max(0, value))
        if progress > 0 {
            ensureInfoPanel()
            if isZoomed { zoomScroll.setZoomScale(1, animated: false) }
        }
        infoProgress = progress
        pageScroll.isScrollEnabled = progress >= 1
        zoomScroll.pinchGestureRecognizer?.isEnabled = progress <= 0
        if progress < 1, pageScroll.contentOffset != .zero {
            pageScroll.contentOffset = .zero
        }
        applyLayout()
    }

    private func ensureInfoPanel() {
        guard infoPanel == nil, isViewLoaded else { return }
        let panel = InfoPanelView(asset: asset)
        panel.alpha = 0
        panel.frame = CGRect(x: 0, y: view.bounds.height, width: view.bounds.width, height: 0)
        panel.onContentChange = { [weak self] in
            guard let self else { return }
            self.panelHeight = nil
            self.view.setNeedsLayout()
        }
        panel.onAction = { [weak self] action in
            self?.onInfoAction?(action)
        }
        pageScroll.addSubview(panel)
        infoPanel = panel
    }

    /// 같은 사진의 새 값으로 바꿈 (날짜 조정 등. 그림은 그대로)
    func replaceAsset(_ fresh: PHAsset) {
        guard fresh.localIdentifier == asset.localIdentifier else { return }
        asset = fresh
        onAssetReplaced?(fresh)
        if isViewLoaded { zoomScroll.accessibilityLabel = AssetCell.spoken(fresh) }
        infoPanel?.update(asset: fresh)
    }

    /// 넘기고 남은 화면을 원래대로
    func resetTransientState() {
        mediaClip.transform = .identity
        if infoProgress != 0 { setInfoProgress(0) }
    }

    /// 우리 전환으로 닫을 수 없을 때 아래로 끌어 닫는 동안 (우리 view 만 움직임)
    func setDismissDrag(_ transform: CGAffineTransform) {
        mediaClip.transform = transform
    }

    /// 사진 전환 동안 이 화면의 사진을 숨김 (날아가는 사진과 겹쳐 두 장으로 보이지 않게)
    func setMediaHidden(_ hidden: Bool) {
        guard isViewLoaded else { return }
        mediaClip.isHidden = hidden
    }

    var zoomScrollView: UIScrollView { zoomScroll }

    /// 지금 보이는 그림 (닫힐 때 날아가는 사진으로 씀)
    var displayedImage: UIImage? {
        isViewLoaded ? imageView.image : nil
    }

    /// 아직 그림이 안 왔으면 썸네일을 대신 보여 줌 (열기 전환이 끝났을 때 사진이 비어 보이지 않게. 큰 그림이 오면 바뀜)
    func showPlaceholderIfEmpty(_ image: UIImage) {
        guard isViewLoaded, imageView.image == nil else { return }
        imageView.image = image
    }

    /// 사진 전환 전에 확대·끌기 변형을 바로 풀어 둠 (날아가는 사진이 화면에 맞춘 자리에서 시작하게)
    func resetForTransition() {
        guard isViewLoaded else { return }
        mediaClip.transform = .identity
        if isZoomed { zoomScroll.setZoomScale(1, animated: false) }
    }

    // MARK: - 불러오기

    private func loadImageIfNeeded() {
        let size = view.bounds.size
        guard size.width > 0, size.height > 0, loadedSize != size else { return }
        loadedSize = size
        if requestID != PHInvalidImageRequestID {
            PHImageManager.default().cancelImageRequest(requestID)
        }
        if screenRequestID != PHInvalidImageRequestID {
            Thumbs.viewerManager.cancelImageRequest(screenRequestID)
        }
        // 1) 화면 크기 (미리 받아 둔 캐시에서 바로)
        let screen = AssetPageViewController.screenTarget(size, scale: traitCollection.displayScale)
        screenRequestID = Thumbs.viewerManager.requestImage(for: asset, targetSize: screen, contentMode: .aspectFit,
                                                      options: AssetPageViewController.screenOptions) { [weak self] image, _ in
            guard let self, let image else { return }
            // 더 선명한 그림이 먼저 왔으면 덮지 않음
            if let current = self.imageView.image,
               current.size.width * current.scale >= image.size.width * image.scale { return }
            self.imageView.image = image
        }
        // 2) 확대해도 볼 만하게 화면의 2.5배까지
        let scale = traitCollection.displayScale * 2.5
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        if !isVideo {
            options.progressHandler = { [weak self] progress, _, _, _ in self?.cloudProgress(progress) }
        }
        requestID = PHImageManager.default().requestImage(for: asset, targetSize: target, contentMode: .aspectFit,
                                                          options: options) { [weak self] image, info in
            guard let self else { return }
            guard let image else { self.cloudFailure(info); return }
            if (info?[PHImageResultIsDegradedKey] as? Bool) != true, !self.videoFailed {
                DispatchQueue.main.async {
                    self.loadFailed = false
                    self.showCloud(nil)
                }
            }
            self.showSharper(image)
        }
    }

    /// iCloud 진행·실패 글자 (메인 줄에서)
    private func showCloud(_ text: String?) {
        // 영상을 받는 중이면 그림이 끝나도 표시는 그대로
        if text == nil, videoRequestID == PHInvalidImageRequestID { loadingBadge.hide() }
        guard cloudLabel.text != text else { return }
        cloudLabel.text = text
        cloudLabel.isHidden = text == nil
    }

    /// 아무 줄에서나 불림. 같은 퍼센트면 버림
    private func cloudProgress(_ progress: Double) {
        let percent = min(100, max(0, Int(progress * 100)))
        progressLock.lock()
        let changed = percent != lastPercent
        lastPercent = percent
        progressLock.unlock()
        guard changed else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // 영상은 다 받아도 재생 준비가 끝날 때(완료 콜백)까지 동글이를 둠
            if percent >= 100, !self.isVideo { self.loadingBadge.hide() } else { self.loadingBadge.show(percent: min(percent, 99)) }
        }
    }

    /// 요청 결과의 오류를 글자로 (받기 실패 원인을 폰에서 바로 보이게). 누르면 다시 받음
    private func cloudFailure(_ info: [AnyHashable: Any]?) {
        guard (info?[PHImageCancelledKey] as? Bool) != true else { return }
        let reason: String
        if let error = info?[PHImageErrorKey] as? NSError {
            reason = "iCloud에서 받지 못했어요 (\(error.domain) \(error.code))\n\(error.localizedDescription)"
        } else {
            reason = isVideo ? "비디오를 불러오지 못했어요" : "사진을 불러오지 못했어요"
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.loadFailed = true
            self.loadingBadge.hide()
            self.showCloud(reason + "\n\n눌러서 다시 시도")
        }
    }

    private var loadFailed = false

    private func retryLoading() {
        loadFailed = false
        cloudLabel.text = nil
        cloudLabel.isHidden = true
        loadedSize = .zero
        loadImageIfNeeded()
        if isVideo, player == nil {
            videoFailed = false
            loadVideoIfNeeded()
        }
    }

    /// 순정 fullQualityCrossfadeBehavior: 낮은 화질 → 높은 화질은 0.8초 겹쳐 바뀜
    private func showSharper(_ image: UIImage) {
        guard let current = imageView.image else {
            imageView.image = image
            return
        }
        guard current.size.width * current.scale < image.size.width * image.scale else { return }
        UIView.transition(with: imageView, duration: 0.8, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.imageView.image = image
        }
    }

    /// 순정: 확대하면 원본 화질로 (FigPhotoTiledLayer). 우리는 화면 2.5배를 넘게 확대했을 때 원본을 한 번 받음
    private var fullRequested = false
    func loadFullResolutionIfNeeded() {
        guard !fullRequested, zoomScroll.zoomScale > 2.5, !isVideo else { return }
        fullRequested = true
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        PHImageManager.default().requestImage(for: asset, targetSize: PHImageManagerMaximumSize, contentMode: .aspectFit,
                                              options: options) { [weak self] image, _ in
            guard let self, let image else { return }
            self.showSharper(image)
        }
    }

    /// Live Photo 는 시스템의 PHLivePhotoView 로 (길게 누르면 재생)
    private func loadLiveIfNeeded() {
        guard isLivePhoto, liveEnabled, livePhotoView == nil, view.bounds.width > 0 else { return }
        let live = PHLivePhotoView(frame: mediaView.bounds)
        live.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        live.contentMode = .scaleAspectFit
        live.backgroundColor = .clear
        mediaView.addSubview(live)
        livePhotoView = live

        let scale = traitCollection.displayScale
        let target = CGSize(width: view.bounds.width * scale, height: view.bounds.height * scale)
        let options = PHLivePhotoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        liveRequestID = PHImageManager.default().requestLivePhoto(for: asset, targetSize: target, contentMode: .aspectFit,
                                                                  options: options) { [weak self] livePhoto, _ in
            DispatchQueue.main.async {
                guard let self, let livePhoto else { return }
                self.liveRequestID = PHInvalidImageRequestID
                self.livePhotoView?.livePhoto = livePhoto
                self.playHintIfNeeded()
            }
        }
    }

    /// Live 화면은 화면 크기 그림이라 확대하면 흐림: 확대한 동안은 숨겨서 밑의 선명한 사진이 보이게
    private func updateLiveVisibility() {
        guard let live = livePhotoView else { return }
        let hide = !liveEnabled || isZoomed
        guard live.isHidden != hide else { return }
        if hide { live.stopPlayback() }
        live.isHidden = hide
    }

    /// 순정처럼 사진이 나타날 때 짧게 한 번 움직임
    private func playHintIfNeeded() {
        guard isActive, liveEnabled, !hintPlayed, let live = livePhotoView, live.livePhoto != nil else { return }
        hintPlayed = true
        live.startPlayback(with: .hint)
    }

    /// Live 켬/끔 (사진 자체는 안 바꿈. 이 앱에서만 기억)
    func setLiveEnabled(_ on: Bool) {
        liveEnabled = on
        if on {
            updateLiveVisibility()
            loadLiveIfNeeded()
            if isActive, let live = livePhotoView, live.livePhoto != nil {
                live.startPlayback(with: .hint)
            }
        } else {
            livePhotoView?.stopPlayback()
            livePhotoView?.isHidden = true
        }
    }

    // MARK: - 영상 (화면 안에서 바로 재생)

    private func loadVideoIfNeeded() {
        guard isVideo, isViewLoaded, player == nil, videoRequestID == PHInvalidImageRequestID, !videoFailed else { return }
        progressLock.lock(); lastPercent = -1; progressLock.unlock()
        loadingBadge.show(percent: nil, after: 0.25)
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic
        options.progressHandler = { [weak self] progress, _, _, _ in self?.cloudProgress(progress) }
        videoRequestID = PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { [weak self] item, info in
            DispatchQueue.main.async {
                guard let self else { return }
                self.videoRequestID = PHInvalidImageRequestID
                self.loadingBadge.hide()
                guard let item else {
                    self.cloudFailure(info)
                    self.videoFailed = true
                    self.onPlaybackChange?()
                    return
                }
                self.attachPlayer(item)
            }
        }
    }

    private func attachPlayer(_ item: AVPlayerItem) {
        guard player == nil else { return }
        let player = AVPlayer(playerItem: item)
        player.isMuted = AssetPageViewController.videoMuted
        // 순정: 1초 이상 동영상은 반복 재생
        player.actionAtItemEnd = .none
        let playerView = PlayerView(frame: mediaView.bounds)
        playerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerView.isUserInteractionEnabled = false
        playerView.backgroundColor = .clear
        playerView.playerLayer.videoGravity = .resizeAspect
        playerView.playerLayer.player = player
        mediaView.addSubview(playerView)
        self.playerView = playerView
        self.player = player
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item,
                                                             queue: .main) { [weak self] _ in
            guard let self, let player = self.player else { return }
            let total = player.currentItem?.duration.seconds ?? 0
            if total.isFinite, total >= 1 {
                player.seek(to: .zero)
                player.play()
            } else {
                player.pause()
            }
            self.onPlaybackChange?()
        }
        // 파일이 깨져 재생할 수 없으면 '재생 중'인 척 멈춰 있지 않고 알림
        statusObserver = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            DispatchQueue.main.async { self?.playbackFailed(item) }
        }
        if isActive { play() }
        onPlaybackChange?()
    }

    private func playbackFailed(_ item: AVPlayerItem) {
        guard player?.currentItem === item else { return }
        statusObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        playerView?.removeFromSuperview()
        playerView = nil
        player = nil
        videoFailed = true
        cloudFailure(nil)
        onPlaybackChange?()
    }

    private func configureAudioSession() {
        // 소리를 켜면 무음 스위치와 상관없이 들리게, 끄면 다른 앱 소리를 끊지 않게
        if AssetPageViewController.videoMuted {
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
        } else {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        }
    }

    func play() {
        guard let player else {
            // 불러오다 실패했으면 다시 (안내 글자도 지움)
            if loadFailed { retryLoading(); return }
            videoFailed = false
            loadVideoIfNeeded()
            return
        }
        // 옆 영상은 미리 만들어져 있어서, 그사이 바뀐 소리 켬/끔을 여기서 맞춤
        player.isMuted = AssetPageViewController.videoMuted
        configureAudioSession()
        if let item = player.currentItem {
            let total = item.duration.seconds
            if total.isFinite, total > 0, player.currentTime().seconds >= total - 0.05 {
                player.seek(to: .zero)
            }
        }
        player.play()
        onPlaybackChange?()
    }

    func pausePlayback() {
        player?.pause()
        onPlaybackChange?()
    }

    func togglePlay() {
        if isPlaying {
            pausePlayback()
        } else {
            play()
        }
    }

    func applyMute() {
        player?.isMuted = AssetPageViewController.videoMuted
        if isPlaying { configureAudioSession() }
    }

    /// 0...1 자리로 이동
    func seek(fraction: Double) {
        guard let player, let item = player.currentItem else { return }
        let total = item.duration.seconds
        guard total.isFinite, total > 0 else { return }
        let time = CMTime(seconds: total * min(1, max(0, fraction)), preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: - 확대 · 누르기

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        scrollView === zoomScroll ? mediaView : nil
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        loadFullResolutionIfNeeded()
        // 오므려서 원래 크기(또는 더 작게)로 놓았을 때
        if scrollView === zoomScroll, scale <= 1.01 { onZoomOut?() }
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard scrollView === zoomScroll, infoProgress <= 0 else { return }
        centerZoomContent(resetOffset: false)
        updateLiveVisibility()
        // 순정: 벌려서 커질 때만 버튼이 숨고 검은 바탕. 원래 크기에서 오므리면 바탕은 그대로, 모서리만 살짝 둥글게
        let scale = scrollView.zoomScale
        if scrollView.isZooming, !zoomInReported, scale > 1.001 {
            zoomInReported = true
            onZoomIn?()
        }
        let radius = roundsWhenSmall && scale < 0.999 ? min(6, (1 - scale) * 60) / scale : 0
        if mediaView.layer.cornerRadius != radius {
            mediaView.layer.cornerRadius = radius
            mediaView.clipsToBounds = radius > 0
        }
    }

    /// 사진이 화면보다 작은 쪽은 여백으로 가운데에 (확대해도 사진 밖으로 끌려가지 않음)
    private func centerZoomContent(resetOffset: Bool) {
        let bounds = zoomScroll.bounds.size, content = zoomScroll.contentSize
        // 확대하지 않았으면 넘친 만큼(화면을 채운 사진)도 여백을 빼서 끌리지 않게
        let low: CGFloat = zoomScroll.zoomScale > 1.001 ? 0 : -.greatestFiniteMagnitude
        let x = max(low, (bounds.width - content.width) / 2), y = max(low, (bounds.height - content.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if zoomScroll.contentInset != inset { zoomScroll.contentInset = inset }
        if resetOffset { zoomScroll.contentOffset = CGPoint(x: -x, y: -y) }
    }

    /// 순정: 최대 확대 = 사진 원본 화소가 화면 화소와 1:1 이 되는 배율의 6배 (12MP 면 약 20배)
    private func updateMaximumZoom(fit: CGSize) {
        guard fit.width > 0 else { return }
        let native = CGFloat(max(1, asset.pixelWidth)) / (fit.width * traitCollection.displayScale)
        zoomScroll.maximumZoomScale = max(2.5, native * 6)
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        guard scrollView === zoomScroll else { return }
        zoomInReported = false
        roundsWhenSmall = !isZoomed
    }

    /// 정보를 연 채 맨 위에서 아래로 당기면 정보를 닫음
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard scrollView === pageScroll, infoProgress >= 1 else { return }
        let y = scrollView.contentOffset.y
        if y < -50 || (y < 0 && velocity.y < -0.5) {
            targetContentOffset.pointee = .zero
            DispatchQueue.main.async { [weak self] in
                self?.onInfoPullDown?()
            }
        }
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        guard infoProgress <= 0 else { return }
        if isZoomed {
            zoomScroll.setZoomScale(1, animated: true)
            onZoomOut?()
        } else {
            let point = gesture.location(in: mediaView)
            // 순정: 화면을 꽉 채우는 배율이 1.01 이하(이미 꽉 참)면 2.5배, 2 미만이면 2배, 아니면 꽉 채우는 배율.
            // 최대 확대에 묶이지 않음
            let bounds = zoomScroll.bounds
            let fit = mediaView.bounds
            // 배율은 다 보이는 크기를 기준으로 셈 (화면을 채워 둔 사진은 이미 조금 커져 있음)
            let whole = Geo.fit(mediaSize, in: bounds)
            let fillScale = whole.width > 0 && whole.height > 0 ? max(bounds.width / whole.width, bounds.height / whole.height) : 2
            let base = fit.width > 0 ? whole.width / fit.width : 1
            let targetScale = (fillScale <= 1.01 ? 2.5 : (fillScale < 2 ? 2 : fillScale)) * base
            if targetScale > zoomScroll.maximumZoomScale { zoomScroll.maximumZoomScale = targetScale }
            onZoomIn?()
            let width = zoomScroll.bounds.width / targetScale
            let height = zoomScroll.bounds.height / targetScale
            // 사진 밖(검은 여백)이 안 보이게 사진 안으로 붙임
            func clamp(_ value: CGFloat, _ size: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
                high - low <= size ? (low + high - size) / 2 : min(max(value, low), high - size)
            }
            let x = clamp(point.x - width / 2, width, fit.minX, fit.maxX)
            let y = clamp(point.y - height / 2, height, fit.minY, fit.maxY)
            // 순정: UIView 애니메이션 0.3초
            UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                self.zoomScroll.zoom(to: CGRect(x: x, y: y, width: width, height: height), animated: false)
            } completion: { _ in self.loadFullResolutionIfNeeded() }
        }
    }

    @objc private func singleTapped() {
        if loadFailed { retryLoading(); return }
        onSingleTap?()
    }
}

/// 사진 확대 스크롤. 확대한 사진이 이미 옆 끝에 닿아 있을 때 같은 쪽으로 더 밀면 시작하지 않아서
/// 바깥의 사진 넘기기가 받음 (순정: 옆 사진이 따라 나옴)
final class ZoomScrollView: UIScrollView {
    /// 손쉬운 사용의 두 번 탭·확대/축소
    var onActivate: (() -> Void)?
    var onZoom: ((Bool) -> Void)?

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return false }
        onActivate()
        return true
    }

    override func accessibilityZoomIn(at point: CGPoint) -> Bool { onZoom?(true); return onZoom != nil }
    override func accessibilityZoomOut(at point: CGPoint) -> Bool { onZoom?(false); return onZoom != nil }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer, panGestureRecognizer.numberOfTouches < 2 {
            let velocity = panGestureRecognizer.velocity(in: self)
            if abs(velocity.x) > abs(velocity.y) {
                let left = -adjustedContentInset.left
                let right = max(left, contentSize.width + adjustedContentInset.right - bounds.width)
                if velocity.x < 0, contentOffset.x >= right - 1 { return false }
                if velocity.x > 0, contentOffset.x <= left + 1 { return false }
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

/// 세로로 쓸 때만 시작하는 제스처 문지기 (좌우 넘기기·확대와 안 부딪히게)
final class VerticalPanGate: NSObject, UIGestureRecognizerDelegate {
    var canBegin: (() -> Bool)?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: pan.view)
        guard abs(velocity.y) > abs(velocity.x) * 1.5 else { return false }
        return canBegin?() ?? true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // 확대(두 손가락)와는 같이 잡히지 않게
        !(otherGestureRecognizer is UIPinchGestureRecognizer)
    }
}

// MARK: - 썸네일 줄

/// 순정처럼: 좁은 세로 조각들이 줄지어 있고, 지금 사진만 원래 비율에 가깝게 넓어지고 양옆이 더 벌어짐.
/// focus(소수)를 따라 넓어지는 칸이 부드럽게 옮겨 감. 스크롤 위치 = lead + focus × step (곧은 관계)
final class StripLayout: UICollectionViewLayout {
    var count = 0
    var focus: CGFloat = 0

    // 순정 iOS 27 화면에서 잰 값: 높이 30, 너비 20, 사이 3, 펼친 칸은 정사각형이고 양옆으로 10 더 띄움
    let itemHeight: CGFloat = 30
    let baseWidth: CGFloat = 20
    let gap: CGFloat = 3
    let focusGap: CGFloat = 10
    var step: CGFloat { baseWidth + gap }
    var maxWide: CGFloat { itemHeight }
    /// 맨 앞 칸 앞의 여유 (넓어진 칸이 앞으로 밀려도 0 아래로 안 가게)
    var lead: CGFloat { (maxWide + focusGap * 2) * 2 }

    /// focus 가 가리키는 점의 가로 자리 (이 점이 줄의 한가운데에 옴)
    func anchor(for focus: CGFloat) -> CGFloat {
        lead + focus * step
    }

    private func wide(_ index: Int) -> CGFloat {
        guard index >= 0, index < count else { return baseWidth }
        return maxWide
    }

    override var collectionViewContentSize: CGSize {
        CGSize(width: anchor(for: CGFloat(max(0, count - 1))) + lead, height: collectionView?.bounds.height ?? itemHeight)
    }

    func frame(for index: Int) -> CGRect {
        let f = min(max(0, focus), CGFloat(max(0, count - 1)))
        let k = Int(floor(f))
        let s = f - CGFloat(k)
        let widthK = baseWidth + (wide(k) - baseWidth) * (1 - s)
        let widthNext = baseWidth + (wide(k + 1) - baseWidth) * s
        // k 와 k+1 의 가운데 사이 거리 (넓어진 쪽의 여백 포함)
        let distance = widthK / 2 + gap + focusGap + widthNext / 2
        let centerK = anchor(for: f) - s * distance
        let xK = centerK - widthK / 2
        let xNext = centerK + distance - widthNext / 2
        let height = collectionView?.bounds.height ?? itemHeight
        let y = ((height - itemHeight) / 2).rounded()
        let x: CGFloat
        let width: CGFloat
        if index == k {
            x = xK
            width = widthK
        } else if index < k {
            x = xK - focusGap * (1 - s) - CGFloat(k - index) * step
            width = baseWidth
        } else if index == k + 1 {
            x = xNext
            width = widthNext
        } else {
            x = xNext + widthNext + focusGap * s + gap + CGFloat(index - k - 2) * step
            width = baseWidth
        }
        return CGRect(x: x, y: y, width: width, height: itemHeight)
    }

    private func attributes(for index: Int) -> UICollectionViewLayoutAttributes {
        let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
        attributes.frame = frame(for: index)
        return attributes
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard count > 0 else { return [] }
        // 넓어진 칸 때문에 바둑판 자리에서 벗어나는 만큼 넉넉히
        let slack = (maxWide + focusGap * 2) * 2 + step
        let first = max(0, Int(floor((rect.minX - lead - slack) / step)))
        let last = min(count - 1, Int(ceil((rect.maxX - lead + slack) / step)))
        guard first <= last else { return [] }
        return (first...last).map { attributes(for: $0) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard indexPath.item >= 0, indexPath.item < count else { return nil }
        return attributes(for: indexPath.item)
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        newBounds.size != collectionView?.bounds.size
    }
}

/// 사진 상세 아래의 작은 썸네일 줄. 옆으로 밀거나 눌러서 다른 사진으로
final class ScrubberView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    private final class ThumbCell: UICollectionViewCell {
        let imageView = UIImageView()
        var assetID: String?
        var requestID: PHImageRequestID = PHInvalidImageRequestID

        override init(frame: CGRect) {
            super.init(frame: frame)
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = 3   // 순정 모서리 3
            imageView.layer.cornerCurve = .continuous
            imageView.backgroundColor = .secondarySystemBackground
            imageView.frame = contentView.bounds
            imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentView.addSubview(imageView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            if requestID != PHInvalidImageRequestID {
                Thumbs.manager.cancelImageRequest(requestID)
                requestID = PHInvalidImageRequestID
            }
            imageView.image = nil
        }
    }

    /// 줄에 보여 주는 목록. 새로 넣으면 다시 그림
    var list: AssetList {
        get { storage }
        set {
            storage = newValue
            layout.count = newValue.count
            collectionView.reloadData()
            applyFocus(focus)
        }
    }
    private var storage: AssetList = .empty

    /// 같은 사진·같은 차례의 새 목록 (즐겨찾기 등 내용만 바뀜). 다시 그리지 않음
    func replaceList(_ fresh: AssetList) {
        storage = fresh
    }
    /// 사용자가 줄을 밀거나 눌러서 고른 사진
    var onPick: ((Int) -> Void)?
    /// 사용자가 줄을 끌거나 줄이 미끄러지는 중인지 (이때는 밖에서 위치를 안 바꿈)
    private(set) var isUserDriving = false

    private let layout: StripLayout
    private let collectionView: UICollectionView
    /// 양끝이 흐려지며 사라지게 (순정)
    private let edgeFade = CAGradientLayer()
    private var focus: CGFloat = 0
    private var lastPicked = -1

    override init(frame: CGRect) {
        let stripLayout = StripLayout()
        layout = stripLayout
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: stripLayout)
        super.init(frame: frame)
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.alwaysBounceHorizontal = true
        collectionView.decelerationRate = .fast
        collectionView.scrollsToTop = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(ThumbCell.self, forCellWithReuseIdentifier: "thumb")
        addSubview(collectionView)
        edgeFade.startPoint = CGPoint(x: 0, y: 0.5)
        edgeFade.endPoint = CGPoint(x: 1, y: 0.5)
        edgeFade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        layer.mask = edgeFade
        isAccessibilityElement = true
        accessibilityLabel = "사진 선택기"
        accessibilityTraits = .adjustable
    }

    override var accessibilityValue: String? {
        get { storage.isEmpty ? nil : "\(storage.count)개 중 \(Int(focus.rounded()) + 1)번째" }
        set {}
    }
    override func accessibilityIncrement() { stepByVoice(1) }
    override func accessibilityDecrement() { stepByVoice(-1) }
    private func stepByVoice(_ step: Int) {
        let next = Int(focus.rounded()) + step
        guard next >= 0, next < storage.count else { return }
        setFocus(CGFloat(next), animated: false)
        onPick?(next)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edgeFade.frame = bounds
        let fade = NSNumber(value: Double(min(0.5, 14 / max(1, bounds.width))))
        edgeFade.locations = [0, fade, NSNumber(value: 1 - fade.doubleValue), 1]
        CATransaction.commit()
        guard collectionView.frame != bounds else { return }
        collectionView.frame = bounds
        // 맨 처음·맨 끝 사진도 가운데에 올 수 있게
        let half = bounds.width / 2
        collectionView.contentInset = UIEdgeInsets(top: 0, left: half, bottom: 0, right: half)
        layout.invalidateLayout()
        applyFocus(focus)
    }

    private func applyFocus(_ value: CGFloat) {
        guard !storage.isEmpty else { return }
        focus = min(max(0, value), CGFloat(storage.count - 1))
        layout.focus = focus
        layout.invalidateLayout()
        guard bounds.width > 0 else { return }
        collectionView.contentOffset = CGPoint(x: layout.anchor(for: focus) - bounds.width / 2, y: 0)
    }

    /// 넘기는 동안은 소수(예: 3.4)로 불러서 넓어지는 칸이 따라오게
    func setFocus(_ value: CGFloat, animated: Bool) {
        guard !isUserDriving, !storage.isEmpty else { return }
        lastPicked = Int(value.rounded())
        if abs(value - focus) < 0.0001 && collectionView.contentOffset.x == layout.anchor(for: focus) - bounds.width / 2 {
            return
        }
        if animated && window != nil {
            // 순정: 눌러서 옮길 때 0.5초
            UIView.animate(withDuration: 0.5, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
                self.applyFocus(value)
                self.collectionView.layoutIfNeeded()
            }, completion: nil)
        } else {
            applyFocus(value)
        }
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { 1 }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        storage.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "thumb", for: indexPath) as! ThumbCell
        let asset = storage[indexPath.item]
        let id = asset.localIdentifier
        cell.assetID = id
        cell.requestID = Thumbs.manager.requestImage(for: asset, targetSize: CGSize(width: 120, height: 120), contentMode: .aspectFill,
                                                     options: Thumbs.options) { [weak cell] image, _ in
            guard let cell, cell.assetID == id, let image else { return }
            cell.imageView.image = image
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        isUserDriving = false
        let index = indexPath.item
        setFocus(CGFloat(index), animated: true)
        onPick?(index)
    }

    private func focusValue(forOffset x: CGFloat) -> CGFloat {
        let raw = (x + bounds.width / 2 - layout.lead) / layout.step
        return min(max(0, raw), CGFloat(max(0, storage.count - 1)))
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isUserDriving = true
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard isUserDriving, !storage.isEmpty, bounds.width > 0 else { return }
        let value = focusValue(forOffset: scrollView.contentOffset.x)
        focus = value
        layout.focus = value
        layout.invalidateLayout()
        let index = Int(value.rounded())
        if index != lastPicked {
            lastPicked = index
            onPick?(index)
        }
    }

    /// 손을 떼면 칸 위에 정확히 멈추게
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard !storage.isEmpty, bounds.width > 0 else { return }
        let index = focusValue(forOffset: targetContentOffset.pointee.x).rounded()
        targetContentOffset.pointee.x = layout.anchor(for: index) - bounds.width / 2
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { finishUserDrive() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        finishUserDrive()
    }

    private func finishUserDrive() {
        guard isUserDriving else { return }
        isUserDriving = false
        setFocus(focus.rounded(), animated: true)
    }
}

// MARK: - 영상 조절 막대

/// 영상일 때 썸네일 줄 아래(아래 막대 바로 위)에 나오는 재생/멈춤 · 시간 · 소리 막대
final class VideoControlsView: UIView {
    private let playButton = UIButton(type: .system)
    private let muteButton = UIButton(type: .system)
    private let slider = ScrubTrack()
    private var backgroundTop: NSLayoutConstraint?
    private weak var backgroundView: UIView?
    private var normalLayout: [NSLayoutConstraint] = []
    private var scrubLayout: [NSLayoutConstraint] = []
    private let elapsedLabel = UILabel()
    private let remainingLabel = UILabel()

    var onPlayPause: (() -> Void)?
    var onMute: (() -> Void)?
    var onScrubBegin: (() -> Void)?
    var onScrub: ((Float) -> Void)?
    var onScrubEnd: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let effect: UIVisualEffect
        if #available(iOS 26.0, *) { effect = UIGlassEffect() } else { effect = UIBlurEffect(style: .systemThinMaterial) }
        let background = UIVisualEffectView(effect: effect)
        background.layer.cornerRadius = 24
        background.layer.cornerCurve = .continuous
        background.clipsToBounds = true
        background.translatesAutoresizingMaskIntoConstraints = false
        addSubview(background)

        let symbol = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        playButton.setPreferredSymbolConfiguration(symbol, forImageIn: .normal)
        playButton.setImage(UIImage(systemName: "play.fill"), for: .normal)
        playButton.tintColor = .label
        playButton.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        muteButton.setPreferredSymbolConfiguration(symbol, forImageIn: .normal)
        muteButton.setImage(UIImage(systemName: "speaker.wave.2.fill"), for: .normal)
        muteButton.tintColor = .label
        muteButton.addTarget(self, action: #selector(muteTapped), for: .touchUpInside)

        for label in [elapsedLabel, remainingLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            label.textColor = .label
            label.alpha = 0
            label.setContentHuggingPriority(.required, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        elapsedLabel.text = "00:00.00"
        remainingLabel.text = "00:00"

        slider.addTarget(self, action: #selector(sliderBegan), for: .touchDown)
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
        slider.addTarget(self, action: #selector(sliderEnded), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        // 순정 iOS 27: [재생] [막대] [소리]. 막대를 끄는 동안은 위로 23 커지며 시간 글자와 두꺼운 막대만
        let content = background.contentView
        for item in [playButton, slider, muteButton, elapsedLabel, remainingLabel] as [UIView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(item)
        }
        let top = background.topAnchor.constraint(equalTo: topAnchor)
        backgroundTop = top
        backgroundView = background
        normalLayout = [
            slider.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 48),
            slider.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -48),
        ]
        scrubLayout = [
            slider.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            slider.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
        ]
        NSLayoutConstraint.activate(normalLayout + [
            top,
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            slider.centerYAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            slider.heightAnchor.constraint(equalToConstant: 28),
            playButton.centerYAnchor.constraint(equalTo: slider.centerYAnchor),
            playButton.centerXAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            playButton.widthAnchor.constraint(equalToConstant: 40),
            playButton.heightAnchor.constraint(equalToConstant: 44),
            muteButton.centerYAnchor.constraint(equalTo: slider.centerYAnchor),
            muteButton.centerXAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            muteButton.widthAnchor.constraint(equalToConstant: 40),
            muteButton.heightAnchor.constraint(equalToConstant: 44),
            elapsedLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            elapsedLabel.centerYAnchor.constraint(equalTo: content.bottomAnchor, constant: -46.5),
            remainingLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            remainingLabel.centerYAnchor.constraint(equalTo: elapsedLabel.centerYAnchor),
        ])
    }

    /// 막대를 끄는 동안의 모양으로
    func setScrubbing(_ on: Bool) {
        NSLayoutConstraint.deactivate(on ? normalLayout : scrubLayout)
        NSLayoutConstraint.activate(on ? scrubLayout : normalLayout)
        backgroundTop?.constant = on ? -23 : 0
        slider.thickness = on ? 14.5 : 7
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.playButton.alpha = on ? 0 : 1
            self.muteButton.alpha = on ? 0 : 1
            self.elapsedLabel.alpha = on ? 1 : 0
            self.remainingLabel.alpha = on ? 1 : 0
            self.backgroundView?.layer.cornerRadius = on ? 35.5 : 24
            self.layoutIfNeeded()
            self.slider.layoutIfNeeded()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 00:04 (한 시간이 넘으면 1:00:04). fine 이면 00:04.75
    private static func clock(_ seconds: Double, fine: Bool = false) -> String {
        let hundredths = Int(max(0, seconds) * 100)
        let total = hundredths / 100
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        let text = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
        return fine ? text + String(format: ".%02d", hundredths % 100) : text
    }

    func update(elapsed: Double, total: Double, playing: Bool, muted: Bool, ready: Bool, scrubbing: Bool) {
        playButton.setImage(UIImage(systemName: playing ? "pause.fill" : "play.fill"), for: .normal)
        muteButton.setImage(UIImage(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill"), for: .normal)
        slider.isEnabled = ready
        // 끄는 동안은 막대가 가리키는 시각 (화면이 따라오는 시각은 조금 늦음)
        let shown = scrubbing ? Double(slider.value) * total : elapsed
        elapsedLabel.text = VideoControlsView.clock(shown, fine: true)
        remainingLabel.text = VideoControlsView.clock(max(0, total - shown))
        if !scrubbing {
            slider.value = total > 0 ? Float(min(1, max(0, elapsed / total))) : 0
        }
    }

    @objc private func playTapped() { onPlayPause?() }
    @objc private func muteTapped() { onMute?() }
    @objc private func sliderBegan() { onScrubBegin?() }
    @objc private func sliderChanged() { onScrub?(slider.value) }
    @objc private func sliderEnded() { onScrubEnd?() }
}

/// 막대 어디를 잡아도 그 자리로 옮겨 가며 끌리는 막대 (동그라미만 잡히는 기본 동작 대신)
final class ScrubTrack: UIControl {
    var value: Float = 0 { didSet { if value != oldValue { setNeedsLayout() } } }
    /// 막대 두께 (끄는 동안 두꺼워짐)
    var thickness: CGFloat = 7 { didSet { setNeedsLayout() } }
    private let bar = UIView()
    private let fill = UIView()
    private var startX: CGFloat = 0
    private var startValue: Float = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        bar.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.35) : .systemGray5.withAlphaComponent(0.8) }
        bar.clipsToBounds = true
        bar.isUserInteractionEnabled = false
        fill.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.92) : .systemGray }
        bar.addSubview(fill)
        addSubview(bar)
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = "재생 위치"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bar.frame = CGRect(x: 0, y: (bounds.height - thickness) / 2, width: bounds.width, height: thickness)
        bar.layer.cornerRadius = thickness / 2
        fill.frame = CGRect(x: 0, y: 0, width: bounds.width * CGFloat(value), height: thickness)
    }

    // 순정: 누른 자리로 뛰지 않고, 손가락이 움직인 만큼만 옮겨짐. 끄는 동안 막대 모양이 바뀌므로 창 좌표로 셈
    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        startX = touch.location(in: nil).x
        startValue = value
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let moved = Float((touch.location(in: nil).x - startX) / max(1, bounds.width))
        value = min(1, max(0, startValue + moved))
        sendActions(for: .valueChanged)
        return true
    }

    /// 손가락이 닿기 쉽게 위아래로 넓게
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        isEnabled && bounds.insetBy(dx: -4, dy: -10).contains(point)
    }
}

// MARK: - 보기 화면

/// 좌우로 넘겨 보는 화면. 순정 사진 앱처럼 위에 장소(또는 날짜)·시간, 아래에 썸네일 줄과 막대.
/// 아래로 끌면 사진이 손가락을 따라가다 격자의 썸네일로 닫히고(PhotoTransitionAnimator), 위로 끌면 사진이 위쪽을 꽉 채우며 아래에 정보가 이어짐
final class ViewerViewController: UIPageViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    /// 보여 주는 목록 (격자와 같은 앨범·같은 차례). 보관함이 바뀌면 Library 에서 다시 읽음
    private var list: AssetList
    private let folderID: String
    private let newestFirst: Bool
    /// 지금 사진과 그 목록 안의 차례
    private var currentID: String
    private var currentIndex: Int
    /// 지웠거나 앨범에서 뺐는데 아직 목록에 남아 있는 사진 (보관함 알림이 오기 전). 넘길 때 건너뜀
    private var removedIDs = Set<String>()
    /// 즐겨찾기·날짜 조정 뒤 새로 받은 사진 (새 목록이 올 때까지 이것을 씀)
    private var freshAssets: [String: PHAsset] = [:]
    /// 화면 전환 중에 보관함이 바뀌었으면 끝난 뒤에 반영
    private var libraryChangePending = false
    private let sourceAlbumID: String?
    private var chromeHidden = false
    /// 확대하면서 숨긴 것인지 (탭해서 숨긴 것과 다르게, 원래 크기로 돌아오면 다시 보임)
    private var chromeHiddenByZoom = false
    private let panGate = VerticalPanGate()
    private weak var pannedPage: AssetPageViewController?   // 끌기 시작할 때 잡은 사진 화면
    private var panDismissing = false

    /// 바탕 (우리 view 는 투명. 확대 전환 때 사진만 커지고 바탕은 서서히 나타나게)
    private let backdrop = UIView()
    private let scrubber = ScrubberView()
    private var scrubberBottom: NSLayoutConstraint?
    private let liveBadge = UIButton(type: .system)
    private let videoControls = VideoControlsView()
    private var infoShown = false
    private var infoProgress: CGFloat = 0
    private var pagingObservation: NSKeyValueObservation?

    private weak var videoPage: AssetPageViewController?
    private var timeObserver: Any?
    private weak var observedPlayer: AVPlayer?
    private var scrubbingVideo = false
    private var resumeAfterScrub = false

    /// 화면이 아직 안 만들어졌을 때 확대 전환이 쓸 크기 (여는 쪽에서 채움)
    var fallbackBounds: CGRect = .zero
    /// 보관함이 바뀌었을 때 격자와 같은 순서(사용자 설정 순서·필터 포함)로 목록을 다시 받음.
    /// 없으면 날짜 순 목록 (그러면 사용자 설정 순서 앨범에서 넘기던 순서가 뒤집혀 보임)
    var listProvider: (() -> AssetList?)?
    /// 아래로 끌어 닫는 중인 우리 전환
    private var dismissDriver: PhotoTransitionAnimator?

    private lazy var shareItem = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), style: .plain, target: self, action: #selector(shareCurrent))
    private lazy var favoriteItem = UIBarButtonItem(image: UIImage(systemName: "heart"), style: .plain, target: self, action: #selector(toggleFavorite))
    private lazy var infoItem = UIBarButtonItem(image: UIImage(systemName: "info.circle"), style: .plain, target: self, action: #selector(toggleInfo))
    private lazy var albumItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "rectangle.stack.badge.plus"), style: .plain, target: self, action: #selector(addToAlbum))
        item.accessibilityLabel = "앨범에 추가"
        return item
    }()
    private lazy var deleteItem = UIBarButtonItem(image: UIImage(systemName: "trash"), style: .plain, target: self, action: #selector(deleteCurrent))

    private let titleTopLabel = UILabel()
    private var titlePillWidth: NSLayoutConstraint?
    private var stripSides: [NSLayoutConstraint] = []
    /// 썸네일 줄 양옆 여백 (순정: 세로 4, 가로 아이폰 20)
    private var videoControlsBottom: NSLayoutConstraint?
    private lazy var topBlur = FadingBlurView(radius: 12)
    private var videoGap: CGFloat { traitCollection.userInterfaceIdiom == .pad && traitCollection.isWide ? -41 : -21 }
    private var stripInset: CGFloat { traitCollection.verticalSizeClass == .compact ? 20 : 4 }
    private let titleBottomLabel = UILabel()
    /// 위 막대 가운데의 제목 알약 (줄·배지와 같이 옅어짐)
    private let titlePill: UIVisualEffectView = {
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect()
            effect.isInteractive = true
            return UIVisualEffectView(effect: effect)
        }
        return UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    }()
    /// 이 화면 자신의 아래 막대. 내비게이션의 아래 막대는 투명도를 바꿔도 보이는 게 안 바뀌어서
    /// (끌어 닫는 동안 손가락을 따라 옅어지게 하려고) 이 화면에서는 쓰지 않음
    private let bottomBar = UIToolbar()

    /// list 는 격자가 보여 주는 목록, folderID·newestFirst 는 보관함이 바뀌었을 때 같은 목록을 다시 읽는 데 씀
    init(list: AssetList, index: Int, folderID: String, newestFirst: Bool, sourceAlbumID: String?) {
        self.list = list
        self.folderID = folderID
        self.newestFirst = newestFirst
        let start = list.isEmpty ? 0 : min(max(0, index), list.count - 1)
        self.currentIndex = start
        self.currentID = list.isEmpty ? "" : list[start].localIdentifier
        self.sourceAlbumID = sourceAlbumID
        super.init(transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 40])   // 순정 페이지 사이 40pt
        // 아래 탭 막대는 iOS 18 부터 setTabBarHidden 으로 직접 숨기고 보임 (viewWillAppear·viewWillDisappear).
        // 그 전 버전에서만 예전 방식
        if #unavailable(iOS 18.0) {
            hidesBottomBarWhenPushed = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let timeObserver, let observedPlayer {
            observedPlayer.removeTimeObserver(timeObserver)
        }
        // 미리 풀어 둔 화면 크기 사진을 놓아 줌
        Thumbs.viewerManager.stopCachingImagesForAllAssets()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // 닫혔으면(끌어내려 닫기 취소가 아니면) 미리 풀어 둔 사진을 바로 놓아 줌
        if isMovingFromParent || navigationController == nil {
            // 소리 켠 영상을 봤으면 멈췄던 다른 앱 음악이 이어지게
            if AVAudioSession.sharedInstance().category == .playback {
                DispatchQueue.global(qos: .utility).async {
                    let session = AVAudioSession.sharedInstance()
                    try? session.setActive(false, options: .notifyOthersOnDeactivation)
                    try? session.setCategory(.ambient)
                }
            }
            Thumbs.viewerManager.stopCachingImagesForAllAssets()
            prefetched = []
        }
    }

    /// 정보를 볼 때와, 탭해서 막대를 숨겨 검은 바탕일 때 (순정처럼 시간·배터리도 숨김)
    override var prefersStatusBarHidden: Bool { infoShown || chromeHidden }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        backdrop.backgroundColor = .systemBackground
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(backdrop, at: 0)

        navigationItem.largeTitleDisplayMode = .never
        dataSource = self
        delegate = self

        // 아래 막대 (순정처럼): 공유 | 하트·정보·앨범에 추가 | 휴지통. 자리는 viewDidLayoutSubviews 에서
        applyBarPlacement()
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (self: ViewerViewController, _) in
            self.applyBarPlacement()
        }
        setUpTitle()

        if !list.isEmpty {
            setViewControllers([makePage(currentIndex)], direction: .forward, animated: false)
        }

        scrubber.list = list
        scrubber.onPick = { [weak self] index in self?.jump(to: index) }
        scrubber.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrubber)

        // 순정: 사진이 맨 위까지 닿으면 상태 막대 밑이 흐려짐
        view.addSubview(topBlur)
        videoControls.isHidden = true
        videoControls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(videoControls)
        setUpVideoControls()

        liveBadge.isHidden = true
        liveBadge.showsMenuAsPrimaryAction = true
        liveBadge.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(liveBadge)

        view.addSubview(bottomBar)
        // 첫 배치 전에도 대강 맞게 (정확한 높이는 layoutBottomBar 가 맞춤)
        additionalSafeAreaInsets.bottom = 44

        // 썸네일 줄은 아래 막대 바로 위. 화면 바닥에서 재서 탭 막대가 숨고 보이는 동안(끌어 닫다 취소)에도 흔들리지 않게
        let guide = view.safeAreaLayoutGuide
        let stripBottom = scrubber.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: stripOffset)
        scrubberBottom = stripBottom
        let stripLeading = scrubber.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: stripInset)
        let stripTrailing = scrubber.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -stripInset)
        stripSides = [stripLeading, stripTrailing]
        // 순정 아이패드: 폭은 625pt 까지만, 썸네일 줄에서 41 위
        let videoBottom = videoControls.bottomAnchor.constraint(equalTo: scrubber.topAnchor, constant: videoGap)
        videoControlsBottom = videoBottom
        let videoLeading = videoControls.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 28)
        videoLeading.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stripBottom,
            stripLeading, stripTrailing,
            scrubber.heightAnchor.constraint(equalToConstant: 30),
            // 순정 iOS 27: 영상 막대는 썸네일 줄 바로 위, 양옆 28
            videoBottom,
            videoControls.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            videoLeading,
            videoControls.widthAnchor.constraint(lessThanOrEqualToConstant: traitCollection.userInterfaceIdiom == .pad ? 625 : 10000),
            videoControls.heightAnchor.constraint(equalToConstant: 48),
            // 순정 배지 줄: 위 12, 옆 최소 20
            liveBadge.topAnchor.constraint(equalTo: guide.topAnchor, constant: 12),
            liveBadge.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 20),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        panGate.canBegin = { [weak self, weak pan] in
            guard let self, let pan, let page = self.currentPage else { return false }
            let velocity = pan.velocity(in: self.view)
            if velocity.y > 0 {
                // 아래로: 닫기 (모든 iOS 에서 우리 전환이 손가락을 따라감). 분명히 아래로 끌 때만
                return self.allowsInteractiveDismiss(location: pan.location(in: self.view), velocity: velocity)
            }
            // 위로: 정보 열기. 정보가 열려 있으면 사진 페이지 안의 스크롤이 맡음.
            // 아래 막대 위에서 시작한 끌기는 막대의 것 (예전 내비게이션 막대는 이 화면 밖이었음)
            let bar = self.bottomBar
            if !bar.isHidden, bar.alpha > 0.01, bar.frame.contains(pan.location(in: self.view)) { return false }
            return !page.isZoomed && !self.infoShown
        }
        pan.delegate = panGate
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)

        observePaging()
        pageDidChange(animated: false)
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged), name: Library.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appBecameActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    /// 앱이 뒤로 가면 소리가 꺼진 상태로 돌아가므로, 돌아왔을 때 영상과 소리 단추를 거기에 맞춤
    @objc private func appBecameActive() {
        videoPage?.applyMute()
        refreshVideoControls()
    }

    override func accessibilityPerformEscape() -> Bool {
        keyClose()
        return true
    }

    /// 좌우로 넘기는 동안 썸네일 줄의 넓어진 칸이 손가락을 따라오게
    private func observePaging() {
        guard pagingObservation == nil, let scroll = pagingScrollView else { return }
        pagingObservation = scroll.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
            self?.pagingScrolled()
        }
    }

    /// 제목·하트를 마지막으로 맞춘 사진
    private var titledID = ""

    private func pagingScrolled() {
        guard isViewLoaded else { return }
        // 반 넘게 넘어가면 제목·하트도 그 사진 것으로 (단추가 적용되는 사진과 늘 같게)
        if let id = shownPage?.asset.localIdentifier, id != titledID { updateTitle() }
        guard !scrubber.isUserDriving, let focus = visibleFocus() else { return }
        scrubber.setFocus(focus, animated: false)
    }

    /// 화면 가운데에 가장 가까운 사진 화면의 자리로 지금 위치(소수)를 셈
    private func visibleFocus() -> CGFloat? {
        let width = view.bounds.width
        guard width > 0 else { return nil }
        var best: (distance: CGFloat, focus: CGFloat)?
        for child in children {
            guard let page = child as? AssetPageViewController, page.isViewLoaded, page.view.window != nil,
                  let index = index(of: page) else { continue }
            let frame = page.view.convert(page.view.bounds, to: view)
            let distance = (frame.midX - view.bounds.midX) / (width + 40)
            if best == nil || abs(distance) < abs(best?.distance ?? 0) {
                best = (distance, CGFloat(index) - distance)
            }
        }
        return best?.focus
    }

    /// 장소(또는 날짜)·시간 두 줄을 둥근 알약 안에
    private func setUpTitle() {
        // 알약 높이가 정해져 있어 조금만 커짐
        titleTopLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 18)
        titleTopLabel.adjustsFontForContentSizeCategory = true
        titleTopLabel.textAlignment = .center
        titleTopLabel.lineBreakMode = .byTruncatingTail
        titleBottomLabel.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11.2), maximumPointSize: 13)
        titleBottomLabel.adjustsFontForContentSizeCategory = true
        titleBottomLabel.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [titleTopLabel, titleBottomLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false

        let pill = titlePill
        let minWidth = pill.widthAnchor.constraint(greaterThanOrEqualToConstant: usesTopBar ? 148 : 160)
        titlePillWidth = minWidth
        pill.layer.cornerRadius = 22
        pill.layer.cornerCurve = .continuous
        pill.clipsToBounds = true
        pill.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: pill.contentView.topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: pill.contentView.bottomAnchor, constant: -5),
            stack.leadingAnchor.constraint(equalTo: pill.contentView.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: pill.contentView.trailingAnchor, constant: -22),
            pill.heightAnchor.constraint(equalToConstant: 44),
            minWidth,
        ])
        navigationItem.titleView = pill
    }

    /// 순정: 처음엔 소리 없이 재생하다가, 소리 단추를 누르거나 음량 단추를 누르면 그때부터 소리 켬 (다른 영상도)
    private var volumeObservation: NSKeyValueObservation?

    private func watchVolumeButtons() {
        let session = AVAudioSession.sharedInstance()
        // 음량 값을 읽으려면 세션이 켜져 있어야 함. 다른 앱 음악을 끊지 않게 늘 섞는 방식으로
        // (소리 켠 영상을 재생할 때만 configureAudioSession 이 바꿈)
        try? session.setCategory(.ambient)
        try? session.setActive(true, options: [])
        volumeObservation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, AssetPageViewController.videoMuted else { return }
                AssetPageViewController.videoMuted = false
                self.videoPage?.applyMute()
                self.refreshVideoControls()
            }
        }
    }

    private func setUpVideoControls() {
        watchVolumeButtons()
        videoControls.onPlayPause = { [weak self] in
            self?.videoPage?.togglePlay()
        }
        videoControls.onMute = { [weak self] in
            AssetPageViewController.videoMuted.toggle()
            self?.videoPage?.applyMute()
            self?.refreshVideoControls()
        }
        videoControls.onScrubBegin = { [weak self] in
            guard let self, let page = self.videoPage else { return }
            self.scrubbingVideo = true
            self.resumeAfterScrub = page.isPlaying
            if page.isPlaying { page.pausePlayback() }
            self.showScrubState(true)
        }
        videoControls.onScrub = { [weak self] value in
            self?.videoPage?.seek(fraction: Double(value))
            self?.refreshVideoControls()
        }
        videoControls.onScrubEnd = { [weak self] in
            guard let self else { return }
            self.scrubbingVideo = false
            self.showScrubState(false)
            if self.resumeAfterScrub { self.videoPage?.play() }
            self.resumeAfterScrub = false
            self.refreshVideoControls()
        }
    }

    /// 순정: 영상 막대를 끄는 동안은 막대만 남기고 나머지 단추·제목·썸네일 줄이 사라짐
    private func showScrubState(_ on: Bool) {
        videoControls.setScrubbing(on)
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            let bars: CGFloat = on || self.chromeHidden ? 0 : 1
            self.scrubber.alpha = on ? 0 : self.chromeAlpha
            self.titlePill.alpha = bars
            self.topBlur.alpha = bars
            self.bottomBar.alpha = bars
            self.navigationController?.navigationBar.alpha = on ? 0 : 1
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 보는 동안은 '밀어서 뒤로'(가장자리·어디서나)를 끔. 옆으로 빨리 넘기는 것이 뒤로 가기로 잡히지 않게
        navigationController?.setBackSwipe(blocked: .all, by: self)
        // 다른 화면에서 돌아올 때도 숨김 상태를 그대로
        navigationController?.setNavigationBarHidden(chromeHidden || infoShown, animated: animated)
        // 아래 막대는 이 화면 자신의 것(bottomBar). 내비게이션의 아래 막대는 숨긴 채로만 둠
        if let navigation = navigationController, !navigation.isToolbarHidden {
            navigation.setToolbarHidden(true, animated: false)
        }
        // 보는 동안은 아래 탭 막대를 숨김 (선택 모드와 같은 방법. 닫다가 취소했을 때도 여기서 다시 숨김)
        if #available(iOS 18.0, *) {
            tabBarController?.setTabBarHidden(true, animated: animated)
            // 아이패드: 보는 동안 사이드바도 접음 (순정). 떠날 때 원래대로
            if let tabs = tabBarController, !tabs.sidebar.isHidden {
                hidSidebar = true
                hidSidebarWidth = tabs.view.bounds.width
                tabs.sidebar.isHidden = true
            }
            // 순정: 보는 동안 왼쪽 위 사이드바 단추도 없음
            if let tabs = tabBarController, tabs.mode == .tabSidebar {
                hidSidebarButton = true
                tabs.mode = .tabBar
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 닫다가 취소했을 때도 다시 끔 (그사이 뒤 화면이 풀었을 수 있음)
        navigationController?.setBackSwipe(blocked: .all, by: self)
        // 하드웨어 키보드 단축키를 받음
        becomeFirstResponder()
        recordViewed()
        // 막대가 어긋난 채로 남지 않게 (닫다가 취소한 뒤 등). 맞으면 건드리지 않음
        if let navigation = navigationController, navigation.topViewController === self, !navigation.isToolbarHidden {
            navigation.setToolbarHidden(true, animated: false)
        }
        if #available(iOS 18.0, *), let tabs = tabBarController, !tabs.isTabBarHidden {
            tabs.setTabBarHidden(true, animated: false)
        }
        observePaging()
        returnBarItems()
        // 닫다가 취소했을 때 남은 변형을 지움
        if !infoShown { currentPage?.setDismissDrag(.identity) }
        backdrop.alpha = 1
        applyChromeAlpha()
        if !list.isEmpty { scrubber.setFocus(CGFloat(currentIndex), animated: false) }
        // 전환 중에 보관함이 바뀌었으면 이제 반영
        if libraryChangePending {
            libraryChangePending = false
            libraryChanged()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 떠날 때(닫힘·다른 화면을 엶) 다시 켬. 닫기를 취소하면 viewDidAppear 에서 다시 끔
        navigationController?.setBackSwipe(blocked: nil, by: self)
        // 떠날 때는 언제나 아래 탭 막대를 다시 보임 (닫힘·이 위에 앨범을 엶·코드로 탭을 바꿈 — showInLibrary).
        // 이 위에 다른 화면을 열었다 돌아오거나 닫기를 취소하면 viewWillAppear 가 다시 숨김
        if #available(iOS 18.0, *), let tabs = tabBarController {
            let restoresMode = hidSidebarButton
            hidSidebarButton = false
            // 끌어 닫기에서는 탭 막대를 보인 다음에 되돌림 (먼저 되돌리면 왼쪽 위에 사이드바 단추가 따로 뜸)
            let interactive = transitionCoordinator.map { $0.isInteractive && closesWithPhotoTransition($0) } ?? false
            if restoresMode, !interactive { tabs.mode = .tabSidebar }
            if hidSidebar {
                hidSidebar = false
                // 보는 중에 돌렸으면(가로→세로) 펴지 않음. 세로에서는 순정도 사이드바를 닫아 둠
                if abs(tabs.view.bounds.width - hidSidebarWidth) < 1 { tabs.sidebar.isHidden = false }
            }
            if let coordinator = transitionCoordinator, coordinator.isInteractive, closesWithPhotoTransition(coordinator) {
                // 끌어 닫기: 애니메이션으로 보이면 손가락 전환에 묶여 멈춘 채 남음(투명). 바로 보이게 하고 투명도는 전환이 손가락을 따라 바꿈
                // 전환을 시작하는 이 순간에 보이면 막대가 전환에 묶여 유리 바탕이 없고 안 눌리므로 바로 다음 차례에
                tabs.tabBar.alpha = 0
                DispatchQueue.main.async { [weak self, weak tabs] in
                    guard let self, let tabs else { return }
                    guard self.navigationController?.topViewController !== self else {
                        // 벌써 닫기를 취소했으면 다음에 닫을 때 되돌리게 기억
                        if restoresMode { self.hidSidebarButton = true }
                        return
                    }
                    guard tabs.isTabBarHidden else {
                        // 보는 중에 돌렸으면 탭 막대가 이미 보이는 상태일 수 있음. 사이드바 단추만 되돌림
                        if restoresMode { tabs.mode = .tabSidebar }
                        return
                    }
                    // 보이면서 투명도가 1로 돌아가 깜빡이므로, 손가락을 따라가던 값을 그대로 둠
                    let alpha = tabs.tabBar.alpha
                    UIView.performWithoutAnimation {
                        tabs.setTabBarHidden(false, animated: false)
                        if restoresMode { tabs.mode = .tabSidebar }
                        tabs.tabBar.alpha = alpha
                        ((self.navigationController ?? tabs.selectedViewController as? UINavigationController)?
                            .topViewController as? GridViewController)?.restyleBars()
                    }
                }
            } else {
                tabs.setTabBarHidden(false, animated: animated)
            }
        }
        guard isMovingFromParent else { return }
        navigationController?.setNavigationBarHidden(false, animated: animated)
        // 격자로 닫는 우리 사진 전환이면 바탕·줄·배지·아래 막대는 전환이 지움 (끌어 닫을 때는 손가락을 따라)
        if let coordinator = transitionCoordinator, !closesWithPhotoTransition(coordinator) {
            // 닫힐 때: 바탕이 사라지며 뒤의 화면이 보임
            coordinator.animate(alongsideTransition: { _ in
                self.backdrop.alpha = 0
                self.setChromeViewsAlpha(fade: 0)
            }, completion: { context in
                if context.isCancelled {
                    self.backdrop.alpha = 1
                    self.applyChromeAlpha()
                }
            })
        }
    }

    /// 이 닫힘을 우리 사진 전환(PhotoTransitionAnimator)이 맡는지 (격자로 돌아가는 움직이는 pop)
    private func closesWithPhotoTransition(_ coordinator: UIViewControllerTransitionCoordinator) -> Bool {
        guard coordinator.isAnimated, navigationController?.delegate is PhotoNavigationDelegate,
              let to = coordinator.viewController(forKey: .to) else { return false }
        return PhotoTransition.handles(.pop, from: self, to: to)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        // 아래 막대가 나타나고 사라질 때 썸네일 줄이 바로 따라가게
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutBottomBar()
        let blurHeight = traitCollection.userInterfaceIdiom == .pad ? 40 : view.window?.safeAreaInsets.top ?? 0
        topBlur.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: blurHeight)
        if let info = floatingInfo {
            // 창이 좁아지면 판을 닫음 (좁은 창은 아이폰처럼 사진 밑에)
            if traitCollection.isWide { info.place(in: view.bounds, bottomInset: view.window?.safeAreaInsets.bottom ?? 0) } else { closeFloatingInfo(animated: false) }
        }
    }

    /// 아래 막대를 내비게이션의 아래 막대가 있던 자리(홈 막대 바로 위)에 놓고,
    /// 그 막대처럼 보이는 동안은 안전 영역 아래를 막대 높이만큼 올림 (썸네일 줄·영상 막대·사진 자리가 예전 그대로).
    /// 막대 자리는 우리가 더한 만큼을 뺀 안전 영역으로 셈 (막대 자리 ↔ 더한 안전 영역이 서로 물고 돌지 않게)
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        // 돌린 뒤 아래 막대가 가로 크기(작은 아이콘·낮은 자리)로 남지 않게 다시 잼
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self else { return }
            self.bottomBar.setNeedsLayout()
            self.bottomBar.layoutIfNeeded()
            self.layoutBottomBar()
            self.view.setNeedsLayout()
            // 돌린 뒤 페이지 스크롤이 옛 크기로 남지 않게 지금 페이지를 다시 놓음
            if let page = self.viewControllers?.first {
                self.setViewControllers([page], direction: .forward, animated: false)
            }
        }
    }

    /// 아이폰: 아래 막대 [공유 | ♡ ⓘ 앨범 | 휴지통] + 오른쪽 위 ⋯.
    /// 아이패드(넓은 화면, 순정 iOS 27): 아래 막대 없이 위에 [뒤로][공유 ♡] … [앨범 ⓘ 휴지통 ⋯]
    private lazy var moreItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: makeMoreMenu())
    /// 보는 동안 우리가 접은 사이드바 (떠날 때 다시 폄)
    private var hidSidebar = false
    private var hidSidebarButton = false
    private var hidSidebarWidth: CGFloat = 0
    private var usesTopBar = false

    /// 썸네일 줄 밑과 안전 영역(아래 막대 포함) 사이 (순정: 아래 막대 위로 18.5, 가로 아이폰은 바닥에 붙음)
    private var stripGap: CGFloat {
        return usesTopBar || traitCollection.isWide ? -1 : -19
    }

    /// 화면 바닥에서 썸네일 줄 밑까지 (홈 막대 + 아래 막대 + 틈). 안전 영역을 쓰면 탭 막대 높이가 잠깐 섞임
    private var stripOffset: CGFloat {
        let systemBottom = view.window?.safeAreaInsets.bottom ?? max(0, view.safeAreaInsets.bottom - additionalSafeAreaInsets.bottom)
        return stripGap - systemBottom - additionalSafeAreaInsets.bottom
    }

    private func applyBarPlacement() {
        // 순정: 가로로 돌린 아이폰도 아이패드처럼 단추가 모두 위로 감
        usesTopBar = traitCollection.isWide || traitCollection.verticalSizeClass == .compact
        scrubberBottom?.constant = stripOffset
        videoControlsBottom?.constant = videoGap
        titlePillWidth?.constant = usesTopBar ? 148 : 160
        if stripSides.count == 2 {
            stripSides[0].constant = stripInset
            stripSides[1].constant = -stripInset
        }
        if usesTopBar {
            bottomBar.items = []
            bottomBar.isHidden = true
            navigationItem.leftItemsSupplementBackButton = true
            navigationItem.leftBarButtonItems = [shareItem, favoriteItem]
            navigationItem.rightBarButtonItems = [moreItem, deleteItem, infoItem, albumItem]
        } else {
            navigationItem.leftBarButtonItems = nil
            navigationItem.rightBarButtonItems = [moreItem]
            let space = { UIBarButtonItem.flexibleSpace() }
            bottomBar.items = [shareItem, space(), favoriteItem, infoItem, albumItem, space(), deleteItem]
            bottomBar.isHidden = chromeHidden
        }
        if isViewLoaded { view.setNeedsLayout() }
    }

    private func layoutBottomBar() {
        let bounds = view.bounds
        guard bounds.width > 0 else { return }
        defer {
            let offset = stripOffset
            if let strip = scrubberBottom, abs(strip.constant - offset) > 0.01 { strip.constant = offset }
        }
        if usesTopBar {
            if additionalSafeAreaInsets.bottom != 0 { additionalSafeAreaInsets.bottom = 0 }
            return
        }
        let fitted = bottomBar.sizeThatFits(CGSize(width: bounds.width, height: 100)).height
        let height = fitted > 1 ? fitted : 44
        // 창의 안전 영역(홈 막대)을 씀: 탭 막대가 숨는 중이거나 우리가 더한 만큼이 아직 반영되기 전에도 흔들리지 않게
        let systemBottom = view.window?.safeAreaInsets.bottom ?? max(0, view.safeAreaInsets.bottom - additionalSafeAreaInsets.bottom)
        // 순정 iOS 27: 단추가 화면 옆에서 28, 홈 막대 쪽으로 6 더 내려옴
        let drop: CGFloat = systemBottom > 0 ? 6 : 0, side: CGFloat = systemBottom > 0 ? 18 : 0
        let frame = CGRect(x: side, y: bounds.height - systemBottom - height + drop, width: bounds.width - side * 2, height: height)
        if bottomBar.frame != frame { bottomBar.frame = frame }
        let inset = chromeHidden ? 0 : height - drop
        if additionalSafeAreaInsets.bottom != inset {
            additionalSafeAreaInsets.bottom = inset
        }
    }

    /// 목록의 index 번째 사진 (즐겨찾기·날짜 조정으로 새로 받은 것이 있으면 그것)
    private func asset(at index: Int) -> PHAsset {
        let asset = list[index]
        return freshAssets[asset.localIdentifier] ?? asset
    }

    /// 지금 화면에 보이는 사진. 차례(currentIndex)가 아니라 보이는 화면을 기준으로 해서,
    /// 목록이 바뀌었거나 막 넘기는 중이어도 단추가 다른 사진에 적용되지 않음
    private var currentAsset: PHAsset? {
        guard let page = shownPage else {
            guard currentIndex >= 0, currentIndex < list.count else { return nil }
            return asset(at: currentIndex)
        }
        let id = page.asset.localIdentifier
        if let fresh = freshAssets[id] { return fresh }
        // 같은 목록 안이면 목록의 새 값 (즐겨찾기 등)
        for at in [currentIndex, currentIndex + 1, currentIndex - 1]
        where at >= 0 && at < list.count && list[at].localIdentifier == id { return list[at] }
        return page.asset
    }

    /// 화면 가운데에 있는 사진 화면. 손을 뗀 뒤 미끄러지는 동안은 아직 currentPage 가 앞 사진이라 따로 찾음
    private var shownPage: AssetPageViewController? {
        guard isViewLoaded, let scroll = pagingScrollView, scroll.isDragging || scroll.isDecelerating else { return currentPage }
        let pages = children.compactMap { $0 as? AssetPageViewController }.filter { $0.isViewLoaded && $0.view.window != nil }
        func distance(_ page: AssetPageViewController) -> CGFloat {
            abs(page.view.convert(page.view.bounds, to: view).midX - view.bounds.midX)
        }
        return pages.min { distance($0) < distance($1) } ?? currentPage
    }

    /// 사진 화면의 목록 안 차례 (지금 차례 둘레부터 찾음)
    private func index(of page: AssetPageViewController) -> Int? {
        list.index(ofID: page.asset.localIdentifier, near: currentIndex)
    }

    private var currentPage: AssetPageViewController? {
        viewControllers?.first as? AssetPageViewController
    }

    /// 지금 보고 있는 사진 (확대 전환이 돌아갈 칸을 찾는 데 씀)
    var visibleAssetID: String { currentID }
    /// 그 사진의 목록 안 차례 (격자에서 그 칸을 빨리 찾게)
    var visibleAssetIndex: Int? { list.isEmpty ? nil : currentIndex }

    /// '끌어내려 닫기'를 시작해도 되는지. location·velocity 는 끌기의 위치(이 화면 좌표)와 속도.
    /// 분명히 아래로 끌 때만 — 옆으로 넘기기(빠르게 연달아 넘기는 것 포함)는 절대 닫기가 아님
    func allowsInteractiveDismiss(location: CGPoint, velocity: CGPoint) -> Bool {
        if infoShown || infoProgress > 0 { return false }
        if let page = currentPage, page.isZoomed { return false }
        guard isViewLoaded else { return ZoomGesture.isStrictlyDownward(velocity) }
        // 옆으로 넘기는 중(손가락을 떼고 미끄러지는 중 포함)이면 아님
        if let scroll = pagingScrollView, scroll.isDragging || scroll.isDecelerating { return false }
        // 속도를 알 수 없을 때(0)는 방향을 못 가리므로, 넘기는 중이 아니면 허용. 그 밖에는 분명히 아래로 끌 때만
        if velocity != .zero, !ZoomGesture.isStrictlyDownward(velocity) { return false }
        // 썸네일 줄·영상 막대 위에서 시작한 끌기는 그 막대의 것
        for bar in [scrubber, videoControls, bottomBar] as [UIView] where !bar.isHidden && bar.alpha > 0.01 {
            if bar.frame.insetBy(dx: 0, dy: -8).contains(location) { return false }
        }
        return true
    }

    /// 확대 전환이 썸네일과 맞출 자리: 사진이 화면에 맞춰 보이는 곳 (흰 바탕 전체가 아니라)
    func zoomAlignmentRect() -> CGRect {
        let bounds = (isViewLoaded && view.bounds.width > 0) ? view.bounds : fallbackBounds
        if isViewLoaded, let page = currentPage, page.isViewLoaded, page.view.bounds.width > 0 {
            // 아직 자리가 안 잡혔으면(크기 0) 아래의 계산으로
            let rect = page.mediaFrame(in: view)
            if rect.width > 1, rect.height > 1 { return rect }
        }
        guard let asset = currentAsset, asset.pixelWidth > 0, asset.pixelHeight > 0 else { return bounds }
        return Geo.screen(CGSize(width: asset.pixelWidth, height: asset.pixelHeight), in: bounds).intersection(bounds)
    }

    // MARK: - 격자 ↔ 보기 화면 사진 전환 (PhotoTransitionAnimator 가 부름)

    /// 지금 사진의 잘리지 않은 작은 그림 (기기에 있는 것만, 바로)
    func quickWholeImage() -> UIImage? {
        guard let asset = currentAsset else { return nil }
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        var result: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 480, height: 480), contentMode: .aspectFit,
                                              options: options) { image, _ in result = image }
        return result
    }

    /// 끌어 닫는 동안 위 막대 대신 보이는, 격자의 단추를 흉내 낸 막대
    private var borrowedBar: UINavigationBar?

    /// 아이패드에서 끌어 닫는 동안: 위 단추를 격자의 것과 같은 모양으로 (순정은 끌기 시작하면 바로 바뀜).
    /// 진짜 막대는 손을 뗄 때까지 옛 단추를 남겨 두므로 잠깐 감추고 같은 모양의 막대를 얹음
    func borrowBarItems(from grid: UIViewController?) {
        guard borrowedBar == nil, usesTopBar, traitCollection.userInterfaceIdiom == .pad, !chromeHidden,
              let grid, let navigation = navigationController ?? grid.navigationController else { return }
        let real = navigation.navigationBar
        let bar = UINavigationBar(frame: real.frame)
        let clear = UINavigationBarAppearance()
        clear.configureWithTransparentBackground()
        bar.standardAppearance = clear
        bar.scrollEdgeAppearance = clear
        bar.overrideUserInterfaceStyle = real.overrideUserInterfaceStyle
        bar.tintColor = real.tintColor
        bar.isUserInteractionEnabled = false
        let item = UINavigationItem()
        item.rightBarButtonItems = (grid.navigationItem.rightBarButtonItems ?? []).filter { !$0.isHidden }.map { item in
            if item.title == nil, item.image == nil { return UIBarButtonItem.fixedSpace(8) }
            let copy = item.title?.isEmpty == false && item.image == nil ? UIBarButtonItem(title: item.title, style: .plain, target: nil, action: nil)
                : UIBarButtonItem(image: item.image, style: .plain, target: nil, action: nil)
            copy.tintColor = item.tintColor
            if #available(iOS 26.0, *) {
                copy.sharesBackground = item.sharesBackground
                copy.hidesSharedBackground = item.hidesSharedBackground
            }
            return copy
        }
        // 앨범 안이면 뒤로 단추도
        if grid.navigationController?.viewControllers.first !== grid {
            item.leftBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"), style: .plain, target: nil, action: nil)
        }
        bar.items = [item]
        navigation.view.insertSubview(bar, aboveSubview: real)
        bar.layoutIfNeeded()
        bar.alpha = 0
        borrowedBar = bar
        UIView.animate(withDuration: 0.15, delay: 0, options: [.allowUserInteraction]) {
            bar.alpha = 1
            real.alpha = 0
        }
    }

    /// 진짜 막대로 되돌림 (끌기를 되돌렸거나 전환이 끝남)
    func returnBarItems() {
        guard let bar = borrowedBar else { return }
        borrowedBar = nil
        (bar.superview?.subviews.first { $0 is UINavigationBar && $0 !== bar })?.alpha = 1
        bar.removeFromSuperview()
    }

    /// 지금 사진의 원래 크기 (날아가는 사진의 비율)
    var transitionMediaSize: CGSize {
        guard let asset = currentAsset, asset.pixelWidth > 0, asset.pixelHeight > 0 else { return .zero }
        return CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
    }

    /// 지금 사진 화면에 떠 있는 그림 (썸네일보다 선명함. 아직 없으면 nil)
    var transitionImage: UIImage? {
        currentPage?.displayedImage
    }

    /// 열리는 사진이 마저 날아가는 동안 사용자가 건드렸는지 볼 스크롤 (넘기기 · 확대)
    var transitionScrollViews: [UIScrollView] {
        [pagingScrollView, currentPage?.zoomScrollView].compactMap { $0 }
    }

    /// 전환 직전: 확대·끌기 변형을 풀어서 사진이 화면에 맞춘 자리에 있게
    func prepareForPhotoTransition() {
        currentPage?.resetForTransition()
    }

    /// 사진이 날아가는 동안 이 화면의 사진을 숨김. 다시 보일 때 아직 그림이 없으면 placeholder(날아온 썸네일)를 대신
    func setTransitionMediaHidden(_ hidden: Bool, placeholder: UIImage? = nil) {
        if !hidden, let placeholder { currentPage?.showPlaceholderIfEmpty(placeholder) }
        currentPage?.setMediaHidden(hidden)
    }

    /// 0: 바탕·썸네일 줄·배지·아래 막대가 다 투명 (뒤의 격자가 보임) ~ 1: 평소대로.
    /// 시스템 위 막대(뒤로·⋯)는 viewWillAppear·viewWillDisappear 의 시스템 호출이 맡음
    /// backdrop 은 흰 바탕, chrome 은 줄·배지·아래 막대·제목 (끌어 닫을 때는 둘이 따로 — 막대가 훨씬 빨리 옅어짐)
    func setTransitionAppearance(backdrop backdropProgress: CGFloat, chrome chromeProgress: CGFloat) {
        guard isViewLoaded else { return }
        backdrop.alpha = backdropProgress
        setChromeViewsAlpha(fade: chromeProgress)
    }

    private func makePage(_ index: Int) -> AssetPageViewController {
        let asset = self.asset(at: index)
        let page = AssetPageViewController(asset: asset, liveEnabled: !Prefs.liveOffAssets.contains(asset.localIdentifier))
        page.onSingleTap = { [weak self] in self?.tapped() }
        page.onZoomIn = { [weak self] in
            guard let self, !self.infoShown else { return }
            // 한 번 탭해서 이미 숨긴 채로 확대한 것이면, 줄여도 숨긴 그대로 둠
            if !self.chromeHidden { self.chromeHiddenByZoom = true }
            self.setChromeHidden(true, animated: true)
        }
        page.onZoomOut = { [weak self] in
            guard let self, self.chromeHiddenByZoom else { return }
            self.setChromeHidden(false, animated: true)
        }
        page.onInfoPullDown = { [weak self] in self?.setInfo(false, animated: true) }
        page.onInfoAction = { [weak self, weak page] action in
            guard let self, let page else { return }
            self.handleInfoAction(action, page: page)
        }
        page.onAssetReplaced = { [weak self, weak page] fresh in
            guard let self, let page, page === self.currentPage else { return }
            self.floatingInfo?.show(fresh)
        }
        // 정보를 연 채 넘기는 중이면 옆 사진도 정보가 열린 모양으로
        if infoShown { prepare(page, infoShown: true) }
        return page
    }

    private func prepare(_ page: AssetPageViewController, infoShown: Bool) {
        page.loadViewIfNeeded()
        if page.view.bounds.size != view.bounds.size { page.view.frame = view.bounds }
        page.setInfoProgress(infoShown ? 1 : 0)
    }

    /// 순정: 정보를 연 채로도 옆 사진으로 넘어가고 정보도 같이 넘어감. 미리 만들어 둔 옆 화면을 지금 상태에 맞춤
    func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
        for case let page as AssetPageViewController in pendingViewControllers { prepare(page, infoShown: infoShown) }
    }

    /// 지금 사진이 바뀌었을 때 위·아래 표시를 맞춤
    /// 검색 화면의 "최근 확인한 항목" (숨긴 앨범에서 본 것은 적지 않음)
    private func recordViewed() {
        guard Prefs.keepsViewed, !currentID.isEmpty, !Library.shared.snapshot.hiddenIDs.contains(folderID) else { return }
        let seen = Prefs.viewed
        guard seen.first != currentID else { return }
        Prefs.viewed = [currentID] + seen.filter { $0 != currentID }
    }

    private func pageDidChange(animated: Bool) {
        recordViewed()
        prefetchNeighbours()
        updateTitle()
        updateLiveBadge()
        attachVideoControls()
        if let page = currentPage { floatingInfo?.show(page.asset) }
        if !list.isEmpty { scrubber.setFocus(CGFloat(currentIndex), animated: animated) }
        applyChromeAlpha()
    }

    /// 순정: 앞뒤 사진을 화면 크기로 미리 받아 둠 (빠르게 넘겨도 빈 화면 없이)
    private var prefetched: [PHAsset] = []
    private func prefetchNeighbours() {
        guard !list.isEmpty, view.bounds.width > 0 else { return }
        let target = AssetPageViewController.screenTarget(view.bounds.size, scale: traitCollection.displayScale)
        var wanted: [PHAsset] = []
        // 바로 옆 한 장씩만 (화면 크기 그림은 장당 십수 MB: 많이 들고 있으면 메모리 경고로 그리드 캐시까지 비워짐)
        for offset in [1, -1] {
            let index = currentIndex + offset
            guard index >= 0, index < list.count else { continue }
            let asset = list[index]
            if asset.mediaType == .image { wanted.append(asset) }
        }
        let keep = Set(wanted.map(\.localIdentifier))
        let drop = prefetched.filter { !keep.contains($0.localIdentifier) }
        if !drop.isEmpty {
            Thumbs.viewerManager.stopCachingImages(for: drop, targetSize: target, contentMode: .aspectFit,
                                             options: AssetPageViewController.screenOptions)
        }
        Thumbs.viewerManager.startCachingImages(for: wanted, targetSize: target, contentMode: .aspectFit,
                                          options: AssetPageViewController.screenOptions)
        prefetched = wanted
    }

    /// 순정처럼: 위치가 있으면 장소 이름 / 날짜·시간, 없으면 날짜 / 시간
    private func updateTitle() {
        titledID = currentAsset?.localIdentifier ?? ""
        let favorite = currentAsset?.isFavorite ?? false
        favoriteItem.image = UIImage(systemName: favorite ? "heart.fill" : "heart")
        guard let asset = currentAsset, let date = asset.creationDate else {
            titleTopLabel.text = " "
            titleBottomLabel.text = " "
            return
        }
        if let location = asset.location {
            if let place = PlaceNames.shared.cachedName(location) {
                titleTopLabel.text = place
                titleBottomLabel.text = DateText.dayAndTime(date)
                return
            }
            if !PlaceNames.shared.isKnown(location) {
                // 이름은 뒤에서 알아보고, 그동안은 날짜·시간
                let id = asset.localIdentifier
                PlaceNames.shared.lookup(location) { [weak self] name in
                    guard let self, name != nil, self.currentAsset?.localIdentifier == id else { return }
                    self.updateTitle()
                }
            }
        }
        titleTopLabel.text = DateText.day(date)
        titleBottomLabel.text = DateText.time(date)
    }

    // MARK: - Live 배지 (왼쪽 위 "LIVE ⌄")

    private func updateLiveBadge() {
        guard let asset = currentAsset, asset.mediaType == .image, asset.mediaSubtypes.contains(.photoLive) else {
            liveBadge.isHidden = true
            return
        }
        liveBadge.isHidden = false
        let on = !Prefs.liveOffAssets.contains(asset.localIdentifier)
        var config = UIButton.Configuration.gray()
        config.image = UIImage(systemName: on ? "livephoto" : "livephoto.slash")
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        config.imagePadding = 4
        config.title = "LIVE"
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
            return outgoing
        }
        config.indicator = .popup
        config.cornerStyle = .capsule
        config.buttonSize = .mini
        config.baseForegroundColor = .secondaryLabel
        liveBadge.configuration = config
        liveBadge.menu = UIMenu(children: [
            UIAction(title: "Live", image: UIImage(systemName: "livephoto"), state: on ? .on : .off) { [weak self] _ in
                self?.setLive(true)
            },
            UIAction(title: "Live 끔", image: UIImage(systemName: "livephoto.slash"), state: on ? .off : .on) { [weak self] _ in
                self?.setLive(false)
            },
        ])
    }

    private func setLive(_ on: Bool) {
        guard let asset = currentAsset else { return }
        var off = Prefs.liveOffAssets
        if on {
            off.remove(asset.localIdentifier)
        } else {
            off.insert(asset.localIdentifier)
        }
        Prefs.liveOffAssets = off
        currentPage?.setLiveEnabled(on)
        updateLiveBadge()
    }

    // MARK: - 영상 막대

    private func attachVideoControls() {
        let page = currentPage
        let isVideo = page?.isVideo == true
        if videoPage !== page {
            detachTimeObserver()
            if scrubbingVideo { showScrubState(false) }
            scrubbingVideo = false
        }
        videoPage = isVideo ? page : nil
        videoControls.isHidden = !isVideo
        // 썸네일 줄은 늘 아래 막대 바로 위 (영상 막대가 그 위에)
        scrubberBottom?.constant = stripOffset
        page?.onPlaybackChange = { [weak self, weak page] in
            guard let self, let page, page === self.videoPage else { return }
            self.attachTimeObserverIfNeeded()
            self.refreshVideoControls()
            self.scheduleChromeAutoHide()
        }
        attachTimeObserverIfNeeded()
        refreshVideoControls()
    }

    private func attachTimeObserverIfNeeded() {
        guard let player = videoPage?.player, observedPlayer !== player else { return }
        detachTimeObserver()
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] _ in
            self?.refreshVideoControls()
        }
        observedPlayer = player
    }

    private func detachTimeObserver() {
        if let timeObserver, let observedPlayer {
            observedPlayer.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        observedPlayer = nil
    }

    private func refreshVideoControls() {
        guard let page = videoPage else { return }
        let player = page.player
        var total = page.asset.duration
        if let seconds = player?.currentItem?.duration.seconds, seconds.isFinite, seconds > 0 {
            total = seconds
        }
        var elapsed = player?.currentTime().seconds ?? 0
        if !elapsed.isFinite { elapsed = 0 }
        videoControls.update(elapsed: elapsed, total: total, playing: page.isPlaying,
                             muted: AssetPageViewController.videoMuted, ready: player != nil, scrubbing: scrubbingVideo)
    }

    // MARK: - 위아래 표시 숨기기

    /// 줄·배지·영상 막대·아래 막대·제목 알약의 투명도. fade 는 지금 상태의 값에 곱하는 정도 (1 이 평소, 0 이 다 사라짐)
    private func setChromeViewsAlpha(fade: CGFloat) {
        let alpha = chromeAlpha * fade
        scrubber.alpha = alpha
        liveBadge.alpha = alpha
        videoControls.alpha = alpha
        // 아래 막대와 제목은 정보를 열어도 그대로 (예전 내비게이션 막대처럼)
        let bars = (chromeHidden ? 0 : 1) * fade
        titlePill.alpha = bars
        topBlur.alpha = bars
        floatingInfo?.alpha = bars
        bottomBar.alpha = bars
        syncBottomBarHidden(bars)
    }

    /// 유리 막대가 투명도를 안 따를 때를 대비해 거의 투명하면 숨김. 움직이는 중이면 끝난 뒤에 (사라지는 게 보이게)
    private func syncBottomBarHidden(_ alpha: CGFloat) {
        if usesTopBar {
            bottomBar.isHidden = true
            return
        }
        if alpha > 0.02 {
            bottomBar.isHidden = false
            return
        }
        let duration = UIView.inheritedAnimationDuration
        guard duration > 0 else {
            bottomBar.isHidden = true
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05) { [weak self] in
            guard let self, self.bottomBar.alpha <= 0.02 else { return }
            self.bottomBar.isHidden = true
        }
    }

    /// 지금 상태에서 줄·배지가 보일 정도 (숨김 0, 정보를 열수록 옅어짐)
    private var chromeAlpha: CGFloat {
        (chromeHidden ? 0 : 1) * (1 - infoProgress)
    }

    private func applyChromeAlpha() {
        setChromeViewsAlpha(fade: 1)
    }

    /// 썸네일 줄에서 고른 사진으로 바로 바꿈
    private func jump(to index: Int) {
        guard index >= 0, index < list.count, list[index].localIdentifier != currentID else { return }
        if infoShown { setInfo(false, animated: false) }
        currentID = list[index].localIdentifier
        currentIndex = index
        setViewControllers([makePage(index)], direction: .forward, animated: false)
        pageDidChange(animated: false)
    }

    private func tapped() {
        if infoShown {
            setInfo(false, animated: true)
        } else {
            toggleChrome()
        }
    }

    private func setChromeHidden(_ hidden: Bool, animated: Bool) {
        guard chromeHidden != hidden else { return }
        chromeHidden = hidden
        if !hidden { chromeHiddenByZoom = false }
        navigationController?.setNavigationBarHidden(hidden, animated: animated)
        let changes = {
            self.setNeedsStatusBarAppearanceUpdate()
            self.backdrop.backgroundColor = self.chromeHidden ? .black : .systemBackground
            self.applyChromeAlpha()
            // 아래 막대만큼 올려 둔 안전 영역도 같이 (썸네일 줄이 따라 내려가고 올라옴)
            self.layoutBottomBar()
            self.view.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.2, animations: changes)
        } else {
            changes()
        }
    }

    private func toggleChrome() {
        // 순정 아이패드: 정보 판이 떠 있는 동안은 눌러도 단추가 사라지지 않음
        guard floatingInfo == nil else { return }
        setChromeHidden(!chromeHidden, animated: true)
        scheduleChromeAutoHide()
    }

    /// 순정: 동영상이 재생 중이면 화면 버튼을 3초 뒤 숨김 (0.2초)
    private var chromeAutoHide: DispatchWorkItem?
    private func scheduleChromeAutoHide() {
        chromeAutoHide?.cancel()
        chromeAutoHide = nil
        // VoiceOver 를 쓰는 동안은 단추가 저절로 사라지지 않게
        guard let page = videoPage, page.isPlaying, !chromeHidden, !infoShown, floatingInfo == nil, !UIAccessibility.isVoiceOverRunning else { return }
        let work = DispatchWorkItem { [weak self, weak page] in
            guard let self, let page, page === self.videoPage, page.isPlaying, !self.scrubbingVideo, !self.infoShown, self.floatingInfo == nil else { return }
            self.setChromeHidden(true, animated: true)
        }
        chromeAutoHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    // MARK: - 정보 (순정처럼: 사진이 위쪽을 꽉 채우고, 바로 아래에 정보가 한 장으로 이어짐)

    private var infoDistance: CGFloat {
        max(200, view.bounds.height * 0.4)
    }

    /// 좌우 넘기기를 맡는 안쪽 스크롤뷰. 세로로 끄는 동안과 정보가 떠 있는 동안은 잠금
    private var pagingScrollView: UIScrollView? {
        view.subviews.compactMap { $0 as? UIScrollView }.first
    }

    /// 0: 사진만 ~ 1: 정보. 사진 화면 안쪽과 위아래 표시만 바꿈 (페이지 화면 자체는 안 움직임)
    private func applyInfo(_ progress: CGFloat, to page: AssetPageViewController?) {
        infoProgress = progress
        page?.setInfoProgress(progress)
        applyChromeAlpha()
        if let navigation = navigationController, !navigation.isNavigationBarHidden {
            navigation.navigationBar.alpha = 1 - progress
        }
    }

    private func setInfo(_ shown: Bool, animated: Bool) {
        let page = currentPage
        if shown && chromeHidden { setChromeHidden(false, animated: false) }
        infoShown = shown
        pagingScrollView?.isScrollEnabled = !shown   // 열리는 동안만 잠갔다가 다 열리면 풂
        infoItem.image = UIImage(systemName: shown ? "info.circle.fill" : "info.circle")
        if !shown, !chromeHidden, let navigation = navigationController, navigation.isNavigationBarHidden {
            // 위 막대를 투명하게 다시 꺼내 놓고 서서히 보이게
            navigation.navigationBar.alpha = 0
            navigation.setNavigationBarHidden(false, animated: false)
        }
        let target: CGFloat = shown ? 1 : 0
        let finish: (Bool) -> Void = { _ in
            guard self.infoShown == shown else { return }
            if shown { self.navigationController?.setNavigationBarHidden(true, animated: false) }
            self.navigationController?.navigationBar.alpha = 1
            self.pagingScrollView?.isScrollEnabled = true
        }
        guard animated else {
            applyInfo(target, to: page)
            setNeedsStatusBarAppearanceUpdate()
            finish(true)
            return
        }
        // 순정을 녹화해 잰 값: 처음엔 천천히 출발해 0.4초쯤에 튀지 않고 멈춤
        UIView.animate(springDuration: 0.4, bounce: 0, initialSpringVelocity: 0, delay: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            self.applyInfo(target, to: page)
            self.setNeedsStatusBarAppearanceUpdate()
        }, completion: finish)
    }

    @objc private func toggleInfo() {
        if floatingInfo != nil { closeFloatingInfo(animated: true) } else if infoAsPopover { openFloatingInfo() } else { setInfo(!infoShown, animated: true) }
    }

    /// 순정 아이패드: 정보가 사진을 밀어 올리지 않고 ⓘ 아래 작은 창으로 뜸 (좁은 창은 아이폰처럼)
    private var infoAsPopover: Bool {
        traitCollection.userInterfaceIdiom == .pad && traitCollection.isWide && !chromeHidden
    }

    /// 떠 있는 정보 판 (아이패드). 열어 둔 채 사진을 넘길 수 있음
    private var floatingInfo: FloatingInfoPanel?

    private func openFloatingInfo() {
        guard floatingInfo == nil, let page = currentPage else { return }
        let info = FloatingInfoPanel(asset: page.asset)
        info.onClose = { [weak self] in self?.closeFloatingInfo(animated: true) }
        info.onAction = { [weak self] action in
            guard let self, let page = self.currentPage else { return }
            switch action {
            case .adjustDate, .addLocation, .openPlace: break
            case .openSource, .showInLibrary: self.closeFloatingInfo(animated: false)
            }
            self.handleInfoAction(action, page: page)
        }
        view.addSubview(info)
        floatingInfo = info
        infoItem.image = UIImage(systemName: "info.circle.fill")
        info.place(in: view.bounds, bottomInset: view.window?.safeAreaInsets.bottom ?? 0)
        info.alpha = 0
        UIView.animate(withDuration: 0.2) { info.alpha = 1 }
    }

    private func closeFloatingInfo(animated: Bool) {
        guard let info = floatingInfo else { return }
        floatingInfo = nil
        infoItem.image = UIImage(systemName: "info.circle")
        guard animated else {
            info.removeFromSuperview()
            return
        }
        UIView.animate(withDuration: 0.2, animations: { info.alpha = 0 }, completion: { _ in info.removeFromSuperview() })
    }

    // MARK: - 세로로 끌기 (위: 정보 열기. 아래: 닫기 — 사진이 손가락을 따라가다 썸네일로)

    private var panLastY: CGFloat = 0
    private var panLastDirection = 0

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        let move = gesture.translation(in: view)
        switch gesture.state {
        case .began:
            // 순정 아이패드: 정보 판이 떠 있으면 아래로 쓸 때 판만 닫힘
            if floatingInfo != nil {
                if gesture.velocity(in: view).y > 0 { closeFloatingInfo(animated: true) }
                gesture.state = .cancelled
                return
            }
            pannedPage = currentPage
            panDismissing = gesture.velocity(in: view).y > 0
            panLastY = 0
            // 순정: 처음 방향은 시작 속도로 (거의 안 움직이고 놓아도 아래로 시작했으면 닫힘)
            panLastDirection = gesture.velocity(in: view).y > 0 ? 1 : -1
            // 끄는 동안 옆 사진으로 넘어가지 않게
            pagingScrollView?.isScrollEnabled = false
            if panDismissing {
                // 격자 위에서 닫는 우리 전환을 시작 (뒤에 격자가 보이고 사진만 손가락을 따라감)
                dismissDriver = (navigationController?.delegate as? PhotoNavigationDelegate)?
                    .beginInteractiveClose(of: self, touch: gesture.location(in: nil))
            } else if chromeHidden {
                setChromeHidden(false, animated: true)
            }
        case .changed:
            // 순정: 마지막으로 5pt 넘게 움직인 세로 방향을 기억 (손 뗄 때 닫을지 정함)
            if abs(move.y - panLastY) >= 5 {
                panLastDirection = move.y > panLastY ? 1 : -1
                panLastY = move.y
            }
            if panDismissing, let driver = dismissDriver {
                driver.update(translation: move)
                return
            }
            guard let page = pannedPage, !page.isZoomed else { return }
            if panDismissing {
                // 순정 PXSwipeDownSettings: 200pt 동안 0.5배까지
                let progress = min(1, max(0, move.y) / 200)
                let scale = 1 - progress * 0.5
                page.setDismissDrag(CGAffineTransform(translationX: move.x * 0.6, y: max(0, move.y)).scaledBy(x: scale, y: scale))
                backdrop.alpha = 1 - progress
                setChromeViewsAlpha(fade: 1 - progress)
            } else {
                if !infoAsPopover { applyInfo(min(1, max(0, -move.y / infoDistance)), to: page) }
            }
        case .ended:
            let speed = gesture.velocity(in: view).y
            let page = pannedPage
            pannedPage = nil
            if panDismissing, let driver = dismissDriver {
                dismissDriver = nil
                // 순정: 거리·속도 기준 없이, 마지막 세로 움직임(5pt 이상)이 아래면 닫힘
                if abs(move.y - panLastY) >= 5 { panLastDirection = move.y > panLastY ? 1 : -1 }
                let close = panLastDirection > 0
                if !close { pagingScrollView?.isScrollEnabled = !infoShown }
                driver.end(finish: close, velocity: gesture.velocity(in: view))
            } else if panDismissing {
                if abs(move.y - panLastY) >= 5 { panLastDirection = move.y > panLastY ? 1 : -1 }
                if panLastDirection > 0 {
                    navigationController?.popViewController(animated: true)
                } else {
                    // 조금만 내렸다 놓음: 제자리로
                    pagingScrollView?.isScrollEnabled = true
                    UIView.animate(withDuration: 0.25) {
                        page?.setDismissDrag(.identity)
                        self.backdrop.alpha = 1
                        self.applyChromeAlpha()
                    }
                }
            } else {
                let open = (-move.y > 60 && speed < 400) || speed < -600
                if infoAsPopover {
                    pagingScrollView?.isScrollEnabled = true
                    if open { openFloatingInfo() }
                } else {
                    setInfo(open, animated: true)
                }
            }
        case .cancelled, .failed:
            guard pannedPage != nil else { return }
            let page = pannedPage
            pannedPage = nil
            if panDismissing, let driver = dismissDriver {
                dismissDriver = nil
                pagingScrollView?.isScrollEnabled = !infoShown
                driver.end(finish: false)
            } else if panDismissing {
                page?.setDismissDrag(.identity)
                backdrop.alpha = 1
                applyChromeAlpha()
                pagingScrollView?.isScrollEnabled = true
            } else {
                setInfo(false, animated: true)
            }
        default:
            break
        }
    }

    // MARK: - 넘기기

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard let page = viewController as? AssetPageViewController, let index = index(of: page) else { return nil }
        // 지웠는데 아직 목록에 남은 사진은 건너뜀
        var before = index - 1
        while before >= 0, removedIDs.contains(list[before].localIdentifier) { before -= 1 }
        return before >= 0 ? makePage(before) : nil
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard let page = viewController as? AssetPageViewController, let index = index(of: page) else { return nil }
        var after = index + 1
        while after < list.count, removedIDs.contains(list[after].localIdentifier) { after += 1 }
        return after < list.count ? makePage(after) : nil
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        // 넘어간 뒤 남아 있던 화면을 원래대로
        for old in previousViewControllers where old !== viewControllers?.first {
            (old as? AssetPageViewController)?.resetTransientState()
        }
        guard completed, let page = currentPage else { return }
        guard let index = index(of: page), !removedIDs.contains(page.asset.localIdentifier) else {
            // 넘기는 사이 목록에서 빠진 사진에 닿음: 남아 있는 가장 가까운 사진으로
            neighboursStale = false
            if let next = neighbour(of: currentIndex - 1) { show(next) } else { closeEmpty() }
            return
        }
        currentIndex = index
        currentID = page.asset.localIdentifier
        pageDidChange(animated: true)
        if neighboursStale { flushNeighbours() }
    }

    /// 페이지 화면이 미리 만들어 둔 옆 사진을 버리게 함. 목록이 바뀌었는데 그대로 두면 빠진 사진이 다시 나옴
    private var neighboursStale = false
    private func flushNeighbours() {
        guard let page = currentPage else { return }
        if stepping || pagingScrollView.map({ $0.isTracking || $0.isDragging || $0.isDecelerating }) == true {
            neighboursStale = true   // 넘기는 중: 끝난 뒤에
            return
        }
        neighboursStale = false
        setViewControllers([page], direction: .forward, animated: false)
    }

    /// 사진이 목록에서 빠졌을 때 (지움·옮김). 보관함 알림을 기다리지 않고 바로 옆 사진으로 넘어감
    /// (썸네일 줄은 새 목록이 올 때까지 잠깐 그대로). 그사이 다른 사진으로 넘겼으면 보던 사진은 그대로
    private func remove(id: String) {
        // 새 목록이 이미 와서 그 사진이 없으면 할 일 없음
        guard list.index(ofID: id, near: currentIndex) != nil else { return }
        removedIDs.insert(id)
        guard id == currentID else { flushNeighbours(); return }
        if infoShown { setInfo(false, animated: false) }
        guard let next = neighbour(of: currentIndex) else {
            closeEmpty()
            return
        }
        show(next)
    }

    /// index 다음(없으면 앞)의 아직 남아 있는 사진
    private func neighbour(of index: Int) -> Int? {
        var after = index + 1
        while after < list.count, removedIDs.contains(list[after].localIdentifier) { after += 1 }
        if after < list.count { return after }
        var before = min(index, list.count) - 1
        while before >= 0, removedIDs.contains(list[before].localIdentifier) { before -= 1 }
        return before >= 0 ? before : nil
    }

    /// index 번째 사진으로 바로 바꿈
    private func show(_ index: Int) {
        currentIndex = index
        currentID = list[index].localIdentifier
        setViewControllers([makePage(index)], direction: .forward, animated: false)
        pageDidChange(animated: false)
    }

    // MARK: - 키보드 (순정: ←/→ 넘기기, Esc · ⌘↑ · ⌘[ 닫기)

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        let previous = UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(keyPrevious))
        let next = UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(keyNext))
        previous.wantsPriorityOverSystemBehavior = true
        next.wantsPriorityOverSystemBehavior = true
        return [
            previous, next,
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(keyClose)),
            UIKeyCommand(title: "닫기", action: #selector(keyClose), input: UIKeyCommand.inputUpArrow, modifierFlags: .command),
            UIKeyCommand(input: "[", modifierFlags: .command, action: #selector(keyClose)),
        ]
    }

    @objc private func keyPrevious() { stepPage(-1) }
    @objc private func keyNext() { stepPage(1) }

    @objc private func keyClose() {
        if infoShown { setInfo(false, animated: true); return }
        navigationController?.popViewController(animated: true)
    }

    /// 옆 사진으로 넘김 (넘기는 애니메이션과 함께)
    private func stepPage(_ step: Int) {
        var index = currentIndex + step
        while index >= 0, index < list.count, removedIDs.contains(list[index].localIdentifier) { index += step }
        guard index >= 0, index < list.count, !infoShown, !stepping else { return }
        let page = makePage(index)
        stepping = true
        setViewControllers([page], direction: step > 0 ? .forward : .reverse, animated: true) { [weak self, weak page] _ in
            guard let self else { return }
            self.stepping = false
            guard let page, self.currentPage === page else { return }
            // 넘기는 사이 목록이 바뀌었을 수 있으니 차례는 다시 찾음
            self.currentID = page.asset.localIdentifier
            self.currentIndex = self.index(of: page) ?? min(index, max(0, self.list.count - 1))
            self.pageDidChange(animated: true)
            if self.neighboursStale { self.flushNeighbours() }
        }
    }
    /// 키보드로 넘기는 애니메이션 중인지
    private var stepping = false

    /// 보여 줄 사진이 없음: 닫음 (이 위에 다른 화면이 열려 있으면 이 화면만 빼냄)
    private func closeEmpty() {
        guard let navigation = navigationController else { return }
        if navigation.topViewController === self {
            navigation.popViewController(animated: true)
        } else {
            navigation.viewControllers.removeAll { $0 === self }
        }
    }

    /// 보관함이 바뀜: 같은 앨범·같은 차례의 목록을 다시 읽고 보던 사진을 찾음.
    /// 없어졌으면 같은 자리의 옆 사진으로, 목록이 비었으면 닫음
    @objc private func libraryChanged() {
        guard isViewLoaded else { return }
        if transitionCoordinator != nil {
            libraryChangePending = true
            return
        }
        let new = listProvider?() ?? Library.shared.list(for: folderID, newestFirst: newestFirst)
        if new.version == list.version {
            // 들어 있는 사진·순서는 같음: 새 값(즐겨찾기 등)만 받아 둠
            list = new
            freshAssets = [:]
            scrubber.replaceList(new)
            updateTitle()
            return
        }
        let oldIndex = currentIndex
        list = new
        freshAssets = [:]
        // 지운 사진이 새 목록에도 아직 있으면 계속 건너뜀
        removedIDs = removedIDs.filter { new.index(ofID: $0) != nil }
        scrubber.list = new
        if let found = new.index(ofID: currentID, near: oldIndex), !removedIDs.contains(currentID) {
            currentIndex = found
            scrubber.setFocus(CGFloat(found), animated: false)
            updateTitle()
            flushNeighbours()
            return
        }
        // 보던 사진이 없어짐
        if infoShown { setInfo(false, animated: false) }
        guard !new.isEmpty else {
            closeEmpty()
            return
        }
        let start = min(oldIndex, new.count - 1)
        if !removedIDs.contains(new[start].localIdentifier) {
            show(start)
        } else if let next = neighbour(of: start) {
            show(next)
        } else {
            closeEmpty()
        }
    }

    // MARK: - 정보 카드의 버튼

    private func handleInfoAction(_ action: InfoAction, page: AssetPageViewController) {
        switch action {
        case .adjustDate:
            adjustDate(of: page)
        case .openPlace:
            openInMaps(page.asset)
        case .openSource(let folderID):
            openAlbum(folderID)
        case .showInLibrary:
            showInLibrary(page.asset.localIdentifier)
        case .addLocation:
            addLocation(to: page)
        }
    }

    /// 위치가 없는 사진에 장소 넣기 (장소를 찾아 고르면 사진 보관함에 바로 반영. iOS 가 확인 창을 띄움)
    private func addLocation(to page: AssetPageViewController) {
        let asset = page.asset
        let sheet = LocationSearchViewController()
        sheet.onPick = { [weak self, weak page] location in
            Library.shared.setLocation(asset, location) { ok in
                guard let self else { return }
                guard ok else {
                    self.toastFailure("위치를 넣지 못했어요")
                    return
                }
                let id = asset.localIdentifier
                guard let fresh = Library.freshAsset(id) else { return }
                self.freshAssets[id] = fresh
                page?.replaceAsset(fresh)
            }
        }
        let nav = UINavigationController(rootViewController: sheet)
        if let presentation = nav.sheetPresentationController {
            presentation.detents = [.large()]
            presentation.prefersGrabberVisible = true
        }
        present(nav, animated: true)
    }

    /// 날짜·시간 조정 (사진 보관함에 바로 반영. iOS 가 확인 창을 띄움)
    private func adjustDate(of page: AssetPageViewController) {
        let asset = page.asset
        let sheet = DateAdjustViewController(date: asset.creationDate ?? Date())
        sheet.onSave = { [weak self, weak page] date in
            Library.shared.setCreationDate(asset, date) { ok in
                guard let self else { return }
                guard ok else {
                    self.toastFailure("날짜를 바꾸지 못했어요")
                    return
                }
                // PHAsset 은 바뀌지 않는 값이라 새로 받아 옴
                let id = asset.localIdentifier
                guard let fresh = Library.freshAsset(id) else { return }
                self.freshAssets[id] = fresh
                page?.replaceAsset(fresh)
                if id == self.currentID { self.updateTitle() }
            }
        }
        let nav = UINavigationController(rootViewController: sheet)
        if let presentation = nav.sheetPresentationController {
            presentation.detents = [.large()]
            presentation.prefersGrabberVisible = true
        }
        present(nav, animated: true)
    }

    /// 찍은 자리를 지도 앱에서 (장소 이름이 있으면 그 이름으로 핀)
    private func openInMaps(_ asset: PHAsset) {
        guard let location = asset.location else { return }
        let coordinate = location.coordinate
        var components = URLComponents(string: "https://maps.apple.com/")
        var items = [URLQueryItem(name: "ll", value: String(format: "%.6f,%.6f", coordinate.latitude, coordinate.longitude))]
        if let name = PlaceNames.shared.cachedName(location) {
            items.append(URLQueryItem(name: "q", value: name))
        }
        components?.queryItems = items
        guard let url = components?.url else { return }
        UIApplication.shared.open(url)
    }

    /// 저장한 앱의 자동 분류 앨범을 이 위에 엶
    private func openAlbum(_ folderID: String) {
        guard let folder = Library.shared.snapshot.folders.first(where: { $0.id == folderID }),
              !Library.shared.snapshot.hiddenIDs.contains(folderID) else { return }
        navigationController?.pushViewController(GridViewController(folder: folder), animated: true)
    }

    /// '모든 사진에서 보기': 보관함 탭으로 가서 그 사진이 보이게 스크롤하고 이 화면은 닫음
    private func showInLibrary(_ id: String) {
        // 전체 화면으로 띄운 검색에서 연 사진이면 탭은 그 밑에 있음
        let covered = navigationController?.presentingViewController
        guard let tabs = tabBarController ?? (covered as? UITabBarController) ?? covered?.tabBarController,
              let libraryNav = tabs.tabNavigations.first(where: {
                  ($0.viewControllers.first as? GridViewController)?.folderID == "all"
              }),
              let library = libraryNav.viewControllers.first as? GridViewController else { return }
        if infoShown { setInfo(false, animated: false) }
        guard let ownNav = navigationController else { return }
        if ownNav === libraryNav {
            // 보관함 탭에서 연 사진: 격자를 그 사진 자리로 옮겨 둔 뒤 닫아서 그 칸으로 줄어들며 돌아감
            library.reveal(assetID: id)
            ownNav.popToViewController(library, animated: ownNav.viewControllers.count == 2)
            return
        }
        // 다른 탭에서 연 사진: 이 화면만 닫고 보관함 탭으로
        if ownNav.topViewController === self {
            ownNav.popViewController(animated: false)
        }
        libraryNav.popToRootViewController(animated: false)
        tabs.select(navigation: libraryNav)
        // 코드로 탭을 바꾸면 tabBarController(_:didSelect:) 가 안 불려서 직접 알림 (숨긴 앨범 탭 다시 잠금 등)
        tabs.delegate?.tabBarController?(tabs, didSelect: libraryNav)
        library.reveal(assetID: id)
        if tabBarController == nil { ownNav.dismiss(animated: true) }
    }

    // MARK: - 막대 버튼

    @objc private func shareCurrent() {
        guard let asset = currentAsset else { return }
        Sharer.share([asset], from: self, barButtonItem: shareItem) { [weak self] in self?.addToAlbum() }
    }

    @objc private func toggleFavorite() {
        guard let asset = currentAsset else { return }
        let id = asset.localIdentifier
        Library.shared.setFavorite(asset, !asset.isFavorite) { [weak self] ok in
            guard let self else { return }
            guard ok else { self.toastFailure("즐겨찾기를 바꾸지 못했어요"); return }
            // PHAsset 은 바뀌지 않는 값이라 새로 받아 옴 (새 목록이 올 때까지 이것을 씀)
            if let fresh = Library.freshAsset(id) {
                self.freshAssets[id] = fresh
            }
            self.updateTitle()
        }
    }

    /// 순정 iOS 27 의 ··· 메뉴와 같은 짜임:
    /// 위 줄(복사 · 복제 · 가리기) / 슬라이드쇼 시작 / 추가 대상 › / 정보 조정 ›
    /// 사진마다 할 수 있는 일이 달라서(이미 가린 사진 등) 열 때마다 새로 만듦
    private func makeMoreMenu() -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in completion(self?.moreElements() ?? []) }])
    }

    private func moreElements() -> [UIMenuElement] {
        var topActions = [
            UIAction(title: "복사", image: UIImage(systemName: "doc.on.doc.fill")) { [weak self] _ in self?.copyCurrent() },
            UIAction(title: "복제", image: UIImage(systemName: "plus.square.fill.on.square.fill")) { [weak self] _ in self?.duplicateCurrent() },
        ]
        if currentAsset?.isHidden != true {
            topActions.append(UIAction(title: "가리기", image: UIImage(systemName: "eye.slash.fill")) { [weak self] _ in self?.hideCurrent() })
        }
        let top = UIMenu(options: .displayInline, preferredElementSize: .medium, children: topActions)
        let slideshow = UIMenu(options: .displayInline, children: [
            UIAction(title: "슬라이드쇼 시작", image: UIImage(systemName: "play.rectangle")) { [weak self] _ in self?.startSlideshow() },
        ])
        var addActions = [
            UIAction(title: "앨범에 추가", image: UIImage(systemName: "rectangle.stack.badge.plus")) { [weak self] _ in self?.sendCurrent(copy: true) },
            UIAction(title: "앨범으로 이동", image: UIImage(systemName: "folder")) { [weak self] _ in self?.sendCurrent(copy: false) },
        ]
        if virtualFolder != nil, Mover.virtualRemove != nil {
            addActions.append(UIAction(title: "앨범에서 제거", image: UIImage(systemName: "minus.circle")) { [weak self] _ in
                guard let self, let asset = self.currentAsset, let folder = self.virtualFolder else { return }
                let id = asset.localIdentifier
                Mover.removeFromVirtual(folder, [asset], host: self) { [weak self] ok in if ok { self?.remove(id: id) } }
            })
        }
        let addTo = UIMenu(title: "추가 대상", image: UIImage(systemName: "photo.on.rectangle.angled"), children: addActions)
        let adjust = UIMenu(title: "정보 조정", image: UIImage(systemName: "info.circle"), children: [
            UIAction(title: "날짜 및 시간 조정", image: UIImage(systemName: "calendar.badge.clock")) { [weak self] _ in
                guard let self, let page = self.shownPage else { return }
                self.adjustDate(of: page)
            },
            UIAction(title: "위치 조정", image: UIImage(systemName: "mappin.circle")) { [weak self] _ in
                guard let self, let page = self.shownPage else { return }
                self.addLocation(to: page)
            },
        ])
        return [top, slideshow, UIMenu(options: .displayInline, children: [addTo, adjust])]
    }

    /// 가상 앨범(숨김 목록)에서 연 것이면 그 앨범
    private var virtualFolder: Folder? {
        Library.shared.snapshot.nodes[folderID].flatMap { $0.isVirtual ? $0 : nil }
    }

    /// 복사: 지금 사진(영상)을 붙여 넣을 수 있게 클립보드로
    private func copyCurrent() {
        guard let asset = currentAsset else { return }
        Sharer.copy([asset], from: self)
    }

    /// 복제: 같은 사진을 새 항목으로 (보관함 알림이 목록에 넣음)
    private func duplicateCurrent() {
        guard let asset = currentAsset else { return }
        let folder = virtualFolder
        Library.shared.duplicate(asset) { [weak self] id in
            guard let id else { self?.toastFailure("복제하지 못했어요"); return }
            if let folder { Mover.virtualInsert?(folder, [id]) }
            self?.toast("복제했어요")
        }
    }

    /// 가리기: 가려진 항목으로 (보관함에서 빠지니 옆 사진으로 넘어감)
    private func hideCurrent() {
        guard let asset = currentAsset else { return }
        let id = asset.localIdentifier
        confirmHide([asset]) { [weak self] in
            Library.shared.setHidden([asset], true) { ok in
                if ok { self?.remove(id: id) } else { self?.toastFailure("가리지 못했어요") }
            }
        }
    }

    /// 슬라이드쇼: 지금 사진부터 차례로
    private func startSlideshow() {
        guard !list.isEmpty else { return }
        // 도중에 보관함이 바뀌어 목록이 줄어도 시작할 때의 목록으로 (지워진 사진은 건너뜀)
        let current = list
        let show = SlideshowViewController(count: current.count, start: currentIndex) { index in
            index >= 0 && index < current.count ? current[index] : nil
        }
        show.modalPresentationStyle = .fullScreen
        show.modalTransitionStyle = .crossDissolve
        present(show, animated: true)
    }

    @objc private func addToAlbum() {
        sendCurrent(copy: true)
    }

    private func sendCurrent(copy: Bool) {
        guard let asset = currentAsset else { return }
        let id = asset.localIdentifier
        let folder = virtualFolder
        Mover.present(from: self, assets: [asset], sourceAlbumID: sourceAlbumID, source: folder, copy: copy) { [weak self] ok in
            // 앨범에서 다른 앨범으로 이동하면 이 앨범에서는 빠짐
            if ok, !copy, self?.sourceAlbumID != nil || folder != nil { self?.remove(id: id) }
        }
    }

    @objc private func deleteCurrent() {
        guard let asset = currentAsset else { return }
        let id = asset.localIdentifier
        Library.shared.delete([asset]) { [weak self] ok in
            if ok { self?.remove(id: id) } else { self?.toastFailure("삭제하지 못했어요") }
        }
    }
}

// MARK: - 슬라이드쇼 (검은 바탕에 사진이 3초마다 천천히 바뀜. 누르면 끝)

final class SlideshowViewController: UIViewController, UIGestureRecognizerDelegate {
    private let count: Int
    private var index: Int
    private let assetAt: (Int) -> PHAsset?
    /// 순정처럼: 사진은 화면에 맞추고, 뒤는 그 사진의 색을 아주 크게 늘린 부드러운 바탕
    private let backdrop = UIImageView()
    private let imageView = UIImageView()
    private let videoView = PlayerView()
    private var player: AVPlayer?
    private var statusObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var timer: Timer?
    private var requestID: PHImageRequestID = PHInvalidImageRequestID
    private var videoRequestID: PHImageRequestID = PHInvalidImageRequestID

    // 멈췄을 때 보이는 것 (순정: 뒤로 · 날짜 · 가운데 재생 단추)
    private let chrome = UIView()
    private let backButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let playButton = UIButton(type: .system)
    private var paused = false
    /// 오른쪽 위 [소리 | ⋯] (순정)
    private let pill = UIView()
    private let soundButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    /// 아래 썸네일 줄 (지금 사진만 넓게, 누르면 그 사진으로) + 사용자화
    private let strip = UIScrollView()
    private let customizeButton = UIButton(type: .system)
    private var muted = true
    private var repeats = true
    /// 사진 한 장 보여 주는 시간
    private var interval: TimeInterval = 3

    private static let dateText: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    init(count: Int, start: Int, assetAt: @escaping (Int) -> PHAsset?) {
        self.count = count
        self.index = start
        self.assetAt = assetAt
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var prefersStatusBarHidden: Bool { !paused }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var prefersHomeIndicatorAutoHidden: Bool { !paused }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        for item in [backdrop, imageView] {
            item.frame = view.bounds
            item.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(item)
        }
        backdrop.contentMode = .scaleToFill
        backdrop.layer.magnificationFilter = .trilinear
        imageView.contentMode = .scaleAspectFit
        videoView.frame = view.bounds
        videoView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        videoView.playerLayer.videoGravity = .resizeAspect
        videoView.isHidden = true
        view.addSubview(videoView)

        // 위·아래 어둡게 (막대 글자가 보이게)
        chrome.frame = view.bounds
        chrome.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        chrome.alpha = 0
        view.addSubview(chrome)
        let shade = CAGradientLayer()
        shade.colors = [UIColor.black.withAlphaComponent(0.45).cgColor, UIColor.clear.cgColor]
        shade.frame = CGRect(x: 0, y: 0, width: 2000, height: 160)
        chrome.layer.addSublayer(shade)

        var back = UIButton.Configuration.plain()
        if #available(iOS 26.0, *) { back = .glass() }
        back.image = UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold))
        back.cornerStyle = .capsule
        backButton.configuration = back
        backButton.tintColor = .white
        backButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .primaryActionTriggered)
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        var play = UIButton.Configuration.plain()
        if #available(iOS 26.0, *) { play = .glass() }
        play.image = UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .bold))
        play.cornerStyle = .capsule
        playButton.configuration = play
        playButton.tintColor = .label
        playButton.addAction(UIAction { [weak self] _ in self?.setPaused(false) }, for: .primaryActionTriggered)

        // 오른쪽 위 둥근 막대: 소리 · ⋯
        if #available(iOS 26.0, *) {
            let glass = UIVisualEffectView(effect: UIGlassEffect())
            glass.cornerConfiguration = .capsule()
            glass.translatesAutoresizingMaskIntoConstraints = false
            pill.addSubview(glass)
            NSLayoutConstraint.activate([
                glass.topAnchor.constraint(equalTo: pill.topAnchor), glass.bottomAnchor.constraint(equalTo: pill.bottomAnchor),
                glass.leadingAnchor.constraint(equalTo: pill.leadingAnchor), glass.trailingAnchor.constraint(equalTo: pill.trailingAnchor),
            ])
        } else {
            pill.backgroundColor = UIColor.white.withAlphaComponent(0.2)
            pill.layer.cornerRadius = 22
        }
        let symbol = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        soundButton.setPreferredSymbolConfiguration(symbol, forImageIn: .normal)
        soundButton.tintColor = .white
        soundButton.addAction(UIAction { [weak self] _ in self?.toggleSound() }, for: .primaryActionTriggered)
        moreButton.setImage(UIImage(systemName: "ellipsis", withConfiguration: symbol), for: .normal)
        moreButton.tintColor = .white
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.menu = makeMoreMenu()
        let pillStack = UIStackView(arrangedSubviews: [soundButton, moreButton])
        pillStack.distribution = .fillEqually
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(pillStack)
        NSLayoutConstraint.activate([
            pillStack.topAnchor.constraint(equalTo: pill.topAnchor), pillStack.bottomAnchor.constraint(equalTo: pill.bottomAnchor),
            pillStack.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 4),
            pillStack.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -4),
        ])
        updateSoundIcon()

        strip.showsHorizontalScrollIndicator = false
        strip.alwaysBounceHorizontal = true
        var customize = UIButton.Configuration.plain()
        if #available(iOS 26.0, *) { customize = .glass() }
        customize.title = "사용자화"
        customize.cornerStyle = .capsule
        customize.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 22, bottom: 12, trailing: 22)
        customizeButton.configuration = customize
        customizeButton.tintColor = .label
        customizeButton.showsMenuAsPrimaryAction = true
        customizeButton.menu = makeCustomizeMenu()

        for item in [backButton, titleLabel, playButton, pill, strip, customizeButton] as [UIView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            chrome.addSubview(item)
        }
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            backButton.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            backButton.topAnchor.constraint(equalTo: guide.topAnchor, constant: 0),
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),
            titleLabel.centerXAnchor.constraint(equalTo: chrome.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: backButton.centerYAnchor),
            pill.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            pill.centerYAnchor.constraint(equalTo: backButton.centerYAnchor),
            pill.widthAnchor.constraint(equalToConstant: 104),
            pill.heightAnchor.constraint(equalToConstant: 44),
            customizeButton.centerXAnchor.constraint(equalTo: chrome.centerXAnchor),
            customizeButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -8),
            strip.leadingAnchor.constraint(equalTo: chrome.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: chrome.trailingAnchor),
            strip.bottomAnchor.constraint(equalTo: customizeButton.topAnchor, constant: -28),
            strip.heightAnchor.constraint(equalToConstant: 34),
            playButton.centerXAnchor.constraint(equalTo: chrome.centerXAnchor),
            playButton.centerYAnchor.constraint(equalTo: chrome.centerYAnchor),
            playButton.widthAnchor.constraint(equalToConstant: 64),
            playButton.heightAnchor.constraint(equalToConstant: 64),
        ])

        // 순정: 누르면 멈추고 단추가 보임. 다시 누르면 이어서
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        view.addGestureRecognizer(tap)
        show(index, animated: false)
        NotificationCenter.default.addObserver(self, selector: #selector(appBecameActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    /// 앱이 뒤로 가면 iOS 가 영상을 멈춤: 돌아오면 이어서
    @objc private func appBecameActive() {
        guard !paused, view.window != nil else { return }
        if let player { player.play() } else { scheduleNext() }
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        // VoiceOver 는 빈 곳을 눌러 단추를 꺼낼 수 없으니 처음부터 멈춘 채 단추를 보임
        if UIAccessibility.isVoiceOverRunning { setPaused(true) }
        scheduleNext()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        timer?.invalidate()
        timer = nil
        stopVideo()
        if !muted { try? AVAudioSession.sharedInstance().setCategory(.ambient) }
    }

    @objc private func tapped() {
        setPaused(!paused)
    }

    /// 단추·썸네일 줄을 누른 것은 멈춤/재생으로 치지 않음
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view {
            if current is UIControl || current === strip || current === pill { return false }
            view = current.superview
        }
        return true
    }

    // MARK: 멈춘 화면의 단추들

    private func toggleSound() {
        muted.toggle()
        // 소리를 켜면 무음 스위치와 상관없이 들리게 (보기 화면의 영상과 같게)
        if muted {
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
        } else {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        }
        player?.isMuted = muted
        updateSoundIcon()
    }

    private func updateSoundIcon() {
        soundButton.setImage(UIImage(systemName: muted ? "speaker.slash" : "speaker.wave.2"), for: .normal)
    }

    private func makeMoreMenu() -> UIMenu {
        UIMenu(children: [
            UIAction(title: "반복", image: UIImage(systemName: "repeat"), state: repeats ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.repeats.toggle()
                self.moreButton.menu = self.makeMoreMenu()
            },
        ])
    }

    /// 순정의 사용자화(음악·테마)는 공개 API 가 없어서 넘기는 속도만
    private func makeCustomizeMenu() -> UIMenu {
        let speeds: [(String, TimeInterval)] = [("느리게", 5), ("보통", 3), ("빠르게", 1.5)]
        return UIMenu(title: "넘기는 속도", options: .displayInline, children: speeds.map { name, seconds in
            UIAction(title: name, state: interval == seconds ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.interval = seconds
                self.customizeButton.menu = self.makeCustomizeMenu()
            }
        })
    }

    /// 지금 사진 앞뒤 썸네일 (지금 것만 넓게). 누르면 그 사진으로
    private func rebuildStrip() {
        strip.subviews.forEach { $0.removeFromSuperview() }
        let height: CGFloat = 32, narrow: CGFloat = 32 * 0.666, wide: CGFloat = 64, gap: CGFloat = 3   // 순정 값
        let range = max(0, index - 12)...min(count - 1, index + 12)
        var x: CGFloat = 0
        var currentMid: CGFloat = 0
        for i in range {
            guard let asset = assetAt(i) else { continue }
            let current = i == index
            if current { x += 6 }
            let width = current ? wide : narrow
            let button = UIButton(type: .custom)
            button.frame = CGRect(x: x, y: 0, width: width, height: height)
            button.layer.cornerRadius = 5
            button.layer.cornerCurve = .continuous
            button.clipsToBounds = true
            button.imageView?.contentMode = .scaleAspectFill
            button.contentHorizontalAlignment = .fill
            button.contentVerticalAlignment = .fill
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: wide * 3, height: height * 3),
                                                  contentMode: .aspectFill, options: nil) { [weak button] image, _ in
                button?.setImage(image, for: .normal)
            }
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.index = i
                self.show(i, animated: true)
            }, for: .primaryActionTriggered)
            strip.addSubview(button)
            if current { currentMid = x + width / 2; x += 6 }
            x += width + gap
        }
        strip.contentSize = CGSize(width: x, height: height)
        // 지금 사진이 가운데에 오게
        let inset = max(0, view.bounds.width / 2)
        strip.contentInset = UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        strip.contentOffset = CGPoint(x: currentMid - inset, y: 0)
    }

    private func setPaused(_ on: Bool) {
        paused = on
        UIView.animate(withDuration: 0.25) {
            self.chrome.alpha = on ? 1 : 0
            self.setNeedsStatusBarAppearanceUpdate()
        }
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        if on {
            rebuildStrip()
            timer?.invalidate()
            timer = nil
            player?.pause()
        } else if let player {
            player.play()
        } else if !repeats, index == count - 1 {
            // 반복을 끄고 끝까지 본 뒤 다시 재생: 처음부터
            index = 0
            show(0, animated: true)
        } else {
            advance()
        }
    }

    /// 사진은 3초 뒤 다음으로. 비디오는 끝까지 재생한 뒤 다음으로
    private func scheduleNext() {
        timer?.invalidate()
        timer = nil
        guard !paused, player == nil, view.window != nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in self?.advance() }
    }

    /// 연달아 못 보여 준 횟수 (지워졌거나 받지 못한 항목)
    private var failures = 0

    /// 이 항목은 보여 줄 수 없음: 다음으로. 전부 실패하면 멈춤
    private func skipFailed() {
        failures += 1
        guard failures < count else {
            setPaused(true)
            toast("보여 줄 수 있는 항목이 없어요")
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.paused else { return }
            self.advance()
        }
    }

    private func advance() {
        guard count > 1 else {
            // 비디오 하나뿐이면 반복
            if repeats, assetAt(0)?.mediaType == .video { show(0, animated: false) }
            return
        }
        // 반복을 끄면 마지막 사진에서 멈춤
        if !repeats && index == count - 1 {
            setPaused(true)
            return
        }
        index = (index + 1) % count
        show(index, animated: true)
    }

    private func stopVideo() {
        PHImageManager.default().cancelImageRequest(videoRequestID)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        statusObserver = nil
        player?.pause()
        player = nil
        videoView.playerLayer.player = nil
        videoView.isHidden = true
    }

    private func show(_ index: Int, animated: Bool) {
        stopVideo()
        guard let asset = assetAt(index) else { skipFailed(); return }
        titleLabel.text = asset.creationDate.map { Self.dateText.string(from: $0) }
        if paused { rebuildStrip() }
        PHImageManager.default().cancelImageRequest(requestID)
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        let scale = view.window?.screen.scale ?? 3
        let size = CGSize(width: view.bounds.width * scale, height: view.bounds.height * scale)
        requestID = PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFit,
                                                          options: options) { [weak self] image, info in
            guard let self, self.index == index, (info?[PHImageCancelledKey] as? Bool) != true else { return }
            guard let image else {
                if asset.mediaType != .video { self.skipFailed() }
                return
            }
            if asset.mediaType != .video { self.failures = 0 }
            // 아주 작게 줄였다가 크게 늘리면 사진 색이 번진 바탕이 됨
            let tint = image.preparingThumbnail(of: CGSize(width: 3, height: 4))
            let apply = {
                self.imageView.image = image
                self.backdrop.image = tint
            }
            if animated {
                UIView.transition(with: self.view, duration: 0.8, options: [.transitionCrossDissolve, .allowUserInteraction],
                                  animations: apply)
            } else {
                apply()
            }
            if asset.mediaType != .video { self.scheduleNext() }
        }
        if asset.mediaType == .video {
            let videoOptions = PHVideoRequestOptions()
            videoOptions.isNetworkAccessAllowed = true
            videoRequestID = PHImageManager.default().requestPlayerItem(forVideo: asset, options: videoOptions) { [weak self] item, info in
                DispatchQueue.main.async {
                    guard let self, self.index == index, (info?[PHImageCancelledKey] as? Bool) != true else { return }
                    guard let item else { self.skipFailed(); return }
                    // 파일이 깨져 재생할 수 없으면 여기서 멈추지 않고 다음으로
                    self.statusObserver = item.observe(\.status) { [weak self] item, _ in
                        let status = item.status
                        guard status != .unknown else { return }
                        DispatchQueue.main.async {
                            guard let self, self.player?.currentItem === item else { return }
                            if status == .readyToPlay { self.failures = 0; return }
                            self.stopVideo()
                            self.skipFailed()
                        }
                    }
                    let player = AVPlayer(playerItem: item)
                    player.isMuted = self.muted
                    self.player = player
                    self.videoView.playerLayer.player = player
                    self.videoView.isHidden = false
                    self.endObserver = NotificationCenter.default.addObserver(
                        forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                        self?.stopVideo()
                        self?.advance()
                    }
                    if !self.paused { player.play() }
                }
            }
        }
    }

    private func close() {
        let presenter = presentingViewController
        dismiss(animated: true) {
            // 검은 화면의 흰 상태 막대가 남지 않게 뒤 화면 기준으로 다시 맞춤
            var screen = presenter
            while let current = screen {
                current.setNeedsStatusBarAppearanceUpdate()
                screen = (current as? UITabBarController)?.selectedViewController
                    ?? (current as? UINavigationController)?.topViewController
                if screen === current { break }
            }
        }
    }
}

/// 가운데 받는 중 표시: 어두운 둥근 판 위에 흰 동글이, 아래에 퍼센트.
/// 글자가 바뀌어도 페이지 전체가 다시 배치되지 않게 자동 배치를 안 씀
final class LoadingBadge: UIView {
    static let side: CGFloat = 96
    private let spinner = UIActivityIndicatorView(style: .large)
    private let label = UILabel()
    private var showToken = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = UIColor.black.withAlphaComponent(0.55)
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        alpha = 0
        isHidden = true
        spinner.color = .white
        spinner.hidesWhenStopped = false
        addSubview(spinner)
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        label.textAlignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let hasText = !(label.text ?? "").isEmpty
        spinner.center = CGPoint(x: bounds.midX, y: hasText ? bounds.midY - 10 : bounds.midY)
        label.frame = CGRect(x: 4, y: bounds.midY + 18, width: bounds.width - 8, height: 18)
    }

    /// percent 가 nil 이면 동글이만. after 초 뒤에도 아직 받는 중일 때만 보임 (바로 끝나는 건 안 깜빡이게)
    func show(percent: Int?, after delay: TimeInterval = 0) {
        let text = percent.map { "\($0)%" } ?? ""
        if label.text != text {
            label.text = text
            setNeedsLayout()
        }
        showToken += 1
        let token = showToken
        let appear = { [weak self] in
            guard let self, self.showToken == token, self.isHidden || self.alpha < 1 else { return }
            self.isHidden = false
            self.spinner.startAnimating()
            UIView.animate(withDuration: 0.2) { self.alpha = 1 }
        }
        if delay > 0, isHidden { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: appear) } else { appear() }
    }

    func hide() {
        showToken += 1
        guard !isHidden else { return }
        let token = showToken
        UIView.animate(withDuration: 0.2, animations: { self.alpha = 0 }) { _ in
            guard self.showToken == token else { return }
            self.isHidden = true
            self.spinner.stopAnimating()
        }
    }
}
