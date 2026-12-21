import Photos
import UIKit

/// 마우스가 올라가 있는 곳 (창 좌표로 기억해서 스크롤해도 맞게)
final class HoverSpot: UIHoverGestureRecognizer {
    private var windowPoint: CGPoint?

    init() {
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(moved))
    }

    @objc private func moved() {
        switch state {
        case .began, .changed: windowPoint = location(in: nil)
        default: windowPoint = nil
        }
    }

    /// 지금 마우스 아래 칸 (없으면 nil)
    func item(in collectionView: UICollectionView) -> IndexPath? {
        #if DEBUG
        // 시뮬레이터 시험용: 마우스가 없으니 보이는 첫 칸
        if windowPoint == nil, ProcessInfo.processInfo.arguments.contains("-peekFirst") {
            return collectionView.indexPathsForVisibleItems.sorted().first
        }
        #endif
        guard let windowPoint else { return nil }
        return collectionView.indexPathForItem(at: collectionView.convert(windowPoint, from: nil))
    }
}

/// 고르던 화면 그대로 사진 한 장만 크게 띄움 (Space). Space·Esc·클릭으로 닫고 ← → 로 옆 사진
final class QuickPeekView: UIView {
    private let card = UIView()
    private let imageView = UIImageView()
    private var request: PHImageRequestID?
    private var asset: PHAsset?
    var onClose: () -> Void = {}

    init(host: UIView) {
        super.init(frame: host.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .clear
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.35
        card.layer.shadowRadius = 24
        card.layer.shadowOffset = CGSize(width: 0, height: 8)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = 10
        imageView.layer.cornerCurve = .continuous
        imageView.backgroundColor = .secondarySystemBackground
        card.addSubview(imageView)
        addSubview(card)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        host.addSubview(self)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped() { onClose() }

    /// 사진 비율대로 화면 안쪽에 맞춘 자리
    private func fitted(_ asset: PHAsset) -> CGRect {
        let area = bounds.inset(by: safeAreaInsets).insetBy(dx: 40, dy: 40)
        let w = CGFloat(max(asset.pixelWidth, 1)), h = CGFloat(max(asset.pixelHeight, 1))
        let scale = min(area.width / w, area.height / h)
        let size = CGSize(width: w * scale, height: h * scale)
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                      width: size.width, height: size.height).integral
    }

    private func place(_ rect: CGRect) {
        card.frame = rect
        imageView.frame = card.bounds
        card.layer.shadowPath = UIBezierPath(roundedRect: card.bounds, cornerRadius: 10).cgPath
    }

    private func load(_ asset: PHAsset, placeholder: UIImage?) {
        self.asset = asset
        if let request { PHImageManager.default().cancelImageRequest(request) }
        if let placeholder { imageView.image = placeholder }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        let scale = window?.screen.scale ?? 2
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        request = PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFit,
                                                        options: options) { [weak self] image, _ in
            guard let self, self.asset == asset, let image else { return }
            self.imageView.image = image
        }
    }

    /// 칸 자리(from)에서 커지며 나타남
    func show(_ asset: PHAsset, from: CGRect, placeholder: UIImage?) {
        layoutIfNeeded()
        place(from)
        load(asset, placeholder: placeholder)
        UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0) {
            self.backgroundColor = UIColor.black.withAlphaComponent(0.45)
            self.place(self.fitted(asset))
        }
    }

    /// 옆 사진으로 바꿈
    func change(to asset: PHAsset, placeholder: UIImage?) {
        load(asset, placeholder: placeholder)
        UIView.animate(withDuration: 0.18) { self.place(self.fitted(asset)) }
    }

    /// 칸 자리(to)로 줄어들며 사라짐 (칸이 안 보이면 그냥 흐려짐)
    func dismiss(to: CGRect?) {
        if let request { PHImageManager.default().cancelImageRequest(request) }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut]) {
            self.backgroundColor = .clear
            if let to { self.place(to) } else { self.card.alpha = 0 }
        } completion: { _ in
            self.removeFromSuperview()
        }
    }
}
