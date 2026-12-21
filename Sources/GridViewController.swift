import MapKit
import Photos
import PhotosUI
import UIKit

final class AssetCell: UICollectionViewCell {
    static let reuse = "AssetCell"

    let imageView = UIImageView()
    /// 확대 전환이 쓰는 그림 판 (사진 + 길이 글자). 셀 자체는 격자가 자리·변형을 다시 덮어쓰므로 셀 대신 이걸 넘김
    private let thumbView = UIView()
    // 아래 넷은 처음 쓸 때 만듦. 끝까지 오므린 칸(31칸)은 화면에 셀이 2천 개쯤이라
    // 셀마다 레이어가 적을수록 스크롤이 부드러움 (거기선 하트·길이·체크를 안 그려서 아예 안 생김)
    private var dimView: UIView?
    /// 손쉬운 사용(VoiceOver)이 읽을 사진. 이름은 물을 때만 만듦 (스크롤에 부담 없게)
    var spokenAsset: PHAsset?

    override var accessibilityLabel: String? {
        get { spokenAsset.map(AssetCell.spoken) }
        set {}
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get { selecting && isSelected ? [.button, .image, .selected] : [.button, .image] }
        set {}
    }

    private static let spokenDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        return formatter
    }()

    /// 사진 한 장을 말로: 종류 · 날짜 · 즐겨찾기
    static func spoken(_ asset: PHAsset) -> String {
        var parts: [String] = []
        if asset.mediaType == .video { parts.append("비디오 \(Int(asset.duration.rounded()))초") }
        else if asset.mediaSubtypes.contains(.photoScreenshot) { parts.append("스크린샷") }
        else if asset.mediaSubtypes.contains(.photoLive) { parts.append("Live Photo") }
        else { parts.append("사진") }
        if let date = asset.creationDate { parts.append(spokenDate.string(from: date)) }
        if asset.isFavorite { parts.append("즐겨찾기") }
        return parts.joined(separator: ", ")
    }
    private var badgeView: UIImageView?
    private var durationView: UILabel?
    /// 즐겨찾기 표시 (순정처럼 왼쪽 아래 작은 흰 하트)
    private var heartView: UIImageView?

    private var dim: UIView {
        if let dimView { return dimView }
        let v = UIView()
        // 순정 iOS 27: 고른 칸은 살짝 밝아짐 (어두워지지 않음)
        v.backgroundColor = UIColor.white.withAlphaComponent(UIDevice.current.userInterfaceIdiom == .pad ? 0.25 : 0.3)
        v.frame = contentView.bounds
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.isHidden = true
        contentView.insertSubview(v, aboveSubview: thumbView)
        dimView = v
        return v
    }

    private var badge: UIImageView {
        if let badgeView { return badgeView }
        let v = UIImageView()
        v.isHidden = true
        contentView.addSubview(v)
        badgeView = v
        return v
    }

    private var durationShade: CAGradientLayer?

    static func makeDurationShade() -> CAGradientLayer {
        let shade = CAGradientLayer()
        shade.type = .radial
        shade.startPoint = CGPoint(x: 1, y: 1)
        shade.endPoint = .zero
        shade.colors = [0.373, 0.369, 0.349, 0.314, 0.25, 0.161, 0.075, 0.024, 0].map { UIColor(white: 0, alpha: $0).cgColor }
        shade.locations = [0, 0.13, 0.27, 0.4, 0.53, 0.67, 0.8, 0.93, 1]
        shade.actions = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        return shade
    }

    private var durationLabel: UILabel {
        if let durationView { return durationView }
        let v = UILabel()
        v.font = .systemFont(ofSize: 12, weight: .semibold)
        v.textColor = .white
        // 순정: 글자 그림자 대신 오른쪽 아래 구석만 둥글게 어두움 (캡처를 재서 맞춤)
        let shade = AssetCell.makeDurationShade()
        imageView.layer.addSublayer(shade)
        durationShade = shade
        thumbView.addSubview(v)
        durationView = v
        return v
    }

    private var heart: UIImageView {
        if let heartView { return heartView }
        let v = UIImageView(image: UIImage(systemName: "heart.fill",
                                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
        v.tintColor = .white
        v.layer.shadowColor = UIColor.black.cgColor
        v.layer.shadowOpacity = 0.6
        v.layer.shadowRadius = 2
        v.layer.shadowOffset = .zero
        v.isHidden = true
        v.sizeToFit()
        thumbView.addSubview(v)
        heartView = v
        return v
    }

    var assetID: String?
    /// 디스크 썸네일을 기다리는 중인 사진 (촘촘한 칸)
    var diskAsset: PHAsset?
    var requestID: PHImageRequestID = PHInvalidImageRequestID

    /// 확대 전환이 시작하고 돌아올 view
    var zoomSourceView: UIView { thumbView }

    /// 선택 모드인지 (빈 동그라미를 보여 줄지)
    var selecting = false {
        didSet { updateBadge() }
    }

    override var isSelected: Bool {
        didSet { updateBadge() }
    }

    /// 크기는 배치(PhotoGridLayout)가 정함. 셀마다 오토레이아웃으로 크기를 재지 않게 (칸이 1000개 넘으면 이게 제일 느렸음)
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        layoutAttributes
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        thumbView.clipsToBounds = true
        thumbView.frame = contentView.bounds   // 처음 한 번만 (아직 변형이 없을 때)
        contentView.addSubview(thumbView)

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .secondarySystemBackground
        imageView.frame = thumbView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        thumbView.addSubview(imageView)

        // 오토레이아웃 없이 layoutSubviews 에서 직접 놓음 (칸이 수천 개라 제약 계산이 스크롤을 느리게 했음)
        insetsLayoutMarginsFromSafeArea = false
        contentView.insetsLayoutMarginsFromSafeArea = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 확대 전환 중에는 시스템이 thumbView 에 변형을 걸 수 있어서 frame 대신 크기와 중심만 (같으면 건드리지 않음)
        let bounds = photoRect
        let size = CGRect(origin: .zero, size: bounds.size)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        if thumbView.bounds != size { thumbView.bounds = size }
        if thumbView.center != center { thumbView.center = center }
        // 순정 아이패드: 화면 왼쪽·오른쪽 끝에 닿는 모서리는 둥글지 않음
        if imageView.layer.cornerRadius > 0, photoRatio == nil, traitCollection.userInterfaceIdiom == .pad, let width = superview?.bounds.width {
            var corners: CACornerMask = []
            if frame.minX > 0.5 { corners.formUnion([.layerMinXMinYCorner, .layerMinXMaxYCorner]) }
            if frame.maxX < width - 0.5 { corners.formUnion([.layerMaxXMinYCorner, .layerMaxXMaxYCorner]) }
            if imageView.layer.maskedCorners != corners { imageView.layer.maskedCorners = corners }
            dimView?.layer.maskedCorners = corners
        }
        if let dimView {
            if dimView.frame != bounds { dimView.frame = bounds }
            dimView.layer.cornerRadius = imageView.layer.cornerRadius
        }
        // 길이(오른쪽 아래)·하트(왼쪽 아래)·체크(오른쪽 아래, 순정)
        if let durationLabel = durationView, durationLabel.text != nil {
            let fit = durationLabel.sizeThatFits(CGSize(width: 200, height: 40))
            durationLabel.frame = CGRect(x: size.width - 6 - fit.width, y: size.height - 4 - fit.height, width: fit.width, height: fit.height)
            let shadeSize = CGSize(width: fit.width + 34, height: 37)
            durationShade?.frame = CGRect(x: size.width - shadeSize.width, y: size.height - shadeSize.height,
                                          width: shadeSize.width, height: shadeSize.height)
        }
        if let heart = heartView, !heart.isHidden {
            heart.frame.origin = CGPoint(x: 5, y: size.height - 5 - heart.bounds.height)
        }
        if let badge = badgeView, !badge.isHidden {
            // 칸이 작으면 체크도 작게 (순정: 15·31칸에서는 칸 크기에 맞춰 줄어듦)
            let side = min(21.67, max(10, (bounds.width * 0.55).rounded()))
            let margin: CGFloat = side < 21.67 ? 2 : (photoRatio == nil ? (traitCollection.userInterfaceIdiom == .pad ? 6 : 4) : 7)
            badge.frame = CGRect(x: bounds.maxX - margin - side, y: bounds.maxY - margin - side, width: side, height: side)
            badge.layer.cornerRadius = side / 2
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        if requestID != PHInvalidImageRequestID {
            Thumbs.manager.cancelImageRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
    }

    /// 종횡비 격자: 사진 전체가 칸 안에 (잘리지 않게)
    var aspectFit = false {
        didSet {
            guard aspectFit != oldValue else { return }
            imageView.contentMode = photoRatio == nil && aspectFit ? .scaleAspectFit : .scaleAspectFill
            imageView.backgroundColor = aspectFit ? .clear : .secondarySystemBackground
        }
    }

    /// 순정 아이패드 앨범: 칸 대신 사진 모양(너비 ÷ 높이) 그대로 둥근 판. 하트·길이·체크도 사진에 붙음
    var photoRatio: CGFloat? {
        didSet {
            guard photoRatio != oldValue else { return }
            imageView.contentMode = photoRatio == nil && aspectFit ? .scaleAspectFit : .scaleAspectFill
            setNeedsLayout()
        }
    }

    /// 칸 안에서 사진이 놓이는 자리
    private var photoRect: CGRect {
        let bounds = contentView.bounds
        guard let photoRatio, photoRatio > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        var size = bounds.size
        if photoRatio > size.width / size.height { size.height = size.width / photoRatio } else { size.width = size.height * photoRatio }
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }

    func setFavorite(_ on: Bool) {
        if !on && heartView == nil { return }
        if heart.isHidden == on { setNeedsLayout() }
        heart.isHidden = !on
    }

    func setDuration(_ seconds: TimeInterval?) {
        guard let seconds else {
            durationView?.text = nil
            durationShade?.isHidden = true
            return
        }
        setNeedsLayout()
        durationShade?.isHidden = false
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        durationLabel.text = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// 순정 iOS 27: 고르지 않은 칸에는 아무 표시 없음. 고른 칸만 밝게 + 흰 테두리 파란 체크
    /// 순정 PXSelectionBadgeUIViewTile (badge_sel.png 측정): 지름 21.67 원, 흰 테두리 1.33, 안은 systemBlue(0,136,255), 흰 체크
    static let selectedBadge: UIImage = {
        let side: CGFloat = 21.67, ring: CGFloat = 1.33
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: side, height: side)).fill()
            UIColor.systemBlue.setFill()
            UIBezierPath(ovalIn: CGRect(x: ring, y: ring, width: side - ring * 2, height: side - ring * 2)).fill()
            let config = UIImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
            if let check = UIImage(systemName: "checkmark", withConfiguration: config)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                let s = check.size
                check.draw(in: CGRect(x: (side - s.width) / 2, y: (side - s.height) / 2, width: s.width, height: s.height))
            }
        }
    }()

    private func updateBadge() {
        let on = selecting && isSelected
        // 안 고른 칸은 표시가 처음부터 없으면 만들지 않음
        guard on || dimView != nil else { return }
        dim.isHidden = !on
        badge.isHidden = !on
        if on { setNeedsLayout() }
        // 순정: 고른 비디오는 길이 대신 체크만
        durationView?.alpha = on ? 0 : 1
        durationShade?.opacity = on ? 0 : 1
        guard on else { return }
        badge.image = AssetCell.selectedBadge
        badge.backgroundColor = .clear
        // 칸 크기에 맞춰 줄어들게 (크기는 layoutSubviews 에서)
        badge.contentMode = .scaleAspectFit
    }
}

final class DayHeaderView: UICollectionReusableView {
    static let reuse = "DayHeaderView"

    let label = UILabel()
    let button = UIButton(type: .system)
    var onToggle: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.systemBackground.withAlphaComponent(0.92)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        button.titleLabel?.font = .systemFont(ofSize: 15)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        addSubview(label)
        addSubview(button)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func tapped() {
        onToggle?()
    }
}

/// 앨범에 들어가면 맨 위에 나오는 정사각형 대표 사진 + 이름 + 장수 (순정 사진 앱 모양)
final class HeroHeaderView: UICollectionReusableView {
    static let reuse = "HeroHeaderView"

    let imageView = UIImageView()
    let titleLabel = UILabel()
    let countLabel = UILabel()
    private let glyph = UIImageView(image: UIImage(systemName: "rectangle.stack"))
    /// 오른쪽 아래 재생(슬라이드쇼) 버튼 — 순정처럼 반투명 원
    let playButton = UIButton(type: .system)
    var onPlay: (() -> Void)?
    private let shade = CAGradientLayer()
    var assetID: String?
    var requestID: PHImageRequestID = PHInvalidImageRequestID

    /// 칸 크기를 바꾸는 동안 숨김 (순정: 벌리거나 오므리기 시작하면 표지가 바로 사라지고 바탕만 남음).
    /// alpha 는 격자 배치가 다시 덮어쓰므로 레이어 투명도를 씀
    var pinchHidden = false {
        didSet {
            guard pinchHidden != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = pinchHidden ? 0 : 1
            CATransaction.commit()
        }
    }

    /// 순정 iOS 27.3: 위 막대에 작은 제목이 나오면 표지의 제목·개수·재생 단추는 같이 사라짐
    var textHidden = false {
        didSet {
            let alpha: CGFloat = textHidden ? 0 : 1
            for part in [titleLabel, countLabel, glyph, playButton] as [UIView] { part.alpha = alpha }
        }
    }

    override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        layer.opacity = pinchHidden ? 0 : 1
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        // 확대 전환 동안만 둥글게 함 (평소에는 0). 앨범 카드와 같은 매끄러운 모서리
        layer.cornerCurve = .continuous
        backgroundColor = .clear
        imageView.backgroundColor = .systemGray5
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addSubview(imageView)
        // 순정: 아래 130pt 에만 아주 옅게
        shade.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.165).cgColor]
        layer.addSublayer(shade)
        titleLabel.font = .systemFont(ofSize: 34, weight: .bold)
        titleLabel.textColor = .white
        addSubview(titleLabel)
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.6
        countLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        countLabel.textColor = .white
        addSubview(countLabel)
        glyph.tintColor = .white
        glyph.contentMode = .scaleAspectFit
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        addSubview(glyph)
        var config = UIButton.Configuration.filled()
        config.image = UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold))
        config.baseForegroundColor = .white
        // 순정: 밝은 화면은 흰 동그라미, 어두운 화면은 검은 동그라미
        config.baseBackgroundColor = UIColor {
            $0.userInterfaceStyle == .dark ? UIColor(white: 0.1, alpha: 0.46) : UIColor(white: 1, alpha: 0.6)
        }
        config.cornerStyle = .capsule
        playButton.configuration = config
        playButton.addAction(UIAction { [weak self] _ in self?.onPlay?() }, for: .primaryActionTriggered)
        addSubview(playButton)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let height = bounds.height - PhotoGridLayout.coverGap
        imageView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
        shade.frame = CGRect(x: 0, y: height - 130, width: bounds.width, height: 130)
        CATransaction.commit()
        // 순정 iOS 27 화면에서 잰 값: 왼쪽 16, 이름 34pt 굵게, 그 아래 앨범 모양 + 장수 15pt, 오른쪽 아래 지름 41 재생 버튼.
        // 가로 화면에서는 카메라 구멍을 피해 안전 영역만큼 들어옴
        // 순정 아이패드: 왼쪽 20, 글자는 5.5 위로, 재생 버튼은 지름 40 에 오른쪽·아래 25
        let pad = traitCollection.userInterfaceIdiom == .pad
        let left = safeAreaInsets.left + (pad && traitCollection.isWide ? 20 : 16), right = safeAreaInsets.right + 16
        defer {
            if pad {
                for label in [glyph, countLabel, titleLabel] { label.frame.origin.y -= 5.5 }
                playButton.frame = CGRect(x: bounds.width - safeAreaInsets.right - 65.5, y: height - 64.5, width: 40, height: 40)
            }
        }
        glyph.frame = CGRect(x: left, y: height - 35.5, width: 16, height: 16)
        countLabel.frame = CGRect(x: left + 20.5, y: height - 37.5, width: bounds.width - left - right - 80, height: 20)
        titleLabel.frame = CGRect(x: left, y: height - 78, width: bounds.width - left - right - 60, height: 42)
        playButton.frame = CGRect(x: bounds.width - right - 41, y: height - 15.5 - 41, width: 41, height: 41)
    }
}

/// 격자. 앨범을 끌어 닫을 상황에서는 스크롤이 시작하지 않게 양보함
final class GridCollectionView: UICollectionView {
    var yieldsPan: ((UIPanGestureRecognizer) -> Bool)?

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer, yieldsPan?(panGestureRecognizer) == true { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

/// 앨범에서 표지가 위로 지나간 뒤 위쪽 막대 자리에 뜨는 작은 제목 (순정: 뒤로 버튼 옆에 이름과 장수, 고르는 중에는 가운데).
/// 사진 위에서도 읽히게 위쪽을 어둡게 함
final class CompactAlbumTitle: UIView {
    let titleLabel = UILabel()
    let countLabel = UILabel()
    private let shade = CAGradientLayer()
    private let shadeView = UIView()
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let fading: FadingBlurView? = UIDevice.current.userInterfaceIdiom == .pad ? FadingBlurView() : nil
    private let blurMask = CAGradientLayer()
    private let blurMaskView = UIView()
    /// 글자와 어두운 띠는 따로 나타남 (핀치를 시작하면 띠가 먼저, 사진이 막대 밑으로 들어오면 글자)
    func show(shade: Bool, text: Bool) {
        shadeView.alpha = shade ? 1 : 0
        titleLabel.alpha = text ? 1 : 0
        countLabel.alpha = text ? 1 : 0
    }
    var centered = false { didSet { if centered != oldValue { setNeedsLayout() } } }
    /// 위쪽 막대 단추들의 세로 가운데, 글자가 쓸 수 있는 가로 범위 (이 뷰 좌표)
    var barCenterY: CGFloat = 0 { didSet { if barCenterY != oldValue { setNeedsLayout() } } }
    /// 순정 아이패드는 글자가 조금 더 위
    var raised = false { didSet { if raised != oldValue { setNeedsLayout() } } }
    var textRange: ClosedRange<CGFloat> = 0...0 { didSet { if textRange != oldValue { setNeedsLayout() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        shade.colors = [UIColor.black.withAlphaComponent(0.4).cgColor, UIColor.black.withAlphaComponent(0.25).cgColor, UIColor.clear.cgColor]
        // 아래로 갈수록 옅어지는 흐림 (순정 막대 밑)
        blurMask.colors = [UIColor.black.cgColor, UIColor.black.withAlphaComponent(0.8).cgColor, UIColor.clear.cgColor]
        blurMask.locations = [0, 0.6, 1]
        blurMaskView.layer.addSublayer(blurMask)
        blur.mask = blurMaskView
        // 아이패드는 보관함과 같은, 위로 갈수록 흐려지는 판 (순정 캡처와 비교)
        if let fading {
            shadeView.addSubview(fading)
            shade.colors = [0.6, 0.42, 0].map { UIColor.black.withAlphaComponent($0).cgColor }
        } else { shadeView.addSubview(blur) }
        shade.locations = [0, 0.6, 1]
        shadeView.layer.addSublayer(shade)
        addSubview(shadeView)
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        countLabel.font = .systemFont(ofSize: 12)
        for label in [titleLabel, countLabel] {
            label.textColor = .white
            addSubview(label)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadeView.frame = bounds
        shade.frame = shadeView.bounds
        blur.frame = shadeView.bounds
        fading?.frame = shadeView.bounds
        blurMaskView.frame = shadeView.bounds
        blurMask.frame = shadeView.bounds
        CATransaction.commit()
        let width = max(0, textRange.upperBound - textRange.lowerBound)
        for label in [titleLabel, countLabel] { label.textAlignment = centered ? .center : .natural }
        // 순정 iOS 27.3 캡처(아이폰 14 프로): 이름 가운데가 화면 위에서 73.4pt, 장수 가운데가 90.2pt
        let phone = traitCollection.userInterfaceIdiom == .phone
        titleLabel.frame = CGRect(x: textRange.lowerBound, y: barCenterY - (raised ? 21.5 : phone ? 23 : 18), width: width, height: 20)
        countLabel.frame = CGRect(x: textRange.lowerBound, y: barCenterY + (raised ? -3 : phone ? -4.2 : 2), width: width, height: 16)
    }
}

/// 줄 모드의 한 줄: 그 줄의 작은 썸네일들을 한 장으로 그려 레이어 하나에 둠
final class StripView: UICollectionReusableView {
    static let reuse = "StripView"

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = true
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// tiles: 줄 안 좌표의 칸 자리와 그림 (없으면 빈 칸 색)
    func draw(tiles: [(frame: CGRect, image: CGImage?)], size: CGSize, scale: CGFloat, empty: CGColor) {
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: StripView.space, bitmapInfo: StripView.bitmap) else {
            layer.contents = nil
            return
        }
        context.interpolationQuality = .low
        context.setFillColor(empty)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // 화소 좌표, 위아래 뒤집힘 (CGContext 는 아래가 0)
        for tile in tiles {
            guard let image = tile.image else { continue }
            let rect = CGRect(x: tile.frame.minX * scale, y: CGFloat(height) - tile.frame.maxY * scale,
                              width: tile.frame.width * scale, height: tile.frame.height * scale)
            context.draw(image, in: rect)
        }
        layer.contents = context.makeImage()
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let bitmap = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
}

/// 사진 격자 배치. 칸 수(1·3·5·7)마다 자리를 한 번 계산해 두고 (묶음마다 맨 위 높이만 — 사진 수와 상관없이 빠름),
/// 두 손가락으로 벌리고 오므리는 동안은 한 배치(칸 수)를 그대로 두고 사진 줄만 크게·작게 그림 (zoom).
/// 사진은 제자리에서 커지고 작아질 뿐 다른 자리로 옮겨 가지 않음 — 배치가 바뀌는 순간은 격자 화면이 짧게 겹쳐 바꿈.
/// 1칸은 사진마다 원래 비율로 화면 너비를 꽉 채움. 묶음마다 맨 위에 머리글(날짜) 또는 정사각형 앨범 표지
final class PhotoGridLayout: UICollectionViewLayout {
    /// 보관함을 끝까지 오므린 칸 수
    /// 끝까지 오므린 칸 수 (순정 iOS 27 아이폰: 3 · 5 · 15 · 31칸)
    static let denseColumns = 31
    /// 이 칸 수부터는 촘촘한 칸: 사진 사이 틈 없음, 하트·길이 없음, 작은 썸네일 (순정 15·31칸)
    static let compactColumns = 15

    static func isCompact(_ columns: Int) -> Bool { columns >= compactColumns }
    /// 앨범 표지 높이 ÷ 화면 너비 (순정 iOS 27 앨범 화면: iPhone 14 Pro 393pt 너비에 약 480pt)
    /// 사진 480pt + 첫 줄과의 틈 2pt
    static let phoneCoverRatio: CGFloat = 1.2265
    static let coverGap: CGFloat = 2
    /// 표지 높이 ÷ 너비. 아이패드처럼 넓으면 화면을 다 덮지 않게 낮게
    static func coverRatio(_ size: CGSize) -> CGFloat {
        guard size.width > 600 else {
            // 아이패드의 좁은 창: 순정은 창 높이를 따름 (375×804pt 창에 452pt) + 틈 2pt
            if UIDevice.current.userInterfaceIdiom == .pad, size.width > 0, size.height > 0 {
                return min(1.6, (size.height * 0.5625 + coverGap) / size.width)
            }
            return phoneCoverRatio
        }
        // 아이폰 가로: 순정은 852pt 너비에 273pt + 틈 2pt
        if UIDevice.current.userInterfaceIdiom == .phone { return 0.3228 }
        // 아이패드: 순정은 화면 높이를 따름 (11인치 세로 1194pt 에 715pt, 가로 834pt 에 457pt) + 틈 2pt
        let share: CGFloat = size.height >= size.width ? 0.5988 : 0.5484
        return (size.height * share + coverGap) / size.width
    }
    /// 칸 크기를 바꾸는 중인 상태: columns 배치의 사진 줄(높이·사이)을 scale 배로. 머리글 높이는 그대로
    struct Zoom {
        /// 그리는 배치의 칸 수
        var columns: Int
        /// 지금 칸 한 변 ÷ 그 칸 수의 원래 한 변
        var scale: CGFloat
        /// 가로로 키우고 줄이는 중심 (격자 좌표의 x). 넘치는 칸은 화면 밖으로 잘림 (옆으로 스크롤하지 않음)
        var anchorX: CGFloat
        /// 칸 사이를 이만큼 띄움 (틈 없는 촘촘한 배치를 키울 때 틈이 생기게)
        var gap: CGFloat = 0
        /// 키우고 줄인 뒤 옆으로 더 옮김 (손가락 밑 사진을 손가락 밑에 두고, 화면 가장자리가 비지 않게)
        var shiftX: CGFloat = 0
        /// 줄여서 화면보다 좁아지면 왼쪽 빈 곳을 앞 차례 사진으로 이어 채움 (순정)
        var ribbon = false
    }

    private struct Geometry {
        let columns: Int
        /// 왼쪽 시작
        let x: CGFloat
        let width: CGFloat
        let side: CGFloat
        let header: CGFloat
        /// 사진 사이 간격 (촘촘한 칸은 0)
        let spacing: CGFloat
        /// 왼쪽·오른쪽·맨 위 여백 (넓게 띄운 배치만)
        let margin: CGFloat
        /// 묶음마다 맨 위(머리글 위). 마지막에 전체 높이가 하나 더 있음
        var tops: [CGFloat] = []
        /// 1칸일 때만: 사진(평평한 차례)마다 위·높이
        var itemTops: [CGFloat] = []
        var itemHeights: [CGFloat] = []

        var height: CGFloat { tops.last ?? 0 }
    }

    /// 사진 사이 간격. 순정 _interItemSpacingForLayout: 1.5pt 를 화소에 맞춰 반올림 (3배 화면 1.667pt, 2배 1.5pt)
    static let spacing: CGFloat = {
        let scale = UIScreen.main.scale
        return (1.5 * scale).rounded() / scale
    }()
    /// 사진 칸 모서리. 순정 settings.cornerRadius 1.5pt 를 화소에 맞춰 내림 (사진 한 장씩 보이는 1·3·5칸만, 15·31칸은 0).
    /// 순정 아이패드 캡처는 3pt
    static let cornerRadius: CGFloat = {
        if UIDevice.current.userInterfaceIdiom == .pad { return 3 }
        let scale = UIScreen.main.scale
        return (1.5 * scale).rounded(.down) / scale
    }()

    /// 순정 아이패드 앨범의 종횡비 격자: 사진 사이와 가장자리를 넓게 띄움
    var airy = false {
        didSet { if airy != oldValue { cache.removeAll(); invalidateLayout() } }
    }
    /// 그때의 사진 모서리
    static let airyCornerRadius: CGFloat = 6

    /// 넓게 띄운 배치의 틈 (순정 11인치: 세로 10pt, 가로 17pt. 칸 수와 상관없음). 아니면 nil
    private func airyGap(_ columns: Int) -> CGFloat? {
        guard airy, columns > 1, !PhotoGridLayout.isCompact(columns) else { return nil }
        return coverSize.height >= width ? 10 : 17
    }

    /// 그 칸 수에서 사진 사이 간격
    func spacing(columns: Int) -> CGFloat {
        PhotoGridLayout.isCompact(columns) ? 0 : (airyGap(columns) ?? PhotoGridLayout.spacing)
    }

    /// 지금 칸 수 (칸 크기를 바꾸는 중이 아닐 때)
    var columns = 5 {
        didSet { if columns != oldValue { invalidateLayout() } }
    }
    /// 칸 크기를 바꾸는 중이면 그 상태 (이때는 columns 대신 zoom.columns 배치)
    var zoom: Zoom? {
        didSet { invalidateLayout() }
    }
    /// 줄 모드: 사진 칸 대신 줄 하나를 뷰 하나(stripKind 보조 뷰)로 둠. 31칸을 빠르게 넘길 때만 켬
    /// (칸이 2천 개면 UIKit 이 칸을 넣고 빼는 데만 프레임을 다 씀. 줄이면 65개)
    static let stripKind = "PhotoGridStrip"
    var strips = false {
        didSet { if strips != oldValue { invalidateLayout() } }
    }
    /// 칸 크기를 바꾸는 중에도 줄로 그림 (촘촘한 배치는 칸이 수백~2천 개라 칸 셀을 만드는 데서 끊김)
    var zoomStrips = false {
        didSet { if zoomStrips != oldValue { invalidateLayout() } }
    }
    private var showsStrips: Bool { zoom != nil ? zoomStrips : (strips && columns > 1) }
    /// 줄 모드일 때 줄 뷰를 내지 않음 (Metal 뷰가 직접 그림)
    var stripsDrawnElsewhere = false {
        didSet { if stripsDrawnElsewhere != oldValue { invalidateLayout() } }
    }
    /// 지금 칸 셀 없이 그리는 중인지
    var tilesHidden: Bool { showsStrips }
    /// 배치가 다시 잡힐 때 (Metal 뷰가 따라 그리게)
    var onPrepare: (() -> Void)?

    /// rect(격자 좌표)에 걸치는 사진마다 지금 자리를 알려 줌 (칸 크기를 바꾸는 중이면 그 자리)
    func forEachTile(in rect: CGRect, as other: Zoom? = nil, _ body: (_ section: Int, _ item: Int, _ frame: CGRect) -> Void) {
        guard !counts.isEmpty else { return }
        var items: [IndexPath] = []
        var headers: [Int] = []
        // other: 지금 배치와 상관없이 그 칸 수·배율로 그렸을 때의 자리 (핀치 중 두 배치를 겹쳐 그릴 때)
        if let zoom = other ?? self.zoom {
            let geometry = self.geometry(zoom.columns)
            let top = unzoomedY(rect.minY, geometry, zoom.scale), bottom = unzoomedY(rect.maxY, geometry, zoom.scale)
            elements(in: CGRect(x: geometry.x, y: top, width: max(1, geometry.width), height: max(1, bottom - top)),
                     geometry, items: &items, headers: &headers)
            for path in items {
                var frame = zoomedItemFrame(section: path.section, item: path.item, geometry, zoom)
                guard frame.intersects(rect) else { continue }
                if zoom.gap != 0 { frame = frame.insetBy(dx: zoom.gap / 2, dy: zoom.gap / 2) }
                body(path.section, path.item, frame)
            }
        } else {
            let geometry = self.geometry(columns)
            elements(in: rect, geometry, items: &items, headers: &headers)
            for path in items { body(path.section, path.item, itemFrame(section: path.section, item: path.item, geometry)) }
        }
    }
    /// 지금 그리는 배치의 칸 수
    private var drawnColumns: Int { zoom?.columns ?? columns }

    /// 줄 모드에서 묶음 section 의 row 번째 줄 자리 (그 줄 첫 칸 ~ 마지막 칸. 칸 크기를 바꾸는 중이어도 원래 크기)
    func stripFrame(section: Int, row: Int) -> CGRect? {
        let columns = drawnColumns
        guard section < counts.count, row >= 0, row < rowCount(section, columns) else { return nil }
        let geometry = self.geometry(columns)
        let lead = self.lead(section, columns)
        let first = itemFrame(section: section, item: max(0, row * columns - lead), geometry)
        // 마지막 줄이 덜 찼으면 사진이 있는 데까지만 (빈 데는 바탕 그대로)
        let last = itemFrame(section: section, item: min(counts[section], (row + 1) * columns - lead) - 1, geometry)
        return CGRect(x: geometry.x, y: first.minY, width: last.maxX - geometry.x, height: first.height)
    }

    /// 그 줄에 있는 칸들의 자리 (줄 안 좌표) — 칸 모드와 화소까지 같게 그리려고
    func stripTiles(section: Int, row: Int) -> [(item: Int, frame: CGRect)] {
        guard let strip = stripFrame(section: section, row: row) else { return [] }
        let columns = drawnColumns
        let geometry = self.geometry(columns)
        let lead = self.lead(section, columns)
        let first = max(0, row * columns - lead), end = min(counts[section], (row + 1) * columns - lead)
        return (first..<end).map { item in
            (item, itemFrame(section: section, item: item, geometry).offsetBy(dx: -strip.minX, dy: -strip.minY))
        }
    }

    /// 그 자리의 사진 (셀 없이 계산만. 칸 크기를 바꾸는 중이면 nil)
    /// restingColumns: 칸을 바꾸는 중에, 그 칸 수로 쉬는 배치에서 찾음
    func itemIndexPath(at point: CGPoint, restingColumns: Int? = nil) -> IndexPath? {
        guard zoom == nil || restingColumns != nil, !counts.isEmpty else { return nil }
        let geometry = self.geometry(restingColumns ?? columns)
        var items: [IndexPath] = []
        var headers: [Int] = []
        elements(in: CGRect(x: point.x, y: point.y, width: 0.01, height: 0.01), geometry, items: &items, headers: &headers)
        return items.first { itemFrame(section: $0.section, item: $0.item, geometry).contains(point) }
    }

    /// 머리글 높이. nil 이면 앨범 표지 (화면 너비만 한 정사각형)
    var headerHeight: CGFloat? = 42 {
        didSet { cache.removeAll() }
    }
    /// 1칸에서 쓰는 사진 비율 (너비 ÷ 높이). 평평한 차례로 물음
    var aspect: (Int) -> CGFloat = { _ in 1 }

    /// 줄 시작을 정하지 않았을 때 맨 끝 줄이 꽉 차게 놓음 (첫 줄이 모자람). 순정 보관함: 최신 사진이 늘 오른쪽 아래.
    /// 끄면 첫 사진이 첫 열 (순정 앨범을 열었을 때)
    var alignsToEnd = false {
        didSet { if alignsToEnd != oldValue { cache.removeAll(); invalidateLayout() } }
    }
    /// 그 묶음의 첫 줄 앞에 비워 두는 칸 수
    private func pad(_ section: Int, _ columns: Int) -> Int {
        guard columns > 1, section < counts.count else { return 0 }
        // 한 화면에 다 들어오는 몇 장은 왼쪽부터 (순정: 필터로 몇 장만 남았을 때)
        if let size = collectionView?.bounds.size, size.width > 0 {
            let rows = CGFloat((counts[section] + columns - 1) / columns)
            if rows * size.width / CGFloat(columns) < size.height - 260 { return 0 }
        }
        if let phase = phases[columns] { return ((phase % columns) + columns) % columns }
        return alignsToEnd ? (columns - counts[section] % columns) % columns : 0
    }
    /// 칸 수마다 첫 줄 앞에 비워 두는 칸 수 (정해 두지 않은 칸 수는 보관함이면 맨 끝 줄이 꽉 차게, 앨범이면 첫 사진이 첫 열).
    /// 순정은 칸 수를 바꿀 때 잡은 사진이 손가락 쪽 열에 오도록 이 값을 바꿈
    private var phases: [Int: Int] = [:]

    /// 그 칸 수 배치에서 그 사진이 column 열에 오게 줄 시작을 밀어 둠
    func setPhase(columns: Int, placing path: IndexPath, inColumn column: Int) {
        guard columns > 1 else { return }
        let value = (((column - path.item) % columns) + columns) % columns
        guard phases[columns] != value else { return }
        phases[columns] = value
        cache[columns] = nil
        invalidateLayout()
    }
    /// 그 사진이 놓이는 열
    func column(of path: IndexPath, columns: Int) -> Int {
        (path.item + pad(path.section, columns)) % max(1, columns)
    }

    /// 순정 hideIncompleteRows: 촘촘한 칸(15·31)은 보관함·앨범 모두 덜 찬 첫 줄과 마지막 줄을 숨김 (빈 칸이 안 보이게.
    /// 끝마다 사진이 최대 칸 수 − 1 장 안 보일 수 있음). 1·3·5칸은 빈 칸을 그대로 보임
    private func hidesIncomplete(_ section: Int, _ columns: Int) -> Bool {
        PhotoGridLayout.isCompact(columns) && section < counts.count && counts[section] >= columns * 2
    }

    /// 줄 0 앞 자리. 음수면 그만큼 첫 사진들이 줄 0 위로 밀려 숨음
    private func lead(_ section: Int, _ columns: Int) -> Int {
        let p = pad(section, columns)
        return hidesIncomplete(section, columns) && p > 0 ? p - columns : p
    }

    /// 보이는 줄 수 (숨긴 덜 찬 마지막 줄은 뺌)
    private func rowCount(_ section: Int, _ columns: Int) -> Int {
        guard section < counts.count, columns > 0 else { return 0 }
        let total = counts[section] + lead(section, columns)
        guard total > 0 else { return 0 }
        if hidesIncomplete(section, columns), total % columns != 0, total >= columns { return total / columns }
        return (total + columns - 1) / columns
    }

    private static func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : -((-a + b - 1) / b) }

    /// 지금 칸 수에서 줄 시작이 비었는지 (첫 줄 앞 빈 칸 수, 0 이면 첫 사진이 첫 열)
    func leadingBlanks(columns: Int) -> Int { counts.isEmpty ? 0 : pad(0, columns) }
    /// 맨 마지막 사진이 마지막 열에 있는지 (마지막 줄이 꽉 참)
    func lastRowFull(columns: Int) -> Bool {
        guard let section = counts.lastIndex(where: { $0 > 0 }) else { return true }
        return column(of: IndexPath(item: counts[section] - 1, section: section), columns: columns) == columns - 1
    }
    /// 마지막 줄이 꽉 차게
    func fillLastRow(columns: Int) {
        guard columns > 1 else { return }
        var value: Int?
        if !alignsToEnd, let count = counts.last(where: { $0 > 0 }) { value = (columns - count % columns) % columns }
        guard phases[columns] != value else { return }
        phases[columns] = value
        cache[columns] = nil
        invalidateLayout()
    }
    /// 줄 시작을 0 으로 (첫 사진이 첫 열)
    func startAtFirstColumn(columns: Int) {
        guard columns > 1, phases[columns] != 0, alignsToEnd || phases[columns] != nil else { return }
        phases[columns] = 0
        cache[columns] = nil
        invalidateLayout()
    }

    private var counts: [Int] = []
    private var starts: [Int] = []
    private var cache: [Int: Geometry] = [:]
    private var cachedWidth: CGFloat = -1
    private var cachedHeight: CGFloat = -1
    private var cachedOriginX: CGFloat = 0

    /// 묶음마다 사진 수 (다시 불러올 때마다)
    func setSections(_ counts: [Int]) {
        self.counts = counts
        var starts: [Int] = []
        starts.reserveCapacity(counts.count)
        var total = 0
        for count in counts {
            starts.append(total)
            total += count
        }
        self.starts = starts
        cache.removeAll()
        invalidateLayout()
    }

    /// 사진이 놓이는 너비와 왼쪽 시작. 순정 iOS 27 은 가로 화면에서도 사진이 양끝까지 꽉 참 (노치 쪽도)
    /// 아이패드는 떠 있는 사이드바만큼(안전 영역 왼쪽·오른쪽) 비켜 놓음 (순정: 사진이 사이드바 밑에 깔리지 않음)
    private var sideInsets: (left: CGFloat, right: CGFloat) {
        guard let view = collectionView, view.traitCollection.userInterfaceIdiom == .pad else { return (0, 0) }
        return (view.safeAreaInsets.left, view.safeAreaInsets.right)
    }

    private var width: CGFloat {
        let insets = sideInsets
        return max(1, (collectionView?.bounds.width ?? 0) - insets.left - insets.right)
    }

    private var originX: CGFloat { sideInsets.left }
    /// 표지 높이를 정할 크기 (아이패드는 표지가 화면 높이를 따름)
    private var coverSize: CGSize { CGSize(width: width, height: collectionView?.bounds.height ?? 0) }
    /// 사진이 놓이는 너비
    var contentWidth: CGFloat { width }

    private func geometry(_ columns: Int) -> Geometry {
        let width = self.width
        let originX = self.originX
        if width != cachedWidth || originX != cachedOriginX || coverSize.height != cachedHeight {
            cache.removeAll()
            cachedWidth = width
            cachedHeight = coverSize.height
            cachedOriginX = originX
        }
        if let cached = cache[columns] { return cached }
        let perRow = max(1, columns)
        let spacing = self.spacing(columns: perRow)
        let margin = airyGap(perRow) ?? 0
        // 칸 너비는 나눈 값 그대로 (내림하면 25칸에서 오른쪽에 20pt 가까이 빔). 자리는 itemFrame 에서 화소에 맞춤
        let side = perRow == 1 ? width : max(PhotoGridLayout.isCompact(perRow) ? 8 : 20,
                                             (width - margin * 2 - spacing * CGFloat(perRow - 1)) / CGFloat(perRow))
        let header = headerHeight ?? (width * PhotoGridLayout.coverRatio(coverSize)).rounded()
        var geometry = Geometry(columns: perRow, x: originX, width: width, side: side, header: header, spacing: spacing, margin: margin)
        geometry.tops.reserveCapacity(counts.count + 1)
        var y: CGFloat = 0
        if perRow == 1 {
            // 1칸만 사진마다 높이가 달라서 사진 수만큼 한 번 계산 (그 칸 수를 처음 쓸 때만)
            let total = (starts.last ?? 0) + (counts.last ?? 0)
            geometry.itemTops.reserveCapacity(total)
            geometry.itemHeights.reserveCapacity(total)
        }
        for (section, count) in counts.enumerated() {
            geometry.tops.append(y)
            y += header
            if perRow == 1 {
                let base = starts[section]
                for item in 0..<count {
                    // 아주 길거나 납작한 사진은 적당히 자름 (가로 5:1 ~ 세로 1:2.5)
                    let ratio = min(5, max(0.4, aspect(base + item)))
                    let height = max(20, (width / ratio).rounded())
                    geometry.itemTops.append(y)
                    geometry.itemHeights.append(height)
                    y += height + (item < count - 1 ? spacing : 0)
                }
            } else if count > 0 {
                let rows = rowCount(section, perRow)
                if rows > 0 { y += margin * 2 + CGFloat(rows) * side + CGFloat(rows - 1) * spacing }
            }
        }
        geometry.tops.append(y)
        cache[columns] = geometry
        return geometry
    }

    /// 1칸 배치에서 사진 비율을 정사각형 쪽으로 amount(0 원래 비율 ~ 1 정사각형) 만큼 당긴 자리 (1배 좌표).
    /// 잡은 사진의 위쪽 끝은 원래 자리 그대로 두고 위·아래로 이어 놓음. 같은 묶음 안 사진 사이는 spacing.
    /// range(세로) 안에 드는 사진만 돌려줌
    func morphedOneColumn(anchor: IndexPath, amount: CGFloat, spacing: CGFloat,
                          range: ClosedRange<CGFloat>) -> (anchor: CGRect, items: [(section: Int, item: Int, frame: CGRect)])? {
        guard anchor.section < counts.count, anchor.item >= 0, anchor.item < counts[anchor.section] else { return nil }
        let g = geometry(1)
        let total = (starts.last ?? 0) + (counts.last ?? 0)
        guard g.itemHeights.count == total else { return nil }
        func height(_ flat: Int) -> CGFloat {
            let h = g.itemHeights[flat]
            return h + (g.width - h) * amount
        }
        let first = starts[anchor.section] + anchor.item
        let top = g.itemTops[first]
        let anchorFrame = CGRect(x: g.x, y: top, width: g.width, height: height(first))
        var items: [(section: Int, item: Int, frame: CGRect)] = []
        // 아래로
        var section = anchor.section, item = anchor.item, flat = first, y = top
        while flat < total, y <= range.upperBound {
            let h = height(flat)
            if y + h >= range.lowerBound { items.append((section, item, CGRect(x: g.x, y: y, width: g.width, height: h))) }
            y += h
            flat += 1
            item += 1
            if item < counts[section] {
                y += spacing
            } else {
                while section < counts.count, item >= counts[section] { section += 1; item = 0 }
            }
        }
        // 위로
        section = anchor.section; item = anchor.item; flat = first; y = top
        while flat > 0, y >= range.lowerBound {
            flat -= 1
            item -= 1
            var same = true
            while item < 0, section > 0 { section -= 1; item = counts[section] - 1; same = false }
            guard item >= 0 else { break }
            let h = height(flat)
            y -= h + (same ? spacing : 0)
            if y <= range.upperBound { items.append((section, item, CGRect(x: g.x, y: y, width: g.width, height: h))) }
        }
        return (anchorFrame, items)
    }

    /// 그 칸 수에서 사진 한 칸의 너비 (1칸은 화면 너비)
    func side(columns: Int) -> CGFloat {
        geometry(columns).side
    }

    /// 그 칸 수에서 사진 줄을 scale 배로 했을 때의 전체 높이 (scale 1 이 원래 높이)
    func contentHeight(columns: Int, scale: CGFloat) -> CGFloat {
        let geometry = self.geometry(columns)
        return zoomedTop(counts.count, geometry, scale)
    }

    /// 그 칸 수에서 사진 줄을 scale 배로 했을 때 사진의 세로 자리 (가로는 원래 자리. 세로 위치를 맞추는 데만 씀)
    func itemFrame(_ indexPath: IndexPath, columns: Int, scale: CGFloat) -> CGRect? {
        let geometry = self.geometry(columns)
        guard indexPath.section < counts.count, indexPath.item >= 0, indexPath.item < counts[indexPath.section] else { return nil }
        let frame = itemFrame(section: indexPath.section, item: indexPath.item, geometry)
        return CGRect(x: frame.minX, y: zoomedY(frame.minY, section: indexPath.section, geometry, scale),
                      width: frame.width, height: frame.height * scale)
    }

    /// 앨범 표지의 높이 (맨 위 묶음의 머리글. 칸 크기를 바꿔도 그대로). 날짜 머리글이면 nil
    var coverHeight: CGFloat? {
        guard headerHeight == nil, !counts.isEmpty else { return nil }
        return (width * PhotoGridLayout.coverRatio(coverSize)).rounded()
    }

    /// 사진 줄을 scale 배로 했을 때 묶음 section 의 맨 위 (머리글은 그대로). section 이 묶음 수면 전체 높이
    private func zoomedTop(_ section: Int, _ geometry: Geometry, _ scale: CGFloat) -> CGFloat {
        let headers = CGFloat(section) * geometry.header
        return headers + (geometry.tops[section] - headers) * scale
    }

    /// 원래 배치의 y (section 묶음 안) → 사진 줄을 scale 배로 한 배치의 y
    private func zoomedY(_ y: CGFloat, section: Int, _ geometry: Geometry, _ scale: CGFloat) -> CGFloat {
        let top = zoomedTop(section, geometry, scale)
        let body = geometry.tops[section] + geometry.header
        if y <= body { return top + (y - geometry.tops[section]) }
        return top + geometry.header + (y - body) * scale
    }

    /// 사진 줄을 scale 배로 한 배치의 y → 원래 배치의 y (보이는 범위를 찾는 데 씀)
    private func unzoomedY(_ y: CGFloat, _ geometry: Geometry, _ scale: CGFloat) -> CGFloat {
        let count = counts.count
        guard count > 0, scale > 0 else { return y }
        // 맨 위가 y 보다 위(같음 포함)인 마지막 묶음
        var low = 0, high = count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if zoomedTop(mid, geometry, scale) <= y { low = mid } else { high = mid - 1 }
        }
        let local = y - zoomedTop(low, geometry, scale)
        if local <= geometry.header { return geometry.tops[low] + local }
        return geometry.tops[low] + geometry.header + (local - geometry.header) / scale
    }

    /// 칸 크기를 바꾸는 중의 사진 자리: 세로는 사진 줄만 scale 배, 가로는 anchorX 를 중심으로 scale 배
    private func zoomedItemFrame(section: Int, item: Int, _ geometry: Geometry, _ zoom: Zoom) -> CGRect {
        let frame = itemFrame(section: section, item: item, geometry)
        let scale = zoom.scale
        return CGRect(x: zoom.anchorX + (frame.minX - zoom.anchorX) * scale + zoom.shiftX,
                      y: zoomedY(frame.minY, section: section, geometry, scale),
                      width: frame.width * scale, height: frame.height * scale)
    }

    private func itemFrame(section: Int, item: Int, _ geometry: Geometry) -> CGRect {
        if geometry.columns == 1 {
            let flat = starts[section] + item
            return CGRect(x: geometry.x, y: geometry.itemTops[flat], width: geometry.width, height: geometry.itemHeights[flat])
        }
        let step = geometry.side + geometry.spacing
        let shifted = item + lead(section, geometry.columns)
        let row = PhotoGridLayout.floorDiv(shifted, geometry.columns)
        let column = ((shifted % geometry.columns) + geometry.columns) % geometry.columns
        // 칸 끝을 화소에 맞춤 (칸마다 1화소쯤 다를 수 있지만 사이 간격은 같고 오른쪽 끝까지 꽉 참)
        let left = geometry.x + geometry.margin
        let top = geometry.tops[section] + geometry.header + geometry.margin
        let minX = pixel(left + CGFloat(column) * step)
        let maxX = column == geometry.columns - 1 ? geometry.x + geometry.width - geometry.margin
            : pixel(left + CGFloat(column) * step + geometry.side)
        let minY = pixel(top + CGFloat(row) * step)
        let maxY = pixel(top + CGFloat(row) * step + geometry.side)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func pixel(_ value: CGFloat) -> CGFloat {
        let scale = collectionView?.traitCollection.displayScale ?? 3
        return (value * scale).rounded() / scale
    }

    private func headerFrame(section: Int, _ geometry: Geometry) -> CGRect {
        CGRect(x: geometry.x, y: geometry.tops[section], width: geometry.width, height: geometry.header)
    }

    /// rect 에 걸치는 사진·머리글. 묶음과 줄을 반으로 나눠 찾아서 보이는 만큼만 셈
    private func elements(in rect: CGRect, _ geometry: Geometry, items: inout [IndexPath], headers: inout [Int]) {
        let sectionCount = counts.count
        guard sectionCount > 0, rect.maxY > 0, rect.minY < geometry.height else { return }
        // 끝(tops[s + 1])이 rect 위쪽보다 아래인 첫 묶음
        var low = 0, high = sectionCount
        while low < high {
            let mid = (low + high) / 2
            if geometry.tops[mid + 1] > rect.minY { high = mid } else { low = mid + 1 }
        }
        var section = low
        let step = geometry.side + geometry.spacing
        while section < sectionCount && geometry.tops[section] < rect.maxY {
            if headerFrame(section: section, geometry).intersects(rect) { headers.append(section) }
            let count = counts[section]
            if count > 0 {
                if geometry.columns == 1 {
                    let base = starts[section]
                    var lo = base, hi = base + count
                    while lo < hi {
                        let mid = (lo + hi) / 2
                        if geometry.itemTops[mid] + geometry.itemHeights[mid] > rect.minY { hi = mid } else { lo = mid + 1 }
                    }
                    var flat = lo
                    while flat < base + count && geometry.itemTops[flat] < rect.maxY {
                        items.append(IndexPath(item: flat - base, section: section))
                        flat += 1
                    }
                } else {
                    let top = geometry.tops[section] + geometry.header + geometry.margin
                    let lead = self.lead(section, geometry.columns)
                    let rows = rowCount(section, geometry.columns)
                    let firstRow = max(0, Int(floor((rect.minY - top) / step)))
                    let lastRow = min(rows - 1, Int(floor((rect.maxY - top) / step)))
                    if firstRow <= lastRow {
                        let first = max(0, firstRow * geometry.columns - lead)
                        let end = min(count, (lastRow + 1) * geometry.columns - lead)
                        if first < end {
                            for item in first..<end {
                                items.append(IndexPath(item: item, section: section))
                            }
                        }
                    }
                }
            }
            section += 1
        }
    }

    override func prepare() {
        super.prepare()
        defer { onPrepare?() }
        if width != cachedWidth || originX != cachedOriginX || coverSize.height != cachedHeight {
            cache.removeAll()
            cachedWidth = width
            cachedHeight = coverSize.height
            cachedOriginX = originX
        }
    }

    override var collectionViewContentSize: CGSize {
        let fullWidth = collectionView?.bounds.width ?? 0
        if let zoom {
            return CGSize(width: fullWidth, height: contentHeight(columns: zoom.columns, scale: zoom.scale))
        }
        return CGSize(width: fullWidth, height: geometry(columns).height)
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard !counts.isEmpty else { return [] }
        var items: [IndexPath] = []
        var headers: [Int] = []
        guard let zoom else {
            let geometry = self.geometry(columns)
            elements(in: rect, geometry, items: &items, headers: &headers)
            // 머리글 높이가 0 이면(보관함·미분류) 머리글을 아예 안 둠 (빈 머리글의 글자가 사진 위로 삐져나오지 않게)
            if geometry.header <= 0 { headers.removeAll() }
            var result = headers.map { headerAttributes(section: $0, geometry, zoom: nil) }
            if showsStrips, stripsDrawnElsewhere { return result }
            if showsStrips {
                // 줄마다 하나 (items 는 줄 차례로 이어져 있음)
                var last: (Int, Int)?
                for path in items {
                    let row = PhotoGridLayout.floorDiv(path.item + lead(path.section, geometry.columns), geometry.columns)
                    if let last, last == (path.section, row) { continue }
                    last = (path.section, row)
                    if let attributes = stripAttributes(section: path.section, row: row) { result.append(attributes) }
                }
                return result
            }
            result.append(contentsOf: items.map { itemAttributes($0, geometry, zoom: nil) })
            return result
        }
        // 칸 크기를 바꾸는 중: rect 를 원래 배치의 세로 범위로 되돌려 같은 줄들을 찾고, 바뀐 자리가 rect 에 걸치는 것만
        let geometry = self.geometry(zoom.columns)
        let top = unzoomedY(rect.minY, geometry, zoom.scale)
        let bottom = unzoomedY(rect.maxY, geometry, zoom.scale)
        let search = CGRect(x: geometry.x, y: top, width: max(1, geometry.width), height: max(1, bottom - top))
        elements(in: search, geometry, items: &items, headers: &headers)
        if geometry.header <= 0 { headers.removeAll() }
        var result: [UICollectionViewLayoutAttributes] = []
        result.reserveCapacity(items.count + headers.count)
        for section in headers {
            let attributes = headerAttributes(section: section, geometry, zoom: zoom)
            if attributes.frame.intersects(rect) { result.append(attributes) }
        }
        if zoomStrips, stripsDrawnElsewhere { return result }
        if zoomStrips {
            var last: (Int, Int)?
            for path in items {
                let row = PhotoGridLayout.floorDiv(path.item + lead(path.section, geometry.columns), geometry.columns)
                if let last, last == (path.section, row) { continue }
                last = (path.section, row)
                if let attributes = stripAttributes(section: path.section, row: row), attributes.frame.intersects(rect) {
                    result.append(attributes)
                }
            }
            return result
        }
        for path in items {
            let attributes = itemAttributes(path, geometry, zoom: zoom)
            if attributes.frame.intersects(rect) { result.append(attributes) }
        }
        return result
    }

    private func itemAttributes(_ path: IndexPath, _ geometry: Geometry, zoom: Zoom?) -> UICollectionViewLayoutAttributes {
        let attributes = UICollectionViewLayoutAttributes(forCellWith: path)
        if let zoom {
            let frame = zoomedItemFrame(section: path.section, item: path.item, geometry, zoom)
            attributes.frame = zoom.gap != 0 ? frame.insetBy(dx: zoom.gap / 2, dy: zoom.gap / 2) : frame
        } else {
            attributes.frame = itemFrame(section: path.section, item: path.item, geometry)
        }
        return attributes
    }

    private func stripAttributes(section: Int, row: Int) -> UICollectionViewLayoutAttributes? {
        guard var frame = stripFrame(section: section, row: row) else { return nil }
        if let zoom {
            // 줄의 첫 칸과 마지막 칸의 바뀐 자리를 이어서
            let geometry = self.geometry(zoom.columns)
            let lead = self.lead(section, zoom.columns)
            let first = zoomedItemFrame(section: section, item: max(0, row * zoom.columns - lead), geometry, zoom)
            let last = zoomedItemFrame(section: section, item: min(counts[section], (row + 1) * zoom.columns - lead) - 1, geometry, zoom)
            frame = CGRect(x: first.minX, y: first.minY, width: last.maxX - first.minX, height: first.height)
        }
        let attributes = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: PhotoGridLayout.stripKind,
                                                          with: IndexPath(item: row, section: section))
        attributes.frame = frame
        return attributes
    }

    private func headerAttributes(section: Int, _ geometry: Geometry, zoom: Zoom?) -> UICollectionViewLayoutAttributes {
        let attributes = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                                          with: IndexPath(item: 0, section: section))
        if let zoom {
            // 머리글은 높이 그대로 사진 줄 바로 위에 붙어 감
            attributes.frame = CGRect(x: geometry.x, y: zoomedTop(section, geometry, zoom.scale),
                                      width: geometry.width, height: geometry.header)
        } else {
            attributes.frame = headerFrame(section: section, geometry)
        }
        attributes.zIndex = 1
        return attributes
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard indexPath.section < counts.count, indexPath.item >= 0, indexPath.item < counts[indexPath.section] else { return nil }
        if let zoom {
            return itemAttributes(indexPath, geometry(zoom.columns), zoom: zoom)
        }
        return itemAttributes(indexPath, geometry(columns), zoom: nil)
    }

    override func layoutAttributesForSupplementaryView(ofKind elementKind: String,
                                                       at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        if elementKind == PhotoGridLayout.stripKind {
            return showsStrips && !stripsDrawnElsewhere ? stripAttributes(section: indexPath.section, row: indexPath.item) : nil
        }
        guard elementKind == UICollectionView.elementKindSectionHeader, indexPath.section < counts.count else { return nil }
        if let zoom {
            return headerAttributes(section: indexPath.section, geometry(zoom.columns), zoom: zoom)
        }
        return headerAttributes(section: indexPath.section, geometry(columns), zoom: nil)
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        newBounds.width != collectionView?.bounds.width
    }

    override func invalidateLayout(with context: UICollectionViewLayoutInvalidationContext) {
        super.invalidateLayout(with: context)
        // 안전 영역(가로 화면의 노치)이 바뀌었으면 다시 계산
        if originX != cachedOriginX { cache.removeAll() }
    }
}

/// 사진 격자. 보관함·미분류 탭은 날짜별로, 앨범 안은 순정 사진 앱처럼 큰 대표 사진 아래 이어서 보여 줌.
/// 길게 누르거나 '선택' 뒤 옆으로 끌면 여러 장 선택
final class GridViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate,
                                UICollectionViewDataSourcePrefetching, UIGestureRecognizerDelegate, PhotoGridSource {
    private let folder: Folder
    /// 보여 주는 사진 목록 (화면 차례). 같은 목록인지는 list.orderVersion 으로 앎 (사진을 하나하나 비교하지 않음)
    private var list: AssetList = .empty
    private var sections: DaySections = []
    /// 보관함·미분류 위의 제목 (순정 iOS 27 처럼 사진 위에 어두운 그라데이션 + 흰 큰 제목 + 날짜·개수)
    private let titleOverlay = LibraryTitleOverlay()
    /// 앨범: 표지가 지나간 뒤 뜨는 작은 제목
    private lazy var compactTitle = CompactAlbumTitle()
    private var compactTitleShown = (shade: false, text: false)
    private var windowControlsInset: CGFloat = 0
    private var measuringControls = false
    /// 보관함 아래 [년 | 월 | 전체] (끝까지 오므렸거나 년·월 보기일 때)
    private let modeBar = LibraryModeBar()
    private var moments: MomentsViewController?
    private var momentsData: MomentsData?
    private var momentsVersion = -1
    /// 처음 보일 때 최신 사진(맨 끝)으로 내려가야 하는지 (자리가 잡힌 뒤에)
    private var needsScrollToLatest = true
    /// 보관함의 필터 (순정 필터 메뉴처럼: 모든 항목 · 즐겨찾기 · 비디오)
    private var libraryFilter: LibraryFilter = .all
    private var collectionView: UICollectionView!
    private let gridLayout = PhotoGridLayout()
    private let emptyLabel = UILabel()
    private var selecting = false
    /// 키보드(맥·아이패드): 누르고 있는 수식키와 Shift-클릭 범위의 시작
    fileprivate var heldModifiers: UIKeyModifierFlags = []
    /// 클릭하는 순간의 ⌘·Shift (맥: 키를 뗀 걸 다른 창이 받아도 틀리지 않게)
    fileprivate let clickModifiers = ClickModifierWatcher(target: nil, action: nil)
    fileprivate var albumOrder: AlbumOrder?   // 앨범 순서대로 볼 때 읽어 둔 순서
    fileprivate let hoverSpot = HoverSpot()   // Space 로 크게 볼 사진 (마우스 아래)
    fileprivate var peek: (view: QuickPeekView, flat: Int)?
    /// 맥: 끌기를 시작한 칸·자리·그때 고른 사진 (잘못 끈 것이면 클릭으로 치고, 풀린 선택은 되돌림)
    fileprivate var dragBegin: (path: IndexPath, point: CGPoint, ids: [String], selecting: Bool, command: Bool)?
    /// 끄는 동안 이 격자 위의 마지막 자리 (격자 밖으로 나가면 nil)
    fileprivate var dragLastPoint: CGPoint?
    fileprivate var selectionAnchor: Int?
    private var thumbSize = CGSize(width: 240, height: 240)
    private let isRoot: Bool
    private var selectedPerSection: [Int: Int] = [:]
    /// 두 손가락으로 오갈 수 있는 칸 수 (순정처럼: 앨범 안 5 → 3 → 1, 보관함·미분류 7 → 5 → 3 → 1)
    private var levels: [Int]
    /// 칸 수 단계를 마지막으로 계산한 창 크기
    private var levelsSize: CGSize = .zero
    private var levelsRegular = true
    private var levelsPreferred: Int?
    /// 가장 촘촘한 단계 (보관함 아이폰 31, 아이패드는 창 폭에 따라)
    private var densestColumns: Int { levels.last ?? PhotoGridLayout.denseColumns }

    /// 순정 PXZoomablePhotosLayoutSpec (gridStyle 2): 창 폭으로 칸 수 단계를 정함.
    ///  · 사진 한 장씩 보이는 단계: 좁은 창(아이폰·Split View) 1·3·5, 넓은 창(아이패드) 1·3·f(176)·f(130)·f(165)·f(230)
    ///    f(t) = 15·13·11·9·7·5 중 창 폭 ÷ n ≥ t 인 첫 n (없으면 5)
    ///  · 촘촘한 단계: 창 화소 ÷ 썸네일 화소(80·40)를 올려 홀수로 (아이폰 14 Pro 15·31)
    ///  · 기본: 넓은 창 f(176), 좁은 창 아이폰 3 · 아이패드 3 (가로가 더 길면 5)
    /// 앨범 안 칸 수 단계를 바꿀 때 (사진 정리 앱: 1·3·5·15). nil 이면 순정처럼 1·3·5 와 촘촘한 두 단계 (아이폰 15·31, 아이패드 11인치 세로 19·43)
    static var albumLevels: [Int]?
    /// 보관함형(isRoot) 격자의 최대 칸 수 (사진 정리 앱: 15). nil 이면 순정처럼 31칸까지
    static var rootLevelLimit: Int?

    static func rootLevels(width: CGFloat, height: CGFloat, scale: CGFloat, regular: Bool,
                           pad: Bool) -> (levels: [Int], preferred: Int) {
        func f(_ t: CGFloat) -> Int {
            for n in [15, 13, 11, 9, 7, 5] where width / CGFloat(n) >= t { return n }
            return 5
        }
        var single = regular ? Array(Set([1, 3, f(176), f(130), f(165), f(230)])).sorted() : [1, 3, 5]
        single = single.filter { !PhotoGridLayout.isCompact($0) }
        func odd(_ v: CGFloat) -> Int {
            let n = Int(v.rounded(.up))
            return n % 2 == 0 ? n + 1 : n
        }
        let pixels = width * scale
        // 아이패드는 한 칸 약 44pt 에 가장 가까운 홀수 (순정 11인치: 세로 19, 가로 27)
        let first = max(PhotoGridLayout.compactColumns, pad && regular ? Int((width / 44 - 1) / 2 + 0.5) * 2 + 1 : odd(pixels / 80))
        let second = max(first + 2, odd(pixels / 40))
        let preferred = regular ? f(176) : (pad && width > height ? 5 : 3)
        return (single + [first, second], preferred)
    }

    /// 앨범 안 칸 수 단계 (순정 iOS 27.3: 아이패드 11인치 세로 1·3·5·19·43, 가로 1·3·5·7·27·61)
    private static func albumLevels(width: CGFloat, height: CGFloat, scale: CGFloat, regular: Bool, pad: Bool) -> [Int] {
        if let fixed = albumLevels { return fixed }
        guard pad else { return [1, 3, 5, PhotoGridLayout.compactColumns, PhotoGridLayout.denseColumns] }
        // 순정: 보관함의 9칸(130pt 기준)은 앨범에 없음
        return rootLevels(width: width, height: height, scale: scale, regular: regular, pad: pad).levels
            .filter { $0 <= 5 || PhotoGridLayout.isCompact($0) || width / CGFloat($0) >= 165 }
    }

    /// 창 크기가 바뀌면(회전·Split View·Stage Manager) 칸 수 단계를 다시 계산. 지금 칸 수가 없어지면 가장 가까운 단계로
    private func updateLevelsIfNeeded() {
        guard isViewLoaded, isRoot || traitCollection.userInterfaceIdiom == .pad else { return }
        let window = view.window?.bounds.size ?? view.bounds.size
        guard window.width > 0, window != levelsSize else { return }
        if !isRoot {
            levelsSize = window
            let new = GridViewController.albumLevels(width: window.width, height: window.height, scale: traitCollection.displayScale,
                                                     regular: traitCollection.horizontalSizeClass == .regular, pad: true)
            guard new != levels else { return }
            finishPinchNow()
            let dense = levels.filter { PhotoGridLayout.isCompact($0) }.firstIndex(of: columns)
            levels = new
            guard !levels.contains(columns) else { return }
            // 촘촘한 단계로 보던 중이면 새 폭의 같은 단계로, 아니면 5칸
            let newDense = levels.filter { PhotoGridLayout.isCompact($0) }
            columns = dense.map { newDense[min($0, newDense.count - 1)] } ?? 5
            gridLayout.columns = columns
            updateThumbSize()
            reloadKeepingSelection()
            return
        }
        levelsSize = window
        let computed = GridViewController.rootLevels(width: window.width, height: window.height,
                                                     scale: traitCollection.displayScale,
                                                     regular: traitCollection.horizontalSizeClass == .regular,
                                                     pad: traitCollection.userInterfaceIdiom == .pad)
        #if DEBUG
        NSLog("GALDBG levels window %.0fx%.0f regular %d -> %@ (preferred %d)", window.width, window.height,
              traitCollection.horizontalSizeClass == .regular ? 1 : 0, computed.levels.map(String.init).joined(separator: ","), computed.preferred)
        #endif
        var computedLevels = computed.levels
        // (사진 정리 앱) 보관함형 격자도 정해 둔 칸 수까지만 (예: 1·3·5·15)
        if let limit = GridViewController.rootLevelLimit {
            computedLevels = computedLevels.filter { $0 <= limit }
            // 가로 아이폰은 촘촘한 칸이 33칸부터라 다 걸러짐: 정해 둔 칸 수를 그대로 둠
            if PhotoGridLayout.isCompact(limit), computedLevels.last != limit { computedLevels.append(limit) }
        }
        // 순정 아이패드: 창이 좁은 폭 ↔ 넓은 폭으로 바뀌면, 기본 칸 수로 보던 격자는 새 폭의 기본 칸 수로 (5칸 ↔ 3칸)
        let regular = traitCollection.horizontalSizeClass == .regular
        let flipped = traitCollection.userInterfaceIdiom == .pad && levelsRegular != regular
            && columns == (levelsPreferred ?? 5) && computedLevels.contains(computed.preferred)
        levelsRegular = regular
        levelsPreferred = computed.preferred
        if flipped, columns != computed.preferred, !selecting, moments == nil {
            levels = computedLevels
            finishPinchNow()
            columns = computed.preferred
            gridLayout.columns = columns
            gridLayout.strips = false
            updateThumbSize()
            reloadKeepingSelection()
            return
        }
        guard computedLevels != levels else { return }
        levels = computedLevels
        guard !levels.contains(columns) else { return }
        // 가장 가까운 단계 (칸 너비 비율로)
        let target = levels.min { abs(log(Double($0) / Double(columns))) < abs(log(Double($1) / Double(columns))) } ?? computed.preferred
        finishPinchNow()
        columns = target
        gridLayout.columns = target
        gridLayout.strips = isRoot && PhotoGridLayout.isCompact(target) && metalView != nil && moments == nil && !selecting
            && drawsInMetal && !GridViewController.oldThumbPath
        updateThumbSize()
        reloadKeepingSelection()
    }
    private var columns = 5 {
        didSet {
            // 순정 앨범: 촘촘한 줄에서는 '선택' 단추가 없음
            if !isRoot, PhotoGridLayout.isCompact(columns) != PhotoGridLayout.isCompact(oldValue) { updateChrome() }
            // 촘촘한 줄에는 길이·하트 표시가 없음 (바꾸기 직전 것이 남아 떠 있지 않게)
            if PhotoGridLayout.isCompact(columns) { badgeLayer?.isHidden = true }
        }
    }
    /// 앨범의 단추·제목이 따를 칸 수: 핀치 중에는 놓으면 갈 단계 (순정: 다 멈추기 전에 바뀜)
    private var chromeColumns: Int { stockZoom != nil && gridLayout.zoomStrips ? gridLayout.zoom?.columns ?? columns : columns }
    /// 가로로 돌리면서 3칸을 5칸으로 바꿨는지 (세로로 돌아오면 되돌림)
    private var widenedForLandscape = false
    private var pinchRecognizer: UIPinchGestureRecognizer?
    private var dragSelectRecognizer: UIPanGestureRecognizer?
    private var dragTouchDown: CGPoint = .zero
    private var dragPaintLast: CGPoint?   // 맥 ⌥ 끌기: 바로 전에 짚은 곳
    /// 끌어 고르기: 시작 차례, 고르는지(아니면 빼는지), 시작 전 고른 것, 지금 칠한 범위
    private var dragSelect: (start: Int, selecting: Bool, before: Set<Int>, range: ClosedRange<Int>)?
    private var dragScrollLink: CADisplayLink?
    private var dragScrollSpeed: CGFloat = 0
    private var dragScrollLast: CFTimeInterval = 0
    /// 끌어 고르는 동안 다른 손가락으로 스크롤
    private var secondFingerScroll: SecondFingerScroller?

    /// 두 손가락으로 칸 수를 바꾸는 중의 상태
    private struct PinchState {
        /// 지금 기준 칸 수 (levels 안의 차례). 한 번에 여러 단계를 넘어가면 바뀜
        var base: Int
        /// 기준 칸 수일 때의 손가락 벌림 (gesture.scale)
        var startScale: CGFloat
        /// 벌리거나 오므려서 가는 칸 수 (levels 안의 차례). 더 갈 곳이 없으면 nil
        var target: Int?
        /// 기준(0) ~ 가는 칸 수(1)
        var progress: CGFloat
        /// 손가락 아래 사진과 그 사진 안에서 손가락의 세로 위치 (0 위 ~ 1 아래)
        var anchor: IndexPath
        var anchorFraction: CGFloat
        /// 그 사진 안에서 손가락의 가로 위치 (0 왼쪽 ~ 1 오른쪽)
        var anchorFractionX: CGFloat = 0.5
        /// 손가락의 세로 위치 (격자 화면 위쪽 기준)
        var fingerY: CGFloat
        /// 손가락 사이의 가로 위치 (격자 좌표). 칸이 이 점을 중심으로 옆으로 커지고 작아짐
        var fingerX: CGFloat
        /// 지금 격자가 그리는 배치 (levels 안의 차례. base 아니면 target). 늘 한 배치만 또렷하게
        var shown: Int
        /// 5칸 ↔ 15칸 사이: 지금 칸 크기에 화면을 꽉 채우는 칸 수(14 ~ 6)의 배치를 그림. nil 이면 shown 그대로
        var midColumns: Int?
        /// 줄 시작을 맞춰 둔 가는 칸 수 (levels 안의 차례)
        var phasedFor: Int?
    }
    private var pinch: PinchState?
    /// 순정 방식 핀치 (3칸 이상을 Metal 로 그릴 때). 있으면 pinch 의 단계 계산 대신 이걸 씀
    private var stockZoom: StockZoom?
    private var stockLink: CADisplayLink?
    /// stockZoom 의 단계 차례 → levels 차례
    private var stockLevels: [Int] = []
    /// 순정 방식 핀치에서 칸 수마다 1배 자리로 한 번 뽑아 둔 칸들 (세로 범위 covered). 프레임마다 다시 찾지 않고 변환만 함
    private struct StockTiles {
        var covered: ClosedRange<CGFloat>
        var version: Int
        var width: CGFloat
        var items: [(section: Int, item: Int, frame: CGRect)]
    }
    private var stockTileCache: [Int: StockTiles] = [:]

    // MARK: 줄 시작 맞추기 (순정 PXZoomablePhotosLayout _updateVisualShifting)

    /// 스크롤 속도 단계 (순정 scrollSpeedRegime): 0 멈춤 · 1 느림 · 2 중간(초당 1000pt 넘게) · 3 빠름(5000pt 넘게).
    /// 올라갈 때는 그 값, 내려올 때는 중간 200 · 빠름 1000 까지 버팀. 세 번 연달아 같아야 바뀜 (멈춤에서 나갈 때는 바로)
    private var scrollRegime = 0
    private var regimeCandidate: (value: Int, count: Int) = (0, 0)
    private var scrollSample: (time: CFTimeInterval, y: CGFloat)?
    private var adjustingRowStart = false
    /// 위 막대를 눌러 맨 위로 가거나 탭을 눌러 최신으로 가는 중
    private var scrollingByItself = false
    private var lastTotalCount = -1

    /// 맨 위에서 몇 화면 내려왔나
    private var scrollDepth: CGFloat {
        guard collectionView != nil, collectionView.bounds.height > 0 else { return 0 }
        return (collectionView.contentOffset.y + collectionView.adjustedContentInset.top) / collectionView.bounds.height
    }

    private func updateScrollRegime() {
        guard !adjustingRowStart else { return }
        // 앱이 스스로 자리를 잡을 때(켤 때·창 크기가 바뀔 때)의 건너뜀은 스크롤 속도로 치지 않음
        guard collectionView.isTracking || collectionView.isDecelerating || scrollingByItself else {
            scrollSample = nil
            return
        }
        let now = CACurrentMediaTime(), y = collectionView.contentOffset.y
        defer { scrollSample = (now, y) }
        guard let last = scrollSample, now - last.time > 0.001 else { return }
        let speed = now - last.time > 0.25 ? 0 : abs(y - last.y) / CGFloat(now - last.time)
        let target: Int
        switch scrollRegime {
        case 3: target = speed > 1000 ? 3 : (speed > 200 ? 2 : 1)
        case 2: target = speed > 5000 ? 3 : (speed > 200 ? 2 : 1)
        default: target = speed > 5000 ? 3 : (speed > 1000 ? 2 : 1)
        }
        if scrollRegime == 0 {
            scrollRegime = target
            regimeCandidate = (target, 0)
            applyRowStartRules()
            return
        }
        regimeCandidate = regimeCandidate.value == target ? (target, regimeCandidate.count + 1) : (target, 1)
        if regimeCandidate.count >= 3, target != scrollRegime {
            scrollRegime = target
            applyRowStartRules()
        }
    }

    private func scrollStopped() {
        preheatRegimeBefore = scrollRegime
        scrollRegime = 0
        scrollSample = nil
        regimeCandidate = (0, 0)
        stockPreheat()
    }

    // MARK: 순정 미리 불러오기 (PXGTextureManagerPreheatingStrategy defaultPreheatingStrategy)
    // 보이는 곳 위아래로 같은 거리(멈춤 400 · 보통 200 · 빠름 100pt, 방향 치우침 없음)를 미리 받아 둠.
    // 속도 단계 1 은 직전이 2 이상이면 200 (감속 중). 빠져나간 사진은 취소

    private var preheatRegimeBefore = 0
    private var preheated = Set<Int>()
    private var preheatSize = CGSize.zero

    private func stockPreheat() {
        guard collectionView != nil, !isDense, gridLayout.zoom == nil, !list.isEmpty else {
            if !preheated.isEmpty { stopPreheat(preheated); preheated.removeAll() }
            return
        }
        let offset: CGFloat
        switch scrollRegime {
        case 0, 1: offset = (scrollRegime == 1 && preheatRegimeBefore >= 2) ? 200 : 400
        case 2: offset = 200
        default: offset = 100
        }
        if scrollRegime >= 2 { preheatRegimeBefore = scrollRegime }
        let rect = collectionView.bounds.insetBy(dx: 0, dy: -offset)
        var wanted = Set<Int>()
        for attributes in gridLayout.layoutAttributesForElements(in: rect) ?? [] where attributes.representedElementCategory == .cell {
            let path = attributes.indexPath
            guard path.section < sections.count, path.item < sections[path.section].range.count else { continue }
            wanted.insert(sections[path.section].range.lowerBound + path.item)
        }
        if preheatSize != thumbSize {
            stopPreheat(preheated)
            preheated.removeAll()
            preheatSize = thumbSize
        }
        let added = wanted.subtracting(preheated), removed = preheated.subtracting(wanted)
        if !removed.isEmpty { stopPreheat(removed) }
        if !added.isEmpty {
            let assets = added.sorted().compactMap { $0 < list.count ? list[$0] : nil }
            Thumbs.manager.startCachingImages(for: assets, targetSize: thumbSize, contentMode: .aspectFill, options: Thumbs.options)
        }
        preheated = wanted
    }

    private func stopPreheat(_ indexes: Set<Int>) {
        let assets = indexes.sorted().compactMap { $0 < list.count ? list[$0] : nil }
        Thumbs.manager.stopCachingImages(for: assets, targetSize: preheatSize, contentMode: .aspectFill, options: Thumbs.options)
    }

    /// 순정(보관함 strategy 1):
    ///  · 빠르게 스크롤하는 중, 맨 위에서 두 화면 넘게 내려와 있으면 마지막 줄을 꽉 채움 (지나가는 사이에 몰래)
    ///  · 맨 위 두 화면 안에서 빠르게 스크롤하면 줄 시작을 0 으로 (첫 사진이 첫 열)
    ///  · 중간 속도로 맨 위 한 화면 안이면 줄 시작을 0 으로
    private func applyRowStartRules() {
        guard pinch == nil, settleLink == nil, columns > 1, !selecting, moments == nil, !sections.isEmpty else { return }
        let depth = scrollDepth
        let blanks = gridLayout.leadingBlanks(columns: columns)
        let full = gridLayout.lastRowFull(columns: columns)
        if scrollRegime == 3, depth > 2, !full {
            changeRowStart { gridLayout.fillLastRow(columns: columns) }
        } else if blanks != 0, (scrollRegime == 3 && depth < 2) || (scrollRegime == 2 && depth < 1) {
            changeRowStart { gridLayout.startAtFirstColumn(columns: columns) }
        }
    }

    /// 사진 수가 바뀌면 (맨 위에서 두 화면 넘게 내려와 있으면) 마지막 줄을 다시 꽉 채움 (순정: 추가·삭제·이동 때)
    private func refillAfterCountChange() {
        let total = sections.reduce(0) { $0 + $1.range.count }
        defer { lastTotalCount = total }
        guard lastTotalCount >= 0, total != lastTotalCount, collectionView != nil, pinch == nil, scrollDepth > 2 else { return }
        changeRowStart { gridLayout.fillLastRow(columns: columns) }
    }

    /// 줄 시작을 바꾸되 화면 가운데 사진은 세로 자리 그대로 (옆으로만 옮겨 감)
    private func changeRowStart(_ change: () -> Void) {
        let bounds = collectionView.bounds
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let path = gridLayout.itemIndexPath(at: center) ?? nearestItem(to: center)
        let before = path.flatMap { gridLayout.itemFrame($0, columns: columns, scale: 1)?.minY }
        change()
        guard let path, let before, let after = gridLayout.itemFrame(path, columns: columns, scale: 1)?.minY, after != before else { return }
        adjustingRowStart = true
        defer { adjustingRowStart = false }
        collectionView.layoutIfNeeded()
        let inset = collectionView.adjustedContentInset
        let maxOffset = max(-inset.top, collectionView.contentSize.height + inset.bottom - bounds.height)
        collectionView.contentOffset.y = min(max(-inset.top, collectionView.contentOffset.y + after - before), maxOffset)
    }
    /// levels 차례 → 그 단계에서 대신 맞출 사진 (순정 crossfade fallback)
    private var stockAnchors: [Int: IndexPath] = [:]
    /// 사진 비율 (너비 ÷ 높이) 표. 1칸 배치를 계산할 때 사진 앱을 한 장씩 읽지 않게 뒤에서 한 번 만듦
    private var aspectTable: (list: AssetList, values: [Float])?
    private weak var aspectBuilding: AssetList?

    private func buildAspectTable() {
        guard metalView != nil, !list.isEmpty else { return }
        let snapshot = list
        guard aspectTable?.list !== snapshot, aspectBuilding !== snapshot else { return }
        aspectBuilding = snapshot
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var values = [Float](repeating: 1, count: snapshot.count)
            for index in 0..<snapshot.count {
                let asset = snapshot[index]
                if asset.pixelWidth > 0, asset.pixelHeight > 0 { values[index] = Float(asset.pixelWidth) / Float(asset.pixelHeight) }
            }
            DispatchQueue.main.async {
                guard let self, self.list === snapshot else { return }
                self.aspectTable = (snapshot, values)
                if self.aspectBuilding === snapshot { self.aspectBuilding = nil }
            }
        }
    }
    #if DEBUG
    private var stockCost: (n: Int, sum: Double, max: Double, render: Double, metal: Double) = (0, 0, 0, 0, 0)
    #endif
    /// 핀치 시작 때 잡은 사진 안의 점 (0 ~ 1) 과 그 점이 있던 화면 세로 위치. 핀치 내내 그대로 (순정: 손가락을 따라가지 않음)
    private var stockAnchorPoint: CGPoint = .zero
    private var stockTargetY: CGFloat = 0
    /// 배치가 바뀌는 순간 떠 둔 바로 전 화면. 바뀐 격자 위에서 짧게 사라짐 (손가락을 따라 커지고 작아지며).
    /// clip 은 격자 위에 놓이고 앨범 표지 아래부터만 보이게 자름.
    /// rect·finger 는 뜰 때의 자리와 손가락 (이 화면 좌표), side 는 그때의 칸 한 변
    private struct PinchFade {
        let clip: UIView
        let image: UIView
        let rect: CGRect
        let finger: CGPoint
        let side: CGFloat
    }
    private var pinchFade: PinchFade?
    /// 핀치 중에 숨겨 둔 칸 셀 (끝나면 다시 보임)
    private var pinchCoveredCells: [UICollectionViewCell] = []

    /// 핀치는 Metal 이 그리는데, 목록 끝에서 스크롤 자리가 바로잡히면 UIKit 이 치운 칸 셀을 되살려
    /// 멈춘 옛 격자가 위를 덮음 → 매 프레임 숨김
    private func hideCellsWhilePinching() {
        for cell in collectionView.visibleCells where !cell.isHidden {
            cell.isHidden = true
            pinchCoveredCells.append(cell)
        }
    }

    private func showCellsAfterPinch() {
        pinchCoveredCells.forEach { $0.isHidden = false }
        pinchCoveredCells = []
    }
    /// 손을 뗀 뒤 가까운 칸 수로 자리 잡는 움직임
    private var settleLink: CADisplayLink?
    private var settle: (from: CGFloat, to: CGFloat, start: CFTimeInterval, velocity: CGFloat)?
    /// 화면 전환(확대 전환 포함) 중인지. 이때 온 보관함 변경은 전환이 끝난 뒤에 반영
    private var transitioning = false
    private var reloadPending = false
    /// 선택 모드가 '밀어서 뒤로'를 막을 때 쓰는 이름표 (앨범 화면 자체가 막는 것과 따로)
    private let selectionSwipeToken = NSObject()
    /// 화면 바탕 (격자 자체의 바탕색 대신 따로 둠)
    private let backdrop = UIView()

    /// 이 화면이 보여 주는 앨범 ID ("all" = 보관함)
    var folderID: String { folder.id }

    private lazy var shareItem = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), style: .plain, target: self, action: #selector(shareSelected))
    /// 순정 iOS 27 선택 막대 가운데: "선택된 항목 표시(N개)" — 누르면 고른 것만 모은 시트
    private lazy var showSelectedItem = UIBarButtonItem(title: "항목 선택", style: .plain, target: self, action: #selector(toggleShowSelected))
    private lazy var deleteItem = UIBarButtonItem(image: UIImage(systemName: "trash"), style: .plain, target: self, action: #selector(deleteSelected))

    private let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    /// 넓은 아이패드의 앨범 화면 (순정: 여기만 종횡비 격자가 기본. 좁은 창은 아이폰처럼 정사각형)
    private var isWideAlbum: Bool {
        !isRoot && traitCollection.userInterfaceIdiom == .pad && traitCollection.isWide
    }
    private var isPadWide: Bool { traitCollection.userInterfaceIdiom == .pad && traitCollection.isWide }
    /// 앨범 칸 수 (아이패드의 좁은 창은 따로 기억)
    private var savedAlbumColumns: Int {
        get {
            let narrow = traitCollection.userInterfaceIdiom == .pad && !isWideAlbum
            let saved = narrow ? Prefs.narrowAlbumGridColumns : Prefs.albumGridColumns
            return levels.contains(saved) ? saved : (traitCollection.userInterfaceIdiom == .pad ? 5 : 3)   // 순정 아이패드는 좁은 창도 5칸
        }
        set {
            // 아이패드는 보관함처럼 촘촘한 칸을 기억하지 않음
            if traitCollection.userInterfaceIdiom == .pad, PhotoGridLayout.isCompact(newValue) { return }
            if traitCollection.userInterfaceIdiom == .pad, !isWideAlbum {
                Prefs.narrowAlbumGridColumns = newValue
            } else {
                Prefs.albumGridColumns = newValue
            }
        }
    }
    /// 칸 크기를 바꿀 때와 촘촘한 칸을 Metal 로 그리는지 (아이패드 앨범의 종횡비 격자는 되고, 그 밖의 종횡비 격자는 칸 셀로)
    private var drawsInMetal: Bool { !aspectGrid || isWideAlbum }
    /// 그 칸 수에서 둥근 사진 판으로 띄워 놓는지 (순정 아이패드 앨범)
    private func floatsPhotos(_ columns: Int) -> Bool {
        isWideAlbum && aspectGrid && columns > 1 && !PhotoGridLayout.isCompact(columns)
    }
    /// 종횡비 격자로 보는지
    private var aspectGrid: Bool {
        get { isWideAlbum ? Prefs.wideAlbumAspectGrid : Prefs.aspectGrid }
        set { if isWideAlbum { Prefs.wideAlbumAspectGrid = newValue } else { Prefs.aspectGrid = newValue } }
    }

    init(folder: Folder, isRoot: Bool = false) {
        self.folder = folder
        self.isRoot = isRoot
        // 보관함은 순정처럼 끝까지 오므리면 아주 촘촘한 칸(그때 아래에 [년 | 월 | 전체])
        // 보관함·미분류(탭 첫 화면)는 순정 보관함과 같은 칸 수
        levels = isRoot ? [1, 3, 5, PhotoGridLayout.compactColumns, PhotoGridLayout.denseColumns].filter { $0 <= (GridViewController.rootLevelLimit ?? .max) }
            : GridViewController.albumLevels(width: UIScreen.main.bounds.width, height: UIScreen.main.bounds.height,
                                             scale: UIScreen.main.scale, regular: true, pad: UIDevice.current.userInterfaceIdiom == .pad)
        super.init(nibName: nil, bundle: nil)
        // 앨범 안에서도 순정처럼 아래 탭 막대를 그대로 둠 (닫히는 확대 전환 끝에서 화면이 덜컥이지 않게)
        var saved = isRoot ? Prefs.gridColumns : Prefs.albumGridColumns
        if saved == 4 { saved = 3 }   // 예전의 4칸은 3칸으로
        let onPad = UIDevice.current.userInterfaceIdiom == .pad
        if isRoot && saved == 7 && !onPad { saved = 5 }   // 예전의 7칸·25칸은 순정 칸 수로
        if isRoot && saved == 25 { saved = PhotoGridLayout.denseColumns }
        if isRoot {
            // 처음엔 화면 크기로 계산 (창에 붙은 뒤 창 크기로 다시 계산함)
            let screen = UIScreen.main.bounds.size
            let pad = UIDevice.current.userInterfaceIdiom == .pad
            let computed = GridViewController.rootLevels(width: screen.width, height: screen.height, scale: UIScreen.main.scale,
                                                         regular: pad, pad: pad)
            levels = computed.levels.filter { $0 <= (GridViewController.rootLevelLimit ?? .max) }
            // 순정 아이패드: 촘촘한 칸은 기억하지 않음 (다시 켜면 사진 한 장씩 보이는 칸으로)
            if pad, PhotoGridLayout.isCompact(saved) { saved = 0 }
            columns = levels.contains(saved) ? saved : computed.preferred
        } else {
            // 순정 iOS 27 은 앨범 3칸이 기본 (아이패드 5칸)
            columns = levels.contains(saved) ? saved : (UIDevice.current.userInterfaceIdiom == .pad ? 5 : 3)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        restoreBarItemsOnReturn()
        // 바탕은 맨 아래 backdrop 이 그림. 확대 전환 동안 이것만 사라지면 표지 밖으로 뒤의 앨범 목록이 보임
        view.backgroundColor = .clear
        backdrop.backgroundColor = .systemBackground
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdrop)
        // 보관함·미분류의 큰 제목은 시스템 막대가 아니라 사진 위에 직접 그림 (순정 iOS 27)
        navigationItem.largeTitleDisplayMode = .never

        // 앨범 표지는 정사각형 (앨범 카드와 같은 모양이라 확대 전환이 딱 맞음)
        // 보관함·미분류는 날짜 머리글 없이 한 덩어리 (순정 iOS 27: 날짜는 제목 밑에 지금 보이는 곳 기준으로)
        gridLayout.headerHeight = isRoot ? 0 : nil
        if !isRoot, traitCollection.userInterfaceIdiom == .pad { columns = savedAlbumColumns }
        gridLayout.columns = columns
        gridLayout.airy = isWideAlbum && aspectGrid
        if !isRoot, traitCollection.userInterfaceIdiom == .pad {
            // 창을 넓히고 좁히면 격자 모양이 바뀜
            registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (grid: Self, _: UITraitCollection) in
                // 칸 수도 그 너비에서 쓰던 대로. 보던 자리는 viewWillTransition 이 되돌림
                grid.finishPinchNow()
                grid.columns = grid.savedAlbumColumns
                grid.gridLayout.columns = grid.columns
                grid.gridLayout.airy = grid.isWideAlbum && grid.aspectGrid
                grid.updateThumbSize()
                grid.reloadKeepingSelection()
                grid.updateChrome()
            }
        }
        if traitCollection.userInterfaceIdiom == .pad {
            registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (grid: Self, _: UITraitCollection) in
                if grid.selecting { grid.toolbarItems = grid.selectionToolbarItems() }
            }
        }
        gridLayout.aspect = { [weak self] flat in
            guard let self, flat >= 0, flat < self.list.count else { return 1 }
            // 뒤에서 미리 만들어 둔 비율 표 (사진을 하나씩 읽으면 1만 장에 수십~수백 ms)
            if let table = self.aspectTable, table.list === self.list, flat < table.values.count {
                return CGFloat(table.values[flat])
            }
            let asset = self.list[flat]
            guard asset.pixelWidth > 0, asset.pixelHeight > 0 else { return 1 }
            return CGFloat(asset.pixelWidth) / CGFloat(asset.pixelHeight)
        }
        let grid = GridCollectionView(frame: view.bounds, collectionViewLayout: gridLayout)
        // 앨범을 끌어 닫을 상황이면 스크롤은 시작하지 않음 (확대 전환이 손가락을 따라가며 닫음)
        grid.yieldsPan = { [weak self] pan in self?.panShouldClose(pan) ?? false }
        collectionView = grid
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        // 맥: 사진을 끌어 다른 창의 앨범에 넣기, 이 앨범에 놓으면 넣기
        if PhotoDrag.enabled {
            collectionView.dragDelegate = self
            collectionView.dropDelegate = self
            collectionView.dragInteractionEnabled = true
        }
        // 미리 불러오기는 순정 방식(stockPreheat)으로. UIKit 의 미리 불러오기는 끔
        collectionView.alwaysBounceVertical = true
        collectionView.allowsSelection = true
        collectionView.allowsMultipleSelection = false
        collectionView.allowsMultipleSelectionDuringEditing = true
        collectionView.register(AssetCell.self, forCellWithReuseIdentifier: AssetCell.reuse)
        collectionView.register(AddTileCell.self, forCellWithReuseIdentifier: AddTileCell.reuse)
        collectionView.register(StripView.self, forSupplementaryViewOfKind: PhotoGridLayout.stripKind,
                                withReuseIdentifier: StripView.reuse)
        // 보관함: 칸 셀 없이 그릴 때(31칸, 핀치 중 촘촘한 배치)는 Metal 로 직접 그림. 못 쓰면 줄 뷰로
        // 순정은 앨범 안도 같은 줌 모델(PXZoomablePhotosLayout) → 앨범 그리드도 Metal 로 핀치
        if !GridViewController.oldThumbPath, let metal = GridMetalView.make() {
            metal.isHidden = true
            metalView = metal
            gridLayout.stripsDrawnElsewhere = true
            gridLayout.onPrepare = { [weak self] in
                // 배치가 다시 잡혔으면 뽑아 둔 칸 자리도 버림
                self?.restTiles = nil
                self?.refreshMetal()
            }
            // 표의 칸이 다른 사진에 다시 쓰이면 사진 → 칸 번호 기억을 비움 (옛 번호로 다른 사진 그림을 그리지 않게)
            metal.onSlotReused = { [weak self] in
                self?.metalSlotsVersion = -1
                self?.refreshMetal()
            }
            // 순정 썸네일 표: 목록 차례 → 사진, 표 그림이 오면 다시 그림
            metal.assetAt = { [weak self] index in
                guard let self, index >= 0, index < self.list.count else { return nil }
                return self.list[index]
            }
            metal.onStockArrived = { [weak self] in self?.scheduleMetalRefresh() }
        }
        collectionView.register(DayHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                withReuseIdentifier: DayHeaderView.reuse)
        collectionView.register(HeroHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                withReuseIdentifier: HeroHeaderView.reuse)
        // 앨범: 대표 사진이 화면 맨 위까지. 보관함·미분류: 순정 iOS 27 처럼 사진이 제목 뒤 맨 위까지 (아래만 띄움)
        collectionView.contentInsetAdjustmentBehavior = .never
        view.addSubview(collectionView)
        // 맨 아래에 backdrop 이 먼저 깔려 있어 UIKit 이 이 스크롤뷰를 스스로 못 찾음.
        // 알려 줘야 스크롤할 때 큰 제목이 접히고, 위·아래 막대 밑의 흐림(가장자리 효과)이 생김
        setContentScrollView(collectionView, for: [.top, .bottom])
        if isRoot {
            titleOverlay.title = folder.title
            if folder.id == "all" {
                modeBar.isHidden = true
                modeBar.onMode = { [weak self] mode in self?.switchMode(mode) }
                modeBar.onLibrary = { [weak self] in self?.leaveDense() }
                modeBar.onSearch = { [weak self] in self?.presentSearch() }
                view.addSubview(modeBar)
            }
            view.addSubview(titleOverlay)
        }
        // 위쪽은 우리 그라데이션이 맡음 (시스템 가장자리 효과가 겹치면 막대 아래로 딱딱한 선이나 하얀 띠가 생김)
        if #available(iOS 26.0, *) {
            collectionView.topEdgeEffect.isHidden = true
        }

        emptyLabel.text = libraryFilter == .all ? "사진이 없어요" : "조건에 맞는 사진이 없어요"
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.font = .systemFont(ofSize: 16)

        // 길게 누르면 순정 iOS 27 처럼 사진 미리보기 + 메뉴 (collectionView(_:contextMenuConfigurationForItemsAt:point:))

        // 두 손가락으로 벌리고 오므려 칸 수 바꾸기 (손가락을 따라 칸이 커지고 작아짐)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        collectionView.addGestureRecognizer(pinch)
        let stripTap = UITapGestureRecognizer(target: self, action: #selector(stripTapped(_:)))
        stripTap.delegate = self
        collectionView.addGestureRecognizer(stripTap)
        stripTapRecognizer = stripTap
        pinchRecognizer = pinch

        // 고르는 중 옆으로 끌면 여러 장 고르기 (순정: 지나간 차례 전체, 위아래 끝에서 저절로 스크롤)
        let drag = SlidePickPan(target: self, action: #selector(dragSelected(_:)))
        drag.maximumNumberOfTouches = 1
        drag.delegate = self
        collectionView.addGestureRecognizer(drag)
        collectionView.addGestureRecognizer(clickModifiers)
        collectionView.addGestureRecognizer(hoverSpot)
        collectionView.panGestureRecognizer.require(toFail: drag)
        // 고르지 않을 때는 꺼 둠 (꺼져 있어야 '어디서나 밀어서 뒤로'·스크롤과 부딪히지 않음)
        drag.isEnabled = false
        dragSelectRecognizer = drag
        secondFingerScroll = SecondFingerScroller(scrollView: collectionView, isActive: { [weak self] in
            self?.dragSelect != nil
        }, didScroll: { [weak self] in
            guard let self, let gesture = self.dragSelectRecognizer, self.dragSelect != nil else { return }
            self.updateDragSelect(gesture)
        })

        // 아래 막대 버튼(공유·⋯·휴지통)은 선택하는 동안에만 붙임 (setSelecting).
        // 평소에도 붙어 있으면 보기 화면을 닫을 때 보기 화면의 아래 막대가 이 버튼들로 바뀌며 사라짐

        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged), name: Library.didChange, object: nil)
        // 다른 창으로 가면 키를 뗀 걸 못 받으므로 눌린 수식키를 잊음 (Shift 가 눌린 채로 남아 범위로 골라지지 않게)
        NotificationCenter.default.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.heldModifiers = []
        }
        for name in [UIAccessibility.voiceOverStatusDidChangeNotification, UIAccessibility.switchControlStatusDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(accessibilityChanged), name: name, object: nil)
        }
        reloadFromLibrary(force: true)
        updateChrome()
    }

    /// 표지의 큰 이름이 위쪽 막대 밑으로 들어가면 작은 제목을 띄움
    private func updateCompactTitle(animated: Bool) {
        guard !isRoot, isViewLoaded, collectionView != nil, let cover = gridLayout.coverHeight else { return }
        let barBottom = view.safeAreaInsets.top
        guard barBottom > 0 else { return }
        if compactTitle.superview !== view {
            compactTitle.show(shade: false, text: false)
            view.insertSubview(compactTitle, aboveSubview: collectionView)
        }
        compactTitle.titleLabel.text = Library.shared.snapshot.nodes[folder.id]?.title ?? folder.title
        compactTitle.countLabel.text = "\(list.count.formatted())개의 항목"
        // 순정: 고르는 중과 '선택' 단추가 없는 촘촘한 칸에서는 가운데 (아이패드는 늘 왼쪽)
        let centered = (selecting || PhotoGridLayout.isCompact(chromeColumns)) && !isWideAlbum
        compactTitle.centered = centered
        compactTitle.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: barBottom + 28)
        if let bar = navigationController?.navigationBar {
            compactTitle.barCenterY = view.convert(bar.bounds, from: bar).midY
        }
        // 왼쪽: 뒤로 버튼 옆 (순정 72pt). 오른쪽: 단추 셋 앞까지. 고르는 중에는 '전체 선택'과 단추 둘 사이 가운데
        let controls = windowControlsInset
        let left = view.safeAreaInsets.left + controls, right = view.bounds.width - view.safeAreaInsets.right
        let side: CGFloat = isWideAlbum ? 225 : 120   // 넓은 화면은 '전체 선택'도 오른쪽에 있음
        var textLeft = besideBackButton - (isWideAlbum ? 7 : 0)
        // 고르는 중에는 탭 막대가 숨고 사이드바 단추가 왼쪽에 따로 뜸
        if #available(iOS 18.0, *), isWideAlbum, selecting, let tabs = tabBarController,
           tabs.mode == .tabSidebar, tabs.sidebar.isHidden { textLeft += 56 }
        compactTitle.raised = isWideAlbum
        compactTitle.textRange = centered ? (left + side)...max(left + side, right - side) : textLeft...max(textLeft, right - (isWideAlbum ? (selecting ? 250 : 560) : 195))
        // 핀치 중에는 놓으면 쉴 자리로 봄 (표지가 그 자리에 멈춰 있음)
        let zooming = stockZoom != nil
        var offset = collectionView.contentOffset.y
        if zooming { offset = pinchCoverOffset }
        // 좁은 창에서 단추 사이에 자리가 없으면 글자는 뺌 (겹치거나 잘리지 않게)
        let fits = controls == 0 || compactTitle.textRange.upperBound - compactTitle.textRange.lowerBound >= 80
        let text = fits && !list.isEmpty && offset + barBottom > cover - 45
        let shown = (shade: text || (!list.isEmpty && offset + barBottom > cover - 45) || (!list.isEmpty && offset > 60), text: text)
        guard shown != compactTitleShown else { return }
        // 핀치 중에는 표지가 옮겨 가는 것과 같이 바로 (순정도 글자는 흐려지지 않고 바로 나오고 사라짐)
        let now = !animated || zooming
        compactTitleShown = shown
        if isWideAlbum, navigationController?.topViewController === self {
            styleBarOverCover(true)
            setNeedsStatusBarAppearanceUpdate()
        }
        let heroes = coverViews
        let change = {
            self.compactTitle.show(shade: shown.shade, text: shown.text)
            heroes.forEach { $0.textHidden = shown.text }
        }
        if now { change() } else {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: change)
        }
    }

    /// 탭 막대가 다시 보일 때 (사진을 끌어 닫는 중) 지금 화면에 맞는 밝기로
    func restyleBars() {
        guard isRoot, titleOverlay.dark else { return }
        styleBarOverCover(true)
    }

    /// 앨범·미분류 화면의 위쪽 단추는 늘 사진 위에 있으므로 어두운 유리에 흰 그림 (순정처럼)
    private func styleBarOverCover(_ on: Bool) {
        guard #available(iOS 26.0, *) else { return }
        let overPhotos = isRoot ? titleOverlay.dark && moments == nil : gridLayout.coverHeight != nil
        let style: UIUserInterfaceStyle = on && overPhotos ? .dark : .unspecified
        navigationController?.navigationBar.overrideUserInterfaceStyle = style
        // 순정 아이패드: 위 탭 막대도 보관함 사진 위에서는 어두운 유리. 앨범에서는 표지가 지나간 뒤에만
        let tabStyle: UIUserInterfaceStyle = isRoot ? style : (on && compactTitleShown.text ? .dark : .unspecified)
        if isPadWide, navigationController?.topViewController === self || !on {
            for bar in floatingTabBars() where bar.overrideUserInterfaceStyle != tabStyle { bar.overrideUserInterfaceStyle = tabStyle }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateLevelsIfNeeded()
        restoreAfterSidebar()
        updateThumbSize()
        updateBarShade()
        // 전환 애니메이션(변형) 도중에 화면을 돌려도 년·월 화면이 꽉 차게. 변형이 걸려 있으면 frame 은 어긋남
        if let cards = moments?.view, cards.bounds.size != view.bounds.size {
            cards.bounds.size = view.bounds.size
            cards.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        }
        measureWindowControls()
        if !isRoot {
            updateCompactTitle(animated: false)
            updateYearChip()
        }
        if isRoot {
            layoutTitleOverlay()
            alignShortContent()
            updateModeBar()
            updateYearChip()
            if needsScrollToLatest, !list.isEmpty, view.bounds.height > 0 {
                needsScrollToLatest = false
                scrollToLatest()
                // 끝으로 옮긴 자리에 맞춰 아래 막대도 (필터를 고른 직후 앞자리의 막대가 남지 않게)
                DispatchQueue.main.async { [weak self] in
                    self?.updateModeBar()
                    self?.updateBarShade()
                }
            }
        }
    }

    // MARK: - 보관함 위 제목 (순정 iOS 27)

    /// 위 막대 버튼 줄의 높이에 제목을 맞추고, 그 아래로 날짜·개수, 그 밑까지 어두운 그라데이션
    // MARK: - 년 · 월 · 전체 (순정 iOS 27)

    /// 순정 iOS 27: 년·월 보기이거나, 보관함을 스크롤해 최신 끝에서 떨어져 있으면 [년 | 월 | 전체].
    /// 최신 끝에 닿으면 탭 막대로 돌아감
    private var modeBarVisible: Bool {
        guard folder.id == "all", !selecting, !tabsRequested, collectionView != nil else { return false }
        if moments != nil { return true }
        guard !list.isEmpty else { return false }
        // 아이패드는 늘 아래 가운데에 (탭 막대가 위에 있어서 서로 비킬 필요 없음)
        if traitCollection.isWide { return true }
        // 한 화면에 다 들어와 스크롤할 수 없으면 끝까지 오므렸을 때 늘 보이게 (안 그러면 년·월로 갈 길이 없음)
        if PhotoGridLayout.isCompact(columns),
           collectionView.contentSize.height <= collectionView.bounds.height - collectionView.adjustedContentInset.bottom { return true }
        let inset = collectionView.adjustedContentInset
        let maxOffset = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
        let away = newestFirst ? collectionView.contentOffset.y - (-inset.top) : maxOffset - collectionView.contentOffset.y
        // 켜고 끄는 문턱을 다르게 (탭 막대가 숨으면 아래 여백이 바뀌어 스크롤 끝이 움직임 → 다시 켜지고 꺼지며 맴돌지 않게)
        return modeBar.isHidden ? away > 80 : away > 16
    }

    /// 끝까지 오므린 칸에서 제목 아래의 연도 칩 (지금 보이는 연도)
    private let yearChip: UILabel = {
        let label = ChipLabel()
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .label
        label.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.85)
        label.layer.cornerRadius = 11
        label.layer.cornerCurve = .continuous
        label.clipsToBounds = true
        label.isHidden = true
        return label
    }()

    /// 촘촘한 칸에서 해가 바뀌는 첫 사진마다 붙는 연도 칩 (순정 iOS 27)
    private var yearStarts: [(flat: Int, year: Int)] = []
    /// 15칸은 달이 바뀌는 자리마다 (순정: "1980년 3월")
    private var monthStarts: [(flat: Int, year: Int, month: Int)] = []
    private var yearStartsVersion = -1
    private var yearStartsLoading = false
    private var boundaryChips: [Int: UILabel] = [:]

    /// 순정 iOS 27.3: 앨범도 날짜 순으로 보면 달·해 칩이 있음 (앨범에 넣은 순서로 볼 때만 없음)
    private var hasDateChips: Bool { isRoot || sortMode != .custom }

    private func clearBoundaryChips() {
        guard !boundaryChips.isEmpty else { return }
        boundaryChips.values.forEach { $0.removeFromSuperview() }
        boundaryChips.removeAll()
    }

    /// 지나간 칩이 붙는 자리 (화면 위에서)
    private var chipPinTop: CGFloat {
        // 순정 iOS 27.3 캡처(아이폰 14 프로): 보관함은 아래 끝이 화면 위에서 170pt, 앨범은 위 끝이 123.4pt. 아이패드 11인치 보관함은 칩 가운데가 130pt
        if isRoot { return titleOverlay.frame.maxY - (traitCollection.userInterfaceIdiom == .phone ? 15 : 16) }
        guard let bar = navigationController?.navigationBar else { return view.safeAreaInsets.top + 10 }
        return view.convert(bar.bounds, from: bar).midY + 37
    }

    /// zoomed: 칸을 바꾸는 중에 그리고 있는 촘촘한 배치 (칸 수·배율·화면 맨 위의 자리).
    /// 순정: 오므리는 중에 칩이 나타나 자기 줄을 따라 움직이고, 벌려서 틈 있는 배치가 되면 사라짐
    private func updateBoundaryChips(zoomed: (columns: Int, scale: CGFloat, offset: CGFloat)? = nil, opacity: CGFloat = 1) {
        guard hasDateChips, collectionView != nil else { return clearBoundaryChips() }
        if stockZoom != nil, zoomed == nil { return }   // 칸을 바꾸는 중에는 stockRender 가 부름
        let dense = (zoomed != nil || PhotoGridLayout.isCompact(columns)) && moments == nil && !list.isEmpty
        // 해·달이 시작하는 자리는 목록이 오면 미리 세어 둠 (처음 오므릴 때 칩이 늦지 않게)
        if yearStartsVersion != list.orderVersion, !list.isEmpty {
            guard !yearStartsLoading else { return }
            yearStartsLoading = true
            let current = list
            let version = list.orderVersion
            DispatchQueue.global(qos: dense ? .userInitiated : .utility).async {
                var starts: [(Int, Int)] = []
                var months: [(Int, Int, Int)] = []
                var last = Int.min, lastMonth = Int.min
                let calendar = Calendar.current
                for (index, asset) in current.array().enumerated() {
                    guard let date = asset.creationDate else { continue }
                    let parts = calendar.dateComponents([.year, .month], from: date)
                    let year = parts.year ?? 0, month = parts.month ?? 0
                    if year != last { starts.append((index, year)); last = year }
                    if year * 12 + month != lastMonth { months.append((index, year, month)); lastMonth = year * 12 + month }
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.yearStartsLoading = false
                    guard self.list.orderVersion == version else { return }
                    self.yearStarts = starts.map { (flat: $0.0, year: $0.1) }
                    self.monthStarts = months.map { (flat: $0.0, year: $0.1, month: $0.2) }
                    self.shownChipsKey = (-1, 0, 0)
                    self.clearBoundaryChips()   // 같은 자리라도 순서가 바뀌면 다른 달
                    self.yearStartsVersion = version
                    self.updateBoundaryChips()
                }
            }
            return
        }
        guard dense else {
            boundaryChips.values.forEach { $0.removeFromSuperview() }
            boundaryChips.removeAll()
            return
        }
        // 칸 크기를 바꾸는 중에는 숨김 (순정: 흐려졌다가 끝나면 다시 나옴. 바뀌는 중의 자리로 계산하면 엉뚱한 해가 뜸)
        // 칸 크기를 바꾸는 중 (순정): 촘촘한 배치를 그리는 동안은 칩이 사진과 함께 움직이고, 틈 있는 배치로 바뀌면 사라짐
        let zooming = gridLayout.zoom
        let drawn = zoomed?.columns ?? zooming?.columns ?? columns
        if zooming != nil || isPinching {
            guard PhotoGridLayout.isCompact(drawn) else {
                if boundaryChips.values.contains(where: { $0.alpha > 0 }) {
                    UIView.animate(withDuration: 0.15) { self.boundaryChips.values.forEach { $0.alpha = 0 } }
                }
                return
            }
            shownChipsKey = (-1, 0, 0)   // 자리가 프레임마다 달라서 매번 다시
        }
        let zoomScale = zoomed?.scale ?? zooming?.scale ?? 1
        // 그리는 배치의 자리 → 격자 좌표
        let shift = zoomed.map { collectionView.bounds.minY - $0.offset } ?? 0
        // 순정 iOS 27 (시뮬 캡처로 확인):
        //  · 해가 바뀌는 자리마다 칩을 두되, 앞 칩에서 80pt(31칸의 7줄쯤) 넘게 떨어져야 보임
        //    → 한두 장짜리 해가 이어지면 그 첫 해 하나만. 보관함 첫 해에는 칩이 없음
        //  · 해가 줄 가운데서 바뀌어도 칩은 그 줄 왼쪽에
        //  · 화면 위로 지나간 마지막 칩은 제목 밑에 붙어 있다가, 다음 칩이 오면 흐려져 사라짐
        let width = collectionView.bounds.width
        if shownChipsKey.version != list.orderVersion || shownChipsKey.columns != columns || shownChipsKey.width != width {
            if zooming == nil { shownChipsKey = (list.orderVersion, columns, width) }
            shownChips.removeAll()
            // 해 칩 ↔ 달 칩이 바뀔 때만 새로 만듦
            let monthly = drawn < densestColumns
            if chipsByMonth != monthly {
                chipsByMonth = monthly
                boundaryChips.values.forEach { $0.removeFromSuperview() }
                boundaryChips.removeAll()
            }
            var lastY: CGFloat = 0
            // 31칸은 해마다, 15칸은 달마다
            let columns = drawn
            let byMonth = monthly
            let starts: [(flat: Int, year: Int, month: Int)] = byMonth ? monthStarts
                : yearStarts.map { (flat: $0.flat, year: $0.year, month: 0) }
            // 보관함 첫 해에는 칩이 없지만 앨범은 첫 달부터 있음
            for start in starts where start.flat > 0 || !isRoot {
                guard let path = indexPath(forFlat: start.flat) else { continue }
                let column = gridLayout.column(of: path, columns: columns)
                // 그 달·해의 첫 사진이 있는 줄에 바로 (순정 iOS 27.3 캡처: 앨범·보관함, 아이폰 15칸·아이패드 27·61칸)
                let rowFlat = max(0, start.flat - column)
                guard let rowPath = indexPath(forFlat: rowFlat),
                      let frame = zoomed.map({ gridLayout.itemFrame(rowPath, columns: $0.columns, scale: $0.scale) })
                        ?? gridLayout.layoutAttributesForItem(at: rowPath)?.frame else { continue }
                // 순정 PXZoomableInlineHeadersLayout: 칩은 그 달 첫 줄 위에서 8pt 안쪽(headerOffsetY 8),
                // 앞에 남긴 칩의 아래 끝과 이 칩의 위 끝 사이가 50pt 보다 좁으면 뺌 (칩 높이 28 → 위 끝끼리 78)
                let top = frame.minY + 8 + shift
                guard shownChips.isEmpty || top - lastY >= (28 + 50) * zoomScale else { continue }
                lastY = top
                shownChips.append((flat: start.flat, year: start.year, month: start.month, y: top))
            }
        }
        let visible = collectionView.bounds
        let pinY = visible.minY + chipPinTop
        // 붙어 있을 칩: 제자리가 붙는 선보다 위인 마지막 칩
        var sticky: Int?
        for (index, chip) in shownChips.enumerated() {
            if chip.y <= pinY { sticky = index } else { break }
        }
        var keep = Set<Int>()
        let height: CGFloat = 28   // 순정 PXZoomableInlineHeaderView 높이
        for (index, entry) in shownChips.enumerated() {
            // 지나간 칩은 안 보임 (제목 뒤에 겹쳐 남지 않게)
            if let sticky, index < sticky { continue }
            var y = entry.y
            var alpha: CGFloat = 1
            if index == sticky {
                y = pinY
                // 순정 iOS 27.3: 밀려 올라가지 않고, 다음 칩이 다가오면 제자리에서 흐려져 사라짐
                if index + 1 < shownChips.count { alpha = min(1, max(0, (shownChips[index + 1].y - pinY - height) / 12)) }
            }
            guard y + height > visible.minY - 40, y < visible.maxY + 40 else { continue }
            keep.insert(entry.flat)
            let chip = boundaryChips[entry.flat] ?? {
                let label = ChipLabel()
                label.insets = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)   // 순정 좌우 8
                // 순정: Body 글꼴 굵게 + 촘촘한 줄 간격(특성 0x8002), 큰 글씨는 XL 까지. 해·달 같은 글꼴·같은 색
                let font = GridViewController.chipFont
                label.font = font
                label.textColor = .label
                label.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.9)   // 순정 zoomingHeaderTintOpacity
                label.layer.cornerRadius = 10
                label.layer.cornerCurve = .continuous
                label.clipsToBounds = true
                // 순정 날짜 글: 해 "yyyy", 달 "MMM"(홀로 쓰는 꼴) 템플릿, 해와 달 사이 4pt
                let year = GridViewController.chipYear(entry.year)
                if entry.month > 0 {
                    // 순정 iOS 27.3: 해는 옅게, 달만 진하게
                    let text = NSMutableAttributedString(string: year, attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel])
                    // 4pt 는 해의 마지막 글자 뒤에만
                    let last = (year as NSString).rangeOfComposedCharacterSequence(at: max(0, (year as NSString).length - 1))
                    text.addAttribute(.kern, value: 4, range: last)
                    text.append(NSAttributedString(string: GridViewController.chipMonth(entry.year, entry.month),
                                                   attributes: [.font: font, .foregroundColor: UIColor.label]))
                    label.attributedText = text
                } else {
                    label.text = year
                }
                label.sizeToFit()
                label.layer.zPosition = 10
                collectionView.addSubview(label)
                boundaryChips[entry.flat] = label
                return label
            }()
            let frame = CGRect(x: collectionView.safeAreaInsets.left + 15, y: y, width: chip.bounds.width, height: height)
            if chip.frame != frame { chip.frame = frame }
            if zoomed != nil {
                chip.layer.removeAnimation(forKey: "opacity")
                chip.alpha = alpha * opacity
            } else if index == sticky, alpha < 1 {
                chip.layer.removeAnimation(forKey: "opacity")
                chip.alpha = alpha
            } else if chip.alpha < 1 {
                UIView.animate(withDuration: 0.2) { chip.alpha = 1 }
            }
        }
        for (flat, chip) in boundaryChips where !keep.contains(flat) {
            chip.removeFromSuperview()
            boundaryChips[flat] = nil
        }
    }
    private var shownChips: [(flat: Int, year: Int, month: Int, y: CGFloat)] = []

    static let chipFont: UIFont = {
        let traits = UITraitCollection(preferredContentSizeCategory: min(UIApplication.shared.preferredContentSizeCategory, .extraLarge))
        let base = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body, compatibleWith: traits)
        let descriptor = base.withSymbolicTraits([.traitBold, .traitTightLeading]) ?? base
        return UIFont(descriptor: descriptor, size: 0)
    }()

    private static let chipYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("yyyy")
        return f
    }()
    private static let chipMonthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("LLL")   // MMM 의 홀로 쓰는 꼴
        return f
    }()
    static func chipYear(_ year: Int) -> String {
        guard let date = Calendar.current.date(from: DateComponents(year: year, month: 7, day: 1)) else { return "\(year)" }
        return chipYearFormatter.string(from: date)
    }
    static func chipMonth(_ year: Int, _ month: Int) -> String {
        guard let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: 1)) else { return "\(month)" }
        return chipMonthFormatter.string(from: date)
    }
    private var shownChipsKey: (version: Int, columns: Int, width: CGFloat) = (-1, 0, 0)
    private var chipsByMonth = false

    /// 틈 있는 배치로 바뀜: 칩이 서서히 사라짐
    private func fadeBoundaryChips() {
        guard boundaryChips.values.contains(where: { $0.alpha > 0 }) else { return }
        UIView.animate(withDuration: 0.15) { self.boundaryChips.values.forEach { $0.alpha = 0 } }
    }

    private func updateYearChip() {
        // 제목 밑에 붙는 칩도 updateBoundaryChips 가 놓음 (순정: 따로 떠 있는 칩이 아니라 지나간 마지막 칩이 붙음)
        updateBoundaryChips()
        if !yearChip.isHidden { yearChip.isHidden = true }
    }

    private func updateModeBar() {
        guard folder.id == "all", isViewLoaded else { return }
        // 칸 수를 바꾸는 중에는 건드리지 않음 (탭 막대를 숨기고 보이면 화면 전체가 다시 배치돼 1000칸 넘게 다시 그림)
        // 끝나면 commitPinch 가 다시 부름
        if isPinching { return }
        // 아이폰: 시스템 탭 막대가 알아서 줄고 펴짐. 우리 막대는 안 씀 (고르는 중에만 탭 막대를 숨김)
        if usesNativeModeBar {
            // 년·월 보기나 스크롤할 수 없는 짧은 목록: 시스템 탭 막대가 줄어들 일이 없어 [년 | 월 | 전체] 를 붙이면 두 줄이 됨.
            // 순정처럼 한 줄(사진 동그라미 + 년·월·전체 + 검색)인 우리 막대를 씀
            // 사진 아이콘을 누르면(tabsRequested) 보던 화면 그대로 탭 막대로. 다시 스크롤하면 돌아옴
            if !tabsRequested, moments != nil || customBarHold || shortDense {
                showAccessory(false)
                if #available(iOS 18.0, *), let tabs = tabBarController,
                   navigationController?.topViewController === self, !tabs.isTabBarHidden {
                    tabs.setTabBarHidden(true, animated: false)
                }
                if modeBar.isHidden == !selecting { modeBar.isHidden = selecting }
                if !selecting { layoutModeBarFrame() }
                return
            }
            if !modeBar.isHidden { modeBar.isHidden = true }
            if #available(iOS 18.0, *), let tabs = tabBarController,
               navigationController?.topViewController === self, tabs.isTabBarHidden != selecting {
                tabs.setTabBarHidden(selecting, animated: true)
                if isRoot { layoutTitleOverlay() }
            }
            return
        }
        // 고르는 중에는 둘 다 숨기고 선택 막대만 (순정)
        let show = modeBarVisible && !selecting
        modeBar.segmentsOnly = traitCollection.isWide
        // 아이폰에서 막대 ↔ 탭 막대가 서로 바뀔 때는 순정처럼 모양이 이어지게 (사진 아이콘 동그라미가 늘고 줄며)
        if !traitCollection.isWide, !selecting, view.window != nil, !morphing, #available(iOS 18.0, *),
           let tabs = tabBarController, navigationController?.topViewController === self,
           modeBar.isHidden == show, tabs.isTabBarHidden != show {
            if show { morphFromTabs(tabs) } else { morphToTabs(tabs) }
            return
        }
        if morphing { return }
        if modeBar.isHidden == show {
            modeBar.isHidden = !show
        }
        // 탭 막대는 늘 막대와 반대로 (다른 곳에서 탭 막대를 다시 보이게 해도 맞춤). 아이패드는 탭 막대가 위라 그대로
        let hideTabs = traitCollection.isWide ? selecting : (show || selecting)
        if #available(iOS 18.0, *), let tabs = tabBarController,
           navigationController?.topViewController === self, tabs.isTabBarHidden != hideTabs {
            tabs.setTabBarHidden(hideTabs, animated: true)
            if isRoot { layoutTitleOverlay() }
        }
        if show { layoutModeBarFrame() }
    }

    private func layoutModeBarFrame() {
        do {
            let height: CGFloat = traitCollection.isWide ? 44.5 : 48.4
            // 탭 막대가 떠 있든 아니든 같은 자리 (탭 막대 → 막대로 바뀌는 중에 막대가 위로 떠 있지 않게): 창의 아래 여백 기준
            var safeBottom = view.window?.safeAreaInsets.bottom ?? view.safeAreaInsets.bottom
            // iOS 17 은 탭 막대를 숨길 수 없어 그 위에 놓음
            if #unavailable(iOS 18.0) { safeBottom = view.safeAreaInsets.bottom + 4 }
            let narrowBottom = max(safeBottom, 27.7 + 6) - 6.3   // 홈 막대가 있는 아이폰: 34 → 27.7
            let bottom = view.bounds.height - (traitCollection.isWide ? 20 : narrowBottom)   // 순정 아이패드: 화면 끝에서 20
            let wide = traitCollection.isWide
            // 아이패드: 사이드바를 뺀 내용 자리 가운데
            let left = wide ? view.safeAreaInsets.left : 0
            let area = view.bounds.width - left - (wide ? view.safeAreaInsets.right : 0)
            let width = wide ? min(340, area - 32) : view.bounds.width - 27.7 * 2
            let frame = CGRect(x: left + (area - width) / 2, y: bottom - height, width: width, height: height)
            if modeBar.frame != frame { modeBar.frame = frame }
            if view.subviews.last !== modeBar { view.bringSubviewToFront(modeBar) }
        }
    }

    /// [년 | 월 | 전체] 를 누름 (순정): 화면 가운데 사진 한 장이 새 화면의 제자리로 이어지며 모양이 바뀌고,
    /// 나머지는 0.3초 동안 겹쳐 바뀜
    private func switchMode(_ mode: LibraryMode) {
        leaveStrips()
        // 막대 표시는 누르는 순간 이미 바뀌어 있음 → 지금 보이는 화면으로 비교
        let current: LibraryMode = moments?.mode ?? .all
        guard mode != current else { return }
        // 순정: 년·월에서 스크롤하지 않고 전체로 돌아오면 떠날 때 보던 자리 그대로
        if current == .all { savedGridOffset = collectionView.contentOffset }
        restoreGridOffset = (mode == .all && moments?.userScrolled == false) ? savedGridOffset : nil
        // 기준(앵커): 순정 _createAnchorForTransitionToZoomLevel — 지금 화면에서 가장 눈에 띄는 묶음의 사진
        var anchor: (id: String, frame: CGRect)?
        if let m = moments, let card = m.centerCard() {
            anchor = (card.id, m.view.convert(card.frame, to: view))
        } else if let tile = visibleGridTiles().first {
            anchor = (tile.id, tile.frame)
        }
        // 순정: 년에서 월로 돌아가면 년으로 가기 전에 보던 달로
        if current == .months, let id = anchor?.id { lastMonthAnchorID = id }
        if current == .years, mode == .months, let id = lastMonthAnchorID, let a = anchor { anchor = (id, a.frame) }
        // 앞 화면의 사진들 (전체와 오갈 때 같은 사진끼리 짝지어 날아감)
        var oldItems: [(id: String, frame: CGRect, image: UIImage?, radius: CGFloat)] = []
        if let m = moments {
            oldItems = m.visibleCards().map { ($0.id, m.view.convert($0.frame, to: view), $0.cell.image, $0.cell.contentView.layer.cornerRadius) }
        } else {
            oldItems = visibleGridTiles().map { ($0.id, $0.frame, $0.image, 0) }
        }
        let beforeSource: UIView = moments?.view ?? collectionView
        let before = frozenImage(of: beforeSource)
        stockSwitching = true
        setLibraryMode(mode) { [weak self] in
            guard let self else { return }
            self.stockSwitching = false
            self.runStockModeTransition(from: current, to: mode, anchor: anchor, oldItems: oldItems, before: before)
        }
    }

    /// setLibraryMode 의 예전 전용 전환(빨려 들어가기)을 끄고 순정 전환을 씀
    private var stockSwitching = false
    private var modeLink: CADisplayLink?
    private var modeStep: ((CGFloat) -> Void)?
    private var modeEnd: (() -> Void)?
    private var modeStart: CFTimeInterval = 0

    /// 순정 PXCuratedLibraryLayout 단계 전환 (PhotosUICore 디스어셈블):
    ///  - 년↔월 (_PXCuratedLibraryLayoutZoomLevelChangeAnimationHelper): 기준 카드 → 짝 카드로 가는 고른 배율 변환
    ///    (폭 비율, 0.5~2 로 묶음). 사라지는 쪽은 그 변환으로 날아가며 흐려지고(알파 = max(0, 1 − 속도·p)),
    ///    나타나는 쪽은 반대 변환에서 제자리로 오며 짙어짐. 년 화면 자체는 움직이지 않고 흐려지기만 (속도 1.3, 월 1.4)
    ///  - 전체↔년·월 (…ToOrFromAllPhotosAnimationHelper): 카드 화면은 1.25배로 커지며 흐려지고, 격자는 0.8배에서
    ///    커지며 나타남(가운데 기준). 양쪽에 다 있는 사진은 카드 자리 ↔ 격자 칸으로 날아감 (모서리 카드값 ↔ 0)
    ///  - 0.58초 (defaultZoomLevelTransitionAnimationDuration · transitionToOrFromAllPhotosAnimationDuration), 곡선 2 (ease-out)
    private func runStockModeTransition(from old: LibraryMode, to new: LibraryMode,
                                        anchor: (id: String, frame: CGRect)?,
                                        oldItems: [(id: String, frame: CGRect, image: UIImage?, radius: CGFloat)],
                                        before: UIView?) {
        finishModeTransition()
        let duration: CFTimeInterval = 0.58
        // 새 화면을 기준 사진 자리로 맞춤
        view.layoutIfNeeded()
        moments?.view.layoutIfNeeded()
        var newAnchor: CGRect?
        if new == .all {
            instantThumbs = true
            if let offset = restoreGridOffset {
                collectionView.layoutIfNeeded()
                collectionView.setContentOffset(offset, animated: false)
            } else if let id = anchor?.id {
                reveal(assetID: id)
                // 순정: 그 사진이 카드가 있던 높이에 오게 (끝은 넘지 않게)
                if let frame = anchor?.frame, let spot = gridSpot(forAssetID: id) {
                    let inset = collectionView.adjustedContentInset
                    let bottom = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
                    let y = collectionView.contentOffset.y + spot.frame.midY - frame.midY
                    collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: min(bottom, max(-inset.top, y))), animated: false)
                }
            }
            collectionView.layoutIfNeeded()
            instantThumbs = false
            if let id = anchor?.id, let spot = gridSpot(forAssetID: id) {
                newAnchor = spot.frame
            }
        } else if let m = moments, let id = anchor?.id, let at = list.index(ofID: id), let date = list[at].creationDate,
                  let cell = m.focus(id: id, date: date) {
            newAnchor = cell.convert(cell.bounds, to: view)
        }
        if new == .all { titleOverlay.alpha = 0 }
        let newContent: UIView = new == .all ? collectionView : (moments?.view ?? collectionView)
        let c = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        // 화면 한 장은 가운데 기준으로 변환됨
        func scaleAboutCenter(_ k: CGFloat) -> CGAffineTransform { CGAffineTransform(scaleX: k, y: k) }
        // 화면 한 장(가운데 기준 변환)에 A→B 를 맞추는 변환
        func mapping(_ a: CGRect, _ b: CGRect, _ k: CGFloat) -> CGAffineTransform {
            CGAffineTransform(translationX: b.midX - c.x - k * (a.midX - c.x), y: b.midY - c.y - k * (a.midY - c.y)).scaledBy(x: k, y: k)
        }
        func lerp(_ a: CGAffineTransform, _ b: CGAffineTransform, _ p: CGFloat) -> CGAffineTransform {
            CGAffineTransform(a: a.a + (b.a - a.a) * p, b: a.b + (b.b - a.b) * p, c: a.c + (b.c - a.c) * p,
                              d: a.d + (b.d - a.d) * p, tx: a.tx + (b.tx - a.tx) * p, ty: a.ty + (b.ty - a.ty) * p)
        }
        func lerpRect(_ a: CGRect, _ b: CGRect, _ p: CGFloat) -> CGRect {
            CGRect(x: a.minX + (b.minX - a.minX) * p, y: a.minY + (b.minY - a.minY) * p,
                   width: a.width + (b.width - a.width) * p, height: a.height + (b.height - a.height) * p)
        }
        // 앞 화면 그림을 새 화면 위에 얹음 (큰 제목·아래 막대는 그 위)
        if let before {
            view.insertSubview(before, aboveSubview: newContent)
            if titleOverlay.superview === view { view.insertSubview(titleOverlay, aboveSubview: before) }
            view.bringSubviewToFront(modeBar)
        }
        var flyers: [(view: UIImageView, from: CGRect, to: CGRect, r0: CGFloat, r1: CGFloat, hidden: UIView?)] = []
        // 흐려지는 속도: 년↔월은 년 1.3 · 월 1.4 (nonAnchorYears/MonthsFadeSpeed). 전체와 오갈 때는 1 (끝에서 0)
        let toOrFromAll = old == .all || new == .all
        let speedOld: CGFloat = toOrFromAll ? 1 : (old == .years ? 1.3 : 1.4)
        let speedNew: CGFloat = toOrFromAll ? 1 : (new == .years ? 1.3 : 1.4)
        var oldFrom = CGAffineTransform.identity, oldTo = CGAffineTransform.identity
        var newFrom = CGAffineTransform.identity
        if old == .all || new == .all {
            // 전체 ↔ 카드: 카드 쪽 1.25배, 격자 쪽 0.8배 (가운데 기준)
            if old == .all { oldTo = scaleAboutCenter(0.8); newFrom = scaleAboutCenter(1.25) }
            else { oldTo = scaleAboutCenter(1.25); newFrom = scaleAboutCenter(0.8) }
            // 같은 사진끼리: 카드 자리 ↔ 격자 칸
            var newItems: [String: (frame: CGRect, content: UIView, radius: CGFloat)] = [:]
            if new == .all {
                for item in oldItems {
                    guard let spot = gridSpot(forAssetID: item.id) else { continue }
                    newItems[item.id] = (spot.frame, spot.content ?? UIView(), 0)
                }
            } else if let m = moments {
                for card in m.visibleCards() {
                    newItems[card.id] = (m.view.convert(card.frame, to: view), card.cell.contentView, card.cell.contentView.layer.cornerRadius)
                }
            }
            for item in oldItems {
                guard let target = newItems[item.id], let image = item.image,
                      target.frame.intersects(view.bounds) else { continue }
                let flyer = UIImageView(image: image)
                flyer.contentMode = .scaleAspectFill
                flyer.clipsToBounds = true
                flyer.layer.cornerCurve = .continuous
                flyer.frame = item.frame
                flyer.layer.cornerRadius = item.radius
                view.insertSubview(flyer, belowSubview: titleOverlay.superview === view ? titleOverlay : modeBar)
                target.content.alpha = 0
                flyers.append((flyer, item.frame, target.frame, item.radius, target.radius, target.content))
            }
        } else if let a = anchor?.frame, let b = newAnchor, a.width > 0, b.width > 0 {
            // 년 ↔ 월: 기준 카드끼리 맞추는 변환 (배율 0.5~2). 년 화면 자체는 움직이지 않음
            let k = min(2, max(0.5, b.width / a.width))
            if old != .years { oldTo = mapping(a, b, k) }
            if new != .years { newFrom = mapping(b, a, 1 / k) }
        }
        before?.transform = oldFrom
        newContent.transform = newFrom
        newContent.alpha = 0
        // 카드로 가는 동안 밑에 깔린 진짜 격자가 그대로 비치면 사진이 두 겹으로 보임
        let hidesGrid = new != .all
        if hidesGrid { collectionView.alpha = 0 }
        let titleTarget: CGFloat = new == .all ? 1 : titleOverlay.alpha
        modeStep = { [weak self] p in
            guard let self else { return }
            before?.transform = lerp(oldFrom, oldTo, p)
            before?.alpha = max(0, 1 - speedOld * p)
            newContent.transform = lerp(newFrom, .identity, p)
            newContent.alpha = min(1, max(0, 1 - speedNew * (1 - p)))
            if new == .all { self.titleOverlay.alpha = titleTarget * p }
            for f in flyers {
                f.view.frame = lerpRect(f.from, f.to, p)
                f.view.layer.cornerRadius = f.r0 + (f.r1 - f.r0) * p
            }
        }
        modeEnd = { [weak self] in
            before?.removeFromSuperview()
            newContent.transform = .identity
            newContent.alpha = 1
            if hidesGrid { self?.collectionView.alpha = 1 }
            if new == .all { self?.titleOverlay.alpha = 1 }
            for f in flyers {
                f.hidden?.alpha = 1
                f.view.removeFromSuperview()
            }
        }
        modeStart = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(modeTick))
        link.add(to: .main, forMode: .common)
        modeLink = link
        modeDuration = duration
        modeStep?(0)
    }
    private var modeDuration: CFTimeInterval = 0.58

    @objc private func modeTick() {
        let t = min(1, (CACurrentMediaTime() - modeStart) / modeDuration)
        // 순정 PXG 곡선 2: 녹화(60fps)의 움직임이 앞에 몰리고 프레임마다 약 0.85배로 잦아듦 → 튀지 않는 스프링(0.58초)
        let omega = 2 * Double.pi / modeDuration, time = t * modeDuration
        let spring = t >= 1 ? 1 : 1 - (1 + omega * time) * exp(-omega * time)
        modeStep?(CGFloat(spring))
        if t >= 1 { finishModeTransition() }
    }

    private func finishModeTransition() {
        modeLink?.invalidate()
        modeLink = nil
        modeStep?(1)
        modeEnd?()
        modeStep = nil
        modeEnd = nil
    }

    /// CAMediaTimingFunction easeOut (0, 0, 0.58, 1)
    static func easeOut(_ x: CGFloat) -> CGFloat {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        let p1x: CGFloat = 0, p2x: CGFloat = 0.58, p1y: CGFloat = 0, p2y: CGFloat = 1
        func bx(_ t: CGFloat) -> CGFloat { 3 * (1 - t) * (1 - t) * t * p1x + 3 * (1 - t) * t * t * p2x + t * t * t }
        func by(_ t: CGFloat) -> CGFloat { 3 * (1 - t) * (1 - t) * t * p1y + 3 * (1 - t) * t * t * p2y + t * t * t }
        var lo: CGFloat = 0, hi: CGFloat = 1, t = x
        for _ in 0..<24 {
            t = (lo + hi) / 2
            if bx(t) < x { lo = t } else { hi = t }
        }
        return by(t)
    }

    /// 월 → 전체 (순정 녹화 프레임): 카드 사진들이 각자 격자 칸으로 0.3초 동안 줄어들며 들어가고,
    /// 월 화면은 겹쳐 사라지며 격자·큰 제목이 드러남
    private func flyCoversToGrid(_ covers: [(id: String, frame: CGRect, image: UIImage?, radius: CGFloat)],
                                 anchorID: String?, before: UIView?) {
        let duration: TimeInterval = 0.3
        instantThumbs = true
        if let offset = restoreGridOffset {
            collectionView.layoutIfNeeded()
            collectionView.setContentOffset(offset, animated: false)
        } else if let id = anchorID {
            reveal(assetID: id)
        }
        collectionView.layoutIfNeeded()
        instantThumbs = false
        if let before {
            view.insertSubview(before, aboveSubview: collectionView)
            if titleOverlay.superview === view { view.insertSubview(titleOverlay, aboveSubview: before) }
            view.bringSubviewToFront(modeBar)
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveLinear],
                           animations: { before.alpha = 0 }, completion: { _ in before.removeFromSuperview() })
        }
        titleOverlay.alpha = 0
        UIView.animate(withDuration: 0.45, delay: 0.05, options: []) { self.titleOverlay.alpha = 1 }   // 순정 0.05초 뒤 0.45초
        var flights: [(UIImageView, CGRect, UIView)] = []
        for cover in covers {
            guard let spot = gridSpot(forAssetID: cover.id) else { continue }
            let target = spot.frame
            let cellContent = spot.content ?? UIView()
            guard target.intersects(view.bounds), let image = cover.image else { continue }
            let flyer = UIImageView(image: image)
            flyer.contentMode = .scaleAspectFill
            flyer.clipsToBounds = true
            flyer.layer.cornerCurve = .continuous
            flyer.layer.cornerRadius = cover.radius
            flyer.frame = cover.frame
            view.insertSubview(flyer, belowSubview: titleOverlay.superview === view ? titleOverlay : modeBar)
            cellContent.alpha = 0
            flights.append((flyer, target, cellContent))
        }
        guard !flights.isEmpty else { return }
        let anim = UIViewPropertyAnimator(duration: duration, dampingRatio: 1) {
            for (flyer, target, _) in flights {
                flyer.frame = target
                flyer.layer.cornerRadius = 0
            }
        }
        anim.addCompletion { _ in
            for (flyer, _, content) in flights {
                content.alpha = 1
                flyer.removeFromSuperview()
            }
        }
        anim.startAnimation()
    }

    private func morphAnchor(_ anchor: (id: String, frame: CGRect, image: UIImage?, radius: CGFloat)?, before: UIView?,
                             to mode: LibraryMode, from old: LibraryMode = .all) {
        // 순정(녹화 비교):
        //  월 ↔ 전체: 가운데 카드 사진 한 장이 격자 칸 ↔ 카드로 줄고 커지며 날아가고, 나머지는 0.2초 겹쳐 바뀜
        //  년이 끼면: 화면 전체가 그 해 카드 쪽으로 줄어들거나(→년) 카드에서 커져 나옴(년→), 0.35초
        let zoomScreen = mode == .years || old == .years
        let duration: TimeInterval = 0.4   // 순정: 전환마다 23~24프레임
        func fadeBefore(to transform: CGAffineTransform) {
            guard let before else { return }
            // 순서: 새 화면 → 앞 화면 그림 → 큰 제목 → 아래 막대
            view.insertSubview(before, aboveSubview: moments?.view ?? collectionView)
            if titleOverlay.superview === view { view.insertSubview(titleOverlay, aboveSubview: before) }
            view.bringSubviewToFront(modeBar)
            _ = transform
            // 다 사라진 뒤에 치움 (바뀌는 값이 없는 애니메이션은 바로 끝나서, 거기에 치우기를 걸면 겹치기 전에 사라졌음)
            UIView.animate(withDuration: 0.38, delay: 0, options: [.curveEaseInOut],
                           animations: { before.alpha = 0 }, completion: { _ in before.removeFromSuperview() })
        }
        if mode == .all {
            titleOverlay.alpha = 0
            UIView.animate(withDuration: 0.45, delay: 0.05, options: []) { self.titleOverlay.alpha = 1 }   // 순정 0.05초 뒤 0.45초
        }
        guard let anchor, let at = list.index(ofID: anchor.id), let date = list[at].creationDate else {
            fadeBefore(to: .identity)
            return
        }
        // 새 화면에서 그 사진이 갈 자리
        view.layoutIfNeeded()
        moments?.view.layoutIfNeeded()
        var target: CGRect?
        var targetView: UIView?
        var targetRadius: CGFloat = 0
        if mode == .all {
            instantThumbs = true
            if let offset = restoreGridOffset {
                collectionView.layoutIfNeeded()
                collectionView.setContentOffset(offset, animated: false)
            } else {
                reveal(assetID: anchor.id)
            }
            collectionView.layoutIfNeeded()
            instantThumbs = false
            if let spot = gridSpot(forAssetID: anchor.id) {
                target = spot.frame
                targetView = spot.content ?? UIView()
            }
        } else if let m = moments, let cell = m.focus(id: anchor.id, date: date) {
            target = cell.convert(cell.bounds, to: view)
            targetView = cell.contentView
            targetRadius = cell.contentView.layer.cornerRadius
            if cell.image == nil { cell.prefill(anchor.image) }
        }
        guard let target, let targetView else {
            fadeBefore(to: .identity)
            return
        }
        let c = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        func mapping(from a: CGRect, to b: CGRect) -> CGAffineTransform {
            let s = min(3, max(0.3, b.width / max(1, a.width)))
            return CGAffineTransform(translationX: b.midX - c.x - s * (a.midX - c.x), y: b.midY - c.y - s * (a.midY - c.y))
                .scaledBy(x: s, y: s)
        }
        if zoomScreen {
            // 순정(프레임 확대 비교): 전체 ↔ 년은 제자리에서 겹쳐 바뀜. 월 ↔ 년은 새 카드들이 살짝 모였다가 펴짐
            _ = mapping
            fadeBefore(to: .identity)
            let content: UIView? = mode == .all ? collectionView : moments?.view
            if let content, mode != .all, old != .all {
                let k: CGFloat = 0.93
                content.transform = CGAffineTransform(translationX: (1 - k) * (target.midX - c.x), y: (1 - k) * (target.midY - c.y)).scaledBy(x: k, y: k)
                let anim = UIViewPropertyAnimator(duration: duration, dampingRatio: 1) { content.transform = .identity }
                anim.startAnimation()
            }
            return
        }
        // 월 ↔ 전체: 사진 한 장만 날아감
        fadeBefore(to: .identity)
        guard let image = anchor.image else { return }
        let full = uncroppedImage(anchor.id, longSide: max(target.width, target.height, anchor.frame.width, anchor.frame.height), fallback: image)
        let flyer = UIImageView(image: full)
        flyer.contentMode = .scaleAspectFill
        flyer.clipsToBounds = true
        flyer.layer.cornerCurve = .continuous
        flyer.layer.cornerRadius = anchor.radius
        flyer.frame = anchor.frame
        view.insertSubview(flyer, belowSubview: titleOverlay.superview === view ? titleOverlay : modeBar)
        var sameCover = true
        if mode != .all, let cell = targetView.superview as? MomentCell { sameCover = cell.assetID == anchor.id }
        targetView.alpha = 0
        let anim = UIViewPropertyAnimator(duration: duration, dampingRatio: 1) {
            flyer.frame = target
            flyer.layer.cornerRadius = targetRadius
        }
        // 뒤쪽에 도착 칸(글자·그림자·다른 대표 사진)이 서서히 겹쳐 드러남
        anim.addAnimations({ flyer.alpha = sameCover ? 1 : 0; targetView.alpha = 1 }, delayFactor: 0.4)
        anim.addCompletion { _ in
            targetView.alpha = 1
            flyer.removeFromSuperview()
        }
        anim.startAnimation()
    }


    private func setLibraryMode(_ mode: LibraryMode, month: Int? = nil, onShown: (() -> Void)? = nil) {
        if mode == .all, moments != nil, usesNativeModeBar { customBarHold = true }
        tabsRequested = false
        modeBar.mode = mode
        // 여기서만 맞춤. 스크롤 프레임마다 되돌리면 미끄러지는 동안 누른 '월' 이 지워짐
        if usesNativeModeBar { accessorySegments.selectedSegmentIndex = mode.rawValue }
        defer { setNeedsStatusBarAppearanceUpdate() }
        // 카드가 바뀌는 중간에 잰 막대 밝기가 남지 않게, 자리 잡은 뒤 다시 맞춤
        for delay in [0.15, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.updateBarShade() }
        }
        // 년·월 화면 뒤에 가려진 격자를 VoiceOver 가 읽지 않게
        collectionView.accessibilityElementsHidden = mode != .all
        if mode == .all {
            instantThumbs = true
            defer {
                collectionView.layoutIfNeeded()
                instantThumbs = false
            }
            moments?.willMove(toParent: nil)
            moments?.view.removeFromSuperview()
            moments?.removeFromParent()
            moments = nil
            titleOverlay.isHidden = false
            fadeNavButtons(hidden: false)
            updateModeBar()
            if view.window != nil { styleBarOverCover(true) }
            onShown?()
            return
        }
        // 전체에서 월로 (순정): 격자에 보이던 사진이 그날 카드로 빨려 들어감. 지금 보이는 칸을 적어 둠
        let fromGrid = (moments == nil && mode == .months && month == nil && !stockSwitching) ? visibleGridTiles() : nil
        let child: MomentsViewController
        if let existing = moments {
            child = existing
        } else {
            child = MomentsViewController(mode: mode)
            child.onDrag = { [weak self] in
                guard let self, self.tabsRequested else { return }
                self.tabsRequested = false
                self.updateModeBar()
            }
            child.onScroll = { [weak self] in self?.updateBarShade() }
            child.onPickYear = { [weak self] month in self?.setLibraryMode(.months, month: month) }
            child.onPickDay = { [weak self] id, frame, image, radius in self?.openDay(id, from: frame, image: image, radius: radius) }
            addChild(child)
            child.view.frame = view.bounds
            child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.insertSubview(child.view, belowSubview: modeBar)
            child.didMove(toParent: self)
            moments = child
        }
        // 순정 년·월 보기에는 큰 제목·위 버튼이 없음 (서서히 사라짐)
        if !titleOverlay.isHidden {
            UIView.animate(withDuration: 0.1, animations: { self.titleOverlay.alpha = 0 }, completion: { _ in   // 순정 녹화: 0.1초 안에 사라짐
                if self.moments != nil { self.titleOverlay.isHidden = true }
                self.titleOverlay.alpha = 1
            })
        }
        fadeNavButtons(hidden: true)
        if isPadWide { styleBarOverCover(true) }   // 사진 위가 아니므로 위 탭 막대를 밝은 유리로
        updateModeBar()
        let version = list.orderVersion
        if let fromGrid { child.view.alpha = 0 }
        if let data = momentsData, momentsVersion == version {
            child.show(data, mode: mode, scrollToMonth: month)
            if let fromGrid { suckIntoMonths(child, fromGrid) }
            onShown?()
            return
        }
        let current = list
        DispatchQueue.global(qos: .userInitiated).async {
            let data = MomentsData.build(Self.oldestFirst(current))
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.momentsData = data
                self.momentsVersion = version
                if self.moments === child {
                    child.show(data, mode: child === self.moments ? self.modeBar.mode : mode, scrollToMonth: month)
                    if let fromGrid { self.suckIntoMonths(child, fromGrid) }
                    onShown?()
                }
                self.refineMomentCovers(data, version: version)
            }
        }
    }

    /// 년·월 화면은 정렬과 상관없이 늘 찍은 날짜 순 (오래된 것이 위)
    private static func oldestFirst(_ list: AssetList) -> [PHAsset] {
        let old = Date.distantPast
        return list.array().map { ($0, $0.creationDate ?? old) }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// 년·월 화면을 보는 중에 보관함이 바뀜: 보던 자리 그대로 새 자료로
    private func refreshMomentsIfShown() {
        guard let child = moments, momentsVersion != list.orderVersion else { return }
        let version = list.orderVersion, current = list
        DispatchQueue.global(qos: .userInitiated).async {
            let data = MomentsData.build(Self.oldestFirst(current))
            DispatchQueue.main.async { [weak self] in
                guard let self, self.moments === child, self.list.orderVersion == version else { return }
                self.momentsData = data
                self.momentsVersion = version
                child.updateCovers(data)
                self.refineMomentCovers(data, version: version)
            }
        }
    }

    /// 순정 대표 사진(하이라이트 큐레이션)으로 카드 사진을 바꿈. 뒤에서 계산
    private var coversRefinedVersion = -1
    private func refineMomentCovers(_ data: MomentsData, version: Int) {
        guard coversRefinedVersion != version else { return }
        coversRefinedVersion = version
        let current = list
        DispatchQueue.global(qos: .utility).async {
            let ids = Set(current.array().map(\.localIdentifier))
            // 순정 달 화면 자료를 그대로. 못 받으면 하이라이트 대표 사진만
            let began = CACurrentMediaTime()
            let stock = MomentsData.withStockMonths(data, ids: ids)
            let refined = stock ?? MomentsData.withCuratedCovers(data, ids: ids)
            #if DEBUG
            NSLog("GALDBG covers stock %d months %d of %d in %.1fs", stock == nil ? 0 : 1, refined.months.count, data.months.count, CACurrentMediaTime() - began)
            #else
            _ = began
            #endif
            DispatchQueue.main.async { [weak self] in
                guard let self, self.momentsVersion == version else { return }
                self.momentsData = refined
                self.moments?.updateCovers(refined)
            }
        }
    }

    /// 보관함을 띄우면 년·월 자료와 순정 대표 사진을 미리 만들어 둠 (전환 때 사진이 제자리에서 날아가게)
    private func prepareMomentsData() {
        guard isRoot, folder.id == "all", momentsData == nil || momentsVersion != list.orderVersion else {
            if let data = momentsData { refineMomentCovers(data, version: momentsVersion) }
            return
        }
        let version = list.orderVersion
        let current = list
        DispatchQueue.global(qos: .utility).async {
            let data = MomentsData.build(Self.oldestFirst(current))
            DispatchQueue.main.async { [weak self] in
                guard let self, self.list.orderVersion == version else { return }
                if self.momentsVersion != version {
                    self.momentsData = data
                    self.momentsVersion = version
                }
                if let data = self.momentsData { self.refineMomentCovers(data, version: version) }
            }
        }
    }

    private func presentSearch() {
        // 탭 막대에 검색 탭이 있으면 그 탭으로 (순정처럼 같은 검색 화면)
        if let tabs = tabBarController,
           let index = tabs.viewControllers?.firstIndex(where: { ($0 as? UINavigationController)?.viewControllers.first is SearchViewController }) {
            tabs.selectedIndex = index
            return
        }
        if #available(iOS 26.0, *), let tabs = tabBarController, let search = tabs.tabs.first(where: { $0 is UISearchTab }) {
            tabs.selectedTab = search
            return
        }
        let search = SearchViewController()
        search.onOpenFolder = { [weak self] id in self?.openFolderFromSearch(id) }
        if traitCollection.userInterfaceIdiom == .pad {
            search.homeStatusStyle = preferredStatusBarStyle
            search.onCover = { [weak self] on in self?.hideBarsForSearch(on) }
        }
        SearchViewController.present(search, from: self)
    }

    /// 순정 아이패드: 검색창이 펼쳐지면 사진은 그대로 두고 제목·탭 막대·단추만 사라짐
    private func hideBarsForSearch(_ on: Bool) {
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.navigationController?.navigationBar.alpha = on ? 0 : 1
            if self.isRoot { self.titleOverlay.alpha = on ? 0 : 1 }
            self.floatingTabBars().forEach { $0.alpha = on ? 0 : 1 }
        }
    }

    /// 아이패드의 떠 있는 탭 막대는 UITabBar 밖에 있어 따로 찾음
    private func floatingTabBars() -> [UIView] {
        guard let tabs = tabBarController else { return [] }
        var queue: [UIView] = tabs.view.subviews, found: [UIView] = []
        while let next = queue.popLast() {
            if NSStringFromClass(type(of: next)).contains("FloatingTabBar") {
                found.append(next)
            } else if !(next is UICollectionView) {
                queue += next.subviews
            }
        }
        return found
    }

    /// 검색에서 앨범을 고름: 앨범 탭으로 가서 그 앨범을 엶
    private func openFolderFromSearch(_ id: String) {
        guard let folder = Library.shared.snapshot.folders.first(where: { $0.id == id }),
              !Library.shared.snapshot.hiddenIDs.contains(id), let tabs = tabBarController,
              let albums = tabs.tabNavigations.first(where: { $0.viewControllers.first is FoldersViewController }) else { return }
        tabs.select(navigation: albums)
        albums.popToRootViewController(animated: false)
        albums.pushViewController(GridViewController(folder: folder), animated: true)
    }

    /// 월 보기에서 날짜를 누름 → 전체 보기(3칸)에서 그날로
    /// 날아가는 사진용 그림: 잘리지 않은 원본 비율 (격자 썸네일은 정사각형으로 잘려 있어 큰 카드로 커지면 양옆이 잘려 보임).
    /// 사진 앱 캐시에서 바로 받음. 못 받으면 fallback
    private func uncroppedImage(_ id: String, longSide: CGFloat, fallback: UIImage?) -> UIImage? {
        guard let at = list.index(ofID: id) else { return fallback }
        let asset = list[at]
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        let scale = traitCollection.displayScale
        let w = CGFloat(max(1, asset.pixelWidth)), h = CGFloat(max(1, asset.pixelHeight))
        let k = longSide * scale / max(w, h)
        var result: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: w * k, height: h * k),
                                              contentMode: .aspectFit, options: options) { image, _ in
            if let image { result = image }
        }
        return result ?? fallback
    }

    /// 화면 한 장을 그림으로 굳혀 둠 (snapshotView 는 원본을 실시간으로 비춰서, 원본을 치우면 같이 비어 겹쳐 바뀌지 않았음)
    private func frozenImage(of source: UIView) -> UIView? {
        guard source.bounds.width > 0, source.bounds.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = true
        // 원점은 0 으로. 스크롤 위치(사진이 많으면 수십만 pt)를 원점으로 쓰면 그림이 새까맣게 나옴
        let began = CACurrentMediaTime()
        let image = UIGraphicsImageRenderer(size: source.bounds.size, format: format).image { context in
            (view.backgroundColor ?? .systemBackground).setFill()
            context.fill(CGRect(origin: .zero, size: source.bounds.size))
            // 격자는 통째로 찍으면(drawHierarchy) 스크롤이 먼 자리에서 새까맣게 나옴
            // → 판으로 그리는 중이면 그 판만, 아니면 보이는 칸을 레이어로 직접 그림
            if source === collectionView, let metal = metalView, !metal.isHidden {
                let at = metal.convert(metal.bounds, to: source).offsetBy(dx: -source.bounds.minX, dy: -source.bounds.minY)
                metal.drawHierarchy(in: at, afterScreenUpdates: false)
            } else if source === collectionView {
                let cg = context.cgContext
                for cell in collectionView.visibleCells where !cell.isHidden && cell.frame.intersects(source.bounds) {
                    cg.saveGState()
                    cg.translateBy(x: cell.frame.minX - source.bounds.minX, y: cell.frame.minY - source.bounds.minY)
                    cell.layer.render(in: cg)
                    cg.restoreGState()
                }
            } else {
                source.drawHierarchy(in: CGRect(origin: .zero, size: source.bounds.size), afterScreenUpdates: false)
            }
        }
        #if DEBUG
        NSLog("GALDBG frozen %@ %.1fms", String(describing: type(of: source)), (CACurrentMediaTime() - began) * 1000)
        #endif
        let v = UIImageView(image: image)
        v.frame = source.convert(source.bounds, to: view)
        return v
    }

    /// 오른쪽 위 [필터][선택]을 0.2초 겹쳐 바꿈 (그냥 숨기면 탭 순간 툭 튐)
    private func fadeNavButtons(hidden: Bool) {
        guard let items = navigationItem.rightBarButtonItems, items.contains(where: { $0.isHidden != hidden }) else { return }
        if hidden, let bar = navigationController?.navigationBar, let host = navigationController?.view, view.window != nil {
            // 사라질 때: 지금 버튼 모습을 그림으로 얹고 통째로 흐려짐 (그냥 바꾸면 글자만 툭 빠지고 빈 동그라미가 남았음)
            let format = UIGraphicsImageRendererFormat.preferred()
            format.opaque = false
            let image = UIGraphicsImageRenderer(bounds: bar.bounds, format: format).image { _ in
                bar.drawHierarchy(in: bar.bounds, afterScreenUpdates: false)
            }
            let shot = UIImageView(image: image)
            shot.frame = bar.convert(bar.bounds, to: host)
            shot.isUserInteractionEnabled = false
            host.addSubview(shot)
            items.forEach { $0.isHidden = true }
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseInOut],
                           animations: { shot.alpha = 0 }, completion: { _ in shot.removeFromSuperview() })
        } else if let bar = navigationController?.navigationBar, view.window != nil {
            UIView.transition(with: bar, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                items.forEach { $0.isHidden = hidden }
                bar.layoutIfNeeded()
            }
        } else {
            items.forEach { $0.isHidden = hidden }
        }
    }

    private struct GridTile { let id: String; let frame: CGRect; let image: UIImage?; let day: [Int] }

    /// 지금 화면에 보이는 격자 칸들 (사진 id, 화면 자리, 그림). 가운데 칸이 맨 앞
    private func visibleGridTiles() -> [GridTile] {
        guard collectionView != nil else { return [] }
        let mid = CGPoint(x: collectionView.bounds.midX, y: collectionView.bounds.midY)
        return collectionView.indexPathsForVisibleItems.compactMap { path -> (GridTile, CGFloat)? in
            guard let cell = collectionView.cellForItem(at: path) as? AssetCell, let id = cell.assetID else { return nil }
            let frame = cell.convert(cell.bounds, to: view)
            guard frame.intersects(view.bounds) else { return nil }
            let c = cell.convert(CGPoint(x: cell.bounds.midX, y: cell.bounds.midY), to: collectionView)
            let date = list[flatIndex(path)].creationDate ?? Date()
            let d = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return (GridTile(id: id, frame: frame, image: cell.imageView.image, day: [d.year ?? 0, d.month ?? 0, d.day ?? 0]),
                    hypot(c.x - mid.x, c.y - mid.y))
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// 전체 → 월 (순정): 보던 사진이 있는 달을 가운데에 놓고, 격자에 보이던 사진은 그날 카드로 커지며 날아감.
    /// 나머지는 0.3초 동안 겹쳐 바뀜
    private func suckIntoMonths(_ child: MomentsViewController, _ tiles: [GridTile]) {
        // 지금 보이는 격자를 사진으로 찍어 새 화면 위에 얹음
        let gridShot = frozenImage(of: collectionView)
        if let gridShot {
            view.insertSubview(gridShot, aboveSubview: child.view)
            // 큰 제목은 그림 위에 두고 같이 서서히 사라짐
            if titleOverlay.superview === view { view.bringSubviewToFront(titleOverlay); view.bringSubviewToFront(modeBar) }
        }
        // 막대가 바뀌며 생긴 여백 변화까지 먼저 다 반영 (안 그러면 날아갈 자리를 잰 뒤 월 화면이 몇 pt 움직여 착지가 어긋남)
        view.layoutIfNeeded()
        child.view.layoutIfNeeded()
        // 보던 사진(화면 가운데)이 있는 날 칸을 가운데로
        if let center = tiles.first {
            child.centerDay(year: center.day[0], month: center.day[1], day: center.day[2])
        }
        // 날 칸마다: 그 대표 사진이 격자에 보였으면 그 칸에서, 아니면 같은 날 사진 중 가운데에 가까운 칸에서 날아감
        let byID = Dictionary(tiles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var byDay: [[Int]: GridTile] = [:]
        for tile in tiles where byDay[tile.day] == nil { byDay[tile.day] = tile }
        var flights: [(UIImageView, CGRect, MomentCell)] = []
        // 순정(녹화 비교): 카드의 대표 사진이 격자에 보이고 있을 때만 그 칸에서 카드로 커지며 들어감.
        // 격자에 없던 카드는 제자리에서 나타나기만 함
        _ = byDay
        for cover in child.visibleCovers() {
            guard let tile = byID[cover.id],
                  let image = uncroppedImage(tile.id, longSide: max(cover.frame.width, cover.frame.height), fallback: tile.image ?? cover.cell.image)
            else { continue }
            let flyer = UIImageView(image: image)
            flyer.contentMode = .scaleAspectFill
            flyer.clipsToBounds = true
            flyer.layer.cornerCurve = .continuous
            flyer.frame = tile.frame
            view.insertSubview(flyer, belowSubview: modeBar)
            cover.cell.prefill(image)
            cover.cell.contentView.alpha = 0
            flights.append((flyer, cover.frame, cover.cell))
        }
        // 새 화면은 처음부터 선명하게, 위에 얹은 격자 사진만 커지며 빨리 사라짐
        // (둘 다 반투명이면 흰 바탕이 비쳐 칸이 모두 깜빡였음)
        child.view.alpha = 1
        if let gridShot {
            UIView.animate(withDuration: 0.2, delay: 0.05, options: [.curveLinear], animations: { gridShot.alpha = 0 },
                           completion: { _ in gridShot.removeFromSuperview() })
        }
        // 순정 녹화: 누른 뒤 약 0.3초에 착지
        let anim = UIViewPropertyAnimator(duration: 0.3, dampingRatio: 1) {
            for (flyer, target, cell) in flights {
                flyer.frame = target
                flyer.layer.cornerRadius = cell.contentView.layer.cornerRadius
            }
        }
        // 날아가는 뒤쪽 절반에 카드(대표 사진·날짜 글자·그림자)가 서서히 겹쳐 드러남.
        // 날아간 사진과 대표 사진이 다르거나 글자가 있어도 착지 순간 툭 바뀌지 않게
        anim.addAnimations({
            for (flyer, _, cell) in flights {
                cell.contentView.alpha = 1
                flyer.alpha = 0
            }
        }, delayFactor: 0.4)
        anim.addCompletion { _ in
            for (flyer, _, cell) in flights {
                cell.contentView.alpha = 1
                flyer.removeFromSuperview()
            }
        }
        anim.startAnimation()
    }

    /// 격자에서 그 사진 칸의 화면 자리. Metal 줄 모드엔 셀이 없어서 배치에서 계산 (셀이 있으면 그 내용 판도)
    private func gridSpot(forAssetID id: String) -> (frame: CGRect, content: UIView?)? {
        guard let path = indexPath(forAssetID: id) else { return nil }
        collectionView.layoutIfNeeded()
        if let cell = collectionView.cellForItem(at: path) {
            return (cell.convert(cell.bounds, to: view), cell.contentView)
        }
        guard let frame = gridLayout.layoutAttributesForItem(at: path)?.frame else { return nil }
        return (collectionView.convert(frame, to: view), nil)
    }

    /// 월 보기에서 날 칸을 누름 (순정): 그 사진이 줄어들며 3칸 격자의 제자리로 날아가고, 월 화면은 겹쳐 사라짐
    private func openDay(_ id: String, from frame: CGRect = .zero, image: UIImage? = nil, radius: CGFloat = 0) {
        // 단계 전환이 덜 끝났는데 카드를 누르면 먼저 마침 (밑의 격자를 감춰 둔 채로 열리지 않게)
        finishModeTransition()
        let monthsSnapshot = moments?.view.snapshotView(afterScreenUpdates: false)
        setLibraryMode(.all)
        // 1·3·5칸은 그대로, 15·31칸이었으면 5칸
        if ![1, 3, 5].contains(columns) { setColumnsDirectly(5) }
        reveal(assetID: id)
        updateModeBar()
        guard frame.width > 0, let image, let spot = gridSpot(forAssetID: id) else { return }
        let target = spot.frame
        let cell = spot.content ?? UIView()
        // 월 화면을 위에 얹고 사라지게
        if let monthsSnapshot {
            monthsSnapshot.frame = view.bounds
            view.addSubview(monthsSnapshot)
            UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseOut]) {
                monthsSnapshot.alpha = 0
            } completion: { _ in monthsSnapshot.removeFromSuperview() }
        }
        // 누른 사진은 그 위에서 제자리로 날아감
        let flyer = UIImageView(image: image)
        flyer.contentMode = .scaleAspectFill
        flyer.clipsToBounds = true
        flyer.layer.cornerRadius = radius
        flyer.layer.cornerCurve = .continuous
        flyer.frame = frame
        view.addSubview(flyer)
        cell.alpha = 0
        let anim = UIViewPropertyAnimator(duration: 0.34, dampingRatio: 0.88) {
            flyer.frame = target
            flyer.layer.cornerRadius = 0
        }
        anim.addCompletion { _ in
            cell.alpha = 1
            flyer.removeFromSuperview()
        }
        anim.startAnimation()
    }

    /// 아래 막대의 보관함 아이콘 → 보통 칸으로 돌아가고 탭 막대가 다시 보임
    /// [년 | 월 | 전체] 옆 사진 아이콘 (순정 iOS 27): 보던 자리 그대로 막대만 탭 막대로 바뀜.
    /// 다시 손으로 스크롤하면 [년 | 월 | 전체] 가 돌아옴
    private func leaveDense() {
        // 년·월 보기면 그 화면 그대로 (순정). 손으로 스크롤하면 moments.onDrag 가 막대를 되돌림
        customBarHold = false
        tabsRequested = true
        updateModeBar()
    }

    /// 사진 아이콘을 눌러 탭 막대를 불러낸 상태 (다음 손 스크롤까지)
    private var tabsRequested = false {
        didSet {
            guard tabsRequested != oldValue, usesNativeModeBar, #available(iOS 26.0, *), let tabs = tabBarController else { return }
            // 스크롤하다 년·월로 왔으면 시스템 막대가 동그라미로 줄어든 채라, 부르는 동안은 줄지 않게 해서 펴짐
            tabs.tabBarMinimizeBehavior = tabsRequested ? .never : awayFromLatest
        }
    }

    /// 최신 쪽 끝에서 멀어지는 방향으로 넘길 때 탭 막대가 줄어듦 (최신순이면 최신이 맨 위라 아래로)
    @available(iOS 26.0, *)
    private var awayFromLatest: UITabBarController.MinimizeBehavior { newestFirst ? .onScrollDown : .onScrollUp }

    /// 막대 ↔ 탭 막대 모양이 바뀌는 중
    private var morphing = false

    /// 탭 막대의 왼쪽 캡슐(보관함·앨범·미분류)과 오른쪽 검색 동그라미 자리를 막대 좌표로.
    /// 시스템 탭 막대 안을 훑어 모양으로 찾음. 못 찾으면 막대 자리를 조금 키운 것
    @available(iOS 18.0, *)
    private func tabShapes(_ tabs: UITabBarController) -> (capsule: CGRect, search: CGRect?) {
        let bar = tabs.tabBar
        var best: CGRect?
        var round: CGRect?
        func scan(_ v: UIView, _ depth: Int) {
            guard depth < 6 else { return }
            for s in v.subviews where !s.isHidden && s.alpha > 0.01 {
                let f = s.convert(s.bounds, to: modeBar)
                if f.height >= 44, f.height <= 80 {
                    if f.width > f.height * 2.5, f.width < bar.bounds.width - 40 {
                        if best == nil || f.width > best!.width { best = f }
                    } else if abs(f.width - f.height) < 2, f.minX > bar.bounds.width / 2 - modeBar.frame.minX {
                        if round == nil || f.width > round!.width { round = f }
                    }
                }
                scan(s, depth + 1)
            }
        }
        scan(bar, 0)
        let h = modeBar.bounds.height
        return (best ?? CGRect(x: 4, y: -3, width: modeBar.bounds.width - h - 20, height: h + 6), round)
    }

    @available(iOS 18.0, *)
    private func morphToTabs(_ tabs: UITabBarController) {
        morphing = true
        // 탭 막대를 제자리에 거의 투명하게 미리 놓음. 유리는 처음 보일 때 하얗게 떴다 맑아지는데(0.07초쯤),
        // 그걸 늘어나는 동안 안 보이게 끝내 두고, 바꿔 끼울 때는 이미 맑은 유리가 나오게
        tabs.setTabBarHidden(false, animated: false)
        tabs.tabBar.layoutIfNeeded()
        let shapes = tabShapes(tabs)
        // 투명도로 숨기면 유리가 하얗게 떠 보임. 대신 1pt 만 남기고 가려 두어 유리가 미리 그려져 있게
        let peek = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        peek.backgroundColor = .black
        tabs.tabBar.mask = peek
        modeBar.morphToTabs(target: shapes.capsule, searchTarget: shapes.search, swap: { [weak self] in
            // 같은 자리·모양이 된 그 프레임에 통째로 바꿔 끼움 (겹쳐 흐리게 바꾸면 둘 다 비쳐 깜빡임)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tabs.tabBar.mask = nil
            self?.modeBar.isHidden = true
            CATransaction.commit()
        }, done: { [weak self] in
            guard let self else { return }
            tabs.tabBar.mask = nil
            self.modeBar.isHidden = true
            self.modeBar.endMorph()
            self.modeBar.setNeedsLayout()
            self.morphing = false
            if self.isRoot { self.layoutTitleOverlay() }
            self.updateModeBar()
        })
    }

    @available(iOS 18.0, *)
    private func morphFromTabs(_ tabs: UITabBarController) {
        morphing = true
        modeBar.isHidden = false
        layoutModeBarFrame()
        modeBar.layoutIfNeeded()
        let shapes = tabShapes(tabs)
        // 같은 모양의 동그라미를 그 자리에 놓은 그 프레임에 진짜 탭 막대를 뺌 (흐리게 빼면 깜빡임)
        // 같은 모양의 캡슐을 그 자리에 놓은 그 프레임에 진짜 탭 막대를 뺌
        modeBar.morphFromTabs(from: shapes.capsule, searchFrom: shapes.search)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tabs.setTabBarHidden(true, animated: false)
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak self] in
            guard let self else { return }
            self.morphing = false
            if self.isRoot { self.layoutTitleOverlay() }
            self.updateModeBar()
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        scrollingByItself = false
        // 칸 바꾸기가 끝나 가는 중에 스크롤하면 고정된 표지 그림을 치움 (진짜 표지만 스크롤을 따라감)
        // (사진 정리 앱) 열리고 아직 스크롤 안 했거나 위쪽 막대에서 시작한 아래로 끌기: 스크롤 대신 앨범 닫기.
        // 확대 전환의 끌어 닫기는 맨 위일 때만 받아서, 맨 아래에서 열린 긴 앨범은 여기서 직접 닫음
        if scrollView === collectionView, GridViewController.pullCloseFromTopBar, !isRoot, !selecting, !isPinching,
           let nav = navigationController, nav.viewControllers.count > 1, nav.topViewController === self {
            let pan = scrollView.panGestureRecognizer
            // 확대 전환이 끌기를 받았으면 panShouldClose 가 스크롤을 막아 여기까지 오지 않음.
            // 갑자기 빠르게 끌면 확대 전환이 못 받으므로(iOS 17 은 늘) 그때는 바로 닫음
            if nav.transitionCoordinator == nil, isPullToClose(pan) {
                pan.isEnabled = false
                pan.isEnabled = true
                nav.popViewController(animated: true)
                return
            }
        }
        if scrollView === collectionView { userScrolledSinceOpen = true }
        #if DEBUG
        if scrollView === collectionView { hitchStart() }
        #endif
        if customBarHold, scrollView === collectionView {
            customBarHold = false
            updateModeBar()
            syncAccessoryWithTabBar()
        }
        guard tabsRequested else { return }
        tabsRequested = false
        updateModeBar()
    }

    /// 아래로 끌어 앨범을 닫는 끌기인지 (맨 위이거나, 열고 아직 스크롤하지 않았거나, 위쪽 막대에서 시작)
    private func isPullToClose(_ pan: UIPanGestureRecognizer) -> Bool {
        guard ZoomGesture.isDownward(pan.velocity(in: view)) else { return false }
        let atTop = collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 1
        return atTop || !userScrolledSinceOpen || pan.location(in: view).y <= topBarZone + 40
    }

    /// 확대 전환이 끌어 닫기를 받아들인 때
    private var zoomDismissAcceptedAt: CFTimeInterval = 0

    /// 스크롤 대신 확대 전환의 끌어 닫기에 맡길지 (확대 전환이 이 끌기를 받았을 때만)
    private func panShouldClose(_ pan: UIPanGestureRecognizer) -> Bool {
        guard CACurrentMediaTime() - zoomDismissAcceptedAt < 0.5, GridViewController.pullCloseFromTopBar, !isRoot, !selecting, !isPinching,
              let nav = navigationController, nav.viewControllers.count > 1, nav.topViewController === self else { return false }
        return isPullToClose(pan)
    }

    /// 보관함 칸 수를 기억. 순정 아이패드는 촘촘한 칸이면 그 전 칸 수를 그대로 둠
    private func saveRootColumns(_ value: Int) {
        if traitCollection.userInterfaceIdiom == .pad, PhotoGridLayout.isCompact(value) { return }
        Prefs.gridColumns = value
    }

    private func setColumnsDirectly(_ value: Int) {
        guard levels.contains(value), value != columns else { return }
        finishPinchNow()
        columns = value
        // 보던 자리에 머묾: 최신 끝이면 끝에, 아니면 화면 한가운데 사진이 그대로 (순정)
        let wasAtLatest = isRoot && isAtLatest
        let anchor = zoomAnchor()
        gridLayout.columns = value
        if isRoot { saveRootColumns(value) } else { savedAlbumColumns = value }
        updateThumbSize()
        reloadKeepingSelection()
        collectionView.layoutIfNeeded()
        alignShortContent()
        if wasAtLatest { scrollToLatest() } else { scroll(to: anchor) }
        updateYearChip()
    }

    /// 들어 있는 사진은 그대로고 모양만 바뀔 때 다시 그림 (reloadData 는 고른 것을 잊어버려서 다시 고름)
    private func reloadKeepingSelection() {
        let picked = collectionView.indexPathsForSelectedItems ?? []
        collectionView.reloadData()
        for path in picked { collectionView.selectItem(at: path, animated: false, scrollPosition: []) }
    }

    /// 화면 맨 위에 다 보이는 첫 사진
    private func topVisibleItem() -> IndexPath? {
        let top = collectionView.contentOffset.y + collectionView.adjustedContentInset.top - 1
        return collectionView.indexPathsForVisibleItems
            .compactMap { path in gridLayout.layoutAttributesForItem(at: path).map { (path, $0.frame.minY) } }
            .filter { $0.1 >= top }
            .min { ($0.1, $0.0) < ($1.1, $1.0) }?.0
    }

    /// 칸 수를 바꿔도 그대로 둘 자리: 사진, 그 사진 안의 세로 비율, 화면에서의 높이.
    /// 순정: 화면 한가운데가 닿은 곳. 마지막 사진이 보이면 그 아래끝. (앨범 맨 위에서는 맨 위 그대로 = nil)
    private func zoomAnchor() -> (path: IndexPath, part: CGFloat, y: CGFloat)? {
        let bounds = collectionView.bounds
        if !isRoot, bounds.minY <= -collectionView.adjustedContentInset.top + 1 { return nil }
        if isRoot, let last = indexPath(forFlat: list.count - 1), let frame = gridLayout.layoutAttributesForItem(at: last)?.frame,
           frame.intersects(bounds) {
            return (last, 1, frame.maxY - bounds.minY)
        }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        guard let path = gridLayout.itemIndexPath(at: center) ?? nearestItem(to: center),
              let frame = gridLayout.layoutAttributesForItem(at: path)?.frame, frame.height > 0 else { return nil }
        return (path, min(1, max(0, (center.y - frame.minY) / frame.height)), center.y - bounds.minY)
    }

    private func scroll(to anchor: (path: IndexPath, part: CGFloat, y: CGFloat)?) {
        let inset = collectionView.adjustedContentInset
        var y = -inset.top
        if let anchor {
            guard let frame = gridLayout.layoutAttributesForItem(at: anchor.path)?.frame else { return }
            let maxOffset = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
            y = min(max(-inset.top, frame.minY + frame.height * anchor.part - anchor.y), maxOffset)
        }
        // 목록이 짧아지면 UIKit 이 자리 보정 애니메이션을 걸어 둠. 그냥 넣으면 그것이 다시 덮어써서 맨 위로 감
        collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: y), animated: false)
    }

    /// 사진이 제목 아래에 다 들어옴: 순정처럼 검은 제목, 그 밑에서부터 사진
    private var startsBelowTitle = false {
        didSet { if startsBelowTitle != oldValue { updateTitleOverlay() } }
    }

    /// 순정: 맨 위로 올리면 첫 줄이 제목 바로 아래에서 시작함 (흰 바탕에 검은 제목). 사진이 한 화면보다 적어도 같음
    private func alignShortContent() {
        guard isRoot, collectionView != nil else { return }
        let title = titleOverlay.titleCenterY + 47   // 순정 캡처: 첫 줄 윗변이 화면 위에서 133.5pt
        let top = list.isEmpty || titleOverlay.titleCenterY <= 0 ? 0 : title
        let old = collectionView.contentInset.top
        if abs(old - top) > 0.5 {
            let atTop = collectionView.contentOffset.y <= -old + 1
            collectionView.contentInset.top = top
            if atTop { collectionView.contentOffset.y = -top }
        }
        updateStartsBelowTitle()
    }

    /// 첫 줄 윗변이 아직 화면 안에 있나 (스크롤할 때마다). 순정 녹화: 윗변이 화면 꼭대기에 닿을 때 흰 글자로 바뀜
    private func updateStartsBelowTitle() {
        guard isRoot, collectionView != nil, !isPinching else { return }
        let top = collectionView.contentInset.top
        startsBelowTitle = top > 0 && collectionView.contentOffset.y < 0
    }

    var hasBackButton: Bool {
        guard let first = navigationController?.viewControllers.first else { return false }
        return first !== self && first !== parent
    }

    /// 뒤로 단추(44) 바로 옆, 12 띄운 자리. 가로 아이폰은 단추가 안전 영역보다 21.5 바깥에 있음
    private var besideBackButton: CGFloat {
        let left = view.safeAreaInsets.left
        return (traitCollection.verticalSizeClass == .compact && left > 22 ? left - 21.5 : left + 16) + 44 + 12 + windowControlsInset
    }

    /// 아이패드 창의 왼쪽 위 조절 점 때문에 단추가 밀린 폭을 잼 (시스템이 알려 주는 여백에는 이 폭이 없음).
    /// 전체 화면·아이폰은 0. 막대가 단추를 놓은 뒤에 재야 하므로 한 박자 늦게
    private func measureWindowControls() {
        guard traitCollection.userInterfaceIdiom == .pad, !measuringControls else { return }
        measuringControls = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.measuringControls = false
            guard !self.transitioning, self.view.window != nil, self.navigationController?.topViewController === self,
                  let bar = self.navigationController?.navigationBar else { return }
            // 보관함·미분류는 왼쪽에 단추가 없어 막대로는 못 재므로, 창 단추를 비킨 안전 영역으로
            if #available(iOS 26.0, *), self.isRoot, !self.hasBackButton, !self.isPadWide || !self.selecting {
                let clear = bar.edgeInsets(for: .safeArea(cornerAdaptation: .horizontal)).left - self.view.safeAreaInsets.left
                let inset = clear > 20 ? clear - 4 : 0   // 순정 캡처: 좁은 창 제목이 78pt 에서 시작
                guard abs(inset - self.windowControlsInset) > 1 else { return }
                self.windowControlsInset = inset
                self.layoutTitleOverlay()
                return
            }
            var first = CGFloat.greatestFiniteMagnitude
            var queue: [UIView] = bar.subviews
            while let next = queue.popLast() {
                guard !next.isHidden, next.alpha > 0.01 else { continue }
                if next is UIControl, next.bounds.width > 20 { first = min(first, next.convert(next.bounds, to: self.view).minX) }
                queue += next.subviews
            }
            guard first < self.view.bounds.width / 2 else { return }
            // 밀리지 않은 단추는 10~14pt 자리
            let shift = first - self.view.safeAreaInsets.left - 10
            let inset = shift > 20 ? shift : 0
            guard abs(inset - self.windowControlsInset) > 5 else { return }
            self.windowControlsInset = inset
            if self.isRoot { self.layoutTitleOverlay() } else { self.updateCompactTitle(animated: false) }
        }
    }

    private func layoutTitleOverlay() {
        let barFrame = navigationController.map { view.convert($0.navigationBar.frame, from: $0.view) }
            ?? CGRect(x: 0, y: view.safeAreaInsets.top, width: view.bounds.width, height: 54)
        let overlayFrame = CGRect(x: 0, y: 0, width: view.bounds.width, height: barFrame.maxY + 46)
        if titleOverlay.frame != overlayFrame { titleOverlay.frame = overlayFrame }
        titleOverlay.titleCenterY = barFrame.midY
        // 아이패드: 탭 막대가 숨고(선택 중) 사이드바도 닫히면 사이드바 버튼이 왼쪽 위에 혼자 뜸. 제목을 그 옆으로
        var buttonRoom: CGFloat = 0
        if #available(iOS 18.0, *), isPadWide,
           let tabs = tabBarController, tabs.mode == .tabSidebar, tabs.isTabBarHidden, tabs.sidebar.isHidden {
            buttonRoom = 46   // 순정 캡처: 제목이 66pt 에서 시작
        }
        // 다른 화면에서 밀고 들어왔으면(사진 정리 앱의 미분류) 뒤로 단추가 있으므로 그 옆에서 시작
        titleOverlay.leading = hasBackButton && !selecting ? besideBackButton : view.safeAreaInsets.left + (isPadWide && windowControlsInset == 0 ? 20 : 16) + buttonRoom + windowControlsInset
        // 좁은 창에서 단추 사이에 제목 자리가 없으면 제목은 빼고 개수만 단추 밑에
        let hideTitle = windowControlsInset > 0 && view.bounds.width - (selecting ? 160 : folder.id == "all" ? 187 : 245) - titleOverlay.leading < 100
        titleOverlay.titleHidden = hideTitle
        if hideTitle { titleOverlay.leading = view.safeAreaInsets.left + 16 }
        updateTitleOverlay()
    }

    /// 순정처럼 제목·그라데이션은 사진이 밑에 있을 때만 (선택 중에는 위 막대 제목으로)
    private func updateTitleOverlay() {
        guard isRoot, isViewLoaded, collectionView != nil else { return }
        // 순정 iOS 27: 선택 중에도 제목·부제는 그대로
        titleOverlay.subtitle = overlaySubtitle()
        let dark = !list.isEmpty && !startsBelowTitle
        if titleOverlay.dark != dark {
            titleOverlay.dark = dark
            setNeedsStatusBarAppearanceUpdate()
            if navigationController?.topViewController === self { styleBarOverCover(true) }
        }
    }

    private var shownAtLatest = true

    /// 맨 끝(최신 쪽)에 있으면 개수, 아니면 제목 밑에 보이는 사진의 날짜
    /// 칸을 바꾸는 중 지금 놓으면 그 칸 수로 쉴 스크롤 자리
    private func restingOffset(_ columns: Int) -> CGFloat? {
        guard gridLayout.zoom != nil, stockZoom != nil, var state = pinch else { return nil }
        if let level = levels.firstIndex(of: columns), let other = stockAnchors[level] { state.anchor = other }
        state.anchorFraction = stockAnchorPoint.y
        state.fingerY = stockTargetY
        return anchoredOffset(columns: columns, scale: 1, state)
    }

    /// 칸을 바꾸는 중 지금 놓으면 최신 끝을 벗어남 (순정: 벌리는 중에 "항목 N개"가 바로 날짜로)
    private func leavesLatest(_ columns: Int) -> Bool {
        guard let rest = restingOffset(columns) else { return false }
        let inset = collectionView.adjustedContentInset
        guard !newestFirst else { return rest > -inset.top + 8 }
        let end = gridLayout.contentHeight(columns: columns, scale: 1) + inset.bottom - collectionView.bounds.height
        return rest < max(-inset.top, end) - 8
    }

    /// drawing: 칸 수를 바꾸는 중 더 많이 보이는 배치의 칸 수
    private func overlaySubtitle(drawing: Int? = nil) -> String? {
        guard !list.isEmpty else { return nil }
        // 순정: 촘촘한 칸(15·31칸)에서는 제목 밑 글자가 없고 연도 칩만
        // (칸 크기를 바꾸는 중에는 지금 그리는 배치 기준 — 순정: 틈 있는 배치로 바뀔 때 글자가 나타남)
        var drawn = gridLayout.zoom?.columns ?? columns
        if let drawing, PhotoGridLayout.isCompact(drawn) { drawn = drawing }
        let compact = isRoot && PhotoGridLayout.isCompact(drawn) && moments == nil
        let latestAtBottom = !newestFirst
        let offset = collectionView.contentOffset.y
        let inset = collectionView.adjustedContentInset
        let maxOffset = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
        // 칸을 바꾸는 중에는 높이가 임시라 끝인지 알 수 없음 → 시작할 때의 판단을 그대로 두고, 놓으면 쉴 자리가 끝이 아니면 날짜로
        if !isPinching { shownAtLatest = latestAtBottom ? offset >= maxOffset - 8 : offset <= -inset.top + 8 }
        // 칸을 바꾸는 중 촘촘한 배치가 되면 글은 두고 흐려지기만 (subtitleAlpha)
        if compact { return stockZoom != nil ? titleOverlay.subtitle : nil }
        if shownAtLatest, !leavesLatest(drawn) {
            return libraryFilter.countText(list.count)
        }
        // 순정 iOS 27.3 (번호 사진으로 맞춰 봄):
        //  · 5칸: 제목 아래 보이는 첫 사진 ~ 화면 맨 아랫줄 첫 사진의 날짜 범위
        //  · 3칸·1칸: 화면 가운데 사진의 날짜 하나
        var shown = offset
        // 칸을 바꾸는 중: 지금 놓으면 쉴 자리로 (순정: 벌리는 중에도 날짜가 바로 나옴)
        var resting: Int?
        if let rest = restingOffset(drawn) {
            shown = rest
            resting = drawn
        }
        let width = collectionView.bounds.width, height = collectionView.bounds.height
        func date(_ x: CGFloat, _ y: CGFloat) -> Date? {
            // 사이 틈에 걸리면 조금 아래
            for dy in [CGFloat(0), 4] {
                let point = CGPoint(x: x, y: shown + y + dy)
                if let path = resting.map({ gridLayout.itemIndexPath(at: point, restingColumns: $0) }) ?? itemPath(at: point) {
                    return list[flatIndex(path)].creationDate
                }
            }
            return nil
        }
        var dates: [Date] = []
        if (resting ?? columns) <= 3 {
            if let middle = date(width / 2, height / 2) { dates = [middle] }
        } else {
            // 첫 줄이 덜 찼으면 (맨 끝을 맞춘 배치) 오른쪽 칸의 사진이라도
            if let top = date(4, inset.top + 1) ?? date(width - 4, inset.top + 1) { dates.append(top) }
            if let bottom = date(4, height - 5) { dates.append(bottom) }
        }
        if dates.isEmpty, let path = collectionView.indexPathsForVisibleItems.min(),
           let date = list[flatIndex(path)].creationDate { dates.append(date) }
        guard let first = dates.min(), let last = dates.max() else { return nil }
        return LibraryTitleOverlay.rangeText(first, last)
    }

    /// 최신 사진이 있는 끝으로 (오래된 순이면 맨 아래)
    private func scrollToLatest() {
        scrollToLatest(animated: false)
    }

    func scrollToLatest(animated: Bool) {
        guard isViewLoaded, collectionView != nil, !list.isEmpty else { return }
        if animated, let moments { moments.scrollToEnd(); return }
        collectionView.layoutIfNeeded()
        let inset = collectionView.adjustedContentInset
        let y = newestFirst ? -inset.top
            : max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
        if animated, abs(collectionView.contentOffset.y - y) > 1 { scrollingByItself = true }
        collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: y), animated: animated)
        updateTitleOverlay()
    }

    private var isAtLatest: Bool {
        guard collectionView != nil, !list.isEmpty else { return true }
        let inset = collectionView.adjustedContentInset
        let offset = collectionView.contentOffset.y
        if newestFirst { return offset <= -inset.top + 8 }
        let maxOffset = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
        return offset >= maxOffset - 8
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        // 사진 위 어두운 그라데이션에서는 흰 글자 (순정처럼)
        // 년·월 보기는 흰 바탕이라 검은 글자
        // 순정 아이패드 앨범: 표지 위에서는 검은 글자, 작은 제목이 뜨면 흰 글자
        if isWideAlbum, gridLayout.coverHeight != nil {
            return compactTitleShown.text || traitCollection.userInterfaceStyle == .dark ? .lightContent : .darkContent
        }
        return isRoot && titleOverlay.dark && moments == nil ? .lightContent : .default
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        scrollStopped()
        #if DEBUG
        hitchStop()
        #endif
        dropAccessoryIfTabBarExpanded()
        leaveStripsIfStopped()
        warmDenseCache()
        warmMetal()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === collectionView, !decelerate else { return }
        scrollStopped()
        #if DEBUG
        hitchStop()
        #endif
        dropAccessoryIfTabBarExpanded()
        leaveStripsIfStopped()
        warmDenseCache()
        warmMetal()
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        scrollingByItself = true
        return true
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        scrollingByItself = false
        scrollStopped()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === collectionView, scrollingByItself else { return }
        scrollingByItself = false
        scrollStopped()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === collectionView {
            noteAnchorSoon()
            stockPreheat()
            updateBarShade()
            if !isRoot, !isPinching { updateCompactTitle(animated: true) }
        }
        guard scrollView === collectionView else { return }
        updateScrollRegime()
        guard isRoot else {
            preheatDense()
            enterStripsIfFast()
            refreshMetal()
            updateYearChip()
            return
        }
        trackScrollForAccessory()
        updateModeBar()
        updateYearChip()
        updateStartsBelowTitle()
        let text = overlaySubtitle()
        if text != titleOverlay.subtitle { titleOverlay.subtitle = text }
        preheatDense()
        enterStripsIfFast()
        refreshMetal()
        #if DEBUG
        let now = CACurrentMediaTime()
        if now - missLogAt > 0.5, ThumbStore.misses != missLogged {
            NSLog("GALDBG miss +%d (columns %d)", ThumbStore.misses - missLogged, columns)
            missLogged = ThumbStore.misses
            missLogAt = now
        }
        #endif
    }
    #if DEBUG
    private var missLogAt: CFTimeInterval = 0
    private var missLogged = 0
    /// 측정용: 고치기 전 방식(표·미리 올리기 없이)으로 돌려 견줌
    static let oldThumbPath = ProcessInfo.processInfo.environment["NOPREHEAT"] != nil
    /// 측정용: 폰처럼 그림이 늦게 오는 상황 (Metal 그림·셀 그림 도착을 0.4초 늦춤)
    static let slowImages = ProcessInfo.processInfo.environment["SLOWIMG"] != nil
    // 스크롤하는 동안 늦은 프레임 수 (25ms 넘게 걸린 것)
    private var hitchLink: CADisplayLink?
    private var hitchLast: CFTimeInterval = 0
    private var hitchFrames = 0, hitchLong = 0
    private var hitchWorst: CFTimeInterval = 0, hitchLost: CFTimeInterval = 0
    @objc private func hitchTick(_ link: CADisplayLink) {
        if hitchLast > 0 {
            let gap = link.timestamp - hitchLast
            hitchFrames += 1
            if gap > 0.025 { hitchLong += 1; hitchLost += gap - 1.0 / 60 }
            hitchWorst = max(hitchWorst, gap)
        }
        hitchLast = link.timestamp
    }
    private func hitchStart() {
        guard hitchLink == nil else { return }
        hitchLast = 0; hitchFrames = 0; hitchLong = 0; hitchWorst = 0; hitchLost = 0
        let link = CADisplayLink(target: self, selector: #selector(hitchTick(_:)))
        link.add(to: .main, forMode: .common)
        hitchLink = link
    }
    private func hitchStop() {
        guard let link = hitchLink else { return }
        link.invalidate()
        hitchLink = nil
        NSLog("GALDBG hitch columns %d frames %d late %d lost %.0fms worst %.0fms", columns, hitchFrames, hitchLong,
              hitchLost * 1000, hitchWorst * 1000)
    }
    #else
    static let oldThumbPath = false
    static let slowImages = false
    #endif

    /// 촘촘한 칸(15·31칸): 스크롤하는 쪽 앞 화면들의 썸네일을 미리 메모리에 올려 둠.
    /// 애플 PhotoKit 예제(preheat rect)와 같은 방식: 보이는 곳 앞뒤로 창을 두고, 창이 화면 1/3 넘게 움직이면 새로
    private var preheatedAt: CGFloat?
    private var preheatedColumns = 0
    private func preheatDense(force: Bool = false) {
        if GridViewController.oldThumbPath { return }
        guard PhotoGridLayout.isCompact(columns), moments == nil, gridLayout.zoom == nil, !list.isEmpty,
              !sections.isEmpty, collectionView.bounds.height > 0 else { return }
        let bounds = collectionView.bounds
        let y = bounds.minY
        let down: Bool
        if let last = preheatedAt, preheatedColumns == columns, !force {
            guard abs(y - last) > bounds.height / 3 else { return }
            down = y > last
        } else {
            down = false   // 처음: 최신이 아래라 위(옛 사진) 쪽으로 넘기는 일이 많음
        }
        preheatedAt = y
        preheatedColumns = columns
        // 화면 위·아래 끝의 칸 → 한 화면에 몇 장인지, 번호가 아래로 갈수록 커지는지
        let inset = gridLayout.side(columns: columns) / 2
        func index(at py: CGFloat) -> Int? {
            for x in [bounds.midX, inset, bounds.maxX - inset] {
                if let path = collectionView.indexPathForItem(at: CGPoint(x: x, y: py)) { return flatIndex(path) }
            }
            return nil
        }
        guard let top = index(at: bounds.minY + bounds.height * 0.3), let bottom = index(at: bounds.maxY - bounds.height * 0.3),
              top != bottom else { return }
        let perScreen = Int((CGFloat(abs(bottom - top)) / 0.4).rounded())
        let grows = bottom > top
        let middle = (top + bottom) / 2
        // 가는 쪽으로 3화면, 반대쪽 1화면 (가까운 것부터)
        let forward = (down == grows) ? 1 : -1
        var order: [Int] = []
        order.reserveCapacity(perScreen * 4)
        let aheadCount = perScreen * 7 / 2, behindCount = perScreen * 3 / 2
        for step in 0..<aheadCount {
            let i = middle + forward * step
            if i >= 0, i < list.count { order.append(i) }
            if step > 0, step < behindCount {
                let j = middle - forward * step
                if j >= 0, j < list.count { order.append(j) }
            }
        }
        // 31칸은 풀린 화소 표에서 바로 그려서 미리 올릴 것이 없음
        let side = ThumbStore.side(for: thumbSize)
        guard side > ThumbTable.side || aspectGrid else { return }
        ThumbStore.shared.preheat(order.map { list[$0] }, side: side)
    }

    /// 썸네일을 받을 크기: 지금 칸 수의 한 칸 (1칸이면 화면 너비). 칸 수가 정해질 때만 바뀜 (손가락을 움직이는 동안은 그대로)
    private func updateThumbSize() {
        // 촘촘한 칸(1000칸 넘게 보임)에서는 셀 미리 만들기를 끔: 안 보이는 칸을 1000개 더 만들고 그 그림까지 받느라 느려짐
        if collectionView != nil { collectionView.isPrefetchingEnabled = !PhotoGridLayout.isCompact(columns) }
        let scale = traitCollection.displayScale
        // 촘촘한 칸은 한 변 16pt 남짓이라 작게 (큰 그림을 받아 줄이는 일을 줄임)
        thumbSize = PhotoGridLayout.isCompact(columns) ? compactThumbSize(columns)
            : CGSize(width: max(40, view.bounds.width / CGFloat(columns)) * scale, height: max(40, view.bounds.width / CGFloat(columns)) * scale)
        warmDenseCache()
        DispatchQueue.main.async { [weak self] in self?.preheatDense(force: true) }
        // 칸 수에 따라 제목 밑 글자가 있고 없음 (스크롤하지 않아도 바로)
        if isRoot, collectionView != nil, isViewLoaded {
            let text = overlaySubtitle()
            if text != titleOverlay.subtitle { titleOverlay.subtitle = text }
        }
        // 칸 수가 바뀌면 줄 모드는 풀고, 31칸이면 가만히 있을 때 줄로.
        // 촘촘한 칸을 Metal 로 그리면 그대로 둠 (풀면 핀치가 끝날 때마다 칸 천 개를 만드느라 0.2초 멈춤)
        if collectionView != nil, columns != densestColumns,
           !(metalView != nil && PhotoGridLayout.isCompact(columns) && !selecting) { leaveStrips() }
        scheduleStripCheck(after: 0.6)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 가로로 든 채 열거나, 사진을 보는 동안 돌렸을 때
        if let size = navigationController?.view.bounds.size, size.width > 0 { matchColumnsToOrientation(size) }
        navigationController?.setNavigationBarHidden(false, animated: animated)
        navigationController?.setToolbarHidden(!selecting, animated: animated)
        holdReloadsDuringTransition()
        blockSwipeAnywhereIfAlbum()
        // 사진을 끌어 닫는 동안은 막대에 아직 보기 화면의 단추가 있음. 손을 떼고 닫힐 때만 어둡게
        // (끄는 동안 바꾸면 단추가 회색으로 변하고, 취소하면 제목이 흰 글자로 남아 안 보임)
        if let coordinator = transitionCoordinator, coordinator.isInteractive {
            coordinator.notifyWhenInteractionChanges { [weak self] context in
                if !context.isInteractive, !context.isCancelled { self?.styleBarOverCover(true) }
            }
        } else {
            styleBarOverCover(true)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        PhotoDrag.stopBandSelect(collectionView)
        super.viewDidAppear(animated)
        // 키보드 단축키를 받게 (맥·아이패드 키보드)
        becomeFirstResponder()
        // 사진을 보는 동안 다른 곳에서 이 앨범이 지워졌으면 목록으로
        if folderIsGone, let nav = navigationController, nav.topViewController === self, nav.viewControllers.count > 1 {
            DispatchQueue.main.async { [weak self] in
                if nav.topViewController === self { nav.popViewController(animated: true) }
            }
        }
        // 순정처럼 년·월 자료·대표 사진을 미리 (1초 뒤, 스크롤과 겹치지 않게 낮은 우선순위)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.prepareMomentsData() }
        scheduleStripCheck(after: 0.6)
        DispatchQueue.main.async { [weak self] in self?.runActionAfterOpening() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.warmMetal() }
        measureWindowControls()
        // 전환을 취소하고 돌아왔을 때도 다시 막음
        blockSwipeAnywhereIfAlbum()
        refreshVisibleHearts()
        // 선택 중이 아니면 아래 막대는 숨기고 탭 막대는 보이게 (어긋난 채로 남지 않게. 맞으면 건드리지 않음)
        if !selecting { navigationController?.ensureBrowsingBars(of: self) }
        installNativeModeBar()
        updateModeBar()
        updateBarShade()
        startCoverSlides()
    }

    // MARK: 아이폰 [년 | 월 | 전체] — 순정처럼 시스템 탭 막대 최소화 + 아래 액세서리
    // 위로(옛 사진 쪽) 스크롤하면 시스템이 탭 막대를 사진 아이콘 동그라미로 줄이고 그 옆에 [년 | 월 | 전체] 를 붙임.
    // 동그라미를 누르면 그 자리에서 탭 막대로 펴지고, 다시 스크롤하면 또 줄어듦. 모양이 바뀌는 건 시스템이 그림

    private var usesNativeModeBar: Bool {
        if #available(iOS 26.0, *) { return folder.id == "all" && !traitCollection.isWide }
        return false
    }

    private lazy var accessorySegments: UISegmentedControl = {
        let s = UISegmentedControl(items: ["년", "월", "전체"])
        s.selectedSegmentIndex = LibraryMode.all.rawValue
        LibraryModeBar.useGlass(s)
        s.addAction(UIAction { [weak self, weak s] _ in
            guard let self, let s, let mode = LibraryMode(rawValue: s.selectedSegmentIndex) else { return }
            self.switchMode(mode)
        }, for: .valueChanged)
        return s
    }()

    private var nativeAccessory: AnyObject?

    /// 탭 막대가 동그라미로 줄어 [년 | 월 | 전체] 가 옆에 붙어 있는 상태
    var tabBarIsMinimized: Bool {
        guard let bar = tabBarController?.tabBar else { return false }
        return GridViewController.isMinimized(bar) ?? false
    }

    /// 순정 PhotosUI: tabBar._isMinimized 일 때만 [년 | 월 | 전체] 를 보임 (혼자 쓰는 앱이라 내부 API 사용).
    /// 순정은 _minimizedStateDidChangeHandler 로 받지만 UIKit 이 이미 쓰고 있어 덮어쓰면 죽음 → 스크롤 프레임마다 읽음
    /// tabBar._isMinimized 는 사진 앱만 부를 수 있게 막혀 있음. 안에서 하는 일(탭 막대가 가진 모프 객체의
    /// currentMorphTarget == 2)을 그대로 읽음
    private static var morphIvar: Ivar?
    private static var morphSearched = false

    static func isMinimized(_ bar: UITabBar) -> Bool? {
        // 잠금을 풀었으면 순정과 같은 함수를 그대로
        if StockUnlock.unlockTabBar() {
            let sel = NSSelectorFromString("_isMinimized")
            typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
            return unsafeBitCast(bar.method(for: sel), to: Getter.self)(bar, sel)
        }
        let sel = NSSelectorFromString("currentMorphTarget")
        if !morphSearched {
            morphSearched = true
            var cls: AnyClass? = UITabBar.self
            outer: while let c = cls, c != UIView.self {
                var count: UInt32 = 0
                if let list = class_copyIvarList(c, &count) {
                    defer { free(list) }
                    for i in 0..<Int(count) {
                        let ivar = list[i]
                        guard let type = ivar_getTypeEncoding(ivar), String(cString: type).hasPrefix("@") else { continue }
                        if let value = object_getIvar(bar, ivar) as? NSObject, value.responds(to: sel) {
                            morphIvar = ivar
                            break outer
                        }
                    }
                }
                cls = class_getSuperclass(c)
            }
        }
        guard let ivar = morphIvar, let morph = object_getIvar(bar, ivar) as? NSObject, morph.responds(to: sel) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Int
        return unsafeBitCast(morph.method(for: sel), to: Getter.self)(morph, sel) == 2
    }

    /// 탭 막대가 줄어 있으면 붙이고, 펴졌으면 그 자리에서 흐려지게 뺌 (펴진 막대 위로 올라가 두 줄이 되지 않게)
    /// 순정 PXCuratedLibraryUIViewController: tabBar._minimizedStateDidChangeHandler 로 줄어듦·펴짐을 바로 받음.
    /// 이미 걸린 처리기가 있으면 그것도 같이 부름
    private static weak var handledBar: UITabBar?
    private func installMinimizedHandler(_ bar: UITabBar) {
        guard GridViewController.handledBar !== bar, StockUnlock.unlockTabBar() else { return }
        let getSel = NSSelectorFromString("_minimizedStateDidChangeHandler")
        let setSel = NSSelectorFromString("_setMinimizedStateDidChangeHandler:")
        guard bar.responds(to: setSel) else { return }
        GridViewController.handledBar = bar
        typealias Handler = @convention(block) () -> Void
        let previous = bar.responds(to: getSel) ? bar.perform(getSel)?.takeUnretainedValue() : nil
        let block: Handler = { [weak self] in
            if let previous { unsafeBitCast(previous, to: Handler.self)() }
            self?.syncAccessoryWithTabBar()
        }
        typealias Setter = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        unsafeBitCast(bar.method(for: setSel), to: Setter.self)(bar, setSel, block as AnyObject)
    }

    private func syncAccessoryWithTabBar() {
        guard usesNativeModeBar, #available(iOS 26.0, *), let tabs = tabBarController, nativeAccessory != nil,
              let nav = navigationController, tabs.selectedViewController === nav, nav.topViewController === self,
              view.window != nil, !isPinching else { return }
        let want = tabBarIsMinimized && moments == nil && !shortContent && !customBarHold && !selecting
        if want {
            showAccessory(true)
        } else if tabs.bottomAccessory != nil {
            fadeOutAccessoryInPlace()
        }
    }

    /// 줄어든 탭 막대(동그라미)를 누름: 시스템이 펴기 전에 [년 | 월 | 전체] 를 빼서 그 자리에서 흐려지게 (순정)
    func tabBarWillExpandFromTap() {
        syncAccessoryWithTabBar()
    }

    private func installNativeModeBar() {
        guard usesNativeModeBar, #available(iOS 26.0, *), let tabs = tabBarController,
              navigationController?.viewControllers.first === self else { return }
        tabs.tabBarMinimizeBehavior = awayFromLatest
        installMinimizedHandler(tabs.tabBar)
        if nativeAccessory == nil {
            let holder = UIView()
            accessorySegments.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(accessorySegments)
            NSLayoutConstraint.activate([
                // 순정 layoutSubviews: 컨트롤 영역을 꽉 채우고 가운데
                accessorySegments.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
                accessorySegments.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
                accessorySegments.topAnchor.constraint(equalTo: holder.topAnchor),
                accessorySegments.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            ])
            nativeAccessory = UITabAccessory(contentView: holder)
            accessoryHolder = holder
            // 탭 막대가 펴지면(맨 아래 도착·동그라미 누름) [년 | 월 | 전체] 를 뺌. 순정은 펴진 탭 막대 위에 따로 막대가 없음
            holder.registerForTraitChanges([UITraitTabAccessoryEnvironment.self]) { [weak self] (view: UIView, _: UITraitCollection) in
                guard let self else { return }
                if view.traitCollection.tabAccessoryEnvironment == .inline {
                    // 동그라미 옆에 붙은 자리 (펴질 때 그 자리에서 흐려지게 쓰려고)
                    DispatchQueue.main.async { self.rememberInlineAccessoryFrame() }
                } else {
                    self.syncAccessoryWithTabBar()
                }
            }
        }
        // 순정: 탭 막대가 줄어 있을 때만 [년 | 월 | 전체]
        syncAccessoryWithTabBar()
        accessoryWasShown = false
    }

    private var accessoryWasShown = false

    /// 년·월에서 전체로 막 돌아옴: 순정처럼 한 줄 막대를 그대로 두다가, 손으로 스크롤하면 시스템 탭 막대에 넘김
    private var customBarHold = false

    /// 화면을 바꾸는 순간에만 칸 그림을 그 자리에서 받음
    private var instantThumbs = false

    /// 월 보기에서 마지막으로 보던 카드 사진 (년 → 월로 돌아올 때 그 달로)
    private var lastMonthAnchorID: String?

    /// 전체를 떠날 때의 스크롤 자리, 그리고 이번에 그 자리로 돌아갈지
    private var savedGridOffset: CGPoint?
    private var restoreGridOffset: CGPoint?

    /// 한 화면에 다 들어와 스크롤할 수 없음 (탭 막대가 줄어들 일이 없음)
    private var shortContent: Bool {
        guard collectionView != nil, !list.isEmpty else { return false }
        return collectionView.contentSize.height <= collectionView.bounds.height - collectionView.adjustedContentInset.bottom
    }

    /// 보관함 전체가 촘촘한 칸 한 화면에 다 들어옴: 스크롤로는 [년 | 월 | 전체] 를 부를 수 없어 늘 보임.
    /// (필터로 몇 장만 남은 때는 순정처럼 보통 탭 막대)
    private var shortDense: Bool { shortContent && libraryFilter == .all && PhotoGridLayout.isCompact(columns) }

    /// 붙여 둔 [년 | 월 | 전체] 를 펼친 탭 막대와 함께 두면 안 됨 (이제 짧은 목록·년·월은 우리 막대를 씀)
    private var accessoryAlwaysNeeded: Bool { false }

    private weak var accessoryHolder: UIView?
    private var inlineAccessoryFrame: CGRect?

    private func rememberInlineAccessoryFrame() {
        guard let holder = accessoryHolder, let window = holder.window, tabBarIsMinimized else { return }
        // 유리 모양 바탕까지 들어가게 조금 넓게
        inlineAccessoryFrame = holder.convert(holder.bounds, to: window).insetBy(dx: -4, dy: -6)
    }

    private func fadeOutAccessoryInPlace() {
        guard #available(iOS 26.0, *), let tabs = tabBarController, tabs.bottomAccessory != nil else { return }
        if let frame = inlineAccessoryFrame, let window = view.window,
           let snapshot = window.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero) {
            snapshot.frame = frame
            snapshot.isUserInteractionEnabled = false
            window.addSubview(snapshot)
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut]) {
                snapshot.alpha = 0
            } completion: { _ in snapshot.removeFromSuperview() }
        }
        tabs.setBottomAccessory(nil, animated: false)
        inlineAccessoryFrame = nil
    }

    private func showAccessory(_ on: Bool) {
        guard #available(iOS 26.0, *), let tabs = tabBarController,
              let accessory = nativeAccessory as? UITabAccessory else { return }
        let want: UITabAccessory? = on ? accessory : nil
        if tabs.bottomAccessory !== want { tabs.setBottomAccessory(want, animated: true) }
    }


    /// 스크롤 중 실제 탭 막대 상태를 따라감 (신호를 놓쳐도 맞게). 붙어 있는 자리도 기억
    private func trackScrollForAccessory() {
        if isPinching { return }
        guard usesNativeModeBar, moments == nil, nativeAccessory != nil else { return }
        syncAccessoryWithTabBar()
        if tabBarIsMinimized { rememberInlineAccessoryFrame() }
    }

    /// 스크롤이 멈췄을 때 실제 탭 막대 상태로 맞춤
    private func dropAccessoryIfTabBarExpanded() {
        syncAccessoryWithTabBar()
    }

    /// 다른 탭으로 가면 그 탭에는 [년 | 월 | 전체] 가 없고 탭 막대도 줄어들지 않음
    private func removeNativeModeBarIfLeavingTab() {
        guard usesNativeModeBar, #available(iOS 26.0, *), let tabs = tabBarController,
              let nav = navigationController, tabs.selectedViewController !== nav else { return }
        tabs.tabBarMinimizeBehavior = .never
        tabs.setBottomAccessory(nil, animated: false)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopCoverSlides()
        styleBarOverCover(false)
        tabBarController?.tabBar.setGlassStyle(.unspecified)
        // 칸 수를 바꾸던 중이면 가까운 칸 수로 바로 마침
        finishPinchNow()
        leaveStrips()
        removeNativeModeBarIfLeavingTab()
        // 사진 보기 등 위에 화면을 열면 [년 | 월 | 전체] 를 뺌 (탭 막대는 숨어도 액세서리는 남아 사진 위에 뜸)
        if usesNativeModeBar, #available(iOS 26.0, *), let tabs = tabBarController, tabs.bottomAccessory != nil {
            tabs.setBottomAccessory(nil, animated: false)
            accessoryWasShown = true
        }
        holdReloadsDuringTransition()
        navigationController?.setBackSwipe(blocked: nil, by: self)
        // 선택 모드인 채로 닫히면(앨범이 지워짐 등) 뒤 화면에 막힌 채로 남지 않게
        if isMovingFromParent { navigationController?.setBackSwipe(blocked: nil, by: selectionSwipeToken) }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if selecting { setSelecting(false) }
    }

    /// 칸 크기를 바꾸는 동안 격자 위에 얹는 표지 (목록 안의 표지는 배치를 따라 움직여서 따로 둠)
    private var pinchCover: HeroHeaderView?
    /// 지금 놓으면 쉴 스크롤 자리
    private var pinchCoverOffset: CGFloat = 0

    /// 순정 iOS 27.3: 칸을 바꾸는 동안 표지는 사라지지 않고, 놓으면 갈 단계의 자리에 멈춘 채 사진 위를 덮음
    private func placePinchCover(_ offset: CGFloat) {
        guard let height = gridLayout.coverHeight else { return }
        pinchCoverOffset = offset
        guard offset < height else {
            pinchCover?.isHidden = true
            return
        }
        let cover = pinchCover ?? {
            let cover = HeroHeaderView(frame: .zero)
            // 보이던 표지의 그림을 그대로 (새로 받느라 비지 않게)
            let shown = collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader)
                .lazy.compactMap { $0 as? HeroHeaderView }.first
            cover.assetID = shown?.imageView.image == nil ? nil : shown?.assetID
            cover.imageView.image = shown?.imageView.image
            configureHero(cover)
            cover.isUserInteractionEnabled = false
            cover.accessibilityElementsHidden = true
            view.insertSubview(cover, aboveSubview: collectionView)
            pinchCover = cover
            return cover
        }()
        cover.isHidden = false
        cover.frame = CGRect(x: collectionView.frame.minX, y: collectionView.frame.minY - offset,
                             width: collectionView.bounds.width, height: height)
    }

    /// 지금 있는 표지 (목록 안의 것과 핀치 중에 얹은 것)
    private var coverViews: [HeroHeaderView] {
        collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader)
            .compactMap { $0 as? HeroHeaderView } + [pinchCover].compactMap { $0 }
    }

    /// 목록 안의 표지를 칸 크기를 바꾸는 동안 숨기고, 끝나면 다시 보임
    private func setCoverHidden(_ hidden: Bool) {
        guard !isRoot, collectionView != nil else { return }
        for case let hero as HeroHeaderView in collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader) {
            hero.pinchHidden = hidden
            // 핀치 중 새로 놓인 표지는 그림을 받는 중일 수 있음
            if !hidden, hero.imageView.image == nil, let cover = pinchCover, cover.assetID == hero.assetID {
                hero.imageView.image = cover.imageView.image
            }
        }
        if !hidden {
            pinchCover?.removeFromSuperview()
            pinchCover = nil
        }
    }

    /// 예전엔 앨범 화면에서 '어디서나 밀어서 뒤로'를 껐지만, 순정 iOS 27 은 앨범 한가운데를 옆으로 쓸어도 뒤로 감.
    /// 그래서 이제 막지 않음 (선택 중·보기 화면이 막는 것은 따로 그대로)
    private func blockSwipeAnywhereIfAlbum() {
    }

    /// 화면 전환이 진행 중이면 끝날 때까지 다시 그리기를 미룸 (확대 전환이 잡고 있는 칸이 바뀌거나 다시 배치되지 않게)
    private func holdReloadsDuringTransition() {
        guard let coordinator = transitionCoordinator else { return }
        transitioning = true
        let queued = coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self else { return }
            self.transitioning = false
            if self.reloadPending {
                self.reloadPending = false
                self.reloadFromLibrary(force: false)
            }
        }
        // 전환에 끼워 넣지 못했으면 끝났다는 알림이 안 오므로 미루지 않음
        if !queued { transitioning = false }
    }

    /// 앨범 화면을 닫는 확대 전환을 시작해도 되는지. 왼쪽 가장자리에서 오른쪽으로 밀기, 또는 맨 위에서 아래로 끌기만.
    /// (가운데를 옆으로 쓸기는 안 됨)
    /// 밖에서 붙인 '아래로 끌어 닫기'를 해도 되는지 (고르는 중·칸 바꾸는 중이 아님)
    var allowsPullClose: Bool { !isRoot && !selecting && !isPinching }

    /// 위쪽 막대 자리에서 아래로 끌면 어디서든 닫을지 (순정은 맨 위일 때만. 사진 정리 앱이 켬)
    static var pullCloseFromTopBar = false
    /// 열린 뒤 손으로 스크롤했는지 (안 했으면 아래로 끌어 바로 닫을 수 있음)
    private var userScrolledSinceOpen = false
    /// 위쪽 막대 자리의 아래 끝 (화면 좌표)
    var topBarZone: CGFloat { view.safeAreaInsets.top + 60 }

    func allowsZoomDismiss(location: CGPoint, velocity: CGPoint) -> Bool {
        let allowed = canZoomDismiss(location: location, velocity: velocity)
        if allowed { zoomDismissAcceptedAt = CACurrentMediaTime() }
        return allowed
    }

    private func canZoomDismiss(location: CGPoint, velocity: CGPoint) -> Bool {
        if selecting || isPinching { return false }
        // 순정 iOS 27: 앨범 어디서든 오른쪽으로 쓸면 닫힘 (가장자리만이 아님)
        if velocity.x > 0 && velocity.x > abs(velocity.y) { return true }
        guard ZoomGesture.isDownward(velocity), isViewLoaded, collectionView != nil else { return false }
        // (사진 정리 앱) 위쪽 막대 자리에서 시작한 아래로 끌기는 스크롤 위치와 상관없이 닫기
        if GridViewController.pullCloseFromTopBar {
            // 열리는 중이거나 열린 뒤 아직 스크롤하지 않았으면 어디를 잡아 내려도 닫기 (열리자마자 끌어내리기)
            if transitioning || !userScrolledSinceOpen { return true }
            if location.y <= topBarZone + 40 { return true }
        }
        let top = -collectionView.adjustedContentInset.top
        return collectionView.contentOffset.y <= top + 1
    }

    // MARK: - 두 손가락으로 칸 수 바꾸기 (순정처럼 손가락을 따라 칸이 커지고 작아지다가, 놓으면 가까운 칸 수로)

    /// 칸 수를 바꾸는 중(손가락이 닿아 있거나, 놓은 뒤 자리 잡는 중)인지
    private var isPinching: Bool {
        pinch != nil || settleLink != nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === stripTapRecognizer { return gridLayout.strips }
        if gestureRecognizer === dragSelectRecognizer, let pan = gestureRecognizer as? UIPanGestureRecognizer {
            // 고르는 중, 옆으로 먼저 움직일 때만 (위아래는 스크롤)
            guard selecting, !transitioning else { return false }
            // 맥: 그냥 끌기는 사진 옮기기, ⌥ 누른 채 끌면 지나간 칸을 주르륵 고름 (어느 방향이든)
            if PhotoDrag.enabled {
                guard (pan as? SlidePickPan)?.wantsSlidePick == true,
                      let path = collectionView.indexPathForItem(at: dragTouchDown) else { return false }
                return flatIndex(path) < list.count
            }
            let velocity = pan.velocity(in: collectionView)
            guard abs(velocity.x) > abs(velocity.y) else { return false }
            let point = pan.location(in: collectionView)
            guard let path = collectionView.indexPathForItem(at: point) else { return false }
            return flatIndex(path) < list.count
        }
        guard gestureRecognizer === pinchRecognizer else { return true }
        // 선택 중에는 칸 수를 바꾸지 않음 (두 손가락으로 끌어 고르기·길게 누르기와 부딪히지 않게). 화면 전환 중에도
        return !selecting && !transitioning && !sections.isEmpty && collectionView != nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // 스크롤이 먼저 잡혀도 벌리기가 시작될 수 있게. 벌리기가 시작되면 스크롤을 끔 (beginPinch)
        return gestureRecognizer === pinchRecognizer && otherGestureRecognizer === collectionView?.panGestureRecognizer
    }

    /// 끌어 고르기: 손가락이 처음 닿은 자리 (끌기가 잡힐 때는 이미 옆 칸으로 넘어가 있을 수 있음)
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === dragSelectRecognizer {
            // 끌어 고르는 중 새로 닿은 손가락은 스크롤용 (SecondFingerScroller)
            if dragSelect != nil { return false }
            dragTouchDown = touch.location(in: collectionView)
        }
        return true
    }

    @objc private func dragSelected(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            guard let path = collectionView.indexPathForItem(at: dragTouchDown)
                ?? collectionView.indexPathForItem(at: gesture.location(in: collectionView)) else { return }
            let start = flatIndex(path)
            guard start < list.count else { return }
            let before = Set((collectionView.indexPathsForSelectedItems ?? []).map(flatIndex))
            dragSelect = (start, !before.contains(start), before, start...start)
            if PhotoDrag.enabled {
                dragPaintLast = dragTouchDown
            } else {
                applyDragSelect(to: start)
            }
            updateDragSelect(gesture)
        case .changed:
            updateDragSelect(gesture)
            // 순정 자동 스크롤: 안전 영역 안쪽 80pt 띠, 깊이에 비례해 초당 최대 680pt (화면 주사율과 무관)
            let y = gesture.location(in: view).y
            let top = view.safeAreaInsets.top + 80
            let bottom = view.bounds.height - view.safeAreaInsets.bottom - 80
            let depth = y < top ? -(min(80, top - y)) : (y > bottom ? min(80, y - bottom) : 0)
            dragScrollSpeed = depth / 80 * 680   // pt/초
            if dragScrollSpeed != 0, dragScrollLink == nil {
                dragScrollLast = 0
                let link = CADisplayLink(target: self, selector: #selector(dragAutoScroll))
                link.add(to: .main, forMode: .common)
                dragScrollLink = link
            } else if dragScrollSpeed == 0 {
                dragScrollLink?.invalidate()
                dragScrollLink = nil
            }
        default:
            dragScrollLink?.invalidate()
            dragScrollLink = nil
            dragSelect = nil
            dragPaintLast = nil
            updateChrome()
        }
    }

    @objc private func dragAutoScroll() {
        guard let gesture = dragSelectRecognizer, dragSelect != nil else { return }
        let inset = collectionView.adjustedContentInset
        let minY = -inset.top
        let maxY = max(minY, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
        let now = CACurrentMediaTime()
        let dt = dragScrollLast > 0 ? min(0.25, now - dragScrollLast) : 1.0 / 60   // 순정 최대 0.25초
        dragScrollLast = now
        let y = min(max(minY, collectionView.contentOffset.y + dragScrollSpeed * CGFloat(dt)), maxY)
        collectionView.contentOffset.y = y
        updateDragSelect(gesture)
    }

    private func updateDragSelect(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: collectionView)
        if PhotoDrag.enabled { paintDragSelect(to: point); return }
        guard let path = collectionView.indexPathForItem(at: point) ?? nearestItem(to: point) else { return }
        let flat = flatIndex(path)
        guard flat < list.count else { return }
        applyDragSelect(to: flat)
    }

    /// 맥 ⌥ 끌기: 시작부터 순서대로가 아니라 지나간 칸만 고름
    private func paintDragSelect(to point: CGPoint) {
        guard let state = dragSelect else { return }
        let from = dragPaintLast ?? point
        dragPaintLast = point
        // 빠르게 움직이면 사이 칸을 건너뛰지 않게 8pt마다 짚어 봄
        let steps = max(1, Int(hypot(point.x - from.x, point.y - from.y) / 8))
        var changed = false
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let p = CGPoint(x: from.x + (point.x - from.x) * t, y: from.y + (point.y - from.y) * t)
            guard let path = collectionView.indexPathForItem(at: p), flatIndex(path) < list.count else { continue }
            let has = collectionView.indexPathsForSelectedItems?.contains(path) ?? false
            if state.selecting && !has {
                collectionView.selectItem(at: path, animated: false, scrollPosition: [])
                changed = true
            } else if !state.selecting && has {
                collectionView.deselectItem(at: path, animated: false)
                changed = true
            }
        }
        if changed { updateChrome() }
    }

    private func applyDragSelect(to flat: Int) {
        guard var state = dragSelect else { return }
        let range = min(state.start, flat)...max(state.start, flat)
        let touched = min(range.lowerBound, state.range.lowerBound)...max(range.upperBound, state.range.upperBound)
        for index in touched {
            let want = range.contains(index) ? state.selecting : state.before.contains(index)
            guard let path = indexPath(forFlat: index) else { continue }
            let has = collectionView.cellForItem(at: path)?.isSelected
                ?? (collectionView.indexPathsForSelectedItems?.contains(path) ?? false)
            if want && !has {
                collectionView.selectItem(at: path, animated: false, scrollPosition: [])
            } else if !want && has {
                collectionView.deselectItem(at: path, animated: false)
            }
        }
        state.range = range
        dragSelect = state
        updateChrome()
    }

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            beginPinch(gesture)
        case .changed:
            if stockZoom != nil { stockChanged(gesture) } else { updatePinch(gesture) }
        case .ended:
            if stockZoom != nil { stockEnded(velocity: gesture.velocity) } else { endPinch(velocity: gesture.velocity, cancelled: false) }
        case .cancelled, .failed:
            if stockZoom != nil { stockEnded(velocity: 0) } else { endPinch(velocity: 0, cancelled: true) }
        default:
            break
        }
    }

    private func beginPinch(_ gesture: UIPinchGestureRecognizer) {
        #if DEBUG
        hitchStart()
        #endif
        // 앞 핀치가 자리 잡는 중에 다시 핀치함 (순정): 끝으로 건너뛰지 않고 지금 보이는 크기에서 이어감
        if var zoom = stockZoom, pinch != nil, stockLink != nil, !zoom.pinching {
            zoom.resume(recognizerScale: gesture.scale, now: CACurrentMediaTime())
            stockZoom = zoom
            collectionView.panGestureRecognizer.isEnabled = false
            return
        }
        startPinch(at: gesture.location(in: collectionView), scale: gesture.scale)
    }

    /// 핀치 시작 (손가락, 또는 ⌘+/- 처럼 그 자리를 잡은 것으로 칠 때). 순정 줌으로 그렸으면 true
    @discardableResult
    private func startPinch(at point: CGPoint, scale: CGFloat) -> Bool {
        finishPinchNow()
        guard let base = levels.firstIndex(of: columns), !sections.isEmpty else { return false }
        // 핀치로 자리가 바뀌므로 '연 뒤 아직 안 움직임'이 아님 (중간에서 아래로 쓸 때 앨범이 닫히지 않게)
        userScrolledSinceOpen = true
        collectionView.layoutIfNeeded()
        guard let anchor = nearestItem(to: point), let frame = gridLayout.layoutAttributesForItem(at: anchor)?.frame else { return false }
        // 미끄러지던 스크롤을 그 자리에서 멈추고, 칸 수를 바꾸는 동안은 스크롤이 끼어들지 않게
        collectionView.setContentOffset(collectionView.contentOffset, animated: false)
        collectionView.panGestureRecognizer.isEnabled = false
        let fraction = frame.height > 0 ? min(1, max(0, (point.y - frame.minY) / frame.height)) : 0.5
        pinchLaid = nil
        pinchRubber = 0.75
        stripCheckToken += 1
        gridLayout.strips = false   // 핀치 중 줄로 그릴지는 applyPinch 가 정함 (zoomStrips)
        stripMissing = false
        let fractionX = frame.width > 0 ? min(1, max(0, (point.x - frame.minX) / frame.width)) : 0.5
        pinch = PinchState(base: base, startScale: max(0.01, scale), target: nil, progress: 0,
                           anchor: anchor, anchorFraction: fraction, anchorFractionX: fractionX,
                           fingerY: point.y - collectionView.contentOffset.y, fingerX: point.x, shown: base)
        if metalView != nil, drawsInMetal {
            startStockPinch(scale: scale, base: base, anchor: anchor, frame: frame, point: point)
            return true
        }
        applyPinch()
        return false
    }

    /// 손가락 아래의 사진 (사이 틈이나 머리글 위면 가장 가까운 사진)
    /// 손가락 밑에 칸이 없을 때 (순정 PXSwipeSelectionManager): 같은 줄에서 손가락 앞(왼쪽)의 가장 가까운 칸,
    /// 없으면 손가락 위쪽 줄의 마지막 칸
    private func nearestItem(to point: CGPoint) -> IndexPath? {
        if let path = itemPath(at: point), !isAddTile(path) { return path }
        var leading: (path: IndexPath, x: CGFloat)?
        var above: (path: IndexPath, y: CGFloat, x: CGFloat)?
        for path in collectionView.indexPathsForVisibleItems where !isAddTile(path) {
            guard let frame = gridLayout.layoutAttributesForItem(at: path)?.frame else { continue }
            if frame.minY <= point.y, point.y <= frame.maxY, frame.maxX <= point.x {
                if leading == nil || frame.minX > leading!.x { leading = (path, frame.minX) }
            } else if frame.maxY <= point.y {
                if above == nil || frame.minY > above!.y || (frame.minY == above!.y && frame.minX > above!.x) {
                    above = (path, frame.minY, frame.minX)
                }
            }
        }
        if let found = leading?.path ?? above?.path { return found }
        // 칸 셀이 없거나(Metal) 위·왼쪽에 사진이 없음: 둘레를 조금씩 넓혀 찾음
        for distance in [CGFloat(3), 8, 24, 60, 120] {
            for (dx, dy) in [(-1, 0), (0, -1), (1, 0), (0, 1), (-1, -1), (1, 1)] as [(CGFloat, CGFloat)] {
                if let path = itemPath(at: CGPoint(x: point.x + dx * distance, y: point.y + dy * distance)), !isAddTile(path) { return path }
            }
        }
        return nil
    }

    private func updatePinch(_ gesture: UIPinchGestureRecognizer) {
        guard var state = pinch, settleLink == nil else { return }
        // 격자에 변형이 걸려 있어서 화면 좌표로 받음
        let touch = gesture.location(in: view)
        let origin = gridFrame.origin
        state.fingerY = touch.y - origin.y
        state.fingerX = touch.x - origin.x + collectionView.contentOffset.x
        // 칸 한 변이 손가락 벌림에 그대로 비례하게: 기준 칸 수의 한 변 × (지금 벌림 ÷ 기준 벌림)
        var scale = gesture.scale / state.startScale
        while true {
            let step = scale > 1 ? -1 : (scale < 1 ? 1 : 0)   // 벌리면 칸 수가 적은 쪽(크게)
            let target = state.base + step
            guard step != 0, levels.indices.contains(target) else {
                state.target = nil
                state.progress = 0
                break
            }
            let ratio = levelSide(target) / levelSide(state.base)
            let progress = abs(ratio - 1) > 0.001 ? (scale - 1) / (ratio - 1) : 0
            // 순정 녹화(깊게 오므리며 5번 멈춤): 한 줄 칸 수가 5 → 7.6 → 10.1 → 12.8 → 15.7 로 손가락 벌림에 그대로 비례하고
            // 15칸을 지나서도 이어짐. 그래서 한 단계를 다 가면 그 칸 수를 새 기준으로 삼아 다음 단계로 이어감 (1칸은 따로)
            let next = target + step
            if progress >= 1, levels.indices.contains(next), levels[next] > 1, levels[target] > 1 {
                state.startScale *= ratio
                scale /= ratio
                state.base = target
                if state.shown != target || state.midColumns != nil {
                    switchShown(to: target, &state, duration: 0.3)
                    state.midColumns = nil
                }
                continue
            }
            state.target = target
            state.progress = min(1, max(0, progress))
            break
        }
        phaseTarget(&state)
        chooseShown(&state)
        pinch = state
        applyPinch()
    }

    /// 가는 칸 수가 정해지면 그 배치의 줄 시작을 맞춰 둠. 순정 녹화(번호 사진, 손가락을 왼쪽·가운데·오른쪽에 두고)에서 읽은 규칙:
    ///  · 칸이 많아지는 쪽(5 → 15): 15 ÷ 5 = 3구역 가운데 손가락 쪽 구역에 지금 보던 줄이 그대로 들어가게 (직전 배치를 다시 쓰지 않음)
    ///  · 칸이 적어지는 쪽(15 → 5): 잡은 사진이 손가락 밑 열에 오게
    private func phaseTarget(_ state: inout PinchState) {
        guard metalView != nil, drawsInMetal, let target = state.target, state.phasedFor != target,
              levels[target] > 1, levels[state.base] > 1 else { return }
        state.phasedFor = target
        let from = levels[state.base], to = levels[target]
        let width = max(1, collectionView.bounds.width)
        let x = min(width - 1, max(0, state.fingerX))
        var column: Int
        if to > from, to % from == 0 {
            let blocks = to / from
            // 구역 고르기: 웬만하면 가운데, 화면 끝에 바짝 붙어야 그쪽 구역 (순정: 3구역일 때 경계가 화면의 1/4, 3/4 지점.
            // x = 45 → 왼쪽, 100·118·197·275·293 → 가운데, 300 → 오른쪽)
            let block = min(blocks - 1, max(0, Int((x / width * CGFloat(blocks - 1)).rounded())))
            column = block * from + gridLayout.column(of: state.anchor, columns: from)
        } else {
            column = Int(x / width * CGFloat(to))
        }
        column = min(to - 1, max(0, column))
        gridLayout.setPhase(columns: to, placing: state.anchor, inColumn: column)
    }

    /// 지금 진행에서 그릴 배치를 정함 (바뀌면 바로 전 화면을 짧게 겹쳐 바꿈).
    /// 순정을 중간에 멈춰 가며 녹화해 본 것:
    ///  · 화면 옆이 비는 일이 없음. 칸은 손가락 벌림에 그대로 비례
    ///  · 15칸 → 5칸: 진행 0.2 에서는 아직 15칸 배치를 키운 것 (틈 없음, 달 칩 보임),
    ///    0.3 쯤부터 틈이 생기고 칩이 사라지며 한 줄에 8 → 7 → 6 → 5칸으로 줄어듦 (늘 화면 꽉 참)
    ///  · 5칸 → 15칸: 그 반대 (진행 0.38 에서 15칸 배치를 키운 것)
    private func chooseShown(_ state: inout PinchState) {
        var shown = state.shown
        let mid: Int? = nil
        if let target = state.target, levels[target] > 1, levels[state.base] > 1 {
            // 순정(PXZoomablePhotosSettings, 시뮬 런타임에서 읽은 값): 칸 수 단계마다 배치가 따로 있고,
            // 사이에서는 칸 수가 많은 쪽 배치를 키워서 보여 주다가(alphaMaxAcceptableScale 2.5 까지 허용)
            // 적은 쪽 배치로 겹쳐 바꿈. 사이에서 사진이 다른 줄로 옮겨 다니지 않음 (전에는 14 → 13 → … 칸으로 계속 다시 배치했음)
            let dense = levels[target] > levels[state.base] ? target : state.base
            let sparse = dense == target ? state.base : target
            // 적은 쪽 배치를 지금 크기로 그리면 화면 너비의 얼마를 덮나 (1 이면 꽉 참)
            let coverage = pinchSide(state) / levelSide(sparse)
            if metalView != nil, drawsInMetal {
                // 순정: 많은 쪽 배치는 2.5배까지만 키워 씀 (alphaMaxAcceptableScale). 그보다 커야 하면 적은 쪽 배치를 줄여서 보여 줌.
                // 다 가면(적은 쪽이 화면을 꽉 채움) 적은 쪽으로
                let denseScale = pinchSide(state) / max(1, levelSide(dense))
                // 오갈 때 기준을 넉넉히 띄움 (천천히 움직이면 경계에서 왔다 갔다 하며 깜빡이지 않게)
                if state.shown == sparse { shown = (denseScale > 2.15 || coverage >= 0.93) ? sparse : dense }
                else { shown = (denseScale > 2.5 || coverage >= 0.985) ? sparse : dense }
            } else if state.shown == sparse {
                // 적은 쪽 배치는 화면을 거의 다 덮을 때만 (덜 덮으면 양옆이 빔)
                shown = coverage < 0.96 ? dense : sparse
            } else {
                shown = coverage >= 0.985 ? sparse : dense
            }
        } else if let target = state.target {
            if state.shown == target {
                if state.progress < 0.2 { shown = state.base }
            } else if state.shown == state.base {
                if state.progress > 0.3 { shown = target }
            } else {
                shown = state.progress > 0.3 ? target : state.base
            }
        } else {
            shown = state.base
        }
        if shown != state.shown || mid != state.midColumns {
            // 모양이 바뀔 때(촘촘 ↔ 틈 있음, 칸 수 단계)는 순정처럼 길게 겹쳐 녹임:
            // 순정 녹화에서 손가락이 멈춘 뒤에도 0.59초 더 겹쳐 있었음 (전체 약 0.65초).
            // 한 줄 칸 수만 하나 바뀌는 것(8 → 7칸)은 짧게
            // 순정 alphaModeTransitionDuration 0.3
            switchShown(to: shown, &state, duration: 0.3)
            state.midColumns = mid
        }
    }

    /// 지금 칸 한 변: 기준 칸 수와 가는 칸 수 사이를 progress 만큼 (가는 칸 수가 없으면 기준 그대로)
    private func pinchSide(_ state: PinchState) -> CGFloat {
        let baseSide = levelSide(state.base)
        guard let target = state.target else { return baseSide }
        let progress = min(1, max(0, state.progress))
        return baseSide + (levelSide(target) - baseSide) * progress
    }

    /// 그리는 배치를 바꿈: 바꾸기 바로 전 화면을 떠서 위에 얹고 짧게 사라지게 함 (순정처럼 0.2초 남짓, 손가락과 상관없이)
    private func switchShown(to index: Int, _ state: inout PinchState, duration: TimeInterval = 0.18) {
        removePinchFade()
        // Metal 로 두 배치를 직접 섞는 중이면 화면을 떠서 겹칠 필요가 없음
        if metalView != nil, drawsInMetal, levels[state.base] > 1, state.target.map({ levels[$0] > 1 }) ?? true {
            if state.shown != index {
                metalFade = (state.shown, CACurrentMediaTime())
                if metalFadeLink == nil {
                    let link = CADisplayLink(target: self, selector: #selector(metalFadeTick))
                    link.add(to: .main, forMode: .common)
                    metalFadeLink = link
                }
            }
            state.shown = index
            return
        }
        let frame = gridFrame
        var top = frame.minY
        if let cover = gridLayout.coverHeight {
            top = max(top, frame.minY + cover - collectionView.contentOffset.y)
        }
        let rect = CGRect(x: frame.minX, y: top, width: frame.width, height: frame.maxY - top)
        let finger = CGPoint(x: frame.minX + state.fingerX - collectionView.contentOffset.x, y: frame.minY + state.fingerY)
        // 뜬 그림은 변형 전 크기라, 지금 걸린 변형만큼 키워 놓아야 화면과 같음
        let side = pinchSide(state) / max(0.01, collectionView.transform.a)
        state.shown = index
        // 이 화면에서 뜸 (바탕까지 함께라 그림이 불투명함). 아직 그려지지 않은 바뀐 배치가 아니라 지금 보이는 화면
        guard rect.width > 1, rect.height > 1,
              // 격자만 뜸 (제목·버튼까지 뜨면 길게 녹는 동안 작아진 제목이 화면 가운데 떠 보임)
              let source: UIView = (metalView.map { !$0.isHidden } ?? false) ? metalView! : collectionView,
              let image = source.resizableSnapshotView(from: view.convert(rect, to: source),
                                                       afterScreenUpdates: false, withCapInsets: .zero) else { return }
        let clip = UIView()
        clip.clipsToBounds = true
        clip.isUserInteractionEnabled = false
        clip.backgroundColor = .clear
        image.isUserInteractionEnabled = false
        clip.addSubview(image)
        view.insertSubview(clip, aboveSubview: collectionView)
        let fade = PinchFade(clip: clip, image: image, rect: rect, finger: finger, side: side)
        pinchFade = fade
        placePinchFade(fade, state)
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut, .allowUserInteraction], animations: {
            clip.alpha = 0
        }, completion: { [weak self] _ in
            clip.removeFromSuperview()
            if self?.pinchFade?.clip === clip { self?.pinchFade = nil }
        })
    }

    private func levelSide(_ index: Int) -> CGFloat {
        max(1, gridLayout.side(columns: levels[index]))
    }

    /// 지금 상태를 격자에 반영 (순정처럼): 격자는 늘 한 배치(shown)만 또렷하게 그리고,
    /// 칸 한 변은 기준 칸 수와 가는 칸 수 사이를 progress 만큼 (넘치면 화면 옆으로 잘리고, 작으면 옆이 빔).
    /// 손가락 아래 사진은 손가락 아래에 그대로. 배치가 바뀌는 순간만 switchShown 이 짧게 겹쳐 바꿈
    private func applyPinch() {
        guard let state = pinch else { return }
        let shown = levels.indices.contains(state.shown) ? state.shown : state.base
        let columns = state.midColumns ?? levels[shown]
        let want = pinchSide(state) / max(1, gridLayout.side(columns: columns))
        let origin = gridFrame.origin
        let finger = CGPoint(x: origin.x + state.fingerX - collectionView.contentOffset.x, y: origin.y + state.fingerY)
        // 칸 자리를 프레임마다 다시 잡으면(15·31칸은 수백~2천 칸) 손가락을 못 따라가 버벅임.
        // 자리는 가끔만 잡고(조금 작게 잡아 둠), 그 사이는 격자 전체를 손가락 중심으로 키워서 보여 줌
        // Metal 로 그리면 촘촘한 배치(15·31칸)는 얼마나 키우든 Metal 로, 프레임마다 정확한 크기로 (뷰가 없어서 쌈)
        // Metal 핀치: 1칸이 끼지 않는 단계 사이에서는 칸 셀을 아예 안 쓰고 두 배치를 Metal 로 겹쳐 그림 (순정 방식)
        let metalPinch = metalView != nil && drawsInMetal && levels[state.base] > 1
            && (state.target.map { levels[$0] > 1 } ?? true)
        let exact = metalPinch || (metalView != nil && PhotoGridLayout.isCompact(columns) && drawsInMetal)
        let wantsStrips = exact || (CGFloat(columns) / want >= 12 && PhotoGridLayout.isCompact(columns)
            && drawsInMetal && !GridViewController.oldThumbPath)
        metalRefreshHeld = metalPinch
        defer { metalRefreshHeld = false }
        let needsLayout = exact || pinchLaid?.columns != columns || want < (pinchLaid?.scale ?? 0) || want > (pinchLaid?.scale ?? 0) * 1.7
            || wantsStrips != gridLayout.zoomStrips
        if needsLayout {
            // 칸이 적으면(크게 보임) 여유를 적게 둬서 덜 흐리게
            let scale = exact ? want : want * (columns >= 9 ? 0.8 : 0.92)
            let columnsChanged = pinchLaid?.columns != columns
            collectionView.transform = .identity
            // 한 줄 12칸부터는 줄로 (칸 셀을 수백 개 만드느라 끊기지 않게. 손을 떼면 칸으로 선명하게)
            // 화면 한 줄에 12칸 넘게 보일 때 (15칸 배치를 1.25배까지 키운 것, 31칸 배치는 2.5배까지)
            gridLayout.zoomStrips = wantsStrips
            // 촘촘한 배치(틈 없음)를 키우면 틈이 서서히 생김: 1배에 0, 약 2.3배부터 화면에서 2pt (순정 녹화: 키운 배치에 흰 줄)
            var gap: CGFloat = 0
            if PhotoGridLayout.isCompact(columns), !gridLayout.zoomStrips || exact {
                gap = min(2, max(0, (want - 1) * 1.5)) * scale / want
            }
            if metalPinch {
                // 보이는 배치가 적은 쪽이면 촘촘한 쪽에 맞춰 놓은 자리로
                var partner: Int?
                if let target = state.target {
                    let dense = levels[target] > levels[state.base] ? target : state.base
                    if dense != shown { partner = dense }
                }
                let placed = pinchPlacement(shown, pitch: pinchPitch(state), state, partner: partner)
                gridLayout.zoom = placed.zoom
                setPinchOffset(placed.offset)
            } else {
                gridLayout.zoom = PhotoGridLayout.Zoom(columns: columns, scale: scale, anchorX: state.fingerX, gap: gap)
                setPinchOffset(anchoredOffset(columns: columns, scale: scale, state))
            }
            pinchLaid = (columns, scale, finger)
            if columnsChanged, gridLayout.zoomStrips {
                // 같은 줄 번호라도 칸 수가 바뀌면 담기는 사진이 달라서 다시 그림
                let kind = PhotoGridLayout.stripKind
                for path in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
                    if let strip = collectionView.supplementaryView(forElementKind: kind, at: path) as? StripView {
                        configure(strip, section: path.section, row: path.item)
                    }
                }
            }
        }
        if let laid = pinchLaid {
            // 자리를 잡을 때의 손가락 자리(laid.finger)가 지금 손가락 자리로 오게, 그 점을 중심으로 want ÷ laid.scale 배
            let t = want / laid.scale
            let center = collectionView.center
            collectionView.transform = CGAffineTransform(translationX: finger.x - center.x - t * (laid.finger.x - center.x),
                                                         y: finger.y - center.y - t * (laid.finger.y - center.y))
                .scaledBy(x: t, y: t)
            if let metal = metalView, !metal.isHidden { metal.transform = collectionView.transform }
            // 칩은 사진과 함께 움직이되 크기는 그대로
            let inverse = CGAffineTransform(scaleX: 1 / t, y: 1 / t)
            for chip in boundaryChips.values { chip.transform = inverse }
        }
        if metalPinch {
            // 순정처럼: 늘 한 배치만 또렷하게 그리고(손가락 밑 줄은 제자리), 배치가 바뀌는 순간에만
            // 0.3초 동안 흐려지며 바뀜 (순정 alphaModeTransitionDuration 0.3, maxBlurRadius 5).
            // 전에는 손가락 진행에 따라 두 배치를 오래 겹쳐서 사진이 이중으로 보이고 밀리는 것처럼 보였음
            var layers: [(zoom: PhotoGridLayout.Zoom, offset: CGFloat, alpha: Float, blur: Float)] = []
            let side = pinchSide(state)
            let pitch = pinchPitch(state)
            func layer(_ index: Int, _ alpha: Float, _ blur: Float, partner: Int? = nil) {
                let placed = pinchPlacement(index, pitch: pitch, state, partner: partner)
                layers.append((placed.zoom, placed.offset, alpha, blur))
            }
            metalBlurCenter = CGPoint(x: state.fingerX - collectionView.contentOffset.x, y: state.fingerY)
            // 순정 녹화(번호 사진, 맨 아래): 촘촘한 쪽 배치를 늘 밑에 깔고, 적은 쪽 배치를 그 위에 얹음.
            // 적은 쪽이 화면보다 좁아지면 밑의 촘촘한 배치가 옆으로 보임. 바뀔 때는 위에 얹은 배치가 0.3초 동안 옅어지거나 진해짐 (흐림 없음)
            let shown = levels.indices.contains(state.shown) ? state.shown : state.base
            var top: Float = 1
            if let fade = metalFade {
                let t = (CACurrentMediaTime() - fade.start) / 0.3
                if t >= 1 { metalFade = nil } else { top = Float(t * t * (3 - 2 * t)) }
            }
            if let target = state.target {
                let dense = levels[target] > levels[state.base] ? target : state.base
                let sparse = dense == target ? state.base : target
                let sparseAlpha = shown == sparse ? top : 1 - top
                if sparseAlpha < 0.999 || side < levelSide(sparse) - 0.5 { layer(dense, 1, 0) }
                if sparseAlpha > 0.003 { layer(sparse, sparseAlpha, 0, partner: dense) }
            } else {
                layer(shown, 1, 0)
            }
            metalLayers = layers
            metalRefreshHeld = false
            refreshMetal()
        } else if !metalLayers.isEmpty {
            metalLayers = []
        }
        if let fade = pinchFade { placePinchFade(fade, state) }
    }

    /// 그 칸 수 배치의 칸 간격 (한 변 + 사이 틈)
    private func levelPitch(_ index: Int) -> CGFloat {
        levelSide(index) + gridLayout.spacing(columns: levels[index])
    }

    /// 핀치 중 그 칸 수 배치를 어떻게 놓을지. 순정 녹화(번호가 다 다른 사진, 전환 구간을 잘게)에서 읽은 대로:
    ///  · 두 배치의 칸 간격을 똑같이 맞춤 (pitch)
    ///  · 촘촘한 쪽(partner 없음): 손가락 밑 사진을 손가락 밑에 두고, 화면 가장자리가 비지 않게 옆으로만 밀어 맞춤
    ///  · 적은 쪽(partner = 촘촘한 쪽): 잡은 사진의 칸이 촘촘한 쪽의 그 사진 칸과 정확히 포개지게 놓음
    ///    → 겹칠 때 칸은 안 움직이고 안의 사진만 바뀜. 잡은 사진이 있는 줄은 두 배치가 같은 사진
    private func pinchZoom(_ index: Int, pitch: CGFloat, _ state: PinchState, partner: Int? = nil) -> PhotoGridLayout.Zoom {
        let count = levels[index]
        let scale = pitch / max(1, levelPitch(index))
        var gap: CGFloat = 0
        if PhotoGridLayout.isCompact(count) { gap = min(2, max(0, (scale - 1) * 1.5)) }
        var zoom = PhotoGridLayout.Zoom(columns: count, scale: scale, anchorX: state.fingerX, gap: gap)
        guard let frame = gridLayout.itemFrame(state.anchor, columns: count, scale: 1) else { return zoom }
        // 사진 안에서 손가락이 짚은 점. 다 갔을 때 가는 배치가 제자리(밀지 않은 자리)에 딱 놓이도록,
        // 가는 동안 그 점을 조금씩 옮김 (칸 하나 안팎이라 눈에 안 띔)
        var fraction = state.anchorFractionX
        if partner == nil, let target = state.target,
           let final = gridLayout.itemFrame(state.anchor, columns: levels[target], scale: 1), final.width > 0 {
            let last = (state.fingerX - final.minX) / final.width
            fraction += (last - fraction) * min(1, max(0, state.progress))
        }
        let anchorX = frame.minX + frame.width * fraction
        zoom.anchorX = anchorX
        if let partner, partner != index, let other = gridLayout.itemFrame(state.anchor, columns: levels[partner], scale: 1) {
            // 촘촘한 쪽에서 잡은 사진 칸의 왼쪽 끝이 화면 어디에 오는지 → 이쪽의 그 칸도 거기에
            let dense = pinchZoom(partner, pitch: pitch, state)
            let target = dense.anchorX + (other.minX - dense.anchorX) * dense.scale + dense.shiftX
            zoom.shiftX = target - (anchorX + (frame.minX - anchorX) * scale)
            return zoom
        }
        var shift = state.fingerX - anchorX
        let pad = traitCollection.userInterfaceIdiom == .pad
        let left = pad ? collectionView.safeAreaInsets.left : 0
        let right = collectionView.bounds.width - (pad ? collectionView.safeAreaInsets.right : 0)
        let newLeft = anchorX + (left - anchorX) * scale + shift
        let newRight = anchorX + (right - anchorX) * scale + shift
        if scale >= 1 {
            if newLeft > left { shift -= newLeft - left } else if newRight < right { shift += right - newRight }
        } else if state.target != nil {
            // (가는 중의 촘촘한 배치는 1배보다 작아지지 않음. 혹시 그러면 그대로 둠)
        } else {
            shift += right - newRight
        }
        zoom.shiftX = shift
        return zoom
    }

    /// 지금 칸 간격: 기준 칸 수와 가는 칸 수 사이를 progress 만큼
    private func pinchPitch(_ state: PinchState) -> CGFloat {
        let base = levelPitch(state.base)
        guard let target = state.target else { return base }
        return base + (levelPitch(target) - base) * min(1, max(0, state.progress))
    }

    /// 흐림을 걸 때의 기준점 (손가락. 이 뷰 좌표). 여기서 멀수록 두 배치의 사진이 어긋나서 더 흐림
    private var metalBlurCenter: CGPoint = .zero

    /// 핀치 중 마지막으로 칸 자리를 잡은 배치 (칸 수, 배율, 그때 손가락의 화면 자리)
    private var pinchLaid: (columns: Int, scale: CGFloat, finger: CGPoint)?

    /// 격자의 변형 전 자리 (핀치 중에는 변형이 걸려 있어 frame 을 못 씀)
    private var gridFrame: CGRect {
        let size = collectionView.bounds.size, center = collectionView.center
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    private func setPinchOffset(_ y: CGFloat) {
        collectionView.contentOffset = CGPoint(x: collectionView.contentOffset.x, y: y)
        collectionView.layoutIfNeeded()
    }

    /// 사라지는 중인 전 화면을 손가락을 따라 (뜰 때의 손가락 자리를 중심으로, 그때보다 칸이 커진 만큼) 옮김.
    /// 자르는 판은 지금 앨범 표지 아래부터 (표지를 덮지 않게)
    private func placePinchFade(_ fade: PinchFade, _ state: PinchState) {
        let frame = gridFrame
        var clipTop = frame.minY
        if let cover = gridLayout.coverHeight {
            clipTop = max(clipTop, frame.minY + cover - collectionView.contentOffset.y)
        }
        clipTop = min(clipTop, frame.maxY)
        fade.clip.frame = CGRect(x: frame.minX, y: clipTop, width: frame.width, height: frame.maxY - clipTop)
        let scale = pinchSide(state) / max(1, fade.side)
        let finger = CGPoint(x: frame.minX + state.fingerX - collectionView.contentOffset.x, y: frame.minY + state.fingerY)
        let center = CGPoint(x: finger.x + (fade.rect.midX - fade.finger.x) * scale,
                             y: finger.y + (fade.rect.midY - fade.finger.y) * scale)
        fade.image.transform = CGAffineTransform(scaleX: scale, y: scale)
        fade.image.center = CGPoint(x: center.x - frame.minX, y: center.y - clipTop)
    }

    private func removePinchFade() {
        pinchFade?.clip.removeFromSuperview()
        pinchFade = nil
    }

    /// 그 칸 수의 사진 줄이 scale 배일 때 손가락 아래 사진의 같은 점이 손가락 아래에 오는 스크롤 위치 (내용 끝을 넘지 않게)
    private func anchoredOffset(columns: Int, scale: CGFloat, _ state: PinchState, rubber: CGFloat = 0) -> CGFloat {
        let insets = collectionView.adjustedContentInset
        let top = -insets.top
        let height = gridLayout.contentHeight(columns: columns, scale: scale)
        let bottom = max(top, height + insets.bottom - collectionView.bounds.height)
        guard let frame = gridLayout.itemFrame(state.anchor, columns: columns, scale: scale) else {
            return min(max(top, collectionView.contentOffset.y), bottom)
        }
        let y = frame.minY + frame.height * state.anchorFraction - state.fingerY
        // rubber: 끝을 넘어간 만큼의 이 비율은 그대로 둠 (순정: 맨 아래에서 줄이면 바닥에 딱 붙지 않고 떠오름)
        if y > bottom { return bottom + (y - bottom) * rubber }
        if y < top { return top + (y - top) * rubber }
        return y
    }

    /// 핀치 중 끝을 넘어간 만큼을 얼마나 남길지. 순정 녹화에서 잡은 줄이 움직인 양으로 어림 (넘어간 만큼의 약 3/4 이 남음).
    /// 손을 떼면 0 으로 잦아듦
    private var pinchRubber: CGFloat = 0.75

    /// 핀치 중 그 배치의 자리와 스크롤 위치. 적은 쪽(partner 있음)은 잡은 사진의 칸이 촘촘한 쪽과 세로로도 포개지게
    private func pinchPlacement(_ index: Int, pitch: CGFloat, _ state: PinchState,
                                partner: Int? = nil) -> (zoom: PhotoGridLayout.Zoom, offset: CGFloat) {
        let zoom = pinchZoom(index, pitch: pitch, state, partner: partner)
        if let partner, partner != index {
            let dense = pinchPlacement(partner, pitch: pitch, state)
            if let theirs = gridLayout.itemFrame(state.anchor, columns: dense.zoom.columns, scale: dense.zoom.scale),
               let mine = gridLayout.itemFrame(state.anchor, columns: zoom.columns, scale: zoom.scale) {
                return (zoom, mine.minY - (theirs.minY - dense.offset))
            }
        }
        return (zoom, anchoredOffset(columns: zoom.columns, scale: zoom.scale, state, rubber: pinchRubber))
    }

    private func endPinch(velocity: CGFloat, cancelled: Bool) {
        collectionView.panGestureRecognizer.isEnabled = true
        guard var state = pinch, settleLink == nil else { return }
        guard let target = state.target else {
            commitPinch(toTarget: false)
            return
        }
        // 놓는 속도로 조금 더 갔을 자리가 0.3 을 넘으면 가는 칸 수로.
        // 더 가는 거리는 순정 zoomDecelerationRate 0.992(1ms 마다)로 계산: 속도 × 0.992 ÷ 0.008 ms = 속도 × 0.124초
        var finish = false
        var speed: CGFloat = 0
        if !cancelled {
            let ratio = levelSide(target) / levelSide(state.base)
            speed = abs(ratio - 1) > 0.001 ? velocity / state.startScale / (ratio - 1) : 0   // 초당 진행
            finish = state.progress + speed * 0.124 > 0.3
        }
        let goal: CGFloat = finish ? 1 : 0
        let distance = abs(goal - state.progress)
        guard distance > 0.001 else {
            commitPinch(toTarget: finish)
            return
        }
        settle = (from: state.progress, to: goal, start: CACurrentMediaTime(), velocity: speed)
        let link = CADisplayLink(target: self, selector: #selector(settleTick))
        link.add(to: .main, forMode: .common)
        settleLink = link
    }

    @objc private func settleTick() {
        guard var state = pinch, let settle else {
            commitPinch(toTarget: false)
            return
        }
        // 순정 값: zoomSpringStiffness 150, zoomSpringDamping 1 → 튕기지 않는 스프링 (각속도 √150 ≈ 12.2/초).
        // 놓는 순간의 속도를 그대로 이어받아 잦아듦. (녹화로 잰 "프레임마다 0.85배"와도 맞음)
        let seconds = CACurrentMediaTime() - settle.start
        let omega = 150.0.squareRoot()
        let offset = Double(settle.from - settle.to)
        let remaining = (offset + (Double(settle.velocity) + omega * offset) * seconds) * exp(-omega * seconds)
        let done = seconds > 1 || (seconds > 0.12 && abs(remaining) < 0.003)
        pinchRubber = done ? 0 : 0.75 * CGFloat((1 + omega * seconds) * exp(-omega * seconds))
        let x: CGFloat = done ? 1 : 0
        // 가는 쪽을 지나쳐 넘어가지는 않게 (칸 수 단계 밖으로 나가면 배치가 없음)
        state.progress = done ? settle.to : min(1, max(0, settle.to + CGFloat(remaining)))
        chooseShown(&state)
        pinch = state
        applyPinch()
        if x >= 1 { commitPinch(toTarget: settle.to >= 1) }
    }

    /// 칸 수를 정함 (손가락 아래 사진은 그 자리 그대로). 바뀌었으면 저장하고 그 크기에 맞는 썸네일을 다시 받음
    private func commitPinch(toTarget: Bool) {
        if isRoot { titleOverlay.subtitleAlpha = 1 }
        // Metal 로 그리던 핀치: 셀로 넘어가는 동안 빈 셀은 투명하게 (밑의 Metal 그림이 비침)
        if stockZoom != nil, metalView != nil { handoffCells = true }
        stockLink?.invalidate()
        stockLink = nil
        stockZoom = nil
        settleLink?.invalidate()
        settleLink = nil
        settle = nil
        #if DEBUG
        hitchStop()
        #endif
        // 표지 그림은 핀치가 어떻게 끝나든 바로 치움 (남으면 진짜 표지와 두 겹으로 보임)
        // 녹는 중인 전 화면은 끝까지 녹게 둠 (순정: 손을 뗀 뒤에도 이어서 사라짐)
        guard let state = pinch else { return }
        pinch = nil
        showCellsAfterPinch()
        pinchLaid = nil
        shownChipsKey = (-1, 0, 0)
        metalLayers = []
        metalFade = nil
        metalFadeLink?.invalidate()
        metalFadeLink = nil
        collectionView.transform = .identity
        metalView?.transform = .identity
        for chip in boundaryChips.values { chip.transform = .identity }
        let index = (toTarget ? state.target : nil) ?? state.base
        let newColumns = levels[index]
        let offset = anchoredOffset(columns: newColumns, scale: 1, state)
        // 31칸으로 끝나면 바로 줄 모드로 (칸 2천 개를 만들지 않음. 표에 없는 사진이 있으면 뒤에 칸으로 되돌아감)
        gridLayout.strips = (newColumns == densestColumns || (metalView != nil && PhotoGridLayout.isCompact(newColumns)))
            && restsInMetal(newColumns) && moments == nil && !selecting
            && drawsInMetal && !GridViewController.oldThumbPath
        gridLayout.zoom = nil
        gridLayout.zoomStrips = false
        gridLayout.columns = newColumns
        collectionView.contentOffset = CGPoint(x: collectionView.contentOffset.x, y: offset)
        collectionView.layoutIfNeeded()
        collectionView.panGestureRecognizer.isEnabled = true
        if newColumns != columns {
            let grew = newColumns < columns
            columns = newColumns
            if isRoot {
                saveRootColumns(columns)
            } else {
                savedAlbumColumns = columns
            }
            if !PhotoGridLayout.isCompact(newColumns) {
                Thumbs.manager.stopCachingImagesForAllAssets()
                warmedAround = nil
            }
            DenseThumbs.shared.cancelWarm()
            updateThumbSize()
            // 넓은 아이패드 앨범: 이미 떠 있는 칸의 모양도 새 칸 수에 맞춤
            if isWideAlbum, aspectGrid {
                for path in collectionView.indexPathsForVisibleItems where !isAddTile(path) {
                    if let cell = collectionView.cellForItem(at: path) as? AssetCell { applyShape(cell, assetAt(path)) }
                }
                collectionView.layoutIfNeeded()
            }
            // 칸이 커졌으면 보이는 칸만 더 큰 썸네일로 (작아졌으면 지금 그림으로 충분)
            if grew { reloadVisibleThumbnails() }
            alignShortContent()
            updateModeBar()
            updateYearChip()
        }
        // Metal 로 그리던 핀치가 셀(1·3·5칸)로 끝나면, 셀 그림이 다 올 때까지 Metal 그림을 셀 위에 두었다가 사라지게
        // (셀은 작은 그림·빈 칸으로 시작해서 선명 → 흐림 → 선명으로 번쩍임)
        if metalView != nil, !gridLayout.tilesHidden, handoffCells { beginMetalHandoff() } else { endCellHandoff() }
        DispatchQueue.main.async { [weak self] in self?.warmMetal() }
        // 칸 수가 그대로여도 (취소) 미뤄 둔 막대 상태를 맞춤
        updateModeBar()
        updateBarShade()
        updateYearChip()
        if isRoot {
            updateStartsBelowTitle()
            updateTitleOverlay()
        }
        setCoverHidden(false)
        updateCompactTitle(animated: true)
        if reloadPending && !transitioning {
            reloadPending = false
            reloadFromLibrary(force: false)
        }
    }

    /// 칸 수를 바꾸던 중이면 가까운 쪽으로 바로 마침 (다시 불러오기·화면 전환·선택 전에)
    private func finishPinchNow() {
        guard let state = pinch else {
            settleLink?.invalidate()
            settleLink = nil
            settle = nil
            removePinchFade()
            return
        }
        if let zoom = stockZoom {
            stockCommit(level: zoom.target ?? zoom.closestLinear(zoom.displayWidth))
            return
        }
        // 자리 잡는 중이면 그 끝으로, 아니면 지금 그리는 배치로
        let toTarget = settle.map { $0.to >= 1 } ?? (state.target != nil && state.shown == state.target)
        commitPinch(toTarget: toTarget)
    }

    /// 순정 아이폰: 세로 3칸은 가로에서 5칸으로, 다시 세로로 돌리면 3칸으로. 가로에서 손으로 바꾼 칸 수는 그대로
    private func matchColumnsToOrientation(_ size: CGSize) {
        guard traitCollection.userInterfaceIdiom == .phone, levels.contains(3), levels.contains(5) else { return }
        let landscape = size.width > size.height
        let target: Int
        if landscape, columns == 3 {
            target = 5
        } else if !landscape, widenedForLandscape, columns == 5 {
            target = 3
        } else {
            if !landscape { widenedForLandscape = false }
            return
        }
        widenedForLandscape = landscape
        columns = target
        gridLayout.columns = target
        updateThumbSize()
        reloadKeepingSelection()
    }

    /// 돌릴 때: 최신 끝에 있었으면 끝에 그대로, 아니면 화면 맨 위 사진이 그대로 맨 위에 (순정)
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        guard isViewLoaded, collectionView != nil, !sections.isEmpty else { return }
        finishPinchNow()
        // 순정: 화면 크기가 바뀌면 (맨 위에서 두 화면 넘게 내려와 있으면) 마지막 줄을 다시 꽉 채움
        if scrollDepth > 2 { gridLayout.fillLastRow(columns: columns) }
        let wasAtLatest = isAtLatest
        // 한 식으로 이으면 Xcode 26 이 시간 안에 풀지 못해서 나눔
        let visibleTop: CGFloat = collectionView.contentOffset.y + collectionView.adjustedContentInset.top - 1
        var topItem: IndexPath?
        var topY = CGFloat.greatestFiniteMagnitude
        for path in collectionView.indexPathsForVisibleItems {
            guard let y = gridLayout.layoutAttributesForItem(at: path)?.frame.minY, y >= visibleTop, y < topY else { continue }
            topItem = path
            topY = y
        }
        let wasAtTop = !isRoot && collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 1
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self else { return }
            self.matchColumnsToOrientation(size)
            self.collectionView.layoutIfNeeded()
            if wasAtTop {
                self.collectionView.contentOffset.y = -self.collectionView.adjustedContentInset.top
            } else if wasAtLatest {
                self.scrollToLatest()
            } else if let topItem, let frame = self.gridLayout.layoutAttributesForItem(at: topItem)?.frame {
                let inset = self.collectionView.adjustedContentInset
                let maxOffset = max(-inset.top, self.collectionView.contentSize.height + inset.bottom - self.collectionView.bounds.height)
                let y = min(max(-inset.top, frame.minY - inset.top), maxOffset)
                self.collectionView.setContentOffset(CGPoint(x: self.collectionView.contentOffset.x, y: y), animated: false)
            }
        }, completion: { [weak self] _ in
            guard let self, wasAtLatest else { return }
            self.scrollToLatest()
            self.updateModeBar()
        })
    }

    /// 사이드바가 열리고 닫히면 보던 자리를 되돌림. 알려 올 때는 격자가 이미 새 너비라, 멈출 때마다 적어 둔 자리를 씀
    private var settledAnchor: (item: IndexPath?, latest: Bool, width: CGFloat)?
    private var settleToken = 0
    private func noteAnchorSoon() {
        guard traitCollection.userInterfaceIdiom == .pad else { return }
        settleToken += 1
        let token = settleToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.settleToken == token, !self.sections.isEmpty, !self.needsScrollToLatest, !self.isPinching else { return }
            self.settledAnchor = (self.topVisibleItem(), self.isRoot && self.isAtLatest, self.gridLayout.contentWidth)
        }
    }

    private func restoreAfterSidebar() {
        guard traitCollection.userInterfaceIdiom == .pad, !sections.isEmpty else { return }
        guard let anchor = settledAnchor, abs(anchor.width - gridLayout.contentWidth) > 1 else {
            if settledAnchor == nil { noteAnchorSoon() }
            return
        }
        settledAnchor = nil
        // 애니메이션 안이라 contentSize 가 아직 옛 높이일 수 있음 → 배치에 바로 물어 정함
        gridLayout.invalidateLayout()
        collectionView.layoutIfNeeded()
        let inset = collectionView.adjustedContentInset
        let end = max(-inset.top, gridLayout.collectionViewContentSize.height + inset.bottom - collectionView.bounds.height)
        var y = newestFirst ? -inset.top : end
        if !anchor.latest {
            guard let item = anchor.item, let frame = gridLayout.layoutAttributesForItem(at: item)?.frame else { return }
            y = min(max(-inset.top, frame.minY - inset.top), end)
        }
        collectionView.contentSize = gridLayout.collectionViewContentSize
        collectionView.contentOffset.y = y
        updateTitleOverlay()
        noteAnchorSoon()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        guard isViewLoaded, collectionView != nil else { return }
        let wasAtLatest = isRoot && !needsScrollToLatest && isAtLatest
        // 순정 아이패드 보관함: 마지막 줄이 화면 끝에 닿음 (선택 중에는 아래 막대 위에서 끝남)
        collectionView.contentInset.bottom = isRoot && isPadWide && !selecting ? 0 : view.safeAreaInsets.bottom
        // 순정 아이폰 보관함: 마지막 줄과 탭 막대 사이가 10pt 뜸
        if isRoot, traitCollection.userInterfaceIdiom == .phone { collectionView.contentInset.bottom += 10 }
        // 아이패드 사이드바가 열리고 닫히면 사진 자리를 다시 잼
        if traitCollection.userInterfaceIdiom == .pad {
            collectionView.collectionViewLayout.invalidateLayout()
            // 제목·연도 칩·아래 붙임도 새 자리로 (크기는 그대로라 저절로 다시 놓이지 않음)
            view.setNeedsLayout()
        }
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(top: view.safeAreaInsets.top, left: 0,
                                                                    bottom: view.safeAreaInsets.bottom, right: 0)
        if wasAtLatest { scrollToLatest() }
    }

    // MARK: - 데이터

    @objc private func accessibilityChanged() {
        guard isViewLoaded else { return }
        if canUseStrips { scheduleStripCheck(after: 0.6) } else { leaveStrips() }
    }

    @objc private func libraryChanged() {
        // 화면 전환 중이나 칸 수를 바꾸는 중에는 끝난 뒤에 반영
        if transitioning || isPinching {
            reloadPending = true
            return
        }
        reloadFromLibrary(force: false)
    }

    private var folderIsGone: Bool {
        let snapshot = Library.shared.snapshot
        return snapshot.loaded && folder.isUser && !snapshot.folders.contains { $0.id == folder.id }
    }

    /// 켤 때의 임시·빈 목록으로 만들면 저장해 둔 썸네일을 '없는 사진'으로 보고 모두 지움 → 전체 목록일 때만
    private func buildThumbStore() {
        let snapshot = Library.shared.snapshot
        guard folder.id == "all", isRoot, snapshot.loaded, !snapshot.isProvisional("all") else { return }
        ThumbStore.shared.build(Library.shared.list(for: "all", newestFirst: false))
    }

    /// 보이는 칸의 하트를 새 값으로 (보기 화면에서 즐겨찾기를 바꾸고 돌아온 경우)
    private func refreshVisibleHearts() {
        let compact = isDense
        for path in collectionView.indexPathsForVisibleItems {
            guard path.section < sections.count, path.item < sections[path.section].range.count,
                  let cell = collectionView.cellForItem(at: path) as? AssetCell else { continue }
            cell.setFavorite(!compact && assetAt(path).isFavorite)
        }
    }

    private func reloadFromLibrary(force: Bool) {
        finishPinchNow()
        let snapshot = Library.shared.snapshot
        if folderIsGone {
            // 폴더가 지워짐. 위에 보기 화면이 떠 있으면 돌아왔을 때(viewDidAppear) 닫음
            if navigationController?.topViewController === self {
                navigationController?.popViewController(animated: true)
            }
            return
        }
        // 임시 목록(켤 때 먼저 보여 주는 자동 분류·미분류)은 사진 목록이 없거나 표지 한 장뿐이라 전체 목록이 올 때까지 비워 둠
        let provisional = snapshot.isProvisional(folder.id)
        // 앨범 안은 순정처럼 오래된 항목 순이 기본 (같은 저장소를 뒤집어 봄)
        let new = provisional ? AssetList.empty : arranged(Library.shared.list(for: listID, newestFirst: newestFirst))
        if !force && new.orderVersion == list.orderVersion {
            list = new   // 들어 있는 사진·순서는 같고, 즐겨찾기·편집 상태가 바뀐 새 값으로
            refreshHero()   // 이름·표지가 바뀌었을 수 있음
            // 편집된 사진은 디스크 썸네일을 새로 (이름에 수정 시각이 들어 있어 없는 것만 만듦)
            buildThumbStore()
            // 보이는 칸 그림도 새로 (편집으로 그림이 바뀌었을 수 있음)
            reloadVisibleThumbnails()
            refreshVisibleHearts()
            return
        }

        // 고른 사진은 ID 로 기억했다가 새 목록에서 찾아 다시 고름 (목록 전체를 훑지 않음)
        let keep = selectedAssets().map(\.localIdentifier)
        // 최신 쪽 끝을 보고 있었으면 새 사진이 들어와도 끝에 머묾 (순정처럼)
        let stayAtLatest = isRoot && !needsScrollToLatest && isAtLatest
        // 사진이 빠지거나 들어와도 보던 줄이 제자리에 남게: 화면 가운데에 가까운 사진들을 기억
        let anchors = stayAtLatest ? [] : centerAnchors()
        list = new
        slideCover = nil
        buildThumbStore()
        buildSections()
        gridLayout.alignsToEnd = isRoot && !newestFirst
        gridLayout.setSections(layoutCounts)
        buildAspectTable()
        // 격자가 새 칸 수를 먼저 읽어야 함 (옛 수로 배치를 다시 잡으면 없는 칸을 찾다 죽음)
        collectionView.reloadData()
        refillAfterCountChange()
        // 목록이 바뀌면 '사진이 적으면 제목 아래부터'도 다시 (켜자마자 빈 목록일 때 넣은 여백이 남지 않게)
        alignShortContent()
        if Library.shared.status == .notDetermined {
            // 아직 묻는 중
            collectionView.backgroundView = nil
        } else if !Library.shared.canRead {
            emptyLabel.text = "사진 접근 권한이 필요해요.\n앨범 탭에서 설정을 열 수 있어요."
            collectionView.backgroundView = emptyLabel
        } else {
            emptyLabel.text = libraryFilter == .all ? "사진이 없어요" : "조건에 맞는 사진이 없어요"
            collectionView.backgroundView = (list.isEmpty && !provisional) ? emptyLabel : nil
        }

        if selecting && !keep.isEmpty {
            for flat in list.indexes(ofIDs: keep) {
                guard let path = indexPath(forFlat: flat) else { continue }
                collectionView.selectItem(at: path, animated: false, scrollPosition: [])
            }
        }
        if stayAtLatest { scrollToLatest() } else { restore(anchors) }
        // 처음 권한을 준 직후처럼 화면이 다 잡힌 뒤에 사진이 들어오면 배치가 다시 안 불려 맨 위(가장 오래된)에 머묾
        if isRoot, needsScrollToLatest, !list.isEmpty { view.setNeedsLayout() }
        updateChrome()
        if !isRoot { updateYearChip() }   // 정렬을 바꾸면 칩도 바로
        refreshMomentsIfShown()
    }

    /// 화면 가운데에 가까운 차례로, 보이는 사진과 그 사진의 화면 위 높이
    private func centerAnchors() -> [(id: String, y: CGFloat)] {
        guard collectionView != nil, !list.isEmpty else { return [] }
        let bounds = collectionView.bounds
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        return collectionView.indexPathsForVisibleItems.compactMap { path -> (id: String, y: CGFloat, d: CGFloat)? in
            guard !isAddTile(path), path.section < sections.count, path.item < sections[path.section].range.count,
                  let frame = gridLayout.layoutAttributesForItem(at: path)?.frame else { return nil }
            let d = abs(frame.midY - center.y) * 4 + abs(frame.midX - center.x)
            return (assetAt(path).localIdentifier, frame.minY - bounds.minY, d)
        }
        .sorted { $0.d < $1.d }
        .prefix(60)
        .map { ($0.id, $0.y) }
    }

    /// 기억한 사진 중 아직 남은 첫 사진을 원래 높이에 다시 둠
    private func restore(_ anchors: [(id: String, y: CGFloat)]) {
        guard !anchors.isEmpty else { return }
        collectionView.layoutIfNeeded()
        for anchor in anchors {
            guard let path = indexPath(forAssetID: anchor.id),
                  let frame = gridLayout.layoutAttributesForItem(at: path)?.frame else { continue }
            let inset = collectionView.adjustedContentInset
            let maxOffset = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
            let y = min(max(-inset.top, frame.minY - anchor.y), maxOffset)
            collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: y), animated: false)
            return
        }
    }

    /// 날짜별 묶음. 앨범 안은 한 덩어리. 보관함·미분류는 앞의 몇천 장만 바로 날짜로 나누고(메인 줄에서 전부 읽지 않게)
    /// 나머지는 한 묶음으로 둔 뒤, 전체 묶음을 Library 가 뒤에서 계산해 오면 바꿔 넣음
    private func buildSections() {
        // 날짜로 나누지 않고 한 덩어리 (앨범 안, 그리고 순정 iOS 27 처럼 보관함·미분류도)
        // 내 앨범은 비어 있어도 표지와 '+' 칸이 보이게 한 덩어리를 둠
        sections = list.isEmpty && !showsAddTile ? [] : [(day: Date(), range: 0..<list.count)]
    }

    // MARK: - 내 앨범 끝의 '+' 칸 (순정 iOS 27: 누르면 사진을 골라 이 앨범에 넣음)

    /// 사진 앱에서 만든 내 앨범이고, 고른 것만 보는 중이 아닐 때
    private var showsAddTile: Bool {
        // 순정처럼 선택 중에는 숨김
        !isRoot && folder.albumID != nil && !selecting
    }

    /// 배치에 넘기는 칸 수 (마지막 묶음에 '+' 칸 하나 더)
    private var layoutCounts: [Int] {
        var counts = sections.map { $0.range.count }
        if showsAddTile, !counts.isEmpty { counts[counts.count - 1] += 1 }
        return counts
    }

    private func isAddTile(_ indexPath: IndexPath) -> Bool {
        showsAddTile && indexPath.section == sections.count - 1 && indexPath.item == sections[indexPath.section].range.count
    }

    /// 앨범 목록의 꾹 누른 메뉴에서 고른 것 (열린 뒤 한 번 실행)
    enum OpenAction { case addPhotos, slideshow }
    var actionAfterOpening: OpenAction?

    private func runActionAfterOpening(tries: Int = 0) {
        guard let action = actionAfterOpening else { return }
        // 확대 전환이 다 끝나고 화면에 올라온 뒤에 띄움 (전환 중에는 띄우는 게 무시됨)
        if (transitionCoordinator != nil || view.window == nil || presentedViewController != nil
            || navigationController?.transitionCoordinator != nil), tries < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.runActionAfterOpening(tries: tries + 1) }
            return
        }
        actionAfterOpening = nil
        switch action {
        case .addPhotos: presentAddPicker()
        case .slideshow: startSlideshow()
        }
    }

    private func presentAddPicker() {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.selectionLimit = 0
        config.selection = .ordered
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    /// 최신순인지. 순정 iOS 27 처럼 보관함·미분류·앨범 모두 오래된 순(최신이 맨 아래)이 기본, 정렬 메뉴로 바꿈
    private var newestFirst: Bool {
        sortMode == .newest
    }

    /// 순정 iOS 27 정렬: 내 앨범은 '사용자 설정 순서'(앨범에 넣은 순서)가 기본, 나머지는 오래된 항목 순
    private var sortMode: GridSort {
        if let raw = Prefs.gridSorts[folder.id], let mode = GridSort(rawValue: raw),
           mode != .custom || hasCustomOrder { return mode }
        if Prefs.newestFirstAlbums.contains(folder.id) { return .newest }
        return !isRoot && hasCustomOrder ? .custom : .oldest
    }

    /// 넣은 순서가 있는 앨범인지 (내 앨범, 숨김 목록 앨범)
    private var hasCustomOrder: Bool {
        folder.albumID != nil || Library.shared.extraOrder[folder.id] != nil
    }

    /// 사용자 설정 순서·필터를 반영한 목록
    private func arranged(_ base: AssetList) -> AssetList {
        var result = base
        if sortMode == .custom, let order = Library.shared.extraOrder[folder.id] {
            result = AssetList.make(order)
        } else if sortMode == .custom, let id = folder.albumID, let album = Library.shared.album(id: id) {
            // 사진 앱 앨범의 순서 그대로 (정렬 없이 읽으면 앨범 순서).
            // 이 앨범이 정말 바뀐 때만 다시 읽음 (맥은 iCloud 동기화로 '바뀜'이 쉴 새 없이 와서 매번 읽으면 스크롤이 멈춤)
            if albumOrder?.albumID != id { albumOrder = AlbumOrder(album: album, id: id) }
            result = albumOrder!.list()
        }
        // 보관함의 즐겨찾기·비디오는 listID 로 이미 걸러짐. 나머지 필터는 여기서
        let needsFilter: Bool
        switch libraryFilter {
        case .all: needsFilter = false
        case .notInAlbum: needsFilter = folder.id != "all"
        case .favorites, .videos: needsFilter = folder.id != "all"
        case .photos, .screenshots, .live, .edited, .captured: needsFilter = true
        }
        // 보기 옵션: 스크린샷을 보관함에서 빼기 (순정 보기 옵션 › 보기: 스크린샷)
        let hideScreens = folder.id == "all" && !Prefs.libraryShowsScreenshots && libraryFilter != .screenshots
        let byAdded = folder.id == "all" && Prefs.libraryByAdded
        guard needsFilter || hideScreens || byAdded else { return result }
        // 보관함이 그대로면(즐겨찾기 등 값만 바뀜) 거른 결과도 같은 것으로 봐야 다시 그리며 깜빡이지 않음
        let filter = libraryFilter
        let cameras = filter == .captured ? Library.shared.classifier.snapshotCache() : [:]
        var kept = result.array().filter { asset -> Bool in
            let isScreen = asset.mediaSubtypes.contains(.photoScreenshot)
            if hideScreens && isScreen { return false }
            if filter == .captured { return !isScreen && cameras[asset.localIdentifier]?.cat == .camera }
            return !needsFilter || filter.matches(asset)
        }
        if byAdded, #available(iOS 26.0, *) {
            let newest = newestFirst
            let dated: [(PHAsset, Date)] = kept.map { ($0, $0.addedDate ?? $0.creationDate ?? .distantPast) }
            let sorted = dated.sorted { (a, b) -> Bool in newest ? a.1 > b.1 : a.1 < b.1 }
            kept = sorted.map { $0.0 }
        }
        return AssetList.make(kept)
    }

    /// 실제로 읽는 목록 (보관함은 필터에 따라 즐겨찾기·비디오 목록으로)
    private var listID: String {
        guard folder.id == "all" else { return folder.id }
        switch libraryFilter {
        case .favorites: return "favorites"
        case .videos: return "videos"
        case .notInAlbum: return "unsorted"
        default: return "all"
        }
    }

    /// 앨범 카드에서 열리고 닫히는 확대 전환이 맞출 자리: 화면 맨 위의 정사각형 (이 화면 좌표).
    /// 표지의 스크롤 위치를 따라가지 않음 — 따라가면 위로 넘겨 둔 격자에서는 화면 밖 자리가 되고,
    /// 맨 위에서 당겨 늘어나는(고무줄) 동안에는 매 순간 자리가 바뀌어 전환 끝에서 튐.
    /// 맨 위에 있을 때는 표지와 정확히 같은 자리라 열릴 때는 그대로 표지에 맞음
    func zoomCoverRect() -> CGRect {
        var size = isViewLoaded ? view.bounds.size : .zero
        if size.width <= 0 { size = navigationController?.view.bounds.size ?? .zero }
        let cover = (size.width * PhotoGridLayout.coverRatio(size)).rounded() - PhotoGridLayout.coverGap
        let height = min(cover, size.height > 0 ? size.height : cover)
        return CGRect(x: 0, y: 0, width: size.width, height: height)
    }

    /// 목록 안의 차례 → 칸 자리 (묶음을 반으로 나눠 찾음)
    private func indexPath(forFlat flat: Int) -> IndexPath? {
        guard flat >= 0, flat < list.count, !sections.isEmpty else { return nil }
        var low = 0, high = sections.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if sections[mid].range.lowerBound <= flat { low = mid } else { high = mid - 1 }
        }
        let range = sections[low].range
        guard range.contains(flat) else { return nil }
        return IndexPath(item: flat - range.lowerBound, section: low)
    }

    /// 그 사진의 칸 자리 (없으면 nil). near 는 그 사진이 있을 만한 차례 (보기 화면의 지금 차례)
    private func indexPath(forAssetID id: String, near hint: Int? = nil) -> IndexPath? {
        guard let flat = list.index(ofID: id, near: hint) else { return nil }
        return indexPath(forFlat: flat)
    }

    /// 사진 전환이 시작하고 돌아올 자리 (그 사진 칸의 그림 판). 화면 밖이면 nil
    func thumbnailView(forAssetID id: String) -> UIView? {
        guard isViewLoaded, collectionView != nil, let path = indexPath(forAssetID: id) else { return nil }
        return (collectionView.cellForItem(at: path) as? AssetCell)?.zoomSourceView
    }

    var transitionScrollView: UIScrollView? { collectionView }

    /// 사진 전환(PhotoTransitionAnimator)이 쓸 칸의 그림 판과 그 썸네일. near 는 보기 화면의 지금 차례 (찾기 빠르게).
    /// reveal 이면(닫힐 때) 그 칸이 화면 밖이거나 막대에 가려 있으면 먼저 그 칸이 가운데 오게 스크롤함 (순정처럼)
    func transitionSource(forAssetID id: String, near hint: Int?, reveal: Bool) -> (view: UIView, image: UIImage?)? {
        guard isViewLoaded, collectionView != nil, let path = indexPath(forAssetID: id, near: hint) else { return nil }
        if reveal, let frame = gridLayout.layoutAttributesForItem(at: path)?.frame {
            collectionView.layoutIfNeeded()
            var visible = view.bounds.inset(by: view.safeAreaInsets)
            visible.size.height -= max(0, collectionView.contentInset.bottom - view.safeAreaInsets.bottom)   // 마지막 줄 밑 틈
            let rect = collectionView.convert(frame, to: view)
            if !visible.contains(rect) {
                // 순정: 보일 만큼만 스크롤 (가운데로 옮기지 않음)
                var offset = collectionView.contentOffset.y
                if rect.minY < visible.minY { offset -= visible.minY - rect.minY }
                else if rect.maxY > visible.maxY { offset += rect.maxY - visible.maxY }
                let inset = collectionView.adjustedContentInset
                let maxOffset = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
                collectionView.contentOffset.y = min(max(-inset.top, offset), maxOffset)
                collectionView.layoutIfNeeded()
            }
        }
        guard let cell = collectionView.cellForItem(at: path) as? AssetCell else { return nil }
        return (cell.zoomSourceView, cell.imageView.image)
    }

    /// '모든 사진에서 보기': 그 사진이 화면 가운데 오게 스크롤 (보관함 탭에서 씀)
    func reveal(assetID id: String) {
        loadViewIfNeeded()
        if selecting { setSelecting(false) }
        if list.index(ofID: id) == nil { reloadFromLibrary(force: false) }
        guard let path = indexPath(forAssetID: id) else { return }
        view.layoutIfNeeded()
        collectionView.layoutIfNeeded()
        collectionView.scrollToItem(at: path, at: .centeredVertically, animated: false)
    }

    /// 그 자리의 사진. 줄 모드에서는 셀이 없어서 배치에서 계산
    private func itemPath(at point: CGPoint) -> IndexPath? {
        gridLayout.itemIndexPath(at: point) ?? collectionView.indexPathForItem(at: point)
    }

    private func flatIndex(_ indexPath: IndexPath) -> Int {
        sections[indexPath.section].range.lowerBound + indexPath.item
    }

    private func assetAt(_ indexPath: IndexPath) -> PHAsset {
        list[flatIndex(indexPath)]
    }

    private func selectedAssets() -> [PHAsset] {
        guard selecting, let paths = collectionView?.indexPathsForSelectedItems else { return [] }
        return paths.sorted().compactMap { path in
            guard path.section < sections.count, path.item < sections[path.section].range.count else { return nil }
            return assetAt(path)
        }
    }

    private func dayTitle(_ day: Date) -> String {
        // 촬영 날짜가 없는 사진은 아주 옛날 날짜로 묶여 있음
        day < Date(timeIntervalSince1970: -30_000_000_000) ? "날짜 없음" : dayFormatter.string(from: day)
    }

    // MARK: - 격자

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].range.count + (showsAddTile && section == sections.count - 1 ? 1 : 0)
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if isAddTile(indexPath) {
            return collectionView.dequeueReusableCell(withReuseIdentifier: AddTileCell.reuse, for: indexPath)
        }
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: AssetCell.reuse, for: indexPath) as! AssetCell
        let asset = assetAt(indexPath)
        let id = asset.localIdentifier
        if cell.assetID != id { cell.imageView.image = nil }
        cell.assetID = id
        cell.spokenAsset = asset
        // 셀로 넘어가는 중: 그림이 오기 전엔 투명 (회색 칸 대신 밑의 Metal 그림)
        cell.imageView.backgroundColor = (handoffCells || showsWholePhoto) ? .clear : .secondarySystemBackground
        cell.selecting = selecting
        // 끝까지 오므린 보관함(25칸)은 칸이 1000개 넘게 보여서 하트·길이는 그리지 않음 (순정도 안 보임)
        let dense = isDense
        cell.setDuration(!dense && asset.mediaType == .video ? asset.duration : nil)
        cell.setFavorite(!dense && asset.isFavorite)
        applyShape(cell, asset)
        loadThumbnail(into: cell, asset: asset)
        return cell
    }

    /// 칸에 사진 전체를 보이는지 (종횡비 격자. 순정 아이패드 앨범의 촘촘한 칸은 늘 정사각형)
    private var showsWholePhoto: Bool {
        aspectGrid && columns > 1 && !(isWideAlbum && PhotoGridLayout.isCompact(columns))
    }

    /// 지금 칸 수에 맞는 칸 모양 (정사각형 · 사진 전체 · 둥근 사진 판)
    private func applyShape(_ cell: AssetCell, _ asset: PHAsset) {
        let fits = showsWholePhoto
        let airy = fits && isWideAlbum
        cell.aspectFit = fits
        cell.photoRatio = airy && asset.pixelHeight > 0 ? CGFloat(asset.pixelWidth) / CGFloat(asset.pixelHeight) : nil
        // 순정: 사진 한 장씩 보이는 칸(1·3·5)은 모서리를 살짝 둥글게
        let corner = airy ? PhotoGridLayout.airyCornerRadius
            : (PhotoGridLayout.isCompact(columns) || fits ? 0 : PhotoGridLayout.cornerRadius)
        if cell.imageView.layer.cornerRadius != corner { cell.imageView.layer.cornerRadius = corner }
    }

    /// 지금 칸 수에 맞는 크기로 썸네일을 받음 (받는 동안은 지금 그림을 그대로 둠)
    private func loadThumbnail(into cell: AssetCell, asset: PHAsset) {
        let id = asset.localIdentifier
        // 순정 PXGThumbnailRequestQueue: 칸이 화면에 들어오는 그 자리에서 사진 앱 썸네일 표 그림을 먼저 (디코딩 없이 0.2ms 안팎).
        // 흰 칸이 보이지 않게. 더 선명한 그림은 뒤이어 덮음
        if cell.imageView.image == nil, !cell.aspectFit, !handoffCells,
           let table = StockThumbs.shared.image(asset, pixels: max(thumbSize.width, thumbSize.height)) {
            cell.imageView.image = table
        }
        if isDense {
            if cell.requestID != PHInvalidImageRequestID {
                Thumbs.manager.cancelImageRequest(cell.requestID)
                cell.requestID = PHInvalidImageRequestID
            }
            let side = ThumbStore.side(for: thumbSize)
            if let waiting = cell.diskAsset, waiting.localIdentifier != id {
                ThumbStore.shared.cancel(waiting, side: side)   // 화면에서 나간 칸이 부른 것
            }
            cell.diskAsset = nil
            // 31칸은 표의 그림을 먼저: 줄 모드와 같은 그림이라 칸 ↔ 줄이 바뀌는 순간이 안 보임
            if side <= ThumbTable.side, !cell.aspectFit, !GridViewController.oldThumbPath,
               let small = ThumbStore.shared.instant(asset) {
                cell.imageView.image = small
                return
            }
            if let ready = DenseThumbs.shared.image(for: id, size: thumbSize) ?? ThumbStore.shared.cached(asset, side: side) {
                cell.imageView.image = ready
                return
            }
            // 풀린 화소 표의 작은 그림은 바로 (31칸은 이게 제 크기, 15칸은 선명한 것이 뒤따라 옴)
            if !cell.aspectFit, !GridViewController.oldThumbPath, let small = ThumbStore.shared.instant(asset) {
                cell.imageView.image = small
                if side <= ThumbTable.side { return }
            } else {
                ThumbStore.misses += 1
            }
            cell.diskAsset = asset
            // 디스크에 만들어 둔 작은 썸네일이 있으면 그것 (사진 앱에 묻는 것보다 훨씬 빠름), 없으면 사진 앱에
            ThumbStore.shared.load(asset, side: side) { [weak self, weak cell] image in
                if let cell, cell.diskAsset?.localIdentifier == id { cell.diskAsset = nil }
                guard let cell, cell.assetID == id else { return }
                if let image {
                    cell.imageView.image = image
                } else {
                    self?.requestFromPhotos(into: cell, asset: asset)
                }
            }
            return
        }
        // 큰 칸: 그림이 아직 없으면 순정처럼 사진 앱 썸네일 표 그림을 그 자리에서 (디코딩 거의 없이). 선명한 것이 곧 덮음
        if cell.imageView.image == nil, !handoffCells, !cell.aspectFit, columns > 1 {
            #if DEBUG
            let t0 = CACurrentMediaTime()
            #endif
            let pixels = max(thumbSize.width, thumbSize.height)
            if let table = StockThumbs.shared.image(asset, pixels: pixels) ?? ThumbStore.shared.instant(asset) {
                cell.imageView.image = table
            }
            #if DEBUG
            GridViewController.stockCellTime += CACurrentMediaTime() - t0
            GridViewController.stockCellCount += 1
            if GridViewController.stockCellCount % 100 == 0 {
                NSLog("GALDBG stockcell avg %.2fms", GridViewController.stockCellTime / Double(GridViewController.stockCellCount) * 1000)
            }
            #endif
        }
        requestFromPhotos(into: cell, asset: asset)
    }

    #if DEBUG
    static var stockCellTime: Double = 0
    static var stockCellCount = 0
    #endif

    private func requestFromPhotos(into cell: AssetCell, asset: PHAsset) {
        let id = asset.localIdentifier
        if cell.requestID != PHInvalidImageRequestID {
            Thumbs.manager.cancelImageRequest(cell.requestID)
        }
        let size = thumbSize, compact = isDense
        // 년·월에서 전체로 돌아오는 순간: 칸마다 선명한 그림을 그 자리에서 (흐림→선명으로 모든 칸이 깜빡이지 않게)
        if instantThumbs {
            var got: UIImage?
            Thumbs.manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: MomentCell.instant) { image, _ in
                got = image
            }
            if let got {
                cell.requestID = PHInvalidImageRequestID
                cell.imageView.image = got
                return
            }
        }
        cell.requestID = Thumbs.manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill,
                                                     options: Thumbs.options) { [weak self, weak cell] image, info in
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            if compact, !degraded, let image { DenseThumbs.shared.remember(image, id: id, size: size) }
            guard let cell, cell.assetID == id, let image else { return }
            if GridViewController.slowImages, info?["slowed"] == nil {
                var later = info ?? [:]
                later["slowed"] = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak cell] in
                    guard let self, let cell, cell.assetID == id else { return }
                    if degraded, cell.imageView.image == nil, self.handoffCells { return }
                    if degraded, let current = cell.imageView.image,
                       current.size.width * current.scale >= image.size.width * image.scale { return }
                    cell.imageView.image = image
                }
                return
            }
            // 셀로 넘어가는 중엔 흐린 그림을 띄우지 않음 (밑의 Metal 그림이 더 선명)
            if degraded, cell.imageView.image == nil, self?.handoffCells == true { return }
            // 먼저 오는 흐린 그림이 이미 있는 더 선명한 그림을 덮지 않게
            if degraded, let current = cell.imageView.image,
               current.size.width * current.scale >= image.size.width * image.scale { return }
            cell.imageView.image = image
        }
    }

    /// 칸이 커진 뒤 보이는 칸만 새 크기로 다시 받음 (손가락을 움직이는 동안이 아니라 칸 수가 정해질 때 한 번)
    private func reloadVisibleThumbnails() {
        for path in collectionView.indexPathsForVisibleItems {
            guard path.section < sections.count, path.item < sections[path.section].range.count,
                  let cell = collectionView.cellForItem(at: path) as? AssetCell else { continue }
            let asset = assetAt(path)
            guard cell.assetID == asset.localIdentifier else { continue }
            // 촘촘한 칸에서 빼 둔 하트·길이를 다시 (아직 촘촘한 칸(15칸)이면 그대로 뺀 채)
            let compact = isDense
            cell.setDuration(!compact && asset.mediaType == .video ? asset.duration : nil)
            cell.setFavorite(!compact && asset.isFavorite)
            loadThumbnail(into: cell, asset: asset)
        }
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        if kind == PhotoGridLayout.stripKind {
            let strip = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: StripView.reuse,
                                                                        for: indexPath) as! StripView
            configure(strip, section: indexPath.section, row: indexPath.item)
            return strip
        }
        if !isRoot {
            let hero = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: HeroHeaderView.reuse,
                                                                       for: indexPath) as! HeroHeaderView
            configureHero(hero)
            return hero
        }
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: DayHeaderView.reuse,
                                                                     for: indexPath) as! DayHeaderView
        configure(header, section: indexPath.section)
        return header
    }

    private func configure(_ strip: StripView, section: Int, row: Int) {
        guard section < sections.count, let frame = gridLayout.stripFrame(section: section, row: row) else { return }
        let base = sections[section].range.lowerBound
        let tiles = gridLayout.stripTiles(section: section, row: row).map { tile -> (frame: CGRect, image: CGImage?) in
            let index = base + tile.item
            return (tile.frame, index < list.count ? ThumbStore.shared.instant(list[index])?.cgImage : nil)
        }
        if tiles.contains(where: { $0.image == nil }), gridLayout.zoom == nil {
            stripMissing = true
            if !collectionView.isDragging, !collectionView.isDecelerating { scheduleStripCheck(after: 0.45) }
        }
        // 틈 있는 배치(핀치 중 12~14칸)는 틈이 바탕색
        let gapped = !PhotoGridLayout.isCompact(gridLayout.zoom?.columns ?? columns)
        let empty: UIColor = gapped ? .systemBackground : .secondarySystemBackground
        strip.draw(tiles: tiles, size: frame.size, scale: traitCollection.displayScale,
                   empty: empty.resolvedColor(with: traitCollection).cgColor)
    }

    // MARK: Metal 로 그리기

    private var metalView: GridMetalView?
    /// 사진 차례 → ThumbTable 칸 번호 (모르면 -2). 목록이 바뀌면 비움
    // MARK: Metal 로 그릴 때 칸 위 표시 (순정: 길이·하트도 스프라이트로 같은 판에)
    private var badgeLayer: UIView?
    private var durationPool: [UILabel] = []
    private var shadePool: [CAGradientLayer] = []
    private var heartPool: [UIImageView] = []

    private func updateMetalBadges(tiles: [GridMetalView.Tile], indexes: [Int], metal: GridMetalView) {
        let show = !PhotoGridLayout.isCompact(gridLayout.zoom?.columns ?? columns) && pinch == nil && !metal.isHidden
        if badgeLayer == nil {
            let layer = UIView()
            layer.isUserInteractionEnabled = false
            layer.backgroundColor = .clear
            badgeLayer = layer
        }
        guard let layer = badgeLayer else { return }
        if layer.superview !== view { view.insertSubview(layer, aboveSubview: metal) }
        layer.bounds = metal.bounds
        layer.center = metal.center
        layer.transform = metal.transform
        layer.isHidden = !show
        var usedDuration = 0, usedHeart = 0
        if show {
            for (position, tile) in tiles.enumerated() where !tile.solid && tile.layer == 0 && position < indexes.count {
                let index = indexes[position]
                guard index >= 0, index < list.count else { continue }
                let asset = list[index]
                let frame = tile.frame
                if asset.mediaType == .video {
                    if durationPool.count <= usedDuration {
                        let v = UILabel()
                        v.font = .systemFont(ofSize: 12, weight: .semibold)
                        v.textColor = .white
                        // 순정: 글자 그림자 대신 구석만 둥글게 어두움 (칸 셀과 같은 모양)
                        let shade = AssetCell.makeDurationShade()
                        layer.layer.addSublayer(shade)
                        shadePool.append(shade)
                        layer.addSubview(v)
                        durationPool.append(v)
                    }
                    let label = durationPool[usedDuration], shade = shadePool[usedDuration]
                    usedDuration += 1
                    let total = Int(asset.duration.rounded())
                    let h = total / 3600, m = (total % 3600) / 60, sec = total % 60
                    let text = h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
                    if label.text != text { label.text = text }
                    let fit = label.sizeThatFits(CGSize(width: 200, height: 40))
                    label.frame = CGRect(x: frame.maxX - 6 - fit.width, y: frame.maxY - 4 - fit.height, width: fit.width, height: fit.height)
                    label.isHidden = false
                    let shadeSize = CGSize(width: min(frame.width, fit.width + 34), height: min(frame.height, 37))
                    shade.frame = CGRect(x: frame.maxX - shadeSize.width, y: frame.maxY - shadeSize.height, width: shadeSize.width, height: shadeSize.height)
                    shade.isHidden = false
                }
                if asset.isFavorite {
                    if heartPool.count <= usedHeart {
                        let v = UIImageView(image: UIImage(systemName: "heart.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
                        v.tintColor = .white
                        v.layer.shadowColor = UIColor.black.cgColor
                        v.layer.shadowOpacity = 0.6
                        v.layer.shadowRadius = 2
                        v.layer.shadowOffset = .zero
                        v.sizeToFit()
                        layer.addSubview(v)
                        heartPool.append(v)
                    }
                    let heart = heartPool[usedHeart]
                    usedHeart += 1
                    heart.frame.origin = CGPoint(x: frame.minX + 5, y: frame.maxY - 5 - heart.bounds.height)
                    heart.isHidden = false
                }
            }
        }
        for v in durationPool.dropFirst(usedDuration) where !v.isHidden { v.isHidden = true }
        for shade in shadePool.dropFirst(usedDuration) where !shade.isHidden { shade.isHidden = true }
        for v in heartPool.dropFirst(usedHeart) where !v.isHidden { v.isHidden = true }
    }

    private var metalSlots: [Int32] = []   // -2: 아직 안 물어봄, -1: 표에 없었음
    private var metalMissingRecheck = false
    private var restTiles: (key: (Int, Int, CGFloat), covered: ClosedRange<CGFloat>, items: [(section: Int, item: Int, frame: CGRect)])?
    private var metalMissingCheckedAt: CFTimeInterval = 0
    /// 그림이 도착해서 다시 그려야 함: 다음 화면 갱신 때 한 번만 (도착마다 수천 칸을 다시 계산하지 않게)
    private var metalRefreshLink: CADisplayLink?
    private func scheduleMetalRefresh() {
        guard metalRefreshLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(metalRefreshTick))
        link.add(to: .main, forMode: .common)
        metalRefreshLink = link
    }
    @objc private func metalRefreshTick() {
        metalRefreshLink?.invalidate()
        metalRefreshLink = nil
        // 이번 프레임에 스크롤이 이미 다시 그렸으면 건너뜀
        if CACurrentMediaTime() - metalLastRefresh < 0.012 { return }
        refreshMetal()
    }
    private var metalLastRefresh: CFTimeInterval = 0
    private var metalSlotsVersion = -1
    #if DEBUG
    private var metalLogged = -1
    #endif

    /// 핀치 중 Metal 로 겹쳐 그릴 배치들 (아래부터). 비어 있으면 지금 배치 하나
    private var metalLayers: [(zoom: PhotoGridLayout.Zoom, offset: CGFloat, alpha: Float, blur: Float)] = [] {
        didSet { if metalExtras.count != metalLayers.count { metalExtras = [] } }
    }
    /// 순정 방식 핀치에서 층마다 더 하는 것 (metalLayers 와 같은 차례).
    /// stretch: 세로로 더 늘림 (center 의 화면 세로 자리를 중심으로. 1칸 사진 비율에 맞춰 다른 배치 칸도 늘어남),
    /// tiles: 자리를 직접 정한 칸들 (1칸 배치. 화면 좌표), fit: 사진 원래 비율 그림으로
    struct MetalExtra {
        var stretch: CGFloat = 1
        var center: CGFloat = 0
        var tiles: [(section: Int, item: Int, frame: CGRect)]?
        var fit = false
        /// 이 범위(1배 배치의 세로 자리)에 걸치는 줄만 그림
        var rows: ClosedRange<CGFloat>?
        /// 사진만 따로 정한 투명도 (없으면 층의 투명도)
        var photoAlpha: Float?
        /// 화면 전체에 바탕색을 층의 투명도로 먼저 깖
        var backdrop = false
    }
    private var metalExtras: [MetalExtra] = []
    /// 핀치 중 배치가 바뀐 순간 (그 전 배치와 시각). 0.3초 동안 흐려지며 바뀜
    private var metalFade: (from: Int, start: CFTimeInterval)?
    private var metalFadeLink: CADisplayLink?
    @objc private func metalFadeTick() {
        guard pinch != nil, metalFade != nil else {
            metalFadeLink?.invalidate()
            metalFadeLink = nil
            return
        }
        applyPinch()
    }

    /// 칸 셀 없이 그리는 중이면 보이는 칸들을 Metal 뷰에 넘김 (스크롤·배치가 바뀔 때마다)
    private func refreshMetal() {
        guard let metal = metalView, collectionView != nil, !metalRefreshHeld else { return }
        metalLastRefresh = CACurrentMediaTime()
        let active = (gridLayout.tilesHidden || metalHandoff != nil) && moments == nil && !list.isEmpty
        if metal.isHidden == active { metal.isHidden = !active }
        guard active else {
            if badgeLayer?.isHidden == false { badgeLayer?.isHidden = true }
            return
        }
        // 격자 바로 밑에 따로 붙임 (격자의 배경 뷰 자리는 빈 목록 글자가 씀). 핀치 중 격자에 걸린 변형도 똑같이
        if metal.superview !== view, collectionView.superview === view { view.insertSubview(metal, belowSubview: collectionView) }
        let grid = gridFrame
        if metal.bounds.size != grid.size {
            metal.bounds = CGRect(origin: .zero, size: grid.size)
            // 그릴 판 크기도 바로 (다음 레이아웃까지 기다리면 첫 그림을 못 그리고 빈 판이 보임)
            metal.drawableSize = CGSize(width: grid.size.width * metal.contentScaleFactor, height: grid.size.height * metal.contentScaleFactor)
        }
        if metal.center != collectionView.center { metal.center = collectionView.center }
        if metal.transform != collectionView.transform { metal.transform = collectionView.transform }
        if metalSlotsVersion != list.orderVersion || metalSlots.count != list.count {
            metalSlots = [Int32](repeating: -2, count: list.count)
            metalSlotsVersion = list.orderVersion
        }
        let nowTime = CACurrentMediaTime()
        metalMissingRecheck = nowTime - metalMissingCheckedAt > 0.5
        if metalMissingRecheck { metalMissingCheckedAt = nowTime }
        let bounds = collectionView.bounds
        var tiles: [GridMetalView.Tile] = []
        tiles.reserveCapacity(2400)
        var indexes: [Int] = []
        indexes.reserveCapacity(2400)
        var missing = false
        var layerFrames: [Int: [CGRect]] = [:]
        func add(_ section: Int, _ item: Int, _ cell: CGRect, _ alpha: Float, _ layer: Int, _ blur: Float, fit: Bool = false,
                 radius: Float = 0, floats: Bool = false) {
            guard section < sections.count else { return }
            let index = sections[section].range.lowerBound + item
            var frame = cell
            if floats, index < list.count {
                let ratio = max(0.01, gridLayout.aspect(index))
                let size = ratio > cell.width / max(1, cell.height) ? CGSize(width: cell.width, height: cell.width / ratio)
                    : CGSize(width: cell.height * ratio, height: cell.height)
                frame = CGRect(x: cell.midX - size.width / 2, y: cell.midY - size.height / 2, width: size.width, height: size.height)
            } else if layer > 0 {
                layerFrames[layer, default: []].append(frame)
            }
            guard index < metalSlots.count else { return }
            var slot = metalSlots[index]
            if slot < 0 {
                // 아직 표에 없는 사진은 0.5초에 한 번만 다시 물어봄 (매 프레임 이름을 만들면 31칸에서 프레임이 밀림)
                if slot == -2 || metalMissingRecheck {
                    slot = ThumbStore.shared.instantSlot(list[index]).map { Int32($0) } ?? -1
                    metalSlots[index] = slot >= 0 ? slot : -1
                }
                if slot < 0 { missing = true }
            }
            // 표에 없는 사진: 사진마다 정한 번호로 고화질 층에서 따로 받아 그림 (빈 칸으로 두지 않음).
            // 목록 차례로 번호를 매기면 목록이 바뀔 때(iCloud 동기화 등) 같은 번호에 다른 사진 그림이 붙어 깜빡임
            if slot < 0 { slot = looseKey(index) }
            let corner = radius
            var radius = blur
            if blur > 0 {
                // 손가락 근처는 두 배치의 사진이 거의 같은 자리라 또렷하게, 멀수록 흐리게
                let distance = hypot(frame.midX - metalBlurCenter.x, frame.midY - metalBlurCenter.y)
                radius = blur * Float(min(1, max(0, (distance - 40) / 160)))
            }
            tiles.append(GridMetalView.Tile(frame: frame, slot: slot, alpha: alpha, layer: layer, blur: radius, fit: fit,
                                            radius: corner, index: Int32(index)))
            indexes.append(index)
        }
        #if DEBUG
        let tilesBegin = CACurrentMediaTime()
        #endif
        if pinch != nil, !metalLayers.isEmpty {
            let extras = metalExtras.count == metalLayers.count ? metalExtras : []
            for (layer, entry) in metalLayers.enumerated() {
                let extra = extras.isEmpty ? MetalExtra() : extras[layer]
                let floats = floatsPhotos(entry.zoom.columns)
                let corner = PhotoGridLayout.isCompact(entry.zoom.columns) ? 0
                    : Float((floats ? PhotoGridLayout.airyCornerRadius : PhotoGridLayout.cornerRadius) * entry.zoom.scale)
                if let own = extra.tiles {
                    for tile in own { add(tile.section, tile.item, tile.frame, entry.alpha, layer, entry.blur, fit: extra.fit, radius: corner) }
                    continue
                }
                let k = max(0.05, extra.stretch), c = extra.center
                // 세로로 늘인 만큼 찾는 범위도 (화면 0 ~ 높이 → 늘이기 전 자리)
                let top = c - c / k, bottom = c + (bounds.height - c) / k
                if stockZoom != nil, gridLayout.headerHeight == 0, entry.zoom.scale > 0.0001 {
                    // 머리글이 없으면 배치가 1배 자리의 닮은꼴: 뽑아 둔 칸을 변환만 함
                    let z = entry.zoom
                    let low = (top + entry.offset) / z.scale, high = (bottom + entry.offset) / z.scale
                    var cache = stockTileCache[z.columns]
                    if cache == nil || cache!.version != list.orderVersion || cache!.width != bounds.width
                        || low < cache!.covered.lowerBound || high > cache!.covered.upperBound {
                        // 한 핀치 동안 다시 뽑지 않게 넉넉히 (지금 보이는 범위의 세 배, 최소 화면 두 장)
                        let span = max(high - low, bounds.height / max(0.5, z.scale)) * 1.5
                        let range = (low - span)...(high + span)
                        var items: [(section: Int, item: Int, frame: CGRect)] = []
                        items.reserveCapacity(4000)
                        gridLayout.forEachTile(in: CGRect(x: -1e6, y: range.lowerBound, width: 2e6, height: range.upperBound - range.lowerBound),
                                               as: PhotoGridLayout.Zoom(columns: z.columns, scale: 1, anchorX: 0)) { section, item, frame in
                            items.append((section, item, frame))
                        }
                        cache = StockTiles(covered: range, version: list.orderVersion, width: bounds.width, items: items)
                        stockTileCache[z.columns] = cache
                    }
                    let s = z.scale, ax = z.anchorX, dx = z.shiftX - bounds.minX, inset = z.gap / 2
                    let height = bounds.height, width = bounds.width
                    for tile in cache!.items {
                        let f = tile.frame
                        if let rows = extra.rows, f.maxY <= rows.lowerBound || f.minY >= rows.upperBound { continue }
                        let y0 = f.minY * s - entry.offset
                        let y1 = f.maxY * s - entry.offset
                        guard y1 >= top, y0 <= bottom else { continue }
                        let x0 = ax + (f.minX - ax) * s + dx
                        let w = f.width * s
                        guard x0 + w >= 0, x0 <= width else { continue }
                        var r = CGRect(x: x0 + inset, y: y0 + inset, width: w - inset * 2, height: y1 - y0 - inset * 2)
                        if k != 1 { r = CGRect(x: r.minX, y: c + (r.minY - c) * k, width: r.width, height: r.height * k) }
                        guard r.maxY >= 0, r.minY <= height else { continue }
                        add(tile.section, tile.item, r, extra.photoAlpha ?? entry.alpha, layer, entry.blur, fit: extra.fit || floats, radius: corner, floats: floats)
                    }
                    continue
                }
                let rect = CGRect(x: bounds.minX, y: entry.offset + top, width: bounds.width, height: max(1, bottom - top))
                gridLayout.forEachTile(in: rect, as: entry.zoom) { section, item, frame in
                    if let rows = extra.rows,
                       let flat = gridLayout.itemFrame(IndexPath(item: item, section: section), columns: entry.zoom.columns, scale: 1),
                       flat.maxY <= rows.lowerBound || flat.minY >= rows.upperBound { return }
                    var f = frame.offsetBy(dx: -bounds.minX, dy: -entry.offset)
                    if k != 1 { f = CGRect(x: f.minX, y: c + (f.minY - c) * k, width: f.width, height: f.height * k) }
                    add(section, item, f, extra.photoAlpha ?? entry.alpha, layer, entry.blur, fit: extra.fit || floats, radius: corner, floats: floats)
                }
            }
            // 위에 얹는 레이어는 사진 사이 틈과 빈 칸을 바탕색으로 채움 (순정: 레이어가 사진+흰 틈 한 장으로 겹쳐 바뀜.
            // 틈으로 밑 레이어가 비치지 않게. 사진 칸 밑에는 깔지 않음 — 깔면 사진이 바래 보임)
            for (layer, entry) in metalLayers.enumerated() where layer > 0 {
                let gaps = extras.indices.contains(layer) && extras[layer].backdrop ? [CGRect(origin: .zero, size: bounds.size)] : layerFrames[layer].map(GridViewController.gapRects)
                guard let gaps else { continue }
                for rect in gaps {
                    tiles.append(GridMetalView.Tile(frame: rect, slot: -1, alpha: entry.alpha, layer: layer, solid: true))
                    indexes.append(-1)
                }
            }
        } else {
            let fit = gridLayout.columns == 1 && !gridLayout.tilesHidden
            let floats = floatsPhotos(gridLayout.columns)
            let corner = PhotoGridLayout.isCompact(gridLayout.columns) ? 0
                : Float(floats ? PhotoGridLayout.airyCornerRadius : PhotoGridLayout.cornerRadius)
            // 순정 PXG: 바뀐 범위만. 칸 자리는 넉넉한 띠로 한 번 뽑아 두고 스크롤 중엔 옮기기만 함
            let key = (list.orderVersion, gridLayout.columns, bounds.width)
            if restTiles == nil || restTiles!.key != key
                || bounds.minY < restTiles!.covered.lowerBound || bounds.maxY > restTiles!.covered.upperBound {
                let band = (bounds.minY - bounds.height * 2)...(bounds.maxY + bounds.height * 2)
                var items: [(section: Int, item: Int, frame: CGRect)] = []
                items.reserveCapacity(6000)
                gridLayout.forEachTile(in: CGRect(x: bounds.minX, y: band.lowerBound, width: bounds.width, height: band.upperBound - band.lowerBound)) { section, item, frame in
                    items.append((section, item, frame))
                }
                restTiles = (key, band, items)
            }
            let low = bounds.minY, high = bounds.maxY
            for tile in restTiles!.items where tile.frame.maxY >= low && tile.frame.minY <= high {
                add(tile.section, tile.item, tile.frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY), 1, 0, 0, fit: fit || floats, radius: corner, floats: floats)
            }
        }
        if missing, gridLayout.zoom == nil {
            stripMissing = true
            if !collectionView.isDragging, !collectionView.isDecelerating { scheduleStripCheck(after: 0.45) }
        }
        #if DEBUG
        let showBegin = CACurrentMediaTime()
        if pinch != nil { stockCost.render += showBegin - tilesBegin }
        #endif
        updateMetalBadges(tiles: tiles, indexes: indexes, metal: metal)
        let wanted = metal.show(tiles, background: UIColor.systemBackground.resolvedColor(with: traitCollection),
                                empty: UIColor.secondarySystemBackground.resolvedColor(with: traitCollection),
                                emptyClear: pinch != nil && !metalLayers.isEmpty)
        guard !(wanted.hi.isEmpty && wanted.big.isEmpty && wanted.full.isEmpty) else { return }
        var indexOf: [Int32: Int] = [:]
        for (position, tile) in tiles.enumerated() where !tile.solid && position < indexes.count { indexOf[tile.slot] = indexes[position] }
        requestMetalTextures(wanted, indexOf: indexOf)
    }

    /// 쉬는 중(셀로 그리는 1·3·5칸)에도 보이는 칸의 Metal 그림을 칸 크기에 맞게 미리 올려 둠.
    /// 핀치를 시작하는 순간 Metal 이 작은 그림으로 그렸다가 선명해지는(번쩍임) 일이 없게
    private func warmMetal() {
        guard pinch == nil, !gridLayout.tilesHidden, gridLayout.columns <= 5, collectionView != nil else { return }
        warmMetal(columns: gridLayout.columns, top: collectionView.bounds.minY)
    }

    /// 그 칸 수 배치를 1배로 top 부터 한 화면 그렸을 때 보일 칸들의 Metal 그림을 칸 크기에 맞게 미리 받음
    private func warmMetal(columns: Int, top: CGFloat) {
        guard let metal = metalView, drawsInMetal, moments == nil, !list.isEmpty, collectionView != nil else { return }
        if metalSlotsVersion != list.orderVersion || metalSlots.count != list.count {
            metalSlots = [Int32](repeating: -2, count: list.count)
            metalSlotsVersion = list.orderVersion
        }
        let scale = traitCollection.displayScale
        let bounds = collectionView.bounds
        let one = columns == 1 || floatsPhotos(columns)   // 사진 전체가 보이는 배치
        var wanted: (hi: [Int32], big: [Int32], full: [Int32]) = ([], [], [])
        var indexOf: [Int32: Int] = [:]
        gridLayout.forEachTile(in: CGRect(x: bounds.minX, y: top, width: bounds.width, height: bounds.height),
                               as: PhotoGridLayout.Zoom(columns: columns, scale: 1, anchorX: 0)) { section, item, frame in
            guard section < sections.count else { return }
            let index = sections[section].range.lowerBound + item
            guard index < metalSlots.count else { return }
            var slot = metalSlots[index]
            if slot < 0 {
                slot = ThumbStore.shared.instantSlot(list[index]).map { Int32($0) } ?? -1
                if slot >= 0 { metalSlots[index] = slot }
            }
            if slot < 0 { slot = looseKey(index) }
            indexOf[slot] = index
            let pixels = frame.width * scale
            if one {
                if metal.lacks(slot, side: GridMetalView.fullTile) { wanted.full.append(slot) }
            } else if pixels > 120 {
                if metal.lacks(slot, side: GridMetalView.bigTile) { wanted.big.append(slot) }
            } else if pixels > 44 {
                if metal.lacks(slot, side: GridMetalView.hiTile) { wanted.hi.append(slot) }
            }
        }
        guard !(wanted.hi.isEmpty && wanted.big.isEmpty && wanted.full.isEmpty) else { return }
        requestMetalTextures(wanted, indexOf: indexOf)
    }

    private func requestMetalTextures(_ wanted: (hi: [Int32], big: [Int32], full: [Int32]), indexOf: [Int32: Int]) {
        let version = list.orderVersion
        func arrived(_ slot: Int32, _ data: Data?, _ side: Int) {
            if GridViewController.slowImages, data != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    guard let self, let data, self.list.orderVersion == version else { return }
                    self.metalView?.put(Int(slot), data, side: side)
                    self.refreshMetal()
                }
                return
            }
            guard let data, list.orderVersion == version else { return }
            metalView?.put(Int(slot), data, side: side)
            // 여러 장이 한꺼번에 와도 한 번만 다시 그림
            scheduleMetalRefresh()
        }
        // 80화소: 디스크 썸네일에서 풀어 올림 (한꺼번에 너무 많이 걸지 않음)
        for slot in wanted.hi where !metalHiPending.contains(slot) {
            guard metalHiPending.count < 600, let index = indexOf[slot], index < list.count else { continue }
            metalHiPending.insert(slot)
            let asset = list[index]
            ThumbStore.shared.pixels(asset, side: GridMetalView.hiTile) { [weak self] data in
                if let data {
                    self?.metalHiPending.remove(slot)
                    arrived(slot, data, GridMetalView.hiTile)
                    return
                }
                // 디스크 썸네일도 아직 없으면 사진 앱에서
                let side = GridMetalView.hiTile
                Thumbs.manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill,
                                            options: GridViewController.metalBigOptions) { image, _ in
                    let made = image.flatMap(GridViewController.upright).flatMap { GridViewController.squarePixels($0, side: side) }
                    DispatchQueue.main.async {
                        self?.metalHiPending.remove(slot)
                        arrived(slot, made, side)
                    }
                }
            }
        }
        // 240화소: 사진 앱에 요청 (3·5칸 배치를 그릴 때)
        for slot in wanted.big where !metalBigPending.contains(slot) {
            guard metalBigPending.count < 80, let index = indexOf[slot], index < list.count else { continue }
            metalBigPending.insert(slot)
            let side = GridMetalView.bigTile
            Thumbs.manager.requestImage(for: list[index], targetSize: CGSize(width: side, height: side), contentMode: .aspectFill,
                                        options: GridViewController.metalBigOptions) { [weak self] image, _ in
                guard let cg = image.flatMap(GridViewController.upright) else {
                    DispatchQueue.main.async { self?.metalBigPending.remove(slot) }
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    var data: Data?
                    if let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                               space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       let bytes = context.data {
                        let width = CGFloat(cg.width), height = CGFloat(cg.height)
                        let scale = max(CGFloat(side) / width, CGFloat(side) / height)
                        context.draw(cg, in: CGRect(x: (CGFloat(side) - width * scale) / 2, y: (CGFloat(side) - height * scale) / 2,
                                                    width: width * scale, height: height * scale))
                        data = Data(bytes: bytes, count: side * side * 4)
                    }
                    DispatchQueue.main.async {
                        self?.metalBigPending.remove(slot)
                        arrived(slot, data, side)
                    }
                }
            }
        }
        // 1칸용: 사진 원래 비율로 512 화소 안에 담아 (1칸 배치가 보일 때만, 몇 장 안 됨)
        for slot in wanted.full where !metalFullPending.contains(slot) {
            guard metalFullPending.count < 24, let index = indexOf[slot], index < list.count else { continue }
            metalFullPending.insert(slot)
            let side = GridMetalView.fullTile
            Thumbs.manager.requestImage(for: list[index], targetSize: CGSize(width: side, height: side), contentMode: .aspectFit,
                                        options: GridViewController.metalBigOptions) { [weak self] image, _ in
                guard let cg = image.flatMap(GridViewController.upright) else {
                    DispatchQueue.main.async { self?.metalFullPending.remove(slot) }
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    let made = GridViewController.fitPixels(cg, side: side)
                    DispatchQueue.main.async {
                        self?.metalFullPending.remove(slot)
                        guard let made, self?.list.orderVersion == version else { return }
                        self?.metalView?.putFull(Int(slot), made.data, aspect: made.aspect)
                        self?.scheduleMetalRefresh()
                    }
                }
            }
        }
    }
    private var metalFullPending = Set<Int32>()

    /// 한 레이어의 칸들 사이 틈과 (칸 격자 안의) 빈 칸 자리. 칸끼리 겹치지 않는 사각형들
    static func gapRects(_ frames: [CGRect]) -> [CGRect] {
        guard frames.count > 1 else { return [] }
        func key(_ v: CGFloat) -> Int { Int((v * 2).rounded()) }
        // 열: 왼쪽 끝 → 오른쪽 끝, 줄: 위 끝 → 아래 끝 (1칸 배치는 줄마다 높이가 다름)
        var columns: [Int: (minX: CGFloat, maxX: CGFloat)] = [:]
        var rows: [Int: (minY: CGFloat, maxY: CGFloat)] = [:]
        var filled = Set<[Int]>()
        for f in frames {
            columns[key(f.minX)] = (f.minX, f.maxX)
            rows[key(f.minY)] = (f.minY, f.maxY)
            filled.insert([key(f.minX), key(f.minY)])
        }
        let cols = columns.sorted { $0.key < $1.key }
        let rws = rows.sorted { $0.key < $1.key }
        guard let top = rws.first?.value.minY, let bottom = rws.last?.value.maxY else { return [] }
        var out: [CGRect] = []
        // 열 사이 세로 틈 (위에서 아래까지)
        for i in 0..<max(0, cols.count - 1) {
            let x0 = cols[i].value.maxX, x1 = cols[i + 1].value.minX
            if x1 > x0 + 0.01 { out.append(CGRect(x: x0, y: top, width: x1 - x0, height: bottom - top)) }
        }
        for (j, row) in rws.enumerated() {
            for col in cols {
                // 줄 사이 가로 틈 (열마다 끊어서: 세로 틈과 겹치지 않게)
                if j + 1 < rws.count {
                    let y0 = row.value.maxY, y1 = rws[j + 1].value.minY
                    if y1 > y0 + 0.01 { out.append(CGRect(x: col.value.minX, y: y0, width: col.value.maxX - col.value.minX, height: y1 - y0)) }
                }
                // 사진이 없는 칸 (덜 찬 줄)
                if !filled.contains([col.key, row.key]) {
                    out.append(CGRect(x: col.value.minX, y: row.value.minY, width: col.value.maxX - col.value.minX,
                                      height: row.value.maxY - row.value.minY))
                }
            }
        }
        return out
    }

    /// 표에 없는 사진의 Metal 그림 번호: 사진 ID 마다 하나 (목록이 바뀌어도 그대로)
    private var looseKeys: [String: Int32] = [:]
    /// 목록 차례 → 그 번호 (목록이 바뀌면 비움. 사진 ID 를 매번 읽지 않게)
    private var looseByIndex: [Int32] = []
    private var looseByIndexVersion = -1

    private func looseKey(_ index: Int) -> Int32 {
        if looseByIndexVersion != list.orderVersion || looseByIndex.count != list.count {
            looseByIndex = [Int32](repeating: -1, count: list.count)
            looseByIndexVersion = list.orderVersion
        }
        if index < looseByIndex.count, looseByIndex[index] >= 0 { return looseByIndex[index] }
        let id = list[index].localIdentifier
        let key: Int32
        if let known = looseKeys[id] {
            key = known
        } else {
            key = Int32(GridMetalView.looseBase + looseKeys.count)
            looseKeys[id] = key
        }
        if index < looseByIndex.count { looseByIndex[index] = key }
        return key
    }

    /// 사진 앱이 준 그림을 똑바로 선 CGImage 로 (회전 정보가 붙은 그림은 CGImage 만 쓰면 눕거나 뒤집힘)
    static func upright(_ image: UIImage) -> CGImage? {
        guard image.imageOrientation != .up else { return image.cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale),
                                       format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: image.size.width * image.scale, height: image.size.height * image.scale))
        }.cgImage
    }

    /// 핀치가 셀로 끝난 뒤 Metal 그림을 셀 위에 잠깐 두는 중 (셀 그림이 다 오면 사라짐)
    private var metalHandoff: (start: CFTimeInterval, link: CADisplayLink)?
    /// 셀로 넘어가는 중 (빈 셀 투명, 작은·흐린 그림 안 띄움)
    private var handoffCells = false

    /// 셀로 넘어가기 끝: 빈 셀은 다시 회색 바탕
    private func endCellHandoff() {
        guard handoffCells else { return }
        handoffCells = false
        for case let cell as AssetCell in collectionView.visibleCells where !cell.aspectFit {
            cell.imageView.backgroundColor = .secondarySystemBackground
        }
    }

    private func beginMetalHandoff() {
        guard let metal = metalView, metalHandoff == nil else { return }
        metal.layer.removeAllAnimations()
        metal.alpha = 1
        handoffCells = true
        let link = CADisplayLink(target: self, selector: #selector(metalHandoffTick))
        link.add(to: .main, forMode: .common)
        metalHandoff = (CACurrentMediaTime(), link)
        refreshMetal()
    }

    @objc private func metalHandoffTick() {
        guard let handoff = metalHandoff else { return }
        let elapsed = CACurrentMediaTime() - handoff.start
        // 보이는 셀이 모두 칸 크기의 절반 이상 화소 그림을 받았나 (작은 표 그림·빈 칸이 아님)
        let scale = traitCollection.displayScale
        let ready = collectionView.visibleCells.allSatisfy { cell in
            guard let cell = cell as? AssetCell else { return true }
            guard let image = cell.imageView.image else { return false }
            return image.size.width * image.scale >= cell.bounds.width * scale * 0.5
        }
        guard ready || elapsed > 1.0 || collectionView.isDragging || pinch != nil else { return }
        handoff.link.invalidate()
        metalHandoff = nil
        endCellHandoff()
        refreshMetal()
    }
    /// 사진 전체를 원래 비율로 side 화소 정사각형 가운데에 담음 (남는 곳은 검정). aspect = 너비 ÷ 높이
    private static func fitPixels(_ image: CGImage, side: Int) -> (data: Data, aspect: CGFloat)? {
        guard image.width > 0, image.height > 0,
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let bytes = context.data else { return nil }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let scale = min(CGFloat(side) / width, CGFloat(side) / height)
        context.draw(image, in: CGRect(x: (CGFloat(side) - width * scale) / 2, y: (CGFloat(side) - height * scale) / 2,
                                       width: width * scale, height: height * scale))
        return (Data(bytes: bytes, count: side * side * 4), width / height)
    }
    /// 핀치 한 프레임 안에서 배치·스크롤이 바뀔 때마다 그리지 않고 끝에 한 번만
    private var metalRefreshHeld = false
    private var metalHiPending = Set<Int32>()
    private var metalBigPending = Set<Int32>()
    private var metalRedrawQueued = false
    /// 가운데를 정사각형으로 잘라 side 화소의 BGRX 로
    private static func squarePixels(_ image: CGImage, side: Int) -> Data? {
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let bytes = context.data else { return nil }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let scale = max(CGFloat(side) / width, CGFloat(side) / height)
        context.draw(image, in: CGRect(x: (CGFloat(side) - width * scale) / 2, y: (CGFloat(side) - height * scale) / 2,
                                       width: width * scale, height: height * scale))
        return Data(bytes: bytes, count: side * side * 4)
    }

    private static let metalBigOptions: PHImageRequestOptions = {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat   // 한 번만 옴
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        return options
    }()

    // MARK: 줄 모드 (31칸을 빠르게 넘기는 동안만)

    /// 쉴 때도 Metal 로 그리는 격자: 보관함, 그리고 촘촘한 칸의 앨범 (칸 셀 천 개를 만들지 않게)
    private func restsInMetal(_ columns: Int) -> Bool { isRoot || PhotoGridLayout.isCompact(columns) }

    /// 줄 모드로 그려도 되는 상태: 끝까지 오므린 보관함, 고르는 중·칸 크기 바꾸는 중 아님, 정사각형으로 채우는 칸
    private var canUseStrips: Bool {
        // 순정: 모든 칸 수를 한 Metal 엔진(PXGEngine)이 그림 → 1칸만 빼고(사진 비율 배치) 칸 셀 대신 Metal
        restsInMetal(columns) && metalView != nil && columns > 1
            && moments == nil && !selecting && !isPinching
            && gridLayout.zoom == nil && drawsInMetal && !GridViewController.oldThumbPath
            // Metal 로 그린 칸은 화면 읽어 주기가 못 봄
            && !UIAccessibility.isVoiceOverRunning && !UIAccessibility.isSwitchControlRunning
            && view.window != nil && navigationController?.topViewController === self && presentedViewController == nil
    }

    private var lastStripOffset: CGFloat = 0
    private var lastStripTime: CFTimeInterval = 0

    /// 스크롤이 빨라지면 줄 모드로 (느릴 때는 칸 그대로 — 바꾸는 순간의 일을 굳이 하지 않음)
    private func enterStripsIfFast() {
        let y = collectionView.contentOffset.y, now = CACurrentMediaTime()
        defer { lastStripOffset = y; lastStripTime = now }
        guard !gridLayout.strips, canUseStrips, collectionView.isDragging || collectionView.isDecelerating else { return }
        let elapsed = now - lastStripTime
        guard elapsed > 0, elapsed < 0.1 else { return }
        // 1초에 화면 한 장 반 넘게
        if abs(y - lastStripOffset) / CGFloat(elapsed) > collectionView.bounds.height * 1.5 {
            gridLayout.strips = true
        }
    }

    /// 멈췄거나 칸이 필요한 일을 하기 직전: 칸으로 되돌림
    private func leaveStrips() {
        stripCheckToken += 1
        guard gridLayout.strips else { return }
        gridLayout.strips = false
        stripMissing = false
        collectionView.layoutIfNeeded()
    }

    /// 멈췄을 때: 줄 그대로 둠 (다시 넘길 때 칸 2천 개를 빼느라 끊기지 않게).
    /// 표에 없는 사진이 있어 빈 칸이 보이면 조금 있다가 칸으로 되돌려 사진 앱에서 받음
    private func leaveStripsIfStopped() {
        if gridLayout.strips {
            if stripMissing { scheduleStripCheck(after: 0.45) }
        } else {
            scheduleStripCheck(after: 0.6)
        }
    }

    /// 가만히 있을 때 한 번 봄: 빈 칸이 있는 줄 모드면 칸으로, 칸 모드인데 줄로 그릴 수 있으면 줄로
    /// (둘 다 같은 그림·같은 자리라 바뀌는 것은 안 보임. 넘기는 도중에 바꾸면 끊겨서 미리 해 둠)
    private func scheduleStripCheck(after delay: TimeInterval) {
        stripCheckToken += 1
        let mine = stripCheckToken
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, mine == self.stripCheckToken, self.isViewLoaded, self.collectionView != nil,
                  !self.collectionView.isTracking, !self.collectionView.isDragging, !self.collectionView.isDecelerating else { return }
            if self.gridLayout.strips {
                if self.stripMissing || !self.canUseStrips { self.leaveStrips() }
            } else if self.canUseStrips, self.visibleTilesAreInstant() {
                self.gridLayout.strips = true
            }
        }
    }
    private var stripCheckToken = 0
    /// 지금 줄 모드에 그림이 없는 칸이 있음
    private var stripMissing = false

    /// 보이는 사진이 모두 표에 있음 (줄로 그려도 빈 칸이 없음)
    private func visibleTilesAreInstant() -> Bool {
        let bounds = collectionView.bounds
        let inset = gridLayout.side(columns: columns) / 2
        guard let first = itemPath(at: CGPoint(x: bounds.minX + inset, y: max(inset, bounds.minY + inset))),
              let last = itemPath(at: CGPoint(x: bounds.minX + inset, y: min(collectionView.contentSize.height, bounds.maxY) - inset))
        else { return false }
        let low = min(flatIndex(first), flatIndex(last)), high = min(list.count, max(flatIndex(first), flatIndex(last)) + columns)
        guard low < high else { return false }
        for index in low..<high where !ThumbStore.shared.hasInstant(list[index]) { return false }
        return true
    }

    /// 줄 모드인 채로 사진을 누름 (멈춘 직후): 칸으로 되돌리고 그 사진을 엶
    @objc private func stripTapped(_ gesture: UITapGestureRecognizer) {
        guard gridLayout.strips else { return }
        let point = gesture.location(in: collectionView)
        leaveStrips()
        guard !selecting, !isPinching, let path = itemPath(at: point) else { return }
        openViewer(flat: flatIndex(path))
    }
    private var stripTapRecognizer: UITapGestureRecognizer?

    private func refreshHero() {
        guard !isRoot, isViewLoaded, collectionView != nil else { return }
        let kind = UICollectionView.elementKindSectionHeader
        for path in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
            if let hero = collectionView.supplementaryView(forElementKind: kind, at: path) as? HeroHeaderView {
                configureHero(hero)
            }
        }
    }

    private func configureHero(_ hero: HeroHeaderView) {
        let snapshot = Library.shared.snapshot
        hero.titleLabel.text = snapshot.nodes[folder.id]?.title ?? folder.title
        hero.countLabel.text = "\(list.count.formatted())개의 항목"
        hero.playButton.isHidden = list.isEmpty || selecting
        hero.textHidden = compactTitleShown.text
        hero.onPlay = { [weak self] in self?.startSlideshow() }
        // 사진 앱 앨범은 그 앨범의 대표 사진, 아니면 가장 최근 사진 (앨범 카드와 같은 사진)
        guard let cover = slideCover ?? snapshot.cover(folder.id) ?? list.last else {
            // 비워진 앨범: 옛 표지를 남기지 않음
            hero.assetID = nil
            hero.imageView.image = nil
            return
        }
        let id = cover.localIdentifier
        guard hero.assetID != id else { return }
        if hero.requestID != PHInvalidImageRequestID {
            PHImageManager.default().cancelImageRequest(hero.requestID)
        }
        hero.assetID = id
        let scale = traitCollection.displayScale
        let size = CGSize(width: view.bounds.width * scale, height: view.bounds.width * PhotoGridLayout.coverRatio(view.bounds.size) * scale)
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        hero.requestID = PHImageManager.default().requestImage(for: cover, targetSize: size, contentMode: .aspectFill,
                                                               options: options) { [weak hero] image, _ in
            guard let hero, hero.assetID == id, let image else { return }
            hero.imageView.image = image
        }
    }

    // MARK: 표지 사진 바뀌기 (순정 iOS 27: 앨범을 열어 두면 표지가 3.1초마다 앨범 속 다른 사진으로 0.4초에 걸쳐 바뀜)

    private var slideCover: PHAsset?
    private var slideTimer: Timer?

    private func startCoverSlides() {
        stopCoverSlides()
        guard !isRoot, !UIAccessibility.isReduceMotionEnabled else { return }
        let timer = Timer(timeInterval: 3.1, repeats: true) { [weak self] _ in self?.showNextCover() }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        slideTimer = timer
    }

    private func stopCoverSlides() {
        slideTimer?.invalidate()
        slideTimer = nil
    }

    private func showNextCover() {
        let kind = UICollectionView.elementKindSectionHeader
        // 표지가 보이고, 손을 대지 않고, 고르거나 칸 크기를 바꾸는 중이 아닐 때만
        guard list.count > 1, !selecting, !isPinching, !collectionView.isDragging, !collectionView.isDecelerating,
              UIApplication.shared.applicationState == .active, presentedViewController == nil,
              let hero = collectionView.supplementaryView(forElementKind: kind, at: IndexPath(item: 0, section: 0)) as? HeroHeaderView,
              collectionView.convert(hero.frame, to: view).maxY > view.safeAreaInsets.top + 60 else { return }
        // 영상은 빼고 아무 사진이나 (몇 번 골라 보고 없으면 다음 차례에)
        guard let next = (0..<8).lazy.map({ _ in self.list[Int.random(in: 0..<self.list.count)] })
            .first(where: { $0.mediaType == .image && $0.localIdentifier != hero.assetID }) else { return }
        let scale = traitCollection.displayScale
        let size = CGSize(width: hero.bounds.width * scale, height: hero.bounds.height * scale)
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = false
        let version = list.orderVersion
        PHImageManager.default().requestImage(for: next, targetSize: size, contentMode: .aspectFill,
                                              options: options) { [weak self, weak hero] image, _ in
            guard let self, let hero, let image, self.slideTimer != nil, self.list.orderVersion == version else { return }
            self.slideCover = next
            hero.assetID = next.localIdentifier
            UIView.transition(with: hero.imageView, duration: 0.4, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                hero.imageView.image = image
            }
        }
    }

    private func configure(_ header: DayHeaderView, section: Int) {
        guard section < sections.count else { return }
        header.label.text = dayTitle(sections[section].day)
        header.button.isHidden = !selecting
        header.button.setTitle(isSectionFullySelected(section) ? "선택 해제" : "모두 선택", for: .normal)
        header.onToggle = { [weak self] in self?.toggleSection(section) }
    }

    private func refreshVisibleHeaders() {
        let kind = UICollectionView.elementKindSectionHeader
        for path in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
            if let header = collectionView.supplementaryView(forElementKind: kind, at: path) as? DayHeaderView {
                configure(header, section: path.section)
            }
        }
    }

    /// 촘촘한 칸의 썸네일 크기 (미리 받아 두는 것과 똑같아야 바로 나옴)
    private func compactThumbSize(_ columns: Int) -> CGSize {
        let width = view.bounds.width > 0 ? view.bounds.width : 393
        let side = (width / CGFloat(columns) * traitCollection.displayScale).rounded(.up)
        return CGSize(width: side, height: side)
    }

    /// 끝까지 오므리기 바로 전 칸 수(7칸)에 머물면, 오므렸을 때 보일 근처 사진들의 작은 썸네일을 미리 받아 둠.
    /// 오므리는 순간 1000장 넘게 한꺼번에 요청하느라 칸이 늦게 차던 것을 줄임 (순정은 0.9초 안에 다 참)
    private var warmedAround: Int?
    private func warmDenseCache() {
        guard collectionView != nil, !list.isEmpty, let index = levels.firstIndex(of: columns) else { return }
        // 오므리거나 펼쳤을 때 갈 촘촘한 칸 수 (5칸 → 15칸, 15칸 ↔ 31칸)
        let targets = [index + 1, index - 1].filter { levels.indices.contains($0) }.map { levels[$0] }
            .filter { PhotoGridLayout.isCompact($0) }
        guard !targets.isEmpty else { return }
        // 가운데 칸 하나만 찾음 (보이는 칸 2천 개를 매번 정렬하면 스크롤 중 프레임마다 느려짐)
        let mid = CGPoint(x: collectionView.bounds.midX, y: collectionView.bounds.midY)
        guard let path = collectionView.indexPathForItem(at: mid) ?? collectionView.indexPathsForVisibleItems.first else { return }
        let center = flatIndex(path)
        // 조금 움직인 정도면 다시 하지 않음
        if let last = warmedAround, abs(last - center) < 300 { return }
        warmedAround = center
        // 그 칸 수 화면 한 장보다 조금 넓게
        DenseThumbs.shared.warm(targets.flatMap { next in
            warmAssets(around: center, span: next * 60).map { ($0, compactThumbSize(next)) }
        })
    }

    private func warmAssets(around center: Int, span: Int) -> [PHAsset] {
        // 가까운 것부터
        let lower = max(0, center - span / 2), upper = min(list.count, center + span / 2)
        guard lower < upper else { return [] }
        return (lower..<upper).sorted { abs($0 - center) < abs($1 - center) }.map { list[$0] }
    }

    /// 보관함을 끝까지 오므린 상태 (칸 수를 바꾸는 중에 그 배치를 그리는 때도)
    private var isDense: Bool {
        PhotoGridLayout.isCompact(gridLayout.zoom?.columns ?? columns)
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        // 촘촘할 때는 미리 받아 두지 않음 (한 번에 수백 장을 캐시에 올리느라 오히려 느려짐)
        guard !isDense else { return }
        let list = indexPaths.compactMap { path -> PHAsset? in
            guard path.section < sections.count, path.item < sections[path.section].range.count else { return nil }
            return assetAt(path)
        }
        Thumbs.manager.startCachingImages(for: list, targetSize: thumbSize, contentMode: .aspectFill, options: Thumbs.options)
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        let list = indexPaths.compactMap { path -> PHAsset? in
            guard path.section < sections.count, path.item < sections[path.section].range.count else { return nil }
            return assetAt(path)
        }
        Thumbs.manager.stopCachingImages(for: list, targetSize: thumbSize, contentMode: .aspectFill, options: Thumbs.options)
    }

    // MARK: - 누르기·선택

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        // '+' 칸은 고를 수 없고, 선택 중이 아닐 때 누르면 사진 고르기
        if isAddTile(indexPath) {
            if !selecting, !isPinching { presentAddPicker() }
            return false
        }
        if handleModifierClick(indexPath) { return false }
        return true
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if selecting {
            selectionAnchor = flatIndex(indexPath)
            updateChrome()
        } else {
            collectionView.deselectItem(at: indexPath, animated: false)
            // 칸 수를 바꾸는 중에는 열지 않음
            guard !isPinching else { return }
            openViewer(flat: flatIndex(indexPath))
        }
    }

    /// 다시 켰을 때: 끄기 전에 보던 사진을 바로 엶 (순정). 목록이 아직 없으면 false
    func reopen(assetID: String) -> Bool {
        loadViewIfNeeded()
        guard !list.isEmpty, let flat = list.index(ofID: assetID) else { return false }
        needsScrollToLatest = false
        view.layoutIfNeeded()
        reveal(assetID: assetID)
        openViewer(flat: flat, animated: false)
        return true
    }

    /// 목록이 다 왔는지 (켠 직후의 임시 목록이 아닌지)
    var isListReady: Bool { isViewLoaded && !list.isEmpty && !Library.shared.snapshot.isProvisional(folder.id) }

    private func openViewer(flat: Int, animated: Bool = true) {
        guard flat >= 0, flat < list.count else { return }
        do {
            let viewer = ViewerViewController(list: list, index: flat, folderID: folder.id,
                                              newestFirst: newestFirst, sourceAlbumID: folder.albumID)
            viewer.fallbackBounds = view.bounds
            viewer.listProvider = { [weak self] in
                guard let self else { return nil }
                return self.arranged(Library.shared.list(for: self.listID, newestFirst: self.newestFirst))
            }
            // 열고 닫는 전환은 내비게이션 delegate(PhotoNavigationDelegate)의 우리 전환:
            // 사진만 이 칸에서 화면에 맞춘 자리로 커지고, 둘레(바탕·줄)는 제자리에서 서서히 (막대는 시스템이 숨기고 보임).
            // 시스템 확대 전환(preferredTransition = .zoom)은 보기 화면 전체를 카드처럼 키워서 쓰지 않음
            PhotoNavigationDelegate.push(viewer, on: navigationController, animated: animated)
        }
    }

    /// 미리 만들어 둔 셀은 visibleCells 에 없어서, 화면에 나올 때 선택 모드를 다시 맞춤
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? AssetCell)?.selecting = selecting
        // 미리 만들어 둔 칸이 옛 칸 수의 모양으로 나오지 않게
        if isWideAlbum, aspectGrid, let cell = cell as? AssetCell, !isAddTile(indexPath) { applyShape(cell, assetAt(indexPath)) }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplaySupplementaryView view: UICollectionReusableView,
                        forElementKind elementKind: String, at indexPath: IndexPath) {
        if let hero = view as? HeroHeaderView {
            hero.pinchHidden = stockZoom != nil
        }
    }

    /// 맥: 선택 중에는 방금 누른 그 사진만 뺄 수 있음 (클릭·끌기로 다른 고른 사진이 풀리지 않게)
    func collectionView(_ collectionView: UICollectionView, shouldDeselectItemAt indexPath: IndexPath) -> Bool {
        guard PhotoDrag.enabled, selecting else { return true }
        guard let point = clickModifiers.recentPoint,
              let pressed = collectionView.indexPathForItem(at: point) else { return false }
        return pressed == indexPath
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        if selecting {
            selectionAnchor = flatIndex(indexPath)
            updateChrome()
        }
    }

    /// 옆으로 끌어서 여러 장 선택 (iOS 기본 동작, 화면 끝에서 자동 스크롤)
    func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool {
        false   // 이 배치에서는 시스템 것이 안 잡혀서 직접 만든 끌어 고르기(dragSelected)를 씀. 길게 누르거나 '선택'으로 들어온 뒤에만. 아니면 두 손가락 벌리기가 선택으로 잡힘
    }

    func collectionView(_ collectionView: UICollectionView, didBeginMultipleSelectionInteractionAt indexPath: IndexPath) {
        if !selecting { setSelecting(true) }
    }

    func collectionViewDidEndMultipleSelectionInteraction(_ collectionView: UICollectionView) {
        updateChrome()
    }

    // MARK: - 길게 누르기 (순정 iOS 27: 사진 미리보기 + 메뉴)

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        // 선택 중에는 끌어서 여러 장 고르기가 우선
        // 줄 모드에서는 셀이 없어 빈 목록으로 옴: 칸으로 되돌리고 그 자리의 사진으로
        var found = indexPaths.first
        if found == nil, gridLayout.strips, !selecting {
            leaveStrips()
            found = itemPath(at: point)
        }
        guard !selecting, !isPinching, let path = found, path.section < sections.count,
              path.item < sections[path.section].range.count else { return nil }
        let flat = flatIndex(path)
        let asset = list[flat]
        return UIContextMenuConfiguration(identifier: flat as NSNumber, previewProvider: {
            AssetPreviewController(asset: asset)
        }, actionProvider: { [weak self] _ in
            self?.makeAssetMenu([asset], single: true)
        })
    }

    /// 미리보기를 누르면 그 사진을 엶
    func collectionView(_ collectionView: UICollectionView, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                        animator: UIContextMenuInteractionCommitAnimating) {
        guard let flat = (configuration.identifier as? NSNumber)?.intValue, flat < list.count else { return }
        animator.preferredCommitStyle = .pop
        animator.addCompletion { [weak self] in
            self?.openViewer(flat: flat)
        }
    }

    /// 사진 메뉴 (길게 누르기 · 선택 중 ⋯ 공용). single 이면 공유·정보 조정·삭제까지 (순정 길게 누르기 메뉴)
    private func makeAssetMenu(_ assets: [PHAsset], single: Bool) -> UIMenu {
        var topActions = [
            UIAction(title: "복사", image: UIImage(systemName: "doc.on.doc.fill")) { [weak self] _ in self?.copyAssets(assets) },
            UIAction(title: "복제", image: UIImage(systemName: "plus.square.fill.on.square.fill")) { [weak self] _ in self?.duplicateAssets(assets) },
        ]
        // 이미 가린 사진에는 뜻이 없어서 뺌
        if !assets.allSatisfy(\.isHidden) {
            topActions.append(UIAction(title: "가리기", image: UIImage(systemName: "eye.slash.fill")) { [weak self] _ in self?.hideAssets(assets) })
        }
        let top = UIMenu(options: .displayInline, preferredElementSize: .medium, children: topActions)
        let allFavorite = !assets.isEmpty && assets.allSatisfy(\.isFavorite)
        var middle: [UIMenuElement] = []
        if single {
            middle.append(UIAction(title: "공유", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                guard let self else { return }
                Sharer.share(assets, from: self, barButtonItem: nil) { [weak self] in self?.send(assets, copy: true) }
            })
        }
        middle.append(UIAction(title: allFavorite ? "즐겨찾기 해제" : "즐겨찾기",
                               image: UIImage(systemName: allFavorite ? "heart.slash" : "heart")) { [weak self] _ in
            self?.favoriteAssets(assets, !allFavorite)
        })
        if !single {
            middle.append(UIAction(title: "슬라이드쇼 시작", image: UIImage(systemName: "play.rectangle")) { [weak self] _ in
                self?.startSlideshow(of: assets)
            })
        }
        var addActions: [UIAction] = [
            UIAction(title: "앨범에 추가", image: UIImage(systemName: "rectangle.stack.badge.plus")) { [weak self] _ in self?.send(assets, copy: true) },
            UIAction(title: "앨범으로 이동", image: UIImage(systemName: "folder")) { [weak self] _ in self?.send(assets, copy: false) },
        ]
        if folder.isUser {
            addActions.append(UIAction(title: "앨범에서 제거", image: UIImage(systemName: "minus.circle")) { [weak self] _ in
                self?.removeFromAlbum(assets)
            })
        } else if folder.isVirtual, Mover.virtualRemove != nil {
            addActions.append(UIAction(title: "앨범에서 제거", image: UIImage(systemName: "minus.circle")) { [weak self] _ in
                guard let self else { return }
                Mover.removeFromVirtual(self.folder, assets, host: self) { [weak self] ok in if ok { self?.setSelecting(false) } }
            })
        }
        var lower: [UIMenuElement] = [UIMenu(title: "추가 대상", image: UIImage(systemName: "photo.on.rectangle.angled"), children: addActions)]
        if !assets.isEmpty, assets.count <= 500 ? assets.allSatisfy({ $0.canPerform(.properties) }) : true {
            lower.append(UIMenu(title: "정보 조정", image: UIImage(systemName: "info.circle"), children: [
                UIAction(title: "날짜 및 시간 조정", image: UIImage(systemName: "calendar.badge.clock")) { [weak self] _ in self?.adjustDate(assets) },
                UIAction(title: "위치 조정", image: UIImage(systemName: "mappin.circle")) { [weak self] _ in self?.adjustLocation(assets) },
            ]))
        }
        var children: [UIMenuElement] = [top, UIMenu(options: .displayInline, children: middle),
                                          UIMenu(options: .displayInline, children: lower)]
        if single {
            children.append(UIMenu(options: .displayInline, children: [
                UIAction(title: "삭제", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                    self?.deleteAssets(assets)
                },
            ]))
        } else {
            let allSelected = assets.count == list.count && !assets.isEmpty
            children.append(UIMenu(options: .displayInline, children: [
                UIAction(title: allSelected ? "전체 해제" : "전체 선택",
                         image: UIImage(systemName: allSelected ? "circle.dashed" : "checkmark.circle")) { [weak self] _ in
                    self?.toggleAll()
                },
            ]))
        }
        return UIMenu(children: children)
    }

    /// 여러 장이면 가장 이른 사진의 날짜를 고르고, 나머지도 같은 만큼 옮김 (순정: 사진 사이 간격은 그대로)
    private func adjustDate(_ assets: [PHAsset]) {
        guard let first = assets.compactMap(\.creationDate).min() ?? (assets.isEmpty ? nil : Date()) else { return }
        let sheet = DateAdjustViewController(date: first)
        sheet.onSave = { [weak self] date in
            Library.shared.shiftCreationDates(assets, by: date.timeIntervalSince(first), missing: date) { ok in
                if ok { self?.setSelecting(false) } else { self?.toastFailure("날짜를 바꾸지 못했어요") }
            }
        }
        presentSheet(sheet)
    }

    private func adjustLocation(_ assets: [PHAsset]) {
        let sheet = LocationSearchViewController()
        sheet.onPick = { [weak self] location in
            Library.shared.setLocation(assets, location) { ok in
                if ok { self?.setSelecting(false) } else { self?.toastFailure("위치를 넣지 못했어요") }
            }
        }
        presentSheet(sheet)
    }

    private func presentSheet(_ root: UIViewController) {
        let nav = UINavigationController(rootViewController: root)
        if let presentation = nav.sheetPresentationController {
            presentation.detents = [.large()]
            presentation.prefersGrabberVisible = true
        }
        present(nav, animated: true)
    }

    private func setSelecting(_ on: Bool) {
        if on { leaveStrips() }
        PhotoDrag.stopBandSelect(collectionView)
        guard selecting != on else { return }
        finishPinchNow()
        if !on {
            for path in collectionView.indexPathsForSelectedItems ?? [] {
                collectionView.deselectItem(at: path, animated: false)
            }
        }
        // reloadData 직후라 격자가 아직 수를 안 읽었으면 여기서 읽게 함 (바꾼 뒤에 읽으면 칸 하나 더하기가 어긋나 죽음)
        let shown = (0..<collectionView.numberOfSections).map { collectionView.numberOfItems(inSection: $0) }
        let before = layoutCounts   // '+' 칸이 있고 없음은 selecting 을 따르므로 바꾸기 전에 셈
        selecting = on
        if !on { selectionAnchor = nil }
        if !isRoot, folder.albumID != nil {
            // '+' 칸이 생기거나 사라짐. 그 칸 하나만 넣고 뺌. 전체를 다시 읽으면 사진이 모두 하얗게 깜빡임
            buildSections()
            let after = layoutCounts
            if shown == before, before.count == after.count, let last = after.indices.last, before[last] != after[last],
               before.dropLast() == after.dropLast(), abs(before[last] - after[last]) == 1 {
                let path = IndexPath(item: max(before[last], after[last]) - 1, section: last)
                UIView.performWithoutAnimation {
                    collectionView.performBatchUpdates {
                        gridLayout.setSections(after)
                        if after[last] > before[last] { collectionView.insertItems(at: [path]) } else { collectionView.deleteItems(at: [path]) }
                    }
                }
                buildAspectTable()
                refillAfterCountChange()
                alignShortContent()
            } else {
                let keep = on ? [] : selectedAssets().map(\.localIdentifier)
                gridLayout.setSections(after)
                buildAspectTable()
                // 격자가 새 칸 수를 먼저 읽어야 함 (옛 수로 배치를 다시 잡으면 없는 칸을 찾다 죽음)
                collectionView.reloadData()
                refillAfterCountChange()
                // 목록이 바뀌면 '사진이 적으면 제목 아래부터'도 다시 (켜자마자 빈 목록일 때 넣은 여백이 남지 않게)
                alignShortContent()
                for flat in list.indexes(ofIDs: keep) {
                    if let path = indexPath(forFlat: flat) { collectionView.selectItem(at: path, animated: false, scrollPosition: []) }
                }
            }
        }
        collectionView.isEditing = on
        dragSelectRecognizer?.isEnabled = on
        for cell in collectionView.visibleCells {
            (cell as? AssetCell)?.selecting = on
        }
        // 탭 막대를 숨겨도 붙여 둔 [년 | 월 | 전체] 는 남아 선택 막대를 덮으므로 먼저 뺌
        if on { syncAccessoryWithTabBar() }
        // 선택하는 동안은 아래 탭 막대 대신 선택 막대 (앨범 안에서도)
        if #available(iOS 18.0, *) {
            tabBarController?.setTabBarHidden(on, animated: true)
        }
        updateModeBar()
        // 옆으로 끌어 선택하는 동안 '밀어서 뒤로'가 잡히지 않게 (보기 화면·앨범 화면이 막는 것과는 따로 기억)
        navigationController?.setBackSwipe(blocked: on ? UINavigationController.BackSwipeBlock.all : nil, by: selectionSwipeToken)
        if on {
            toolbarItems = selectionToolbarItems()
        }
        navigationController?.setToolbarHidden(!on, animated: true)
        if !on {
            // 막대가 다 내려간 뒤에 버튼을 뗌 (내려가는 동안 빈 막대가 보이지 않게). 그사이 다시 선택하면 그대로 둠
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.selecting else { return }
                self.toolbarItems = nil
                // 탭 막대가 줄어든 채로 돌아왔으면 [년 | 월 | 전체] 도 다시
                self.syncAccessoryWithTabBar()
            }
        }
        updateChrome()
    }

    /// 미분류 사진을 한 장씩 넘기며 정리. 모든 사진을 보게 되니 Face ID 로 확인
    @objc private func startSorter() {
        let current = list
        guard !current.isEmpty else { return }
        Auth.verify(reason: "사진 정리를 시작하려면 인증이 필요해요") { [weak self] ok in
            guard ok, let self else { return }
            self.navigationController?.pushViewController(SorterViewController(assets: current.array()), animated: true)
        }
    }

    @objc private func startSelecting() {
        setSelecting(true)
    }

    @objc private func cancelSelecting() {
        setSelecting(false)
    }

    private func selectionToolbarItems() -> [UIBarButtonItem] {
        // 순정 아이패드: 넓으면 세 단추가 가운데에 모이고, 좁은 창은 아이폰처럼 벌어짐
        let wide = traitCollection.userInterfaceIdiom == .pad && traitCollection.isWide
        let gap = { wide ? UIBarButtonItem.fixedSpace(20) : UIBarButtonItem.flexibleSpace() }
        if traitCollection.userInterfaceIdiom == .pad {
            // 순정 아이패드: 가운데 글자는 15pt 중간 굵기, 고르기 전에도 흐려지지 않음
            let text: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: UIColor.label]
            for state in [UIControl.State.normal, .highlighted, .disabled] { showSelectedItem.setTitleTextAttributes(text, for: state) }
        }
        let middle = [shareItem, gap(), showSelectedItem, gap(), deleteItem]
        return wide ? [UIBarButtonItem.flexibleSpace()] + middle + [UIBarButtonItem.flexibleSpace()] : middle
    }

    @objc private func toggleAll() {
        let selected = collectionView.indexPathsForSelectedItems?.count ?? 0
        if selected == list.count {
            for path in collectionView.indexPathsForSelectedItems ?? [] {
                collectionView.deselectItem(at: path, animated: false)
            }
        } else {
            for (s, section) in sections.enumerated() {
                for item in 0..<section.range.count {
                    collectionView.selectItem(at: IndexPath(item: item, section: s), animated: false, scrollPosition: [])
                }
            }
        }
        updateChrome()
    }

    private func isSectionFullySelected(_ section: Int) -> Bool {
        guard selecting, section < sections.count else { return false }
        let count = sections[section].range.count
        return count > 0 && (selectedPerSection[section] ?? 0) == count
    }

    private func toggleSection(_ section: Int) {
        guard selecting, section < sections.count else { return }
        let full = isSectionFullySelected(section)
        for item in 0..<sections[section].range.count {
            let path = IndexPath(item: item, section: section)
            if full {
                collectionView.deselectItem(at: path, animated: false)
            } else {
                collectionView.selectItem(at: path, animated: false, scrollPosition: [])
            }
        }
        updateChrome()
    }

    /// 제목·버튼을 지금 상태에 맞춤
    private func updateChrome() {
        guard isViewLoaded else { return }
        // 선택 목록은 한 번만 읽어서 날짜별 개수를 세어 둠 (머리글마다 다시 세지 않게)
        let selectedPaths = selecting ? (collectionView.indexPathsForSelectedItems ?? []) : []
        var perSection: [Int: Int] = [:]
        for path in selectedPaths {
            perSection[path.section, default: 0] += 1
        }
        selectedPerSection = perSection
        if selecting {
            let count = selectedPaths.count
            // 순정 iOS 27: 제목은 그대로 두고(보관함은 사진 위 제목), 오른쪽에 [정렬·필터 ⋯] [닫기 X]
            // 제목은 비움 (보관함은 사진 위 제목, 앨범은 표지의 이름이 그대로 보임)
            navigationItem.title = nil
            // 순정: 넓은 아이패드의 앨범은 뒤로 단추를 그대로 두고 "전체 선택"이 오른쪽에 옴
            navigationItem.hidesBackButton = !isWideAlbum
            var selectAll: UIBarButtonItem?
            if !isRoot {
                // 순정 앨범 화면: 왼쪽 위 "전체 선택" / "전체 해제"
                let allSelected = count == list.count && count > 0
                selectAll = UIBarButtonItem(title: allSelected ? "전체 해제" : "전체 선택", style: .plain,
                                            target: self, action: #selector(toggleAll))
            }
            navigationItem.leftBarButtonItem = isWideAlbum ? nil : selectAll
            let close = UIBarButtonItem(image: UIImage(systemName: "xmark"), style: .plain, target: self, action: #selector(cancelSelecting))
            let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: makeMoreMenu())
            more.isEnabled = count > 0
            var right: [UIBarButtonItem] = [close, UIBarButtonItem.fixedSpace(8), more]
            if isRoot {
                right.append(makeFilterItem())
            } else if isWideAlbum, let selectAll {
                right += [UIBarButtonItem.fixedSpace(8), selectAll]
            }
            setRightItems(right)
            let title = count == 0 ? "항목 선택" : "선택된 항목 표시(\(count)개)"
            showSelectedItem.title = title
            if isPadWide {
                // 순정 아이패드: 글자 양옆 14.5pt, 짧아도 106pt
                let text = (title as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 15, weight: .medium)]).width
                showSelectedItem.width = max(106, (text + 29).rounded())
            }
            showSelectedItem.isEnabled = count > 0 || traitCollection.userInterfaceIdiom == .pad   // 순정 아이패드는 흐려지지 않음 (눌러도 아무 일 없음)
            for item in [shareItem, deleteItem] {
                item.isEnabled = count > 0
            }
        } else {
            // 앨범 안에서는 이름이 큰 대표 사진 위에, 보관함·미분류는 사진 위 제목에 있어서 위 막대 제목은 비움
            navigationItem.title = nil
            navigationItem.hidesBackButton = false
            // 왼쪽은 비움 (사진 위 큰 제목 자리). 미분류의 '정리하기'는 오른쪽 단추들 앞에
            navigationItem.leftBarButtonItem = nil
            let select = UIBarButtonItem(title: "선택", style: .plain, target: self, action: #selector(startSelecting))
            select.isEnabled = !list.isEmpty
            if isRoot {
                // 순정 iOS 27 보관함처럼: [정렬·필터] [선택]
                var items: [UIBarButtonItem] = [
                    select, UIBarButtonItem.fixedSpace(8),
                    makeFilterItem(),
                ]
                if folder.id == "unsorted" {
                    let sort = UIBarButtonItem(image: UIImage(systemName: "tray.and.arrow.down"), style: .plain,
                                               target: self, action: #selector(startSorter))
                    sort.accessibilityLabel = "정리하기"
                    sort.isEnabled = !list.isEmpty
                    items += [UIBarButtonItem.fixedSpace(8), sort]
                }
                // 아이패드: 오른쪽 끝에 검색 (순정 [필터][선택][검색]). 검색 탭이 없어 좁은 창에서도
                if traitCollection.userInterfaceIdiom == .pad {
                    let search = UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction { [weak self] _ in
                        self?.presentSearch()
                    })
                    items.insert(contentsOf: [search, UIBarButtonItem.fixedSpace(8)], at: 0)
                }
                setRightItems(items)
            } else {
                setRightItems(albumItems())
            }
        }
        refreshVisibleHeaders()
        refreshHero()
        updateBarShade()
        if isRoot { layoutTitleOverlay() }
        if !isRoot { updateCompactTitle(animated: true) }
        setNeedsStatusBarAppearanceUpdate()
    }

    /// 앨범 화면의 오른쪽 위 단추들
    private func albumItems() -> [UIBarButtonItem] {
        // 순정 앨범 화면처럼: [정렬 ⋯] [선택]
        // 순정 iOS 27 앨범 화면: 왼쪽부터 [⋯] [정렬] [선택], 각각 따로 떨어진 원
        let select = UIBarButtonItem(title: "선택", style: .plain, target: self, action: #selector(startSelecting))
        select.isEnabled = !list.isEmpty
        var items = [makeFilterItem()]
        if !PhotoGridLayout.isCompact(chromeColumns) {
            items.insert(contentsOf: [select, UIBarButtonItem.fixedSpace(8)], at: 0)
        }
        if folder.isUser {
            items.append(UIBarButtonItem.fixedSpace(8))
            let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: makeAlbumMenu())
            // 보기 화면의 '⋯'(밝은 유리)에서 이어져 변하면 밝은 채로 남으므로 다른 단추로 둠
            if #available(iOS 26.0, *) { more.identifier = "album.more" }
            items.append(more)
        }
        // 순정 아이패드: 오른쪽 끝에 검색
        if traitCollection.userInterfaceIdiom == .pad {
            let search = UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction { [weak self] _ in
                self?.presentSearch()
            })
            // 순정: '선택'이 사라지는 촘촘한 칸에서는 정렬과 검색이 한 덩어리
            let compact = PhotoGridLayout.isCompact(chromeColumns)
            items.insert(contentsOf: compact ? [search] : [search, UIBarButtonItem.fixedSpace(8)], at: 0)
        }
        return items
    }

    /// 보관함·미분류의 정렬·필터 메뉴 (보관함에만 필터)
    /// 순정 iOS 27 의 정렬·필터 메뉴: "필터:" 모든 항목 · 즐겨찾기 · 미디어 유형 › / 정렬 ›(지금 순서가 부제)
    private func makeFilterItem() -> UIBarButtonItem {
        // 같은 단추를 계속 씀 (새로 만들면 열려 있던 메뉴가 닫힘)
        let item = filterItem ?? UIBarButtonItem(image: libraryFilter.barImage, menu: makeLibraryMenu())
        let isNew = filterItem == nil
        filterItem = item
        item.accessibilityLabel = "정렬 및 필터"   // 순정과 같은 이름
        item.accessibilityValue = libraryFilter != .all ? "켬" : nil
        if !isNew { refreshFilterItem() }
        return item
    }

    /// 메뉴가 열려 있으면 항목만 그 자리에서 고치고, 그림은 닫힌 뒤에 바꿈 (열린 채 그림을 바꾸면 메뉴가 닫힘)
    private func refreshFilterItem() {
        guard let item = filterItem else { return }
        guard menuIsOpen else {
            filterItemTimer?.invalidate()
            filterItemTimer = nil
            if shownFilter != libraryFilter { item.image = libraryFilter.barImage }
            shownFilter = libraryFilter
            item.menu = makeLibraryMenu()
            return
        }
        // 단추의 메뉴를 통째로 바꾸면 열린 '보기 옵션'이 접혀서, 보이는 메뉴만 고침 (순정: 이어서 누를 수 있음)
        let fresh = UIMenu(children: libraryMenuItems())
        var updated = false
        for control in navigationController?.navigationBar.menuControls ?? [] {
            control.contextMenuInteraction?.updateVisibleMenu { shown in
                updated = true
                return fresh.submenu(shown.identifier) ?? fresh
            }
        }
        if !updated { item.menu = fresh }
        guard filterItemTimer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            if !self.menuIsOpen { self.refreshFilterItem() }
        }
        RunLoop.main.add(timer, forMode: .common)
        filterItemTimer = timer
    }

    private var menuIsOpen: Bool {
        view.window?.subviews.contains { NSStringFromClass(type(of: $0)).contains("ContextMenuContainer") } ?? false
    }

    /// 구성이 같으면 있던 단추를 그대로 두고 상태만 바꿈. 통째로 갈면 열려 있던 메뉴가 닫힘
    private func setRightItems(_ new: [UIBarButtonItem], animated: Bool = false) {
        let old = navigationItem.rightBarButtonItems ?? []
        let same = old.count == new.count && zip(old, new).allSatisfy { a, b in
            a === b || (a !== filterItem && b !== filterItem && a.title == b.title && a.image == b.image && a.action == b.action && a.width == b.width)
        }
        guard same else {
            navigationItem.setRightBarButtonItems(new, animated: animated)
            return
        }
        for (a, b) in zip(old, new) {
            if a.isHidden { a.isHidden = false }
            guard a !== b else { continue }
            if a.isEnabled != b.isEnabled { a.isEnabled = b.isEnabled }
            if b.menu != nil { a.menu = b.menu }
        }
    }

    private var filterItem: UIBarButtonItem?
    private var filterItemTimer: Timer?
    private var shownFilter = LibraryFilter.all

    private func makeLibraryMenu() -> UIMenu {
        // 열 때 만듦 (Live Photo 가 있는지 등을 그때 봄)
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
            done(self?.libraryMenuItems() ?? [])
        }])
    }

    /// 보관함에 Live Photo 가 있는지 (없으면 순정처럼 메뉴에서 뺌)
    private var hasLivePhotos: Bool {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "(mediaSubtype & %d) != 0", PHAssetMediaSubtype.photoLive.rawValue)
        options.fetchLimit = 1
        return PHAsset.fetchAssets(with: .image, options: options).count > 0
    }

    private func libraryMenuItems() -> [UIMenuElement] {
        func action(_ filter: LibraryFilter, _ title: String) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: filter.symbol), attributes: .keepsMenuPresented,
                     state: libraryFilter == filter ? .on : .off) { [weak self] _ in
                self?.setLibraryFilter(filter)
            }
        }
        var kinds = [action(.photos, "사진"), action(.videos, "비디오")]
        if hasLivePhotos || libraryFilter == .live { kinds.append(action(.live, "Live Photo")) }
        kinds.append(action(.screenshots, "스크린샷"))
        let media = UIMenu(title: "미디어 유형", image: UIImage(systemName: "photo.on.rectangle.angled"),
                           identifier: UIMenu.Identifier("library.media"), children: kinds)
        // '나와 공유된 항목'은 공개 API 로 알 수 없어서 뺌
        var filterItems: [UIMenuElement] = [action(.all, "모든 항목"), action(.favorites, "즐겨찾기"), action(.edited, "편집됨"),
                                            action(.captured, "내가 캡처함")]
        if folder.id == "all" { filterItems.append(action(.notInAlbum, "앨범에 포함되지 않음")) }
        filterItems.append(media)
        var groups: [UIMenuElement] = []
        if folder.id == "all", #available(iOS 26.0, *) {
            func order(_ added: Bool, _ title: String, _ symbol: String) -> UIAction {
                UIAction(title: title, image: UIImage(systemName: symbol), state: Prefs.libraryByAdded == added ? .on : .off) { [weak self] _ in
                    self?.setLibraryOrder(added: added)
                }
            }
            groups.append(UIMenu(options: .displayInline, preferredElementSize: .medium,
                                 children: [order(true, "추가됨", "clock"), order(false, "캡처됨", "camera")]))
        }
        groups.append(UIMenu(title: "필터:", options: .displayInline, children: filterItems))
        if libraryFilter != .all {
            groups.append(UIMenu(options: .displayInline, children: [
                UIAction(title: "필터 제거", image: UIImage(systemName: "minus.circle")) { [weak self] _ in self?.setLibraryFilter(.all) },
            ]))
        }
        // 순정 보기 옵션: 확대 · 축소 · 종횡비 격자 / 보기: 스크린샷
        // 더 갈 수 없으면 흐려지지 않고 빠짐. 아이폰의 축소는 촘촘한 칸(15칸~) 앞까지만 (그 뒤는 오므려서), 아이패드는 끝까지
        var viewItems: [UIMenuElement] = []
        let level = levels.firstIndex(of: columns) ?? 0
        if level > 0 {
            viewItems.append(UIAction(title: "확대", image: UIImage(systemName: "plus.magnifyingglass"),
                                      attributes: .keepsMenuPresented) { [weak self] _ in self?.stepColumns(-1) })
        }
        let pad = traitCollection.userInterfaceIdiom == .pad
        if levels.indices.contains(level + 1), pad || !PhotoGridLayout.isCompact(levels[level + 1]) {
            viewItems.append(UIAction(title: "축소", image: UIImage(systemName: "minus.magnifyingglass"),
                                      attributes: .keepsMenuPresented) { [weak self] _ in self?.stepColumns(1) })
        }
        // 순정: 체크가 아니라 이름이 바뀜. 촘촘한 칸에는 없음
        if !PhotoGridLayout.isCompact(columns) {
            viewItems.append(UIAction(title: aspectGrid ? "정방형 사진 격자" : "종횡비 격자", image: UIImage(systemName: aspectGrid ? "rectangle.arrowtriangle.2.outward" : "rectangle.arrowtriangle.2.inward"),
                                      attributes: .keepsMenuPresented) { [weak self] _ in
                self?.aspectGrid.toggle()
                if let self { self.gridLayout.airy = self.isWideAlbum && self.aspectGrid }
                // 쉬는 중 Metal 로 그리던 칸은 셀로 되돌려야 비율이 바뀜
                self?.leaveStrips()
                self?.reloadKeepingSelection()
                self?.refreshMetal()
                self?.scheduleStripCheck(after: 0.6)
                self?.updateChrome()
            })
        }
        if folder.id == "all" {
            viewItems.append(UIMenu(title: "보기:", options: .displayInline, children: [
                UIAction(title: "스크린샷", image: UIImage(systemName: "camera.viewfinder"), attributes: .keepsMenuPresented,
                         state: Prefs.libraryShowsScreenshots ? .on : .off) { [weak self] _ in
                    Prefs.libraryShowsScreenshots.toggle()
                    self?.reloadFromLibrary(force: true)
                    self?.updateChrome()
                },
            ]))
        }
        let viewOptions = UIMenu(title: "보기 옵션", identifier: UIMenu.Identifier("library.view"), children: viewItems)
        groups.append(UIMenu(options: .displayInline, children: [makeSortMenu(), viewOptions]))
        return groups
    }

    private func setLibraryOrder(added: Bool) {
        guard Prefs.libraryByAdded != added else { return }
        Prefs.libraryByAdded = added
        needsScrollToLatest = true
        reloadFromLibrary(force: true)
        view.setNeedsLayout()
    }

    /// 보기 옵션의 확대(-1) · 축소(+1): 칸 수 한 단계
    private func stepColumns(_ step: Int) {
        guard let index = levels.firstIndex(of: columns), levels.indices.contains(index + step) else { return }
        setColumnsDirectly(levels[index + step])
        updateModeBar()
        updateChrome()
    }

    private func setLibraryFilter(_ filter: LibraryFilter) {
        guard filter != libraryFilter else { return }
        // 순정: 필터를 걸면 최신 끝으로, 모두 풀면 걸기 전에 보던 자리로
        if libraryFilter == .all {
            offsetBeforeFilter = isAtLatest || collectionView == nil ? nil : (collectionView.contentOffset, columns, list.count)
        }
        libraryFilter = filter
        let back = filter == .all ? offsetBeforeFilter : nil
        needsScrollToLatest = back == nil
        reloadFromLibrary(force: true)
        if let back, back.columns == columns, back.count == list.count {
            collectionView.layoutIfNeeded()
            collectionView.setContentOffset(back.offset, animated: false)
            updateTitleOverlay()
        } else if back != nil {
            needsScrollToLatest = true
        }
        view.setNeedsLayout()
        updateChrome()
    }

    private var offsetBeforeFilter: (offset: CGPoint, columns: Int, count: Int)?

    // MARK: 아래 막대의 밝기 (순정 iOS 27)

    /// 막대 뒤에 사진이 있으면 어두운 유리에 흰 글자, 사진이 끝난 빈 바탕이면 밝은 유리.
    /// (년·월은 카드 사이 빈 곳에서도 밝게)
    private func updateBarShade() {
        // 칸을 바꾸는 중에는 높이가 임시라 끝난 뒤에 맞춤
        guard #available(iOS 26.0, *), isViewLoaded, !isPinching, collectionView != nil, !traitCollection.isWide,
              let nav = navigationController, nav.topViewController === self, let tabs = tabBarController,
              tabs.tabNavigations.contains(nav), tabs.selectedViewController === nav else { return }
        let y = view.bounds.height - 52   // 막대 가운데쯤
        let over: Bool
        if let moments {
            over = moments.hasCard(atY: y)
        } else if list.isEmpty {
            over = false
        } else {
            // 켠 직후 맨 끝으로 옮기기 전에는 판단하지 않음
            if isRoot, needsScrollToLatest { return }
            // 격자는 사진이 빈틈없이 이어지므로 끝만 봄. (contentSize 는 칸 수를 바꾼 직후 옛 값이라 배치에 물음)
            let end = collectionView.collectionViewLayout.collectionViewContentSize.height - collectionView.contentOffset.y
            over = end > y && -collectionView.contentOffset.y < y
        }
        let style: UIUserInterfaceStyle = over && !UIAccessibility.isReduceTransparencyEnabled ? .dark : .unspecified
        #if DEBUG
        if tabs.tabBar.overrideUserInterfaceStyle != style { NSLog("GALDBG shade %d y %.0f end %.0f", style.rawValue, collectionView.contentOffset.y, collectionView.contentSize.height) }
        #endif
        tabs.tabBar.setGlassStyle(style)
        for bar in [modeBar, accessorySegments] as [UIView] where bar.overrideUserInterfaceStyle != style {
            bar.overrideUserInterfaceStyle = style
        }
    }

    // MARK: - 앨범 화면의 위 버튼 (정렬 · ⋯)

    private func makeSortMenu() -> UIMenu {
        let mode = sortMode
        var actions = [
            UIAction(title: "오래된 항목 순으로", image: UIImage(systemName: "clock.arrow.circlepath"),
                     state: mode == .oldest ? .on : .off) { [weak self] _ in self?.setSort(.oldest) },
            UIAction(title: "최신 항목 순", image: UIImage(systemName: "clock.arrow.trianglehead.clockwise.rotate.90.path.dotted") ?? UIImage(systemName: "clock"),
                     state: mode == .newest ? .on : .off) { [weak self] _ in self?.setSort(.newest) },
        ]
        if !isRoot, hasCustomOrder {
            actions.append(UIAction(title: "사용자 설정 순서", image: UIImage(systemName: "person"),
                                    state: mode == .custom ? .on : .off) { [weak self] _ in self?.setSort(.custom) })
        }
        let menu = UIMenu(title: "정렬", image: nil, children: actions)
        menu.subtitle = mode == .custom ? "사용자 설정 순서" : (mode == .newest ? "최신 항목 순" : "오래된 항목 순")
        return menu
    }

    private func setSort(_ mode: GridSort) {
        var sorts = Prefs.gridSorts
        sorts[folder.id] = mode.rawValue
        Prefs.gridSorts = sorts
        var set = Prefs.newestFirstAlbums
        set.remove(folder.id)
        Prefs.newestFirstAlbums = set
        needsScrollToLatest = isRoot
        reloadFromLibrary(force: true)
        if isRoot { view.setNeedsLayout() }
        if !tabsRequested { installNativeModeBar() }
        updateChrome()
    }

    /// 앨범 표지의 재생 버튼: 앨범 처음부터 슬라이드쇼
    private func startSlideshow(of assets: [PHAsset]? = nil) {
        let current = assets.map { AssetList.make($0) } ?? list
        guard !current.isEmpty else { return }
        let show = SlideshowViewController(count: current.count, start: 0) { index in
            index < current.count ? current[index] : nil
        }
        show.modalPresentationStyle = .fullScreen
        show.modalTransitionStyle = .crossDissolve
        present(show, animated: true)
    }

    /// 사진 앱 앨범에서 실제로 할 수 있는 것만: 이름 변경 · 앨범 삭제
    private func makeAlbumMenu() -> UIMenu {
        let id = folder.id
        let renameHandler: UIActionHandler = { [weak self] _ in
            guard let self else { return }
            let current = Library.shared.snapshot.nodes[id]?.title ?? self.folder.title
            self.promptText(title: "이름 변경", initial: current, placeholder: "이름", confirm: "저장") { name in
                Library.shared.rename(id, to: name)
            }
        }
        let delete = UIAction(title: "앨범 삭제", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
            // iOS 가 직접 묻는 확인창 하나만 (순정처럼 한 번)
            Library.shared.deleteCollection(id)
        }
        // 순정 iOS 27 앨범 ⋯ 메뉴: [표지·이름·장수(누르면 이름 변경)] / 사진 추가 · 지도 보기 · 슬라이드쇼 시작 / 앨범 삭제
        // 장수·표지가 바뀌므로 열 때마다 새로 만듦
        let header = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else { completion([]); return }
            let title = Library.shared.snapshot.nodes[id]?.title ?? self.folder.title
            let item = UIAction(title: title, subtitle: "\(self.list.count.formatted())개의 항목",
                                image: self.albumMenuThumbnail(), handler: renameHandler)
            completion([item])
        }
        let actions = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else { completion([]); return }
            var items = [UIAction(title: "사진 추가", image: UIImage(systemName: "plus")) { [weak self] _ in self?.presentAddPicker() }]
            // 순정: 위치가 있는 사진이 하나라도 있어야 지도
            if (0..<min(self.list.count, 3000)).contains(where: { self.list[$0].location != nil }) {
                items.append(UIAction(title: "지도 보기", image: UIImage(systemName: "map")) { [weak self] _ in self?.showAlbumMap() })
            }
            items.append(UIAction(title: "슬라이드쇼 시작", image: UIImage(systemName: "play.rectangle"),
                                  attributes: self.list.isEmpty ? .disabled : []) { [weak self] _ in self?.startSlideshow() })
            completion([UIMenu(options: .displayInline, children: items)])
        }
        return UIMenu(children: [UIMenu(options: .displayInline, children: [header]), actions,
                                 UIMenu(options: .displayInline, children: [delete])])
    }

    /// 메뉴 머리의 작은 표지 (표지 그림을 둥근 정사각형으로)
    private func albumMenuThumbnail() -> UIImage? {
        let kind = UICollectionView.elementKindSectionHeader
        let hero = collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind).lazy
            .compactMap { self.collectionView.supplementaryView(forElementKind: kind, at: $0) as? HeroHeaderView }.first
        guard let image = hero?.imageView.image else { return UIImage(systemName: "rectangle.stack") }
        let side: CGFloat = 40
        let format = UIGraphicsImageRendererFormat.default()
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: side, height: side), cornerRadius: 8).addClip()
            let scale = max(side / image.size.width, side / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }.withRenderingMode(.alwaysOriginal)
    }

    /// 지도 보기: 앨범 사진의 위치를 지도에
    private func showAlbumMap() {
        let map = AssetMapViewController(assets: list.array(), title: Library.shared.snapshot.nodes[folder.id]?.title ?? folder.title)
        let nav = UINavigationController(rootViewController: map)
        present(nav, animated: true)
    }

    // MARK: - 아래 막대

    @objc private func shareSelected() {
        let assets = selectedAssets()
        Sharer.share(assets, from: self, barButtonItem: shareItem) { [weak self] in self?.send(assets, copy: true) }
    }

    /// 갤럭시의 '더보기': 앨범으로 이동 · 앨범으로 복사
    /// 순정 iOS 27 선택 중 ⋯ 메뉴: 위 줄(복사·복제·가리기) / 즐겨찾기 / 추가 대상 › / 전체 선택
    private func makeMoreMenu() -> UIMenu {
        // 고른 것이 바뀔 때마다 만들면 많이 골랐을 때 멈칫함 → 열 때
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
            guard let self else { done([]); return }
            done(self.makeAssetMenu(self.selectedAssets(), single: false).children)
        }])
    }

    /// 순정: 고른 것만 모은 화면을 올림. 거기서 빼면 격자에서도 빠짐
    @objc private func toggleShowSelected() {
        let chosen = selectedAssets()
        guard !chosen.isEmpty else { return }
        let sheet = SelectedItemsViewController(assets: chosen)
        sheet.onRemove = { [weak self] ids in
            guard let self, self.selecting else { return }
            for flat in self.list.indexes(ofIDs: ids) {
                if let path = self.indexPath(forFlat: flat) { self.collectionView.deselectItem(at: path, animated: false) }
            }
            self.updateChrome()
        }
        presentSheet(sheet)
    }

    private func copyAssets(_ assets: [PHAsset]) {
        Sharer.copy(assets, from: self)
    }

    private func duplicateAssets(_ assets: [PHAsset]) {
        guard !assets.isEmpty else { return }
        setSelecting(false)
        if assets.count > 1 { toast("\(assets.count)개를 복제하고 있어요") }
        let folder = self.folder
        let group = DispatchGroup()
        var made: [String] = []
        for asset in assets {
            group.enter()
            Library.shared.duplicate(asset) { id in
                if let id { made.append(id) }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            // 숨김 목록 앨범에서 복제한 것은 같은 앨범에 (밖으로 새지 않게)
            if folder.isVirtual, !made.isEmpty { Mover.virtualInsert?(folder, made) }
            if made.count == assets.count {
                self?.toast("\(made.count)개를 복제했어요")
            } else {
                self?.toastFailure(made.isEmpty ? "복제하지 못했어요" : "\(assets.count)개 중 \(made.count)개만 복제했어요")
            }
        }
    }

    private func hideAssets(_ assets: [PHAsset]) {
        guard !assets.isEmpty else { return }
        confirmHide(assets) { [weak self] in
            Library.shared.setHidden(assets, true) { ok in
                if ok { self?.setSelecting(false) } else { self?.toastFailure("가리지 못했어요") }
            }
        }
    }

    private func favoriteAssets(_ assets: [PHAsset], _ on: Bool) {
        Library.shared.setFavorite(assets, on) { [weak self] ok in
            if !ok { self?.toastFailure("즐겨찾기를 바꾸지 못했어요") }
        }
        setSelecting(false)
    }

    private func send(_ assets: [PHAsset], copy: Bool) {
        Mover.present(from: self, assets: assets, sourceAlbumID: folder.albumID, source: folder, copy: copy) { [weak self] ok in
            if ok { self?.setSelecting(false) }
        }
    }

    private func removeFromAlbum(_ list: [PHAsset]) {
        guard !list.isEmpty, let id = folder.albumID, let album = Library.shared.album(id: id) else { return }
        Library.shared.remove(list, from: album) { [weak self] ok in
            if ok {
                self?.setSelecting(false)
                self?.toast("\(list.count)장을 앨범에서 뺐어요. 사진은 그대로 있어요")
            } else {
                self?.toastFailure("앨범에서 빼지 못했어요")
            }
        }
    }

    @objc private func deleteSelected() {
        deleteAssets(selectedAssets())
    }

    private func deleteAssets(_ list: [PHAsset]) {
        guard !list.isEmpty else { return }
        let delete = { [weak self] in
            Library.shared.delete(list) { ok in
                if ok { self?.setSelecting(false) } else { self?.toastFailure("삭제하지 못했어요") }
            }
        }
        // 순정: 내 앨범 안에서는 앨범에서 제거할지 보관함에서 삭제할지 먼저 물음
        guard folder.isUser else { delete(); return }
        let noun = list.allSatisfy { $0.mediaType == .video } ? "비디오" : (list.allSatisfy { $0.mediaType == .image } ? "사진" : "항목")
        let message = list.count == 1
            ? "이 \(noun)\(noun == "사진" ? "을" : "를") 삭제하겠습니까, 아니면 이 앨범에서 제거하겠습니까?"
            : "이 \(noun)들을 삭제하겠습니까, 아니면 이 앨범에서 제거하겠습니까?"
        let sheet = UIAlertController(title: nil, message: message, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "앨범에서 제거", style: .default) { [weak self] _ in self?.removeFromAlbum(list) })
        sheet.addAction(UIAlertAction(title: "보관함에서 삭제", style: .destructive) { _ in delete() })
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            if selecting {
                popover.barButtonItem = deleteItem   // 순정: 휴지통에서 뜸
            } else {
                popover.sourceView = view
                popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
            }
        }
        present(sheet, animated: true)
    }
}

// MARK: - 보관함 필터

enum LibraryFilter {
    case all, favorites, edited, captured, videos, photos, screenshots, live, notInAlbum

    /// captured 는 분류 결과가 있어야 알 수 있어서 따로 거름
    func matches(_ asset: PHAsset) -> Bool {
        switch self {
        case .all, .notInAlbum, .captured: return true
        case .edited: return asset.hasAdjustments
        case .favorites: return asset.isFavorite
        case .videos: return asset.mediaType == .video
        case .photos: return asset.mediaType == .image
        case .screenshots: return asset.mediaSubtypes.contains(.photoScreenshot)
        case .live: return asset.mediaSubtypes.contains(.photoLive)
        }
    }
}

extension LibraryFilter {
    var symbol: String {
        switch self {
        case .all: return "square.grid.3x3"
        case .favorites: return "heart"
        case .edited: return "slider.horizontal.3"
        case .captured: return "person.crop.square.badge.camera"
        case .videos: return "video"
        case .photos: return "photo"
        case .screenshots: return "camera.viewfinder"
        case .live: return "livephoto"
        case .notInAlbum: return "rectangle.stack.badge.minus"
        }
    }

    /// 위 막대 단추 그림: 필터가 없으면 줄 셋, 있으면 파란 동그라미에 그 필터의 그림 (순정 iOS 27)
    var barImage: UIImage? {
        guard self != .all else { return UIImage(systemName: "line.3.horizontal.decrease") }
        let side: CGFloat = 34
        let config = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        guard let glyph = (UIImage(systemName: symbol + ".fill", withConfiguration: config) ?? UIImage(systemName: symbol, withConfiguration: config))?
            .withTintColor(.white, renderingMode: .alwaysOriginal) else { return nil }
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            UIColor.systemBlue.setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: side, height: side)).fill()
            glyph.draw(at: CGPoint(x: (side - glyph.size.width) / 2, y: (side - glyph.size.height) / 2))
        }.withRenderingMode(.alwaysOriginal)
    }

    /// 제목 밑 개수 (순정: 거른 종류에 맞는 말로)
    func countText(_ count: Int) -> String {
        switch self {
        case .videos: return "\(count.formatted())개의 비디오"
        case .photos, .live: return "\(count.formatted())장의 사진"
        case .screenshots: return "\(count.formatted())장의 스크린샷"
        default: return "\(count.formatted())개의 항목"
        }
    }
}

/// 격자 정렬 (순정 iOS 27: 오래된 항목 순 · 최신 항목 순 · 사용자 설정 순서(내 앨범만))
enum GridSort: String {
    case oldest, newest, custom
}

// MARK: - 보관함 위 제목 (순정 iOS 27: 사진 위 어두운 그라데이션 + 흰 큰 제목 + 날짜·개수)

final class LibraryTitleOverlay: UIView {
    /// 순정처럼 제목 뒤 사진이 흐려짐 (위는 많이, 아래로 갈수록 없어짐)
    private let blur = FadingBlurView()
    private let gradient = CAGradientLayer()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    var titleCenterY: CGFloat = 86 { didSet { if titleCenterY != oldValue { setNeedsLayout() } } }
    var leading: CGFloat = 20 { didSet { if leading != oldValue { setNeedsLayout() } } }

    var title: String? {
        get { titleLabel.text }
        set { titleLabel.text = newValue }
    }

    var titleHidden: Bool {
        get { titleLabel.isHidden }
        set { if titleLabel.isHidden != newValue { titleLabel.isHidden = newValue } }
    }

    var subtitle: String? {
        get { subtitleLabel.text }
        set {
            guard newValue != subtitleLabel.text else { return }   // 스크롤 중 같은 글자면 다시 배치 안 함
            subtitleLabel.text = newValue
            subtitleLabel.isHidden = newValue == nil
            // 글자 길이가 바뀌면 너비도 다시 (안 그러면 앞 글자 길이로 잘림)
            setNeedsLayout()
        }
    }

    /// 날짜 부제 투명도 (순정: 촘촘한 칸으로 가는 핀치 동안 1 − 진행으로 사라짐)
    var subtitleAlpha: CGFloat {
        get { subtitleLabel.alpha }
        set { if subtitleLabel.alpha != newValue { subtitleLabel.alpha = newValue } }
    }

    /// 사진 위(어두운 그라데이션 + 흰 글자)인지, 빈 화면(검은 글자)인지
    var dark = true {
        didSet {
            guard dark != oldValue else { return }
            applyStyle()
            // 순정: 글자색이 0.2초쯤에 걸쳐 바뀜
            guard window != nil else { return }
            for label in [titleLabel, subtitleLabel] {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.2
                label.layer.add(fade, forKey: "style")
            }
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "yyyy년 M월 d일"
        return formatter
    }()

    static func dateText(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    /// 같은 날: 2026년 11월 18일 / 같은 달: 2026년 11월 17일~19일 / 같은 해: 2026년 10월 30일~11월 2일 / 그 밖: 2025년 12월 30일~2026년 1월 2일
    static func rangeText(_ first: Date, _ last: Date) -> String {
        let calendar = Calendar.current
        let a = calendar.dateComponents([.year, .month, .day], from: first)
        let b = calendar.dateComponents([.year, .month, .day], from: last)
        guard let ay = a.year, let am = a.month, let ad = a.day, let by = b.year, let bm = b.month, let bd = b.day else {
            return dateText(first)
        }
        if ay == by && am == bm && ad == bd { return "\(ay)년 \(am)월 \(ad)일" }
        if ay == by && am == bm { return "\(ay)년 \(am)월 \(ad)일~\(bd)일" }
        if ay == by { return "\(ay)년 \(am)월 \(ad)일~\(bm)월 \(bd)일" }
        return "\(ay)년 \(am)월 \(ad)일~\(by)년 \(bm)월 \(bd)일"
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        addSubview(blur)
        layer.addSublayer(gradient)
        // 글자 크기 설정을 따름. 오른쪽 단추 자리 때문에 조금만
        titleLabel.font = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: .systemFont(ofSize: 34, weight: .bold), maximumPointSize: 44)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.6
        subtitleLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 24)
        subtitleLabel.adjustsFontForContentSizeCategory = true
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        applyStyle()
        // 쓰는 중에 글자 크기 설정이 바뀌면 자리도 다시 (글자가 새 크기로 바뀐 다음에)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: Self, _: UITraitCollection) in
            DispatchQueue.main.async { view.setNeedsLayout() }
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _: UITraitCollection) in view.applyStyle() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func applyStyle() {
        // 순정 iOS 27: 제목 뒤 사진이 위로 갈수록 흐려짐 (색은 안 바뀌고 흐리기만, 어두움은 그라데이션이)
        // 순정 iOS 27 보관함과 비교해 맞춘 진하기. 맨 위 근처(검은 제목)에서는 바탕색으로 옅게 덮음
        let shade = dark ? UIColor.black : UIColor.systemBackground.resolvedColor(with: traitCollection)
        let pad = traitCollection.userInterfaceIdiom == .pad && traitCollection.isWide
        let strength: [CGFloat] = dark ? (pad ? [0.6, 0.4, 0] : [0.5, 0.28, 0]) : [0.8, 0.55, 0]
        gradient.colors = strength.map { shade.withAlphaComponent($0).cgColor }
        gradient.locations = [0, 0.55, 1]
        titleLabel.textColor = dark ? .white : .label
        subtitleLabel.textColor = dark ? .white : .label
        for label in [titleLabel, subtitleLabel] {
            label.layer.shadowColor = UIColor.black.cgColor
            label.layer.shadowOpacity = dark ? 0.25 : 0
            label.layer.shadowRadius = 6
            label.layer.shadowOffset = .zero
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        blur.frame = bounds
        CATransaction.commit()
        titleLabel.sizeToFit()
        subtitleLabel.sizeToFit()
        let maxWidth = bounds.width - leading - 140   // 오른쪽 버튼 자리는 비움
        titleLabel.frame = CGRect(x: leading, y: titleCenterY - 5.1 - titleLabel.bounds.height / 2,
                                  width: min(titleLabel.bounds.width, maxWidth), height: titleLabel.bounds.height)
        subtitleLabel.frame = CGRect(x: leading, y: titleLabel.frame.maxY + 0.3,
                                     width: min(subtitleLabel.bounds.width, bounds.width - leading * 2),
                                     height: subtitleLabel.bounds.height)
    }
}

// MARK: - 가리기 확인 (순정 문구)

extension UIViewController {
    /// 순정: 가리기 전에 확인 시트. 사진/비디오/항목, 한 장/여러 장에 따라 문구가 다름
    func confirmHide(_ assets: [PHAsset], perform: @escaping () -> Void) {
        let count = assets.count
        let videos = assets.allSatisfy { $0.mediaType == .video }
        let photos = assets.allSatisfy { $0.mediaType == .image }
        let noun = photos ? "사진" : (videos ? "비디오" : "항목")
        let message: String
        let button: String
        if count == 1 {
            message = "이 \(noun)\(noun == "사진" ? "은" : "는") 가려지지만, ‘가려진 항목’ 앨범에서 볼 수 있습니다. 설정에서 ‘가려진 항목’ 앨범을 표시할지 가릴지 선택할 수 있습니다."
            button = "\(noun) 가리기"
        } else {
            message = "이 \(noun)들은 가려지지만, ‘가려진 항목’ 앨범에서 볼 수 있습니다. 설정에서 ‘가려진 항목’ 앨범을 표시할지 가릴지 선택할 수 있습니다."
            button = photos ? "\(count)장의 사진 가리기" : "\(count)개의 \(noun) 가리기"
        }
        let sheet = UIAlertController(title: nil, message: message, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: button, style: .destructive) { _ in perform() })
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
        }
        present(sheet, animated: true)
    }
}

// MARK: - 길게 누를 때의 사진 미리보기 (사진 비율 그대로, 둥근 모서리)

final class AssetPreviewController: UIViewController {
    private let asset: PHAsset
    private let imageView = UIImageView()

    init(asset: PHAsset) {
        self.asset = asset
        super.init(nibName: nil, bundle: nil)
        let screen = UIScreen.main.bounds.size
        // 순정처럼 메뉴가 한 화면에 다 들어오게 (3:4 사진이 화면 높이의 절반 남짓)
        let maxWidth = screen.width - 48, maxHeight = screen.height * 0.46
        let ratio = asset.pixelWidth > 0 && asset.pixelHeight > 0
            ? CGFloat(asset.pixelWidth) / CGFloat(asset.pixelHeight) : 1
        var size = CGSize(width: maxWidth, height: maxWidth / ratio)
        if size.height > maxHeight { size = CGSize(width: maxHeight * ratio, height: maxHeight) }
        preferredContentSize = size
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.frame = view.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(imageView)
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .opportunistic
        let scale = UIScreen.main.scale
        let target = CGSize(width: preferredContentSize.width * scale, height: preferredContentSize.height * scale)
        PHImageManager.default().requestImage(for: asset, targetSize: target, contentMode: .aspectFill, options: options) { [weak self] image, _ in
            if let image { self?.imageView.image = image }
        }
    }
}

// MARK: - '+' 칸 사진 고르기

extension GridViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let ids = results.compactMap(\.assetIdentifier)
        guard !ids.isEmpty else { return }
        // 숨김 목록 앨범: 사진 정리 앱이 넣음 (숨기는 중이면 바로 가림)
        if folder.isVirtual, let target = Mover.virtualTarget {
            let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            var assets: [PHAsset] = []
            found.enumerateObjects { asset, _, _ in assets.append(asset) }
            let order = Dictionary(ids.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
            assets.sort { (order[$0.localIdentifier] ?? 0) < (order[$1.localIdentifier] ?? 0) }
            guard !assets.isEmpty else { toast("고른 사진에 접근할 수 없어요. 설정에서 '전체 접근'을 허용해 주세요"); return }
            target(folder, assets, nil, true) { [weak self] ok in
                if ok { self?.toast("\(assets.count)개 항목을 추가했어요") }
            }
            return
        }
        guard let albumID = folder.albumID, let album = Library.shared.album(id: albumID) else { return }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assets: [PHAsset] = []
        fetched.enumerateObjects { asset, _, _ in assets.append(asset) }
        // 고른 차례대로 넣음
        let order = Dictionary(ids.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        assets.sort { (order[$0.localIdentifier] ?? 0) < (order[$1.localIdentifier] ?? 0) }
        // '일부 사진만' 허용이면 고른 사진 중 우리 앱이 못 보는 것이 있음
        let missing = Set(ids).count - assets.count
        guard !assets.isEmpty else {
            toast("고른 사진에 접근할 수 없어요. 설정에서 '전체 접근'을 허용해 주세요")
            return
        }
        Library.shared.move(assets, to: album, from: nil) { [weak self] ok in
            guard ok else { self?.toastFailure("추가하지 못했어요"); return }
            self?.toast(missing > 0 ? "\(assets.count)개를 추가했어요. \(missing)개는 접근 권한이 없어 빠졌어요" : "\(assets.count)개 항목을 추가했어요")
        }
    }
}

/// 내 앨범 끝의 '+' 칸 (순정처럼 옅은 회색 바탕에 파란 +)
final class AddTileCell: UICollectionViewCell {
    static let reuse = "AddTileCell"

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemBackground
        let plus = UIImageView(image: UIImage(systemName: "plus",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 28, weight: .medium)))
        plus.tintColor = .systemBlue
        plus.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(plus)
        NSLayoutConstraint.activate([
            plus.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            plus.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "사진 추가"
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet { contentView.alpha = isHighlighted ? 0.6 : 1 }
    }
}

// MARK: - 앨범 지도 (위치가 있는 사진을 지도에 핀으로)

final class AssetMapViewController: UIViewController {
    private let assets: [PHAsset]
    private let mapView = MKMapView()

    init(assets: [PHAsset], title: String) {
        self.assets = assets.filter { $0.location != nil }
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        mapView.frame = view.bounds
        mapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(mapView)
        let pins = assets.compactMap { asset -> MKPointAnnotation? in
            guard let location = asset.location else { return nil }
            let pin = MKPointAnnotation()
            pin.coordinate = location.coordinate
            return pin
        }
        mapView.addAnnotations(pins)
        if pins.isEmpty {
            let label = UILabel()
            label.text = "위치 정보가 있는 사진이 없어요"
            label.textColor = .secondaryLabel
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                label.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            ])
        } else {
            mapView.showAnnotations(pins, animated: false)
        }
    }
}

/// 안쪽 여백이 있는 글자 (연도 칩)
final class ChipLabel: UILabel {
    var insets = UIEdgeInsets(top: 2, left: 9, bottom: 2, right: 9)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: insets)) }
    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }
}

/// 끝까지 오므린 보관함(25칸)용 아주 작은 썸네일을 메모리에 들고 있음.
/// 오므리는 순간 사진 앱에 1000장 넘게 요청하면 2~3초에 걸쳐 칸이 채워져서, 7칸에 있을 때 근처 것을 미리 받아 둠
final class DenseThumbs {
    static let shared = DenseThumbs()
    private var images: [String: UIImage] = [:]
    private var order: [String] = []
    private var pending = Set<String>()
    private let limit = 4000   // 60×60 화소 × 4000장 ≈ 55MB 이하
    private let manager = PHImageManager.default()

    private let options: PHImageRequestOptions = {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat   // 한 번만 옴
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        return options
    }()

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.clear() }
    }

    func image(for id: String, size: CGSize) -> UIImage? { images[key(id, size)] }

    private func key(_ id: String, _ size: CGSize) -> String { "\(Int(size.width))|\(id)" }

    private var queue: [(PHAsset, CGSize)] = []
    private var generation = 0

    /// 없는 것만 받음 (메인 스레드에서 부름). 지금 화면의 썸네일이 먼저 오게 조금 기다렸다가, 조금씩 나눠서
    func warm(_ items: [(PHAsset, CGSize)]) {
        generation += 1
        let mine = generation
        queue = items
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.drain(mine) }
    }

    private func drain(_ mine: Int) {
        guard mine == generation, !queue.isEmpty else { return }
        let batch = queue.prefix(150)
        queue.removeFirst(batch.count)
        request(Array(batch))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.drain(mine) }
    }

    /// 칸 수가 바뀌어 더 받을 필요 없음
    func cancelWarm() {
        generation += 1
        queue.removeAll()
    }

    /// 셀이 직접 받은 촘촘한 칸 그림도 들고 있음 (다시 오면 바로)
    func remember(_ image: UIImage, id: String, size: CGSize) {
        store(image, for: key(id, size))
    }

    private func request(_ items: [(PHAsset, CGSize)]) {
        for (asset, size) in items {
            let id = key(asset.localIdentifier, size)
            guard images[id] == nil, !pending.contains(id) else { continue }
            pending.insert(id)
            ThumbStore.shared.load(asset, side: ThumbStore.side(for: size)) { [weak self] disk in
                guard let self else { return }
                if let disk {
                    self.pending.remove(id)
                    self.store(disk, for: id)
                    return
                }
                self.manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: self.options) { [weak self] image, _ in
                    guard let self else { return }
                    self.pending.remove(id)
                    guard let image else { return }
                    self.store(image, for: id)
                }
            }
        }
    }

    private func store(_ image: UIImage, for id: String) {
        if images[id] == nil { order.append(id) }
        images[id] = image
        if order.count > limit {
            let drop = order.prefix(order.count - limit)
            drop.forEach { images[$0] = nil }
            order.removeFirst(drop.count)
        }
    }

    /// 메모리가 부족하면 비움
    func clear() {
        images.removeAll()
        order.removeAll()
    }
}

// MARK: - 순정 핀치 줌 (3칸 이상, Metal)

/// 순정 사진 앱의 칸 수 줌을 그대로 옮긴 계산 (시뮬레이터 런타임 GridZero.framework 의
/// PXZoomablePhotosViewModel · PXZoomablePhotosAlphaAnimator · PXZoomablePhotosLayout 동작에서 읽은 규칙과 값).
/// 칸 너비 w = 1 ÷ 칸 수. 움직이는 값은 모두 L(w) = log10(1 + 1000w) 로 바꾼 값
struct StockZoom {
    /// 칸 수 (적은 쪽부터)
    let columns: [Int]
    let widths: [Double]

    // 손가락
    var initialW: Double
    var baseline: CGFloat
    var events = 0
    var lastEvent: CFTimeInterval
    var scale: Double = 1
    var pinching = true
    var startIndex: Int
    /// 시작 단계보다 촘촘한 쪽으로 간 적 있음 (3칸에서 벌리면 1칸 쪽 옛 방식으로 넘김)
    var wentDenser = false

    // 줌 값 (로그). value 는 목표, presentation 은 지금 그리는 값
    var value: Double
    var presentation: Double
    /// 손가락을 1/30초 동안 쫓아감 (pinchSmoothingDuration)
    var tween: (from: Double, to: Double, start: CFTimeInterval)?
    /// 손을 뗀 뒤 단계로 가는 스프링 (stiffness 150, damping 1)
    var spring: (target: Double, x0: Double, v0: Double, start: CFTimeInterval)?
    var pinchVelocity = 0.0
    var lastSample: (time: CFTimeInterval, value: Double)?
    var target: Int?
    var lastTick: CFTimeInterval = 0

    var alpha: StockAlpha

    init(columns: [Int], start: Int, baseline: CGFloat, now: CFTimeInterval) {
        self.columns = columns
        widths = columns.map { 1 / Double($0) }
        initialW = widths[start]
        startIndex = start
        self.baseline = baseline
        lastEvent = now
        value = StockZoom.log(widths[start])
        presentation = value
        alpha = StockAlpha(columns: columns)
        alpha.reset(index: Double(start))
    }

    static func log(_ w: Double) -> Double { (w < 0 ? -1 : 1) * log10(1 + 1000 * abs(w)) }
    static func unlog(_ v: Double) -> Double { (v < 0 ? -1 : 1) * (pow(10, abs(v)) - 1) / 1000 }

    /// 끝을 넘으면 버티며 늘어남 (PXSoftClamp)
    static func softClamp(_ low: Double, _ v: Double, _ high: Double, _ k: Double) -> Double {
        if v < low { return low - k * Foundation.log((low - v) / k + 1) }
        if v > high { return high + k * Foundation.log((v - high) / k + 1) }
        return v
    }

    /// 칸 너비 → 단계 차례 (단계 사이는 너비에 선형)
    func index(forWidth w: Double) -> Double {
        var a = 0
        for (i, width) in widths.enumerated() where width >= w { a = i }
        guard let b = widths.firstIndex(where: { $0 <= w }) else { return Double(a) }
        if a == b { return Double(a) }
        let wa = widths[a], wb = widths[b]
        return Double(a) + min(1, max(0, (wa - w) / (wa - wb)))
    }

    func closestLinear(_ w: Double) -> Int {
        widths.indices.min { abs(widths[$0] - w) < abs(widths[$1] - w) } ?? 0
    }

    func closestLog(_ v: Double) -> Int {
        widths.indices.min { abs(StockZoom.log(widths[$0]) - v) < abs(StockZoom.log(widths[$1]) - v) } ?? 0
    }

    var targetWidth: Double { StockZoom.unlog(value) }
    var presentationWidth: Double { StockZoom.unlog(presentation) }
    /// 그리는 칸 너비: 끝을 넘으면 늘어나다 버팀 (적은 칸 쪽은 느슨하게 0.5, 촘촘한 쪽은 뻣뻣하게 0.005)
    var displayWidth: Double {
        let p1 = StockZoom.softClamp(0, presentation, StockZoom.log(widths[0]), 0.5)
        let p2 = StockZoom.softClamp(StockZoom.log(widths[widths.count - 1]), p1, 6.0000004, 0.005)
        return StockZoom.unlog(p2)
    }

    /// 손가락이 움직임
    mutating func pinch(recognizerScale: CGFloat, now: CFTimeInterval) {
        // 처음 세 번은 이벤트 사이가 0.016초보다 길면 기준을 지금 벌림으로 (시작 순간 튀지 않게)
        if events <= 2, now - lastEvent > 0.016 {
            baseline = recognizerScale + (baseline - recognizerScale) * 0.001
        }
        events += 1
        lastEvent = now
        scale = baseline > 0.0001 ? Double(recognizerScale / baseline) : Double(recognizerScale)
        if !(scale.isNormal && scale > 0) { scale = 1 }
        let goal = StockZoom.log(initialW * scale)
        if abs(goal - value) > 1e-9 {
            value = goal
            tween = (presentation, goal, now)
            spring = nil
        }
        // 손가락 속도 (로그 값 / 초, 반씩 섞음)
        let v = StockZoom.log(scale * initialW)
        if let last = lastSample {
            let dt = abs(now - last.time)
            if dt > 0.003, abs(v - last.value) > 1e-12 {
                pinchVelocity = 0.5 * pinchVelocity + 0.5 * (v - last.value) / dt
                lastSample = (now, v)
            }
        } else {
            pinchVelocity *= 0.5
            lastSample = (now, v)
        }
    }

    /// 자리 잡는 중에 다시 잡음: 지금 그리는 크기를 기준으로 새로 시작
    mutating func resume(recognizerScale: CGFloat, now: CFTimeInterval) {
        initialW = max(0.0001, displayWidth)
        startIndex = closestLinear(initialW)
        baseline = max(0.01, recognizerScale)
        events = 0
        lastEvent = now
        scale = 1
        pinching = true
        wentDenser = false
        value = StockZoom.log(initialW)
        presentation = value
        tween = nil
        spring = nil
        pinchVelocity = 0
        lastSample = nil
        target = nil
    }

    /// 손을 뗌: 갈 단계를 정하고 스프링 시작
    mutating func release(recognizerVelocity: CGFloat, now: CFTimeInterval) {
        pinching = false
        let releaseW = initialW * scale
        let r = 0.992 * 0.001
        let projected = max(1e-5, StockZoom.log(releaseW) + pinchVelocity / 1000 * r / (1 - r))
        let start = closestLinear(initialW)
        let projectedIndex = closestLog(projected)
        var goal: Int
        if projectedIndex != start {
            goal = projectedIndex
        } else {
            // 손가락 방향과 놓는 속도 방향이 같으면 한 단계 (크기 기준 없음)
            let dir = releaseW > initialW ? 1 : (releaseW < initialW ? -1 : 0)
            let vs = recognizerVelocity > 0 ? 1 : (recognizerVelocity < 0 ? -1 : 0)
            if vs == dir || (vs == 0 && abs(releaseW / initialW - 1) > 0.1) {
                goal = start - dir
            } else {
                goal = start
            }
        }
        goal = min(columns.count - 1, max(0, goal))
        target = goal
        let to = StockZoom.log(widths[goal])
        value = to
        tween = nil
        spring = (to, presentation - to, pinchVelocity, now)
    }

    /// 손 없이 한 단계로 감 (⌘+/-): 손을 뗀 것과 같은 스프링으로
    mutating func animate(to goal: Int, now: CFTimeInterval) {
        pinching = false
        let goal = min(columns.count - 1, max(0, goal))
        target = goal
        let to = StockZoom.log(widths[goal])
        value = to
        tween = nil
        spring = (to, presentation - to, 0, now)
    }

    /// 프레임마다: 값을 움직이고 알파를 진행
    mutating func tick(now: CFTimeInterval) {
        let dt = lastTick > 0 ? max(1.0 / 240, min(0.05, now - lastTick)) : 1.0 / 120
        lastTick = now
        if let tween {
            // 손가락을 시간 기준으로 쫓아감 (1/30초 선형 따라가기와 같은 늦음 ≈ 1/60초).
            // 이벤트마다 애니메이션을 새로 시작하면 실기기(120Hz, 이벤트가 프레임 직전에 옴)에서 매번 거의 처음부터라 한참 늦게 따라감
            let k = 1 - exp(-dt / (1.0 / 60))
            presentation += (tween.to - presentation) * k
            if abs(tween.to - presentation) < 1e-5 {
                presentation = tween.to
                self.tween = nil
            }
        } else if let spring {
            let omega = 150.0.squareRoot()
            let s = now - spring.start
            let x = (spring.x0 + (spring.v0 + omega * spring.x0) * s) * exp(-omega * s)
            presentation = spring.target + x
            let velocity = (spring.v0 - omega * (spring.v0 + omega * spring.x0) * s) * exp(-omega * s)
            if (abs(x) < 2e-4 && abs(velocity) < 0.02) || s > 1.5 {
                presentation = spring.target
                self.spring = nil
            }
        }
        let targetW = targetWidth, presW = presentationWidth
        alpha.set(columnIndex: index(forWidth: presW + (targetW - presW) * 0.0001), animated: true)
        alpha.targetIndex = index(forWidth: targetW)
        alpha.autoFadeAmount = pinching ? 1 : 0
        alpha.tick(dt: dt)
        if index(forWidth: displayWidth) > Double(startIndex) + 0.05 { wentDenser = true }
    }

    /// 손을 떼고 단계에 다 왔고 겹침도 끝남
    var settled: Bool { !pinching && tween == nil && spring == nil && !alpha.isAnimating }
}

/// 순정 PXZoomablePhotosAlphaAnimator: 위에 얹은 적은 칸 배치를 언제 얼마나 옅게 할지
struct StockAlpha {
    /// 이웃한 두 단계 i, i+1 마다 겹쳐 바꾸는 구간 [i+A, i+B]
    var bands: [(start: Double, end: Double)] = []
    var columnIndex = 0.0
    var targetIndex = 0.0
    var autoFadeAmount = 0.0
    /// 겹침 모드 정도 (0 이면 위치에 비례, 1 이면 구간을 넘을 때 시간으로)
    var p = 0.0
    /// 겹침이 쫓아가는 값
    var f = 0.0
    var direction = 0
    var reference = 0.0
    var accumulated = 0.0
    var velocity = 0.0

    init(columns: [Int]) {
        let m = 0.3, s = 2.5, c = 0.5
        for i in 0..<max(0, columns.count - 1) {
            let r = Double(columns[i]) / Double(columns[i + 1])
            var a = max(1 - min(1, max(0, s * r)), 0.1)
            if m + a > 1 { a = 1 - m }
            var b = columns[i] == 1 ? 0.7 : 1 - min(1, max(0, (c - r) / (1 - r)))
            b = min(b, 0.9)
            b = max(b, m + a)
            bands.append((Double(i) + a, Double(i) + b))
        }
    }

    mutating func reset(index: Double) {
        columnIndex = index
        targetIndex = index
        reference = index
        f = index
        p = autoFadeAmount
        accumulated = 0
    }

    private func band(_ v: Double) -> (Int, (start: Double, end: Double))? {
        guard !bands.isEmpty else { return nil }
        let i = min(bands.count - 1, max(0, Int(floor(v))))
        return (i, bands[i])
    }

    mutating func set(columnIndex new: Double, animated: Bool) {
        let delta = new - columnIndex
        if animated { accumulated += delta }
        let sign = delta > 0 ? 1 : (delta < 0 ? -1 : 0)
        if sign == direction {
            reference = new
        } else if abs(reference - new) >= 0.025 {
            direction = sign
            reference = new
        }
        columnIndex = new
    }

    /// 움직이는 방향으로 구간에 들어서면 그 방향 끝 단계로 넘어가기로 함
    var thresholdTarget: Double {
        let c = columnIndex
        guard let (_, band) = band(c) else { return c }
        if direction > 0 {
            return c <= band.start ? c : max(c, band.end)
        }
        return c >= band.end ? c : min(c, band.start)
    }

    mutating func tick(dt: Double) {
        let raw = dt > 0 ? accumulated / dt : 0
        let frameDelta = accumulated
        accumulated = 0
        velocity = 0.8 * velocity + 0.2 * raw
        let goal = thresholdTarget
        let before = f
        let speed = min(1 / 0.2, max(1 / 1.5, abs(velocity)))
        var step = (goal > f ? 1.0 : (goal < f ? -1.0 : 0)) * speed * dt
        if step != 0, frameDelta != 0, (step > 0) == (frameDelta > 0), abs(frameDelta) > abs(step) { step = frameDelta }
        if abs(f - goal) <= 0.001 || abs(step) > abs(goal - f) { f = goal } else { f += step }
        // 모드 (0.3초에 걸쳐)
        if p != autoFadeAmount {
            let decreasing = autoFadeAmount < p
            let move = (autoFadeAmount > p ? 1.0 : -1.0) * dt / 0.3
            var snap = abs(p - autoFadeAmount) <= 0.01 || abs(move) >= abs(autoFadeAmount - p)
            if f == goal, abs(goal - goal.rounded()) <= 0.001 { snap = true }
            if decreasing, floor(before) != floor(f) || abs(f - f.rounded()) <= 0.001 { snap = true }
            let hold = decreasing && (p == 0 || p == 1) && abs(f - targetIndex) <= 0.5
            if snap { p = autoFadeAmount } else if !hold { p += move }
            p = min(1, max(0, p))
        }
    }

    var isAnimating: Bool { abs(f - thresholdTarget) > 0.001 || autoFadeAmount != p }

    /// 겹침에 쓰는 값: 위치 그대로(p 0) 와 구간 안 진행(p 1) 사이
    var presentation: Double {
        guard let (i, band) = band(f) else { return columnIndex }
        let snapped = Double(i) + min(1, max(0, (f - band.start) / max(0.0001, band.end - band.start)))
        return columnIndex + (snapped - columnIndex) * p
    }
}

/// 순정 getBestAnchorColumns: 핀치를 시작할 때 모든 칸 수 배치에서 잡은 사진이 놓일 열을 한 번에 정함.
/// columns 는 단계별 칸 수(적은 쪽부터), base 는 지금 단계, baseColumn 은 지금 배치에서 잡은 사진의 열,
/// fraction 은 그 사진 안에서 손가락의 가로 위치 (0 ~ 1)
func stockAnchorColumns(columns: [Int], base: Int, baseColumn: Int, fraction: Double) -> [Int] {
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-9 }
    let b = Double(columns[base])
    let first = columns.firstIndex { $0 > 1 } ?? 0
    let fCols = columns[first]
    let candidates: [Int] = base == first ? [baseColumn] : Array(0..<fCols)
    let bw = 1 / b
    let baseCentre = bw * Double(baseColumn) + bw * 0.5
    let s = bw * Double(baseColumn) + fraction * bw
    let fw = 1 / Double(fCols)
    let ratio = fw / bw
    var best: (cost: Double, columns: [Int])?
    for k in candidates {
        let pivot = near(ratio, 1) ? s : ((fw * Double(k) + fw * 0.5) - baseCentre * ratio) / (1 - ratio)
        var cost = 0.0
        var d = 0.0
        var previous: Double?
        var out: [Int] = []
        var ok = true
        for (j, count) in columns.enumerated() {
            let c = Double(count)
            let w = 1 / c
            let rj = w / bw
            let x = pivot + (baseCentre - pivot) * rj
            var col = max(0, min(count - 1, Int(floor(x * c))))
            var location = 0, length = count
            if j > 0, columns[j - 1] > 1, let prev = previous, prev != 0 {
                if near(w * Double(col) + w * 0.5, prev) {
                } else if d > 0 {
                    location = Int(ceil((prev - 0.025 - w * 0.5) * c))
                } else if d < 0 {
                    location = 0
                    length = Int(floor((prev + 0.025 - w * 0.5) * c)) + 1
                }
                let low = max(location, 0), high = min(location + length, count)
                location = low
                length = max(0, high - low)
            }
            if length == 0 { ok = false; break }
            col = max(location, min(col, location + length - 1))
            let ideal = s + (baseCentre - s) * rj
            let centre = w * Double(col) + w * 0.5
            var piece = abs(centre - ideal)
            if j == base, !(location <= baseColumn && baseColumn < location + length) { piece += 1000 }
            out.append(col)
            previous = centre
            if j != base, d == 0, count >= 2, !near(centre, baseCentre) {
                let sign: Double = baseCentre - centre > 0 ? 1 : (baseCentre - centre < 0 ? -1 : 0)
                d = j > base ? -sign : sign
            }
            cost += piece
        }
        guard ok else { continue }
        if best == nil || cost < best!.cost { best = (cost, out) }
    }
    return best?.columns ?? columns.map { _ in 0 }
}

extension GridViewController {
    /// 순정 방식 핀치 시작: 잡은 사진과 그 안의 점, 모든 단계에서 그 사진이 놓일 열을 정함
    fileprivate func startStockPinch(scale: CGFloat, base: Int, anchor: IndexPath, frame: CGRect, point: CGPoint) {
        stockLevels = Array(levels.indices)
        guard let start = stockLevels.firstIndex(of: base) else { return }
        let now = CACurrentMediaTime()
        stockZoom = StockZoom(columns: stockLevels.map { levels[$0] }, start: start, baseline: max(0.01, scale), now: now)
        setCoverHidden(true)
        stockTileCache = [:]
        stockAnchorPoint = CGPoint(x: frame.width > 0 ? (point.x - frame.minX) / frame.width : 0.5,
                                   y: frame.height > 0 ? (point.y - frame.minY) / frame.height : 0.5)
        stockTargetY = point.y - collectionView.contentOffset.y
        // 모든 단계의 열을 한 번에 (지금 단계는 그대로)
        let baseColumn = gridLayout.column(of: anchor, columns: levels[base])
        let fraction = min(1, max(0, Double(stockAnchorPoint.x)))
        let chosen = stockAnchorColumns(columns: levels, base: base, baseColumn: baseColumn, fraction: fraction)
        stockAnchors = [:]
        let visible = collectionView.bounds.size
        for (index, column) in chosen.enumerated() where index != base && levels[index] > 1 {
            let columns = levels[index]
            // 순정 _isAllowedToShiftItem: 사진 한 장씩 보이는 단계(1·3·5칸)는 잡은 사진이 맨 위에서 두 화면 안쪽이면
            // 줄 시작을 안 바꿈 (첫 사진이 첫 열). 대신 그 줄에서 계획한 열에 있는 사진에 맞춰 겹침
            if !PhotoGridLayout.isCompact(columns), visible.width > 0 {
                let side = visible.width / CGFloat(columns)
                let perScreen = Int(visible.width * visible.height / (side * side))
                if anchor.item < 2 * perScreen {
                    gridLayout.startAtFirstColumn(columns: columns)
                    let count = collectionView.numberOfItems(inSection: anchor.section)
                    let current = gridLayout.column(of: anchor, columns: columns)
                    stockAnchors[index] = IndexPath(item: min(max(0, anchor.item + column - current), max(0, count - 1)),
                                                    section: anchor.section)
                    continue
                }
            }
            gridLayout.setPhase(columns: columns, placing: anchor, inColumn: column)
        }
        // 바로 옆 단계(한 단계 크게·작게)에서 보일 사진의 그림을 미리 받음 (핀치 중 흐린 그림이 커졌다 선명해지는 번쩍임 줄이기)
        let insets = collectionView.adjustedContentInset
        for neighbor in [base - 1, base + 1] where levels.indices.contains(neighbor) && levels[neighbor] <= 5 {
            let columns = levels[neighbor]
            guard let frame = gridLayout.itemFrame(anchor, columns: columns, scale: 1) else { continue }
            let y = frame.minY + stockAnchorPoint.y * frame.height - stockTargetY
            let low = -insets.top
            let high = max(low, gridLayout.contentHeight(columns: columns, scale: 1) + insets.bottom - collectionView.bounds.height)
            warmMetal(columns: columns, top: min(max(y, low), high))
        }
        let link = CADisplayLink(target: self, selector: #selector(stockTick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        stockLink = link
        #if DEBUG
        let t1 = CACurrentMediaTime()
        #endif
        stockRender()
        #if DEBUG
        NSLog("GALDBG begin setup %.1fms first render %.1fms", (t1 - now) * 1000, (CACurrentMediaTime() - t1) * 1000)
        #endif
    }

    fileprivate func stockChanged(_ gesture: UIPinchGestureRecognizer) {
        guard var zoom = stockZoom else { return }
        zoom.pinch(recognizerScale: gesture.scale, now: CACurrentMediaTime())
        stockZoom = zoom
    }

    fileprivate func stockEnded(velocity: CGFloat) {
        collectionView.panGestureRecognizer.isEnabled = true
        guard var zoom = stockZoom else { return }
        zoom.release(recognizerVelocity: velocity, now: CACurrentMediaTime())
        stockZoom = zoom
    }

    @objc fileprivate func stockTick() {
        guard var zoom = stockZoom, pinch != nil else {
            stockLink?.invalidate()
            stockLink = nil
            return
        }
        zoom.tick(now: CACurrentMediaTime())
        stockZoom = zoom
        if zoom.settled, let target = zoom.target {
            #if DEBUG
            NSLog("GALDBG cost frames %d avg %.2fms max %.2fms (tiles %.2f refreshMetal %.2f)", stockCost.n, stockCost.sum / Double(max(1, stockCost.n)) * 1000,
                  stockCost.max * 1000, stockCost.render / Double(max(1, stockCost.n)) * 1000, stockCost.metal / Double(max(1, stockCost.n)) * 1000)
            stockCost = (0, 0, 0, 0, 0)
            #endif
            stockCommit(level: target)
            return
        }
        #if DEBUG
        let begin = CACurrentMediaTime()
        #endif
        stockRender()
        #if DEBUG
        let spent = CACurrentMediaTime() - begin
        stockCost.n += 1
        stockCost.sum += spent
        stockCost.max = max(stockCost.max, spent)
        #endif
    }

    /// 단계에 다 왔음: 그 칸 수로 정함 (잡은 사진은 시작 때 화면 세로 자리 그대로, 끝을 넘지 않게)
    fileprivate func stockCommit(level: Int) {
        guard var state = pinch, stockLevels.indices.contains(level) else {
            commitPinch(toTarget: false)
            return
        }
        state.base = stockLevels[level]
        if let other = stockAnchors[stockLevels[level]] { state.anchor = other }
        state.target = nil
        state.anchorFraction = stockAnchorPoint.y
        state.fingerY = stockTargetY
        pinch = state
        commitPinch(toTarget: false)
    }

    /// 지금 줌 값대로 그림. 순정 PXZoomablePhotosLayout:
    ///  · 칸 너비 w 사이의 두 단계 lo(적은 칸)·hi(많은 칸). 모든 배치의 화면 칸 간격이 W × w 로 같음
    ///  · 겹침 a: lo 는 1 − a 로 위에, hi 와 그 다음 단계는 1 로 밑에
    ///  · 잡은 사진의 점이 놓이는 자리 Q = 두 단계에서 쉬는 자리(끝을 넘지 않게 맞춘 자리) 사이를 진행만큼. 가로도 손가락이 아니라 두 단계의 사진 자리 사이
    ///  · 1칸 배치: 사진 비율이 w 가 3칸 너비일 때 정사각형 → 1칸 너비일 때 원래 비율로. 다른 배치 칸은 잡은 사진의 1칸 비율만큼 세로로 늘어남
    fileprivate func stockRender() {
        guard let zoom = stockZoom, var state = pinch else { return }
        let count = stockLevels.count
        let display = zoom.displayWidth
        let fractional = zoom.index(forWidth: display)
        let lo = min(count - 1, max(0, Int(floor(fractional))))
        let hi = min(count - 1, max(0, Int(ceil(fractional))))
        let t = CGFloat(fractional - Double(lo))
        let a = min(1, max(0, zoom.alpha.presentation - Double(lo)))
        var alphas: [Int: Double] = [:]
        alphas[lo] = 1 - a
        alphas[hi] = 1
        if hi + 1 < count { alphas[hi + 1] = 1 }
        // 순정 아이패드 앨범(녹화에서 잰 값): 둥근 사진 판 배치가 위로 올 때는 밑 배치가 a 로 옅어짐.
        // 촘촘한 칸 위로는 흰 바탕이 1 − a 로 먼저 깔리고 사진은 (1 − a)² 로 늦게, 같은 판 배치 위로는 바탕 없이 사진이 1 − a² 로 빨리 진해짐
        func floats(_ level: Int) -> Bool { level < count && floatsPhotos(levels[stockLevels[level]]) }
        if floats(hi) || floats(lo) { alphas[hi + 1] = nil }
        let floatsOver = lo != hi && floats(lo)
        let overDense = floatsOver && !floats(hi)
        if floatsOver { alphas[hi] = a }
        let floatingAlpha = Float(overDense ? (1 - a) * (1 - a) : 1 - a * a)

        let insets = collectionView.adjustedContentInset
        let boundsHeight = collectionView.bounds.height
        let width = gridLayout.contentWidth
        let anchor = state.anchor
        /// 그 단계에서 맞춰 겹칠 사진 (맨 위 근처라 줄 시작을 못 바꾼 단계는 같은 열의 다른 사진)
        func anchorOf(_ level: Int) -> IndexPath { stockAnchors[stockLevels[level]] ?? anchor }
        let n = stockAnchorPoint
        func columnsOf(_ level: Int) -> Int { levels[stockLevels[level]] }
        func spacing(_ level: Int) -> CGFloat { PhotoGridLayout.isCompact(columnsOf(level)) ? 0 : PhotoGridLayout.spacing }
        // 1칸 배치의 사진 비율: 1 이면 정사각형, 0 이면 원래 비율
        let second = count > 1 ? 1 / Double(columnsOf(1)) : 1
        let amount = CGFloat(1 - min(1, max(0, (display - second) / max(0.0001, 1 - second))))
        let oneLevel = (0..<count).first { columnsOf($0) == 1 }
        /// 1칸 배치에서 잡은 사진 자리 (1배)
        func oneAnchor(spacing: CGFloat) -> CGRect? {
            gridLayout.morphedOneColumn(anchor: anchor, amount: amount, spacing: spacing, range: 0...0)?.anchor
        }
        func anchorFrame(_ level: Int) -> CGRect? {
            if columnsOf(level) == 1 { return oneAnchor(spacing: spacing(level)) }
            return gridLayout.itemFrame(anchorOf(level), columns: columnsOf(level), scale: 1)
        }
        /// 그 단계로 쉴 때의 스크롤 자리 (끝을 넘지 않게)
        func restOffset(_ level: Int) -> CGFloat? {
            guard let frame = anchorFrame(level) else { return nil }
            let top = -insets.top
            let bottom = max(top, gridLayout.contentHeight(columns: columnsOf(level), scale: 1) + insets.bottom - boundsHeight)
            return min(max(frame.minY + n.y * frame.height - stockTargetY, top), bottom)
        }
        /// 그 단계를 쉬는 크기로 그렸을 때 잡은 사진의 점의 화면 자리
        func rest(_ level: Int) -> CGPoint? {
            guard let frame = anchorFrame(level), let offset = restOffset(level) else { return nil }
            return CGPoint(x: frame.minX + n.x * frame.width - collectionView.contentOffset.x, y: frame.minY + n.y * frame.height - offset)
        }
        guard let restLo = rest(lo), let restHi = rest(hi) else { return }
        let q = CGPoint(x: restLo.x + (restHi.x - restLo.x) * t, y: restLo.y + (restHi.y - restLo.y) * t)

        // 사이 간격: 두 단계의 간격을 겹침만큼 섞은 것 중 큰 값 (화소에 맞추고, 0 이 아니면 1pt 이상)
        let screenScale = traitCollection.displayScale
        var g = max(CGFloat(1 - a) * spacing(lo), CGFloat(alphas[hi] ?? 0) * spacing(hi))
        g = (g * screenScale).rounded() / screenScale
        if g > 0, g < 1 { g = 1 }
        let pitch = width * CGFloat(display)
        func gapOf(_ level: Int) -> CGFloat { level == lo ? spacing(level) : min(g, spacing(level)) }

        // 다른 배치 칸을 세로로 늘리는 정도 (잡은 사진의 1칸 모양에 맞춤)
        var stretch: CGFloat = 1
        if oneLevel != nil, amount < 0.9999, let one = oneAnchor(spacing: PhotoGridLayout.spacing), one.height > 0, one.width > 0 {
            stretch = one.height / one.width
        }

        func place(_ level: Int) -> (zoom: PhotoGridLayout.Zoom, offset: CGFloat)? {
            let columns = columnsOf(level)
            let step = gridLayout.side(columns: columns) + spacing(level)
            let scale = columns == 1 ? CGFloat(display) : pitch / max(0.01, step)
            let gap = columns == 1 ? 0 : gridLayout.side(columns: columns) * scale - (pitch - gapOf(level))
            guard let flat = gridLayout.itemFrame(anchorOf(level), columns: columns, scale: 1),
                  let zoomed = gridLayout.itemFrame(anchorOf(level), columns: columns, scale: scale) else { return nil }
            let px = flat.minX + n.x * flat.width
            var placed = PhotoGridLayout.Zoom(columns: columns, scale: scale, anchorX: px, gap: gap)
            placed.shiftX = q.x + collectionView.contentOffset.x - px
            let py = zoomed.minY + n.y * zoomed.height
            return (placed, py - q.y)
        }

        /// 1칸 배치의 칸들 (화면 좌표)
        func oneTiles(_ level: Int) -> [(section: Int, item: Int, frame: CGRect)] {
            let sx = CGFloat(display)
            let layoutSpacing = gapOf(level) / max(0.01, sx)
            guard let base = gridLayout.morphedOneColumn(anchor: anchor, amount: amount, spacing: layoutSpacing, range: 0...0) else { return [] }
            let p = CGPoint(x: base.anchor.minX + n.x * base.anchor.width, y: base.anchor.minY + n.y * base.anchor.height)
            let low = p.y + (0 - q.y) / sx, high = p.y + (boundsHeight - q.y) / sx
            guard let found = gridLayout.morphedOneColumn(anchor: anchor, amount: amount, spacing: layoutSpacing,
                                                          range: min(low, high)...max(low, high)) else { return [] }
            return found.items.map { tile in
                let f = tile.frame
                return (tile.section, tile.item, CGRect(x: q.x + (f.minX - p.x) * sx, y: q.y + (f.minY - p.y) * sx,
                                                        width: f.width * sx, height: f.height * sx))
            }
        }

        /// 1칸으로 쉴 때 화면에 보일 사진들
        func oneRest(_ level: Int) -> Set<IndexPath>? {
            guard let frame = gridLayout.itemFrame(anchor, columns: 1, scale: 1) else { return nil }
            let top = -insets.top
            let bottom = max(top, gridLayout.contentHeight(columns: 1, scale: 1) + insets.bottom - boundsHeight)
            let offset = min(max(frame.minY + n.y * frame.height - stockTargetY, top), bottom)
            return gridLayout.morphedOneColumn(anchor: anchor, amount: 0, spacing: spacing(level), range: offset...(offset + boundsHeight))
                .map { Set($0.items.map { IndexPath(item: $0.item, section: $0.section) }) }
        }

        // 격자(칩·셀)는 목표에 가장 가까운 단계로
        let primary = zoom.closestLinear(zoom.targetWidth)
        metalRefreshHeld = true
        collectionView.transform = .identity
        metalView?.transform = .identity
        for chip in boundaryChips.values { chip.transform = .identity }
        // 격자 뷰는 단계가 바뀔 때만 건드림 (매 프레임 레이아웃을 무효화하면 UIKit 레이아웃이 프레임마다 돎. 그림은 Metal 이 따로)
        if let main = place(primary), gridLayout.zoom?.columns != main.zoom.columns || !gridLayout.zoomStrips {
            let changed = true
            let wasCompact = PhotoGridLayout.isCompact(chromeColumns)
            gridLayout.zoomStrips = true
            gridLayout.zoom = main.zoom
            if !isRoot, !selecting, PhotoGridLayout.isCompact(chromeColumns) != wasCompact { setRightItems(albumItems(), animated: true) }
            setPinchOffset(main.offset)
            if changed {
                let kind = PhotoGridLayout.stripKind
                for path in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
                    if let strip = collectionView.supplementaryView(forElementKind: kind, at: path) as? StripView {
                        configure(strip, section: path.section, row: path.item)
                    }
                }
            }
        }
        hideCellsWhilePinching()
        state.shown = stockLevels[primary]
        pinch = state
        // 순정 iOS 27.3 (멈춰 가며 녹화): 날짜 부제는 흐려지지 않고, 겹침이 반을 넘으면 바로 나오고 사라짐
        if isRoot {
            let loDense = PhotoGridLayout.isCompact(columnsOf(lo)), hiDense = PhotoGridLayout.isCompact(columnsOf(hi))
            titleOverlay.subtitleAlpha = loDense || (hiDense && a > 0.5) ? 0 : 1
        }
        if !isRoot, let offset = restOffset(primary) { placePinchCover(offset) }
        // 밑에서부터: 촘촘한 단계 먼저
        var layers: [(zoom: PhotoGridLayout.Zoom, offset: CGFloat, alpha: Float, blur: Float)] = []
        var extras: [MetalExtra] = []
        for level in alphas.keys.sorted(by: >) {
            guard let alpha = alphas[level], alpha > 0.003, let placed = place(level) else { continue }
            layers.append((placed.zoom, placed.offset, Float(alpha), 0))
            if columnsOf(level) == 1 {
                var tiles = oneTiles(level)
                if level == lo, lo != hi, let seen = oneRest(level) { tiles = tiles.filter { seen.contains(IndexPath(item: $0.item, section: $0.section)) } }
                extras.append(MetalExtra(tiles: tiles, fit: true))
            } else {
                // 순정 iOS 27.3: 위에 겹치는 배치는 그 칸 수로 쉴 때 화면에 보일 줄만 (바깥 줄은 밑의 배치가 그대로 보임)
                let rows = level == lo && lo != hi ? restOffset(level).map { $0...($0 + boundsHeight) } : nil
                extras.append(MetalExtra(stretch: stretch, center: q.y, rows: rows,
                                         photoAlpha: floatsOver && level == lo ? floatingAlpha : nil, backdrop: overDense && level == lo))
            }
        }
        // 달·해 칩: 촘촘한 쪽이 더 많이 보일 때 그 배치의 자리로
        if hasDateChips {
            let shown = a > 0.5 ? hi : lo
            if isRoot, let placed = place(shown) { startsBelowTitle = insets.top > 0 && placed.offset < 0 }
            if PhotoGridLayout.isCompact(columnsOf(shown)), let placed = place(shown) {
                // 순정: 칩은 사진이 반쯤 섞였을 때 다 사라져 있음 (사진보다 먼저 옅어지고 늦게 나타남)
                updateBoundaryChips(zoomed: (placed.zoom.columns, placed.zoom.scale, placed.offset),
                                    opacity: CGFloat(abs(2 * a - 1)))
            } else {
                fadeBoundaryChips()
            }
            if isRoot {
                let text = overlaySubtitle(drawing: columnsOf(shown))
                if text != titleOverlay.subtitle { titleOverlay.subtitle = text }
            }
        }
        metalLayers = layers
        metalExtras = extras
        metalRefreshHeld = false
        #if DEBUG
        let metalBegin = CACurrentMediaTime()
        #endif
        refreshMetal()
        if !isRoot { updateCompactTitle(animated: true) }
        #if DEBUG
        stockCost.metal += CACurrentMediaTime() - metalBegin
        #endif
    }
}

// MARK: - 고른 항목만 모은 시트 (순정 iOS 27: "N장의 사진이 선택됨")

final class SelectedItemsViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private var assets: [PHAsset]
    /// 여기서 뺀 사진들
    private var removed = Set<String>()
    private var collectionView: UICollectionView!
    /// 닫힐 때 뺀 사진의 ID
    var onRemove: (([String]) -> Void)?

    init(assets: [PHAsset]) {
        self.assets = assets
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 2
        layout.minimumLineSpacing = 2
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.allowsMultipleSelection = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(AssetCell.self, forCellWithReuseIdentifier: AssetCell.reuse)
        view.addSubview(collectionView)
        for item in assets.indices { collectionView.selectItem(at: IndexPath(item: item, section: 0), animated: false, scrollPosition: []) }
        let done = UIBarButtonItem(image: UIImage(systemName: "checkmark"), primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        done.accessibilityLabel = "완료"
        navigationItem.rightBarButtonItem = done
        refresh()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !removed.isEmpty { onRemove?(Array(removed)) }
    }

    private func refresh() {
        let left = assets.filter { !removed.contains($0.localIdentifier) }
        title = Self.title(for: left)
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: left.isEmpty ? "전체 선택" : "전체 선택 해제", primaryAction: UIAction { [weak self] _ in
            self?.toggleAll(select: left.isEmpty)
        })
    }

    static func title(for assets: [PHAsset]) -> String {
        if assets.isEmpty { return "항목 선택" }
        let count = assets.count.formatted()
        if assets.allSatisfy({ $0.mediaType == .image }) { return "\(count)장의 사진이 선택됨" }
        if assets.allSatisfy({ $0.mediaType == .video }) { return "\(count)개의 비디오가 선택됨" }
        return "\(count)개의 항목이 선택됨"
    }

    private func toggleAll(select: Bool) {
        removed = select ? [] : Set(assets.map(\.localIdentifier))
        for item in assets.indices {
            let path = IndexPath(item: item, section: 0)
            if select { collectionView.selectItem(at: path, animated: false, scrollPosition: []) } else { collectionView.deselectItem(at: path, animated: false) }
        }
        refresh()
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { assets.count }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let columns: CGFloat = collectionView.bounds.width > 600 ? 5 : 3
        let side = ((collectionView.bounds.width - 2 * (columns - 1)) / columns).rounded(.down)
        return CGSize(width: side, height: side)
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: AssetCell.reuse, for: indexPath) as! AssetCell
        let asset = assets[indexPath.item], id = asset.localIdentifier
        if cell.assetID != id { cell.imageView.image = nil }
        cell.assetID = id
        cell.spokenAsset = asset
        cell.selecting = true
        cell.setDuration(asset.mediaType == .video ? asset.duration : nil)
        cell.setFavorite(asset.isFavorite)
        if cell.requestID != PHInvalidImageRequestID { Thumbs.manager.cancelImageRequest(cell.requestID) }
        let side = collectionView.bounds.width / 3 * traitCollection.displayScale
        cell.requestID = Thumbs.manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill,
                                                     options: Thumbs.options) { [weak cell] image, _ in
            guard let cell, cell.assetID == id, let image else { return }
            cell.imageView.image = image
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        removed.remove(assets[indexPath.item].localIdentifier)
        refresh()
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        removed.insert(assets[indexPath.item].localIdentifier)
        refresh()
    }
}

/// 위는 많이, 아래로 갈수록 덜 흐려지는 판 (색은 그대로). 시스템이 막대 밑에 쓰는 것과 같은 필터.
/// 필터를 못 만들면 아무것도 안 그림
final class FadingBlurView: UIVisualEffectView {
    init(radius: CGFloat = 5) {
        super.init(effect: UIBlurEffect(style: .regular))
        isUserInteractionEnabled = false
        let make = NSSelectorFromString("filterWithType:")
        guard let type = NSClassFromString("CAFilter") as? NSObject.Type, type.responds(to: make),
              let filter = type.perform(make, with: "variableBlur")?.takeUnretainedValue() as? NSObject,
              let mask = Self.mask, let backdrop = subviews.first else {
            effect = nil
            return
        }
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(mask, forKey: "inputMaskImage")
        filter.setValue(true, forKey: "inputNormalizeEdges")
        backdrop.layer.filters = [filter]
        for other in subviews.dropFirst() { other.alpha = 0 }   // 밝은 색 판
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 뒤 그림을 화면 해상도로 받음 (낮게 받으면 안 흐린 아래쪽까지 뭉개져 경계가 보임)
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window, let backdrop = subviews.first?.layer, backdrop.responds(to: NSSelectorFromString("setScale:")) else { return }
        backdrop.setValue(window.traitCollection.displayScale, forKey: "scale")
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        // 부모 것을 부르면 색 판과 보통 흐림이 되살아남
    }

    /// 투명도가 흐림 정도: 위 1 → 아래 0
    private static let mask: CGImage? = {
        let size = CGSize(width: 100, height: 100)
        let format = UIGraphicsImageRendererFormat()
        format.preferredRange = .standard
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [1, 0.45, 0.1, 0].map { UIColor.black.withAlphaComponent($0).cgColor } as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.4, 0.68, 0.85]) else { return }
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }.cgImage
    }()
}

extension UITabBar {
    /// 유리의 밝기를 정함. 뷰의 스타일만 바꾸면 유리가 뒤 사진의 밝기를 따라가서, 순정처럼 막대 모양 설정에 넣음
    func setGlassStyle(_ style: UIUserInterfaceStyle) {
        let key = "overrideUserInterfaceStyle"
        guard overrideUserInterfaceStyle != style else { return }
        overrideUserInterfaceStyle = style
        guard standardAppearance.responds(to: Selector(("setOverrideUserInterfaceStyle:"))) else { return }
        let standard = standardAppearance.copy()
        standard.setValue(style.rawValue, forKey: key)
        standardAppearance = standard
        if let edge = scrollEdgeAppearance?.copy() {
            edge.setValue(style.rawValue, forKey: key)
            scrollEdgeAppearance = edge
        }
        // 스크롤 중에 바꾸면 틀만 바뀌고 안의 글자·유리는 옛 밝기로 남을 때가 있어 다시 배치시킴
        for delay in [0.05, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.setNeedsLayout() }
        }
    }
}

private extension UIView {
    /// 메뉴를 띄울 수 있는 단추들 (안쪽까지)
    var menuControls: [UIControl] {
        subviews.flatMap { view -> [UIControl] in
            let own = (view as? UIControl).flatMap { $0.contextMenuInteraction == nil ? nil : $0 }
            return (own.map { [$0] } ?? []) + view.menuControls
        }
    }
}

private extension UIMenu {
    /// 이름표가 같은 하위 메뉴
    func submenu(_ id: UIMenu.Identifier) -> UIMenu? {
        for case let menu as UIMenu in children {
            if menu.identifier == id { return menu }
            if let found = menu.submenu(id) { return found }
        }
        return nil
    }
}

// MARK: - 키보드·마우스 (맥에서 돌릴 때, 아이패드 키보드)
// 순정 맥 사진 앱처럼: ⌘A 모두 선택, Esc 선택 끝내기, Delete 지우기, ⌘·Shift-클릭으로 고르기

extension GridViewController {
    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        // 크게 보는 중: Space·Esc 닫기, ← → 옆 사진
        if peek != nil {
            var keys = [UIKeyCommand(title: "닫기", action: #selector(keyPeek), input: " ", modifierFlags: []),
                        UIKeyCommand(title: "닫기", action: #selector(keyPeek), input: UIKeyCommand.inputEscape, modifierFlags: []),
                        UIKeyCommand(title: "이전 사진", action: #selector(keyPeekPrevious), input: UIKeyCommand.inputLeftArrow, modifierFlags: []),
                        UIKeyCommand(title: "다음 사진", action: #selector(keyPeekNext), input: UIKeyCommand.inputRightArrow, modifierFlags: [])]
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-peekFirst") {
                keys.append(UIKeyCommand(title: "닫기", action: #selector(keyPeek), input: "\r", modifierFlags: []))
            }
            #endif
            for command in keys { command.wantsPriorityOverSystemBehavior = true }
            return keys
        }
        var list = [UIKeyCommand(title: "모두 선택", action: #selector(keySelectAll), input: "a", modifierFlags: .command)]
        list.append(UIKeyCommand(title: "크게 보기", action: #selector(keyPeek), input: " ", modifierFlags: []))
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-peekFirst") {   // 시뮬레이터 시험용 (Space 를 못 보냄)
            list.append(UIKeyCommand(title: "크게 보기", action: #selector(keyPeek), input: "\r", modifierFlags: []))
        }
        #endif
        // 칸 수: ⌘+ 확대 · ⌘- 축소 (순정 맥 사진 앱과 같은 키)
        for input in ["+", "="] {
            list.append(UIKeyCommand(title: "확대", action: #selector(keyZoomIn), input: input, modifierFlags: .command))
        }
        list.append(UIKeyCommand(title: "축소", action: #selector(keyZoomOut), input: "-", modifierFlags: .command))
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-zoomKeys") {   // 시뮬레이터 시험용 (⌘ 를 못 보냄): Return 축소
            list.append(UIKeyCommand(title: "축소", action: #selector(keyZoomOut), input: "\r", modifierFlags: []))
        }
        #endif
        if selecting {
            list.append(UIKeyCommand(title: "선택 끝내기", action: #selector(keyEndSelecting), input: UIKeyCommand.inputEscape, modifierFlags: []))
            if !(collectionView.indexPathsForSelectedItems ?? []).isEmpty {
                list.append(UIKeyCommand(title: "지우기", action: #selector(keyDelete), input: "\u{8}", modifierFlags: []))
                list.append(UIKeyCommand(title: "지우기", action: #selector(keyDelete), input: UIKeyCommand.inputDelete, modifierFlags: []))
                list.append(UIKeyCommand(title: "지우기", action: #selector(keyDelete), input: "\u{8}", modifierFlags: .command))
            }
        }
        for command in list { command.wantsPriorityOverSystemBehavior = true }
        return list
    }

    /// Space: 마우스 아래 사진을 그 자리에서 크게 (다시 누르면 닫힘). 고른 것은 그대로
    @objc private func keyPeek() {
        if peek != nil { closePeek(); return }
        guard !isPinching, !transitioning, let path = hoverSpot.item(in: collectionView),
              path.section < sections.count, path.item < sections[path.section].range.count else { return }
        let flat = flatIndex(path)
        guard flat < list.count else { return }
        let view = QuickPeekView(host: self.view)
        view.onClose = { [weak self] in self?.closePeek() }
        view.show(list[flat], from: peekFrame(path) ?? .zero, placeholder: (collectionView.cellForItem(at: path) as? AssetCell)?.imageView.image)
        peek = (view, flat)
    }

    @objc private func keyPeekPrevious() { stepPeek(-1) }
    @objc private func keyPeekNext() { stepPeek(1) }

    private func stepPeek(_ step: Int) {
        guard let current = peek, let path = indexPath(forFlat: current.flat + step) else { return }
        // 뒤 격자도 따라가게 (나중에 닫을 때 그 칸으로 들어감)
        if !collectionView.indexPathsForVisibleItems.contains(path) {
            collectionView.scrollToItem(at: path, at: .centeredVertically, animated: false)
            collectionView.layoutIfNeeded()
        }
        peek = (current.view, current.flat + step)
        current.view.change(to: list[current.flat + step],
                            placeholder: (collectionView.cellForItem(at: path) as? AssetCell)?.imageView.image)
    }

    private func closePeek() {
        guard let current = peek else { return }
        peek = nil
        let to = indexPath(forFlat: current.flat).flatMap(peekFrame)
        current.view.dismiss(to: to)
    }

    /// 칸이 화면 안에 보이면 그 자리 (이 화면 좌표)
    private func peekFrame(_ path: IndexPath) -> CGRect? {
        guard let frame = collectionView.layoutAttributesForItem(at: path)?.frame else { return nil }
        let rect = collectionView.convert(frame, to: view)
        return view.bounds.intersects(rect) ? rect : nil
    }

    @objc private func keySelectAll() {
        guard !list.isEmpty, !isPinching else { return }
        if !selecting { setSelecting(true) }
        // 이미 다 골랐으면 그대로 (⌘A 는 모두 해제가 아님)
        if (collectionView.indexPathsForSelectedItems?.count ?? 0) < list.count { toggleAll() }
    }

    @objc private func keyZoomIn() { keyZoom(-1) }
    @objc private func keyZoomOut() { keyZoom(1) }

    /// ⌘+/-: 핀치와 같은 순정 줌으로 한 단계 (마우스 아래 사진을 잡고, 없으면 화면 가운데)
    private func keyZoom(_ step: Int) {
        guard !transitioning else { return }
        // 앞 단계로 가는 중에 또 누름: 그 다음 단계로 이어서
        if var zoom = stockZoom, pinch != nil, !zoom.pinching, let target = zoom.target {
            let next = target + step
            guard zoom.columns.indices.contains(next) else { return }
            zoom.animate(to: next, now: CACurrentMediaTime())
            stockZoom = zoom
            return
        }
        guard !isPinching, let base = levels.firstIndex(of: columns), levels.indices.contains(base + step) else { return }
        let point: CGPoint
        if let hover = hoverSpot.item(in: collectionView), let frame = gridLayout.layoutAttributesForItem(at: hover)?.frame {
            point = CGPoint(x: frame.midX, y: frame.midY)
        } else {
            let b = collectionView.bounds, inset = collectionView.adjustedContentInset
            point = CGPoint(x: b.midX, y: b.minY + inset.top + (b.height - inset.top - inset.bottom) / 2)
        }
        guard metalView != nil, drawsInMetal, startPinch(at: point, scale: 1), var zoom = stockZoom else {
            // 순정 줌을 못 쓰는 배치(종횡비 격자 등)는 바로 바꿈
            finishPinchNow()
            stepColumns(step)
            return
        }
        collectionView.panGestureRecognizer.isEnabled = true
        zoom.animate(to: base + step, now: CACurrentMediaTime())
        stockZoom = zoom
    }

    @objc private func keyEndSelecting() {
        if selecting { cancelSelecting() }
    }

    @objc private func keyDelete() {
        guard selecting, !(collectionView.indexPathsForSelectedItems ?? []).isEmpty else { return }
        deleteSelected()
    }

    // 수식키는 눌렀다 뗄 때마다 기억 (클릭할 때 쓰려고)
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if let key = presses.first?.key { heldModifiers = key.modifierFlags.union(modifierOf(key)) }
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if let key = presses.first?.key { heldModifiers = key.modifierFlags.subtracting(modifierOf(key)) }
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        heldModifiers = []
        super.pressesCancelled(presses, with: event)
    }

    private func modifierOf(_ key: UIKey) -> UIKeyModifierFlags {
        switch key.keyCode {
        case .keyboardLeftShift, .keyboardRightShift: return .shift
        case .keyboardLeftGUI, .keyboardRightGUI: return .command
        default: return []
        }
    }

    /// ⌘·Shift-클릭: 선택 중이 아니면 그 사진부터 고르기 시작, 선택 중에 Shift 면 마지막으로 누른 사진까지 한꺼번에
    fileprivate func handleModifierClick(_ clicked: IndexPath) -> Bool {
        let mods = clickModifiers.recent ?? heldModifiers
        guard mods.contains(.shift) || mods.contains(.command), !isPinching else { return false }
        let flat = flatIndex(clicked)
        guard flat >= 0, flat < list.count else { return false }
        if !selecting {
            setSelecting(true)
            collectionView.selectItem(at: clicked, animated: false, scrollPosition: [])
            selectionAnchor = flat
            updateChrome()
            return true
        }
        guard mods.contains(.shift), let anchor = selectionAnchor, anchor < list.count else { return false }
        for index in min(anchor, flat)...max(anchor, flat) {
            guard let path = indexPath(forFlat: index) else { continue }
            collectionView.selectItem(at: path, animated: false, scrollPosition: [])
        }
        selectionAnchor = flat
        updateChrome()
        return true
    }
}

// MARK: - 끌어 옮기기 (맥에서만)

extension GridViewController: UICollectionViewDragDelegate, UICollectionViewDropDelegate {
    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession,
                        at indexPath: IndexPath) -> [UIDragItem] {
        guard PhotoDrag.enabled, !isAddTile(indexPath), !isPinching else { return [] }
        // ⌥ 누른 채 끌면 옮기지 않고 주르륵 고르기
        if selecting, dragSelectRecognizer?.modifierFlags.contains(.alternate) == true { return [] }
        let flat = flatIndex(indexPath)
        guard flat >= 0, flat < list.count else { return [] }
        // 실제로 잡은 칸 (맥은 고른 칸마다 묻고, 처음 묻는 칸이 잡은 칸이 아닐 수 있음)
        let point = session.location(in: collectionView)
        let grabbed = collectionView.indexPathForItem(at: point) ?? indexPath
        if dragBegin == nil {
            dragBegin = (grabbed, point, selectedAssets().map(\.localIdentifier), selecting,
                         (clickModifiers.recent ?? heldModifiers).contains(.command))
            dragLastPoint = point
        }
        if selecting {
            // 고른 사진을 끌면 고른 것 전부, 안 고른 사진을 끌면 그 사진만 (순정 맥 사진 앱)
            guard collectionView.indexPathsForSelectedItems?.contains(indexPath) == true else {
                return PhotoDrag.newItems([assetAt(indexPath)], from: folder.id, in: session)
            }
            // 맥은 고른 칸마다 다시 물음: 다른 칸은 그 사진만(제 모습으로), 잡은 칸이 나머지를 다 실음.
            // 잡은 사진을 맨 앞에 둬서 커서 아래에 오게. 이미 실은 사진은 빼고 줌 (아니면 장수가 곱절로)
            guard indexPath == grabbed else {
                return PhotoDrag.newItems([assetAt(indexPath)], from: folder.id, in: session)
            }
            return PhotoDrag.newItems([assetAt(indexPath)] + selectedAssets(), from: folder.id, in: session)
        }
        return [PhotoDrag.dragItem(assetAt(indexPath), from: folder.id)]
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
        true
    }

    /// 고른 것 여러 장을 끌 때: 잡은 칸만 뜨고, 다른 고른 칸은 제자리에서 안 뜸
    func collectionView(_ collectionView: UICollectionView, dragPreviewParametersForItemAt indexPath: IndexPath) -> UIDragPreviewParameters? {
        guard PhotoDrag.enabled, let begin = dragBegin, begin.selecting, indexPath != begin.path,
              collectionView.indexPathsForSelectedItems?.contains(begin.path) == true,
              let cell = collectionView.cellForItem(at: indexPath) else { return nil }
        return PhotoDrag.hiddenLift(cell.bounds)
    }

    /// 끌기 시작: 화면에 보이는 다른 고른 사진들이 커서로 모여 들어감
    func collectionView(_ collectionView: UICollectionView, dragSessionWillBegin session: UIDragSession) {
        guard PhotoDrag.enabled, let begin = dragBegin, begin.selecting, let window = view.window,
              let picked = collectionView.indexPathsForSelectedItems, picked.contains(begin.path) else { return }
        let pieces: [(image: UIImage, frame: CGRect)] = picked.compactMap { path in
            guard path != begin.path, let cell = collectionView.cellForItem(at: path) as? AssetCell,
                  let image = cell.imageView.image else { return nil }
            let frame = cell.convert(cell.bounds, to: window)
            return window.bounds.intersects(frame) ? (image, frame) : nil
        }
        PhotoDrag.gather(pieces, to: session.location(in: window), in: window)
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionDidEnd session: UIDragSession) {
        guard let begin = dragBegin else { return }
        let last = dragLastPoint
        dragBegin = nil
        dragLastPoint = nil
        DispatchQueue.main.async { [weak self] in self?.afterDrag(begin, last: last) }
    }

    /// 끌기가 끝난 뒤: 고른 사진이 풀렸으면 되돌리고, 거의 안 움직였으면 클릭으로 침
    private func afterDrag(_ begin: (path: IndexPath, point: CGPoint, ids: [String], selecting: Bool, command: Bool), last: CGPoint?) {
        guard collectionView != nil, !transitioning else { return }
        if begin.selecting {
            if !selecting { setSelecting(true) }
            let now = Set(selectedAssets().map(\.localIdentifier))
            for id in begin.ids where !now.contains(id) {
                if let path = indexPath(forAssetID: id) { collectionView.selectItem(at: path, animated: false, scrollPosition: []) }
            }
        }
        if let last, hypot(last.x - begin.point.x, last.y - begin.point.y) < 12 {
            let path = begin.path
            let flat = flatIndex(path)
            if flat >= 0, flat < list.count, !isAddTile(path) {
                if selecting {
                    // 끌다 만 건 더 고르기만 함 (고른 걸 실수로 빼지 않게)
                    collectionView.selectItem(at: path, animated: false, scrollPosition: [])
                    selectionAnchor = flat
                } else if begin.command {
                    setSelecting(true)
                    collectionView.selectItem(at: path, animated: false, scrollPosition: [])
                    selectionAnchor = flat
                }
            }
        }
        if selecting { updateChrome() }
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidExit session: UIDropSession) {
        if session.localDragSession != nil { dragLastPoint = nil }
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: UIDropSession,
                        withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        if session.localDragSession != nil, dragBegin != nil { dragLastPoint = session.location(in: collectionView) }
        guard PhotoDrag.canDrop(session, on: folder) else {
            return UICollectionViewDropProposal(operation: .forbidden)
        }
        return UICollectionViewDropProposal(operation: PhotoDrag.operation, intent: .unspecified)
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
        PhotoDrag.drop(coordinator.session, on: folder, from: self)
    }
}


/// 사진 앱 앨범의 순서 (사진 앱에서 정한 순서). 앨범이 바뀐 때만 다시 읽음
final class AlbumOrder: NSObject, PHPhotoLibraryChangeObserver {
    let albumID: String
    private let lock = NSLock()
    private var fetch: PHFetchResult<PHAsset>
    private var dirty = true
    private var made = AssetList.empty

    init(album: PHAssetCollection, id: String) {
        albumID = id
        fetch = PHAsset.fetchAssets(in: album, options: nil)
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        lock.lock(); defer { lock.unlock() }
        guard let details = changeInstance.changeDetails(for: fetch) else { return }
        fetch = details.fetchResultAfterChanges
        dirty = true
        // 보관함 알림이 이 앨범의 바뀜보다 먼저 지나갔을 수 있어서 한 번 더 알림
        DispatchQueue.main.async { NotificationCenter.default.post(name: Library.didChange, object: nil) }
    }

    /// 지금 순서 (바뀐 게 없으면 지난번 것)
    func list() -> AssetList {
        lock.lock()
        let current = fetch, needs = dirty
        dirty = false
        lock.unlock()
        guard needs else { return made }
        var array: [PHAsset] = []
        array.reserveCapacity(current.count)
        current.enumerateObjects { asset, _, _ in array.append(asset) }
        made = AssetList.make(array)
        return made
    }
}
