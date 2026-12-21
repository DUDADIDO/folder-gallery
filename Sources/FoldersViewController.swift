import Photos
import UIKit

extension Prefs {
    /// 앨범 화면을 목록으로 볼지 (순정 사진 앱의 '목록 보기')
    static var albumListMode: Bool {
        get { UserDefaults.standard.bool(forKey: "albumListMode") }
        set { UserDefaults.standard.set(newValue, forKey: "albumListMode") }
    }
}

/// 앨범·폴더 한 칸. 순정 사진 앱처럼 앨범은 사진 위에 이름, 폴더는 흰 카드에 사진 넉 장
final class AlbumCell: UICollectionViewCell {
    static let reuse = "AlbumCell"

    enum Style {
        case card   // 격자: 큰 카드
        case row    // 목록: 왼쪽에 작은 그림, 오른쪽에 이름
        case pick   // 순정 '앨범에 추가': 세 칸, 사진이 카드 전체, 이름은 사진 위 왼쪽 아래 (폴더는 넉 장이 카드를 채움)
    }

    var style: Style = .card {
        didSet { if style != oldValue { setNeedsLayout() } }
    }
    private(set) var isFolder = false

    private let card = UIView()
    private let coverView = UIImageView()
    private let placeholder = UIImageView()
    private let shade = CAGradientLayer()
    private var tiles: [UIImageView] = []
    private let titleLabel = UILabel()
    private let countIcon = UIImageView()
    private let countLabel = UILabel()
    private let separator = UIView()

    private var requests: [PHImageRequestID] = []
    private var token = 0

    /// 확대 전환이 시작하고 돌아올 둥근 카드 (모서리가 둥글어야 닫힐 때 네모 귀퉁이가 안 보임)
    var cardView: UIView { card }

    /// 꾹 눌렀을 때·끌 때 떠오르는 모양 (카드의 둥근 모서리 그대로).
    /// card.frame 은 변형이 걸려 있으면 믿을 수 없어서 크기와 중심으로 셈
    var liftPath: UIBezierPath {
        let size = card.bounds.size
        let rect = CGRect(x: card.center.x - size.width / 2, y: card.center.y - size.height / 2,
                          width: size.width, height: size.height)
        return UIBezierPath(roundedRect: rect, cornerRadius: card.layer.cornerRadius)
    }

    /// card 를 rect(contentView 좌표)에 놓음. 확대 전환이 card 에 변형을 걸고 있어도 안전하게
    /// frame 대신 크기와 중심만, 그것도 바뀌었을 때만 씀
    private func setCardCorner(_ radius: CGFloat) {
        if card.layer.cornerRadius != radius { card.layer.cornerRadius = radius }
    }

    private func placeCard(_ rect: CGRect) {
        let bounds = CGRect(origin: .zero, size: rect.size)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if card.bounds != bounds { card.bounds = bounds }
        if card.center != center { card.center = center }
    }

    /// 기기 글자 크기를 따르는 글꼴 (카드가 작아서 1.5배까지)
    static func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
        UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: size, weight: weight), maximumPointSize: size * 1.5)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory { setNeedsLayout() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        contentView.addSubview(card)
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        card.addSubview(coverView)

        placeholder.image = UIImage(systemName: "photo.on.rectangle")
        placeholder.tintColor = .tertiaryLabel
        placeholder.contentMode = .scaleAspectFit
        card.addSubview(placeholder)

        shade.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.55).cgColor]
        card.layer.addSublayer(shade)

        for _ in 0..<4 {
            let tile = UIImageView()
            tile.contentMode = .scaleAspectFill
            tile.clipsToBounds = true
            tile.backgroundColor = .folderTile
            tile.layer.cornerCurve = .continuous
            card.addSubview(tile)
            tiles.append(tile)
        }

        titleLabel.font = .systemFont(ofSize: 17, weight: .medium)
        contentView.addSubview(titleLabel)

        countIcon.image = UIImage(systemName: "rectangle.stack.fill")
        countIcon.tintColor = .secondaryLabel
        countIcon.contentMode = .scaleAspectFit
        contentView.addSubview(countIcon)
        countLabel.font = .systemFont(ofSize: 15)
        countLabel.textColor = .secondaryLabel
        contentView.addSubview(countLabel)

        separator.backgroundColor = .separator
        contentView.addSubview(separator)

        contentView.layer.shadowColor = UIColor.black.cgColor
        contentView.layer.shadowOpacity = 0.08
        contentView.layer.shadowRadius = 10
        contentView.layer.shadowOffset = CGSize(width: 0, height: 4)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancelRequests()
        coverView.image = nil
        for tile in tiles {
            tile.image = nil
        }
    }

    private func cancelRequests() {
        token += 1
        for id in requests {
            Thumbs.manager.cancelImageRequest(id)
        }
        requests = []
    }

    /// covers: 앨범이면 대표 사진 1장, 폴더면 안의 앨범 대표 사진 최대 4장
    /// 장수 글자만 바꿈 (표지는 그대로)
    /// 옆으로 넘기는 줄의 카드인지 (아이패드에서 이름 글자가 더 작음)
    var inShelf = false {
        didSet { if inShelf != oldValue { setNeedsLayout() } }
    }

    func setCountText(_ text: String) {
        if countLabel.text != text { countLabel.text = text; accessibilityValue = text }
    }

    func configure(title: String, countText: String, isFolder: Bool, covers: [PHAsset], thumbSize: CGSize) {
        cancelRequests()
        self.isFolder = isFolder
        titleLabel.text = title
        countLabel.text = countText
        accessibilityLabel = title + (isFolder ? ", 폴더" : ", 앨범")
        accessibilityValue = countText
        coverView.image = nil
        for tile in tiles {
            tile.image = nil
        }
        let current = token
        if isFolder {
            for (index, asset) in covers.prefix(4).enumerated() {
                let tile = tiles[index]
                let id = Thumbs.manager.requestImage(for: asset, targetSize: thumbSize, contentMode: .aspectFill,
                                                     options: Thumbs.options) { [weak self, weak tile] image, _ in
                    guard let self, self.token == current, let image else { return }
                    tile?.image = image
                }
                requests.append(id)
            }
        } else if let asset = covers.first {
            let id = Thumbs.manager.requestImage(for: asset, targetSize: thumbSize, contentMode: .aspectFill,
                                                 options: Thumbs.options) { [weak self] image, _ in
                guard let self, self.token == current, let image else { return }
                self.coverView.image = image
            }
            requests.append(id)
        }
        placeholder.isHidden = isFolder || !covers.isEmpty
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // 이 칸의 card 는 확대 전환의 출발·도착 view 라서, 전환 중에 이 배치가 돌아도 card 를 흔들지 않게
        // card 자체는 placeCard(크기+중심, 바뀐 것만)로만, 모서리도 바뀌었을 때만 씀. 안쪽 view 는 card 안 좌표로
        let bounds = contentView.bounds
        switch style {
        case .card:
            titleLabel.numberOfLines = 1
            placeCard(bounds)
            // 순정 iOS 27 모음의 앨범 카드: 한 변의 약 13% 둥글게 (115pt 카드에 15pt)
            setCardCorner(traitCollection.userInterfaceIdiom == .pad ? (inShelf ? 16 : min(20, (bounds.width * 0.1).rounded())) : max(12, (bounds.width * 0.13).rounded()))
            separator.isHidden = true
            countIcon.isHidden = true
            countLabel.isHidden = true
            // 순정 아이패드 캡처: 옆으로 넘기는 줄은 13pt, 앨범 격자는 15pt. 이름 가운데가 아래에서 16 · 20
            let pad = traitCollection.userInterfaceIdiom == .pad
            titleLabel.font = AlbumCell.font(pad ? (inShelf ? 13 : 15) : 17, .medium)
            // 이름 칸: 기본 글자에서는 24 (순정 값), 글자를 키우면 같이 커짐
            let titleHeight = max(pad ? 20 : 24, titleLabel.font.lineHeight.rounded(.up))
            let titleInset: CGFloat = pad && !inShelf ? 14 : 10
            let titleFrame = CGRect(x: titleInset, y: bounds.height - (pad ? (inShelf ? 6 : 10) : 10) - titleHeight,
                                    width: bounds.width - titleInset * 2, height: titleHeight)
            contentView.layer.shadowOpacity = pad ? 0.14 : 0.08
            contentView.layer.shadowRadius = pad ? 16 : 10
            contentView.layer.shadowOffset = CGSize(width: 0, height: pad ? 8 : 4)
            if isFolder {
                // 흰 카드 + 사진 넉 장 + 아래 이름
                card.backgroundColor = .folderCard
                coverView.isHidden = true
                shade.isHidden = true
                // 순정 아이패드 캡처: 격자는 테두리·사이 8 에 이름 칸 40, 줄 카드는 4 에 32
                let edge: CGFloat = pad && inShelf ? 4 : 8, gap: CGFloat = pad ? edge : 6
                let footer = pad ? titleHeight + (inShelf ? 12 : 20) : titleHeight + 10
                let tileWidth = (bounds.width - edge * 2 - gap) / 2
                let tileHeight = max(10, (bounds.height - edge - footer - gap) / 2)
                for (index, tile) in tiles.enumerated() {
                    tile.isHidden = false
                    tile.layer.cornerRadius = 6
                    let column = CGFloat(index % 2), row = CGFloat(index / 2)
                    tile.frame = CGRect(x: edge + column * (tileWidth + gap), y: edge + row * (tileHeight + gap),
                                        width: tileWidth, height: tileHeight)
                }
                titleLabel.textColor = .label
                titleLabel.frame = titleFrame
            } else {
                // 사진이 카드 전체, 아래에 흰 이름
                // 바탕은 사진 쪽에 (카드 바탕이면 앨범을 닫을 때 줄어드는 카드 밑에 흰 띠로 보임)
                card.backgroundColor = .clear
                coverView.backgroundColor = .systemGray5
                coverView.isHidden = false
                coverView.frame = CGRect(origin: .zero, size: bounds.size)
                for tile in tiles {
                    tile.isHidden = true
                }
                shade.isHidden = false
                if pad {
                    // 순정 아이패드: 빈 앨범은 밝은 바탕에 아래쪽만 옅게 어두움
                    let empty = !placeholder.isHidden
                    coverView.backgroundColor = empty ? .systemGray6 : .systemGray5
                    let top: CGFloat = empty ? 0.75 : 0.3
                    shade.frame = CGRect(x: 0, y: bounds.height * top, width: bounds.width, height: bounds.height * (1 - top))
                    shade.opacity = empty ? 0.45 : 1
                    placeholder.frame = CGRect(x: bounds.midX - 16, y: bounds.midY - 13, width: 32, height: 26)
                } else {
                    shade.frame = CGRect(x: 0, y: bounds.height * 0.4, width: bounds.width, height: bounds.height * 0.6)
                    shade.opacity = 1
                    placeholder.frame = CGRect(x: bounds.midX - 22, y: bounds.midY - 30, width: 44, height: 36)
                }
                titleLabel.textColor = .white
                // 순정처럼 왼쪽 아래에 흰 이름
                titleLabel.frame = titleFrame
            }
            // 밝은 표지 위에서도 읽히게
            titleLabel.layer.shadowColor = UIColor.black.cgColor
            titleLabel.layer.shadowOpacity = isFolder ? 0 : 0.35
            titleLabel.layer.shadowRadius = 3
            titleLabel.layer.shadowOffset = .zero
        case .pick:
            placeCard(bounds)
            setCardCorner(max(12, (bounds.width * 0.17).rounded()))
            contentView.layer.shadowOpacity = 0
            separator.isHidden = true
            countIcon.isHidden = true
            countLabel.isHidden = true
            card.backgroundColor = .systemGray5
            shade.isHidden = false
            shade.frame = CGRect(x: 0, y: bounds.height * 0.5, width: bounds.width, height: bounds.height * 0.5)
            if isFolder {
                coverView.isHidden = true
                let gap: CGFloat = 2
                let tileSide = (bounds.width - gap) / 2
                for (index, tile) in tiles.enumerated() {
                    tile.isHidden = false
                    tile.layer.cornerRadius = 0
                    let column = CGFloat(index % 2), row = CGFloat(index / 2)
                    tile.frame = CGRect(x: column * (tileSide + gap), y: row * (tileSide + gap), width: tileSide, height: tileSide)
                }
            } else {
                coverView.isHidden = false
                coverView.frame = CGRect(origin: .zero, size: bounds.size)
                for tile in tiles {
                    tile.isHidden = true
                }
                placeholder.frame = CGRect(x: bounds.midX - 18, y: bounds.midY - 24, width: 36, height: 30)
            }
            card.bringSubviewToFront(coverView)
            for tile in tiles { card.bringSubviewToFront(tile) }
            shade.removeFromSuperlayer()
            card.layer.addSublayer(shade)
            titleLabel.font = AlbumCell.font(15, .semibold)
            titleLabel.textColor = .white
            titleLabel.numberOfLines = 2
            let limit = max(40, (titleLabel.font.lineHeight * 2).rounded(.up))
            let titleHeight = min(limit, titleLabel.sizeThatFits(CGSize(width: bounds.width - 20, height: limit)).height)
            titleLabel.frame = CGRect(x: 10, y: bounds.height - titleHeight - 9, width: bounds.width - 20, height: titleHeight)
            contentView.bringSubviewToFront(titleLabel)
        case .row:
            contentView.layer.shadowOpacity = 0
            titleLabel.layer.shadowOpacity = 0
            let side = bounds.height - 16
            placeCard(CGRect(x: 0, y: 8, width: side, height: side))
            setCardCorner(16)
            shade.isHidden = true
            separator.isHidden = false
            separator.frame = CGRect(x: 0, y: bounds.height - 0.5, width: bounds.width, height: 0.5)
            if isFolder {
                card.backgroundColor = .systemGray6
                coverView.isHidden = true
                let gap: CGFloat = 2
                let tileSide = (side - gap) / 2
                for (index, tile) in tiles.enumerated() {
                    tile.isHidden = false
                    tile.layer.cornerRadius = 0
                    let column = CGFloat(index % 2), row = CGFloat(index / 2)
                    tile.frame = CGRect(x: column * (tileSide + gap), y: row * (tileSide + gap), width: tileSide, height: tileSide)
                }
            } else {
                // 바탕은 사진 쪽에 (카드 바탕이면 앨범을 닫을 때 줄어드는 카드 밑에 흰 띠로 보임)
                card.backgroundColor = .clear
                coverView.backgroundColor = .systemGray5
                coverView.isHidden = false
                coverView.frame = CGRect(x: 0, y: 0, width: side, height: side)
                for tile in tiles {
                    tile.isHidden = true
                }
                placeholder.frame = CGRect(x: side / 2 - 16, y: side / 2 - 14, width: 32, height: 28)
            }
            let textX = side + 14
            titleLabel.numberOfLines = 1
            titleLabel.font = AlbumCell.font(17)
            countLabel.font = AlbumCell.font(15)
            titleLabel.textColor = .label
            let rowTitle = max(24, titleLabel.font.lineHeight.rounded(.up))
            titleLabel.frame = CGRect(x: textX, y: bounds.midY - rowTitle, width: bounds.width - textX, height: rowTitle)
            countIcon.isHidden = !isFolder
            countLabel.isHidden = false
            var countX = textX
            if isFolder {
                countIcon.frame = CGRect(x: textX, y: bounds.midY + 3, width: 18, height: 16)
                countX += 24
            }
            countLabel.frame = CGRect(x: countX, y: bounds.midY, width: bounds.width - countX,
                                      height: max(22, countLabel.font.lineHeight.rounded(.up)))
        }
    }
}

final class SectionHeaderView: UICollectionReusableView {
    static let reuse = "SectionHeaderView"

    let label = UILabel()
    let detail = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = AlbumCell.font(22, .bold)
        label.adjustsFontForContentSizeCategory = true
        label.translatesAutoresizingMaskIntoConstraints = false
        detail.font = AlbumCell.font(13)
        detail.adjustsFontForContentSizeCategory = true
        detail.textColor = .secondaryLabel
        detail.textAlignment = .right
        detail.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        addSubview(detail)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor),
            detail.firstBaselineAnchor.constraint(equalTo: label.firstBaselineAnchor),
            detail.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 8),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// 앨범 화면. 사진 앱에서 만든 앨범·폴더를 그 구조와 순서 그대로 보여 주고,
/// 맨 위에 자동 분류 앨범(카메라·스크린샷·저장한 앱별…)을 따로 보여 줌.
/// 세 가지로 쓰임: 앨범 탭 첫 화면(.top), 폴더 안(.folder), 숨긴 앨범 탭(.hidden — Face ID 로 열림)
final class FoldersViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate,
                                   UICollectionViewDragDelegate, UICollectionViewDropDelegate {
    enum Mode: Equatable {
        case top
        case folder(String)   // "list:…"
        case hidden
    }

    private struct Group {
        var title: String
        var folders: [Folder]
        var isAuto: Bool
    }

    /// 다른 쓰임(앨범 고르기, 사진 정리 앱)에서 바꾸는 설정. 기본값은 갤러리 앱 그대로
    struct Options {
        var showsAuto = true
        /// 갤러리의 '숨긴 앨범'(앱 안에서만 숨김) 메뉴
        var showsHiddenFeature = true
        var showsClassifierMenu = true
        var title: String?
        /// 맨 위에 얹는 화면 (첫 화면만)
        var topHeader: UIViewController?
        /// 꾹 누른 메뉴에 더할 것
        var extraMenu: ((Folder) -> [UIMenuElement])?
        /// 있으면 '앨범 고르기': 앨범을 누르면 열지 않고 이걸 부름 (폴더는 들어감)
        var onPick: ((Folder) -> Void)?
        /// 고르기에서 + 로 새 앨범 만들기
        var onPickCreate: ((_ name: String, _ container: String) -> Void)?
        /// 고르기에서 뺄 앨범 (사진 앱 앨범 id)
        var pickExcludeAlbumID: String?
        /// 새 앨범 화면에 보여 줄 사진 (고른 사진 중 하나)
        var pickPreview: PHAsset?
        /// 첫 화면 '나의 앨범' 위에 더 보여 줄 칸 (제목, 그 칸의 앨범·폴더 id). 가상 앨범(숨김 목록)용
        var extraTopGroups: (() -> [(title: String, ids: [String])])?
        /// 위 칸에 이미 나와서 '나의 앨범'과 폴더 안에서는 뺄 앨범 id
        var excludedIDs: (() -> Set<String>)?
    }
    /// 새로 만드는 화면의 기본 설정 (사진 정리 앱이 바꿔 둠)
    static var defaultOptions = Options()
    var options = FoldersViewController.defaultOptions
    private var isPicking: Bool { options.onPick != nil }
    private var headerHeight: CGFloat = 0
    /// 이름순 등으로 보는 중이라 순서 바꾸기를 못 받은 끌기인지
    private var refusedBySort = false

    private let mode: Mode
    private var collectionView: UICollectionView!
    private var groups: [Group] = []
    private var lastSignature: [String] = []
    private var listMode = Prefs.albumListMode
    private let messageView = UIView()
    private let messageLabel = UILabel()
    private let messageButton = UIButton(type: .system)
    private var messageAction: (() -> Void)?
    private var warnedLimited = false
    private var thumbSize = CGSize(width: 500, height: 500)
    /// 화면 전환(확대 전환 포함) 중인지. 이때 온 변경은 끝난 뒤에 반영
    private var transitioning = false
    private var reloadPending = false

    // 숨긴 앨범 탭 잠금
    private var unlocked = false
    private var authenticating = false

    init(mode: Mode = .top) {
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 이 화면이 보여 주는 사진 앱 폴더 ("top" 또는 "list:…")
    private var container: String {
        if case .folder(let id) = mode { return id }
        return Snapshot.top
    }

    private var isLocked: Bool { mode == .hidden && !unlocked }

    override func viewDidLoad() {
        super.viewDidLoad()
        restoreBarItemsOnReturn()
        view.backgroundColor = .systemBackground
        // 순정 iOS 27 모음처럼: 탭 첫 화면(앨범·숨긴 앨범)은 왼쪽 큰 제목, 폴더 안은 작은 제목
        switch mode {
        case .top:
            navigationItem.title = options.title ?? "앨범"
        case .folder(let id):
            navigationItem.title = Library.shared.snapshot.nodes[id]?.title ?? "폴더"
        case .hidden:
            navigationItem.title = "숨긴 앨범"
        }

        updateTitleMode()

        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: makeLayout())
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // 순정 '앨범' 화면처럼 흰 바탕
        collectionView.backgroundColor = .systemBackground
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        // 꾹 눌러 끌면 순서 바꾸기 (폴더 위에 놓으면 폴더에 넣기)
        collectionView.dragDelegate = self
        collectionView.dropDelegate = self
        collectionView.dragInteractionEnabled = !isPicking
        collectionView.register(AlbumCell.self, forCellWithReuseIdentifier: AlbumCell.reuse)
        collectionView.register(SectionHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                withReuseIdentifier: SectionHeaderView.reuse)
        view.addSubview(collectionView)
        if mode == .top, let header = options.topHeader {
            addChild(header)
            header.view.backgroundColor = .clear
            collectionView.addSubview(header.view)
            header.didMove(toParent: self)
        }
        // 큰 제목이 스크롤을 따라 접히게
        setContentScrollView(collectionView)

        setUpMessageView()
        refreshMenu()

        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged), name: Library.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(textSizeChanged),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
        if mode == .hidden {
            NotificationCenter.default.addObserver(self, selector: #selector(lock),
                                                   name: UIApplication.didEnterBackgroundNotification, object: nil)
        }
        reload(force: true)
    }

    private var titleInBar = false
    private var titleFills = false
    /// 제목을 막대에 넣기 전에 왼쪽에 있던 단추들
    private var ownLeftItems: [UIBarButtonItem]?
    /// 창이 화면 폭을 꽉 채움 (왼쪽 위에 창 조절 단추가 없음)
    private var fillsScreen: Bool {
        guard let window = view.window, let screen = window.windowScene?.screen else { return titleFills }
        return window.bounds.width > screen.bounds.width - 1 && window.bounds.height > screen.bounds.height - 1
    }

    /// 순정 아이패드 모음: 큰 제목이 막대 안 왼쪽에 (좁은 창에서는 창 단추 옆). 아이폰은 막대 아래 큰 제목
    private func updateTitleMode() {
        let large = (mode == .top || mode == .hidden) && !isPicking
        var inBar = false
        if #available(iOS 26.0, *), large, mode == .top, navigationController?.viewControllers.first === self,
           traitCollection.userInterfaceIdiom == .pad { inBar = true }
        let display: UINavigationItem.LargeTitleDisplayMode = large && !inBar ? .always : .never
        if navigationItem.largeTitleDisplayMode != display { navigationItem.largeTitleDisplayMode = display }
        // 순정 아이패드: 폴더 이름은 뒤로 단추 바로 옆 (가운데 두면 탭 막대를 피해 둘째 줄로 내려감)
        let beside = !large && !isPicking && traitCollection.isWide && traitCollection.userInterfaceIdiom == .pad
        navigationItem.style = beside ? .browser : .navigator
        guard inBar != titleInBar || (inBar && titleFills != fillsScreen) else { return }
        titleInBar = inBar
        titleFills = fillsScreen
        // 작은 제목은 비움 (빈 titleView 를 넣으면 탭 막대를 피해 막대가 두 줄이 됨)
        let name = options.title ?? "앨범"
        navigationItem.title = inBar ? nil : name
        navigationItem.backButtonTitle = inBar ? name : nil
        navigationItem.backButtonDisplayMode = inBar ? .minimal : .default
        if #available(iOS 26.0, *), inBar {
            let label = UILabel()
            label.text = name
            label.font = .systemFont(ofSize: 34, weight: .bold)
            label.accessibilityTraits = .header
            label.sizeToFit()
            // 막대가 주는 여백에 더해 제목이 20pt 자리에 오게 (창 단추가 있으면 바로 옆 78pt)
            let lead: CGFloat = fillsScreen ? 9 : 0
            let holder = UIView(frame: CGRect(x: 0, y: 0, width: label.bounds.width + lead, height: label.bounds.height))
            label.frame.origin.x = lead
            holder.addSubview(label)
            holder.widthAnchor.constraint(equalToConstant: holder.bounds.width).isActive = true
            holder.heightAnchor.constraint(equalToConstant: holder.bounds.height).isActive = true
            let item = UIBarButtonItem(customView: holder)
            item.hidesSharedBackground = true
            // 쓰는 앱이 왼쪽에 둔 단추(사진 정리의 설정)는 제목 옆에 그대로
            if ownLeftItems == nil { ownLeftItems = navigationItem.leftBarButtonItems ?? [] }
            navigationItem.leftBarButtonItems = [item] + (ownLeftItems ?? [])
        } else {
            navigationItem.leftBarButtonItems = ownLeftItems
            ownLeftItems = nil
        }
        // 큰 제목 자리가 생기거나 없어지므로 맨 위에 있었으면 맨 위에 그대로
        guard let collectionView, collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 1 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let collectionView = self.collectionView, !collectionView.isDragging else { return }
            self.view.layoutIfNeeded()
            collectionView.contentOffset.y = -collectionView.adjustedContentInset.top
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        guard previous?.horizontalSizeClass != traitCollection.horizontalSizeClass else { return }
        updateTitleMode()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateTitleMode()
        navigationController?.setNavigationBarHidden(false, animated: animated)
        navigationController?.setToolbarHidden(true, animated: animated)
        // 앨범 화면이 카드로 줄어들며 닫히는 중에는 다시 그리지 않음 (전환이 잡고 있는 카드가 바뀌거나 다시 배치되면
        // 끝에서 카드가 커졌다가 덜컥 돌아옴). 전환이 끝나면 그때 반영
        if holdReloadsDuringTransition() {
            reloadPending = true
        } else {
            reload(force: false)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        _ = holdReloadsDuringTransition()
    }

    /// 화면 전환이 진행 중이면 끝날 때까지 보관함 변경 반영을 미룸. 미루기 시작했으면 true
    private func holdReloadsDuringTransition() -> Bool {
        guard let coordinator = transitionCoordinator else { return false }
        transitioning = true
        let queued = coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self else { return }
            self.transitioning = false
            if self.reloadPending {
                self.reloadPending = false
                self.reload(force: false)
            }
        }
        // 전환에 끼워 넣지 못했으면 끝났다는 알림이 안 오므로 미루지 않음 (안 그러면 계속 미뤄진 채로 남음)
        if !queued {
            transitioning = false
            return false
        }
        return true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 아래 막대는 숨기고 탭 막대는 보이게 (어긋난 채로 남지 않게. 맞으면 건드리지 않음)
        navigationController?.ensureBrowsingBars(of: self)
        if isLocked { authenticate() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if titleInBar, titleFills != fillsScreen { updateTitleMode() }
        let side = max(120, view.bounds.width / 2) * traitCollection.displayScale
        thumbSize = CGSize(width: side, height: side)
        layoutTopHeader()
        updateCompactTitle()
    }

    /// 맨 위에 얹은 화면의 높이가 바뀌었을 수 있음 (그 화면이 부름)
    func topHeaderChanged() {
        view.setNeedsLayout()
    }

    /// 기기 글자 크기가 바뀜: 위에 얹은 화면의 높이를 다시 잼
    @objc private func textSizeChanged() {
        DispatchQueue.main.async { [weak self] in self?.topHeaderChanged() }
    }

    private func layoutTopHeader() {
        guard mode == .top, let header = options.topHeader?.view else { return }
        let width = collectionView.bounds.width
        guard width > 0 else { return }
        let height = ceil(header.systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                                                         withHorizontalFittingPriority: .required,
                                                         verticalFittingPriority: .fittingSizeLevel).height)
        if abs(height - headerHeight) > 0.5 {
            let atTop = collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 1
            // 여백만 먼저 늘면 내려간 것으로 보고 큰 제목이 접히므로, 갈 자리를 미리 셈해 둠
            let top = collectionView.contentOffset.y - (height - headerHeight)
            collectionView.contentInset.top += height - headerHeight
            headerHeight = height
            if atTop {
                collectionView.contentOffset.y = top
                // 큰 제목이 다시 펴지며 iOS 가 그 높이만큼 더 밀어내므로 한 번 더 맞춤
                collectionView.contentOffset.y = -collectionView.adjustedContentInset.top
            }
        }
        header.frame = CGRect(x: 0, y: -headerHeight, width: width, height: headerHeight)
    }

    // MARK: - 가로 화면 큰 제목
    // iOS 는 화면 높이가 낮으면(가로 아이폰) 큰 제목을 작은 가운데 제목으로 바꿔 버림.
    // 순정 '모음'은 가로에서도 왼쪽 큰 제목이라, 그때만 우리가 직접 그림 (스크롤을 따라 같이 올라감)

    private let compactTitle = UILabel()
    private var compactTitleShown = false
    private static let compactTitleHeight: CGFloat = 52

    private func updateCompactTitle() {
        let wantsLarge = navigationItem.largeTitleDisplayMode == .always
        let show = wantsLarge && traitCollection.verticalSizeClass == .compact
        if show != compactTitleShown {
            compactTitleShown = show
            if show {
                compactTitle.text = navigationItem.title
                compactTitle.font = .systemFont(ofSize: 34, weight: .bold)
                collectionView.addSubview(compactTitle)
                collectionView.contentInset.top += Self.compactTitleHeight
                // 가운데 작은 제목은 숨김 (큰 제목이 대신함)
                navigationItem.titleView = UIView()
                collectionView.contentOffset.y = -collectionView.adjustedContentInset.top
            } else {
                compactTitle.removeFromSuperview()
                collectionView.contentInset.top -= Self.compactTitleHeight
                navigationItem.titleView = nil
            }
        }
        guard show else { return }
        compactTitle.text = navigationItem.title
        // 목록 위에 얹은 머리 부분(스위치 등)이 있으면 그 위에
        compactTitle.frame = CGRect(x: view.safeAreaInsets.left + 16, y: -headerHeight - Self.compactTitleHeight + 2,
                                    width: max(0, collectionView.bounds.width - view.safeAreaInsets.left - 32),
                                    height: Self.compactTitleHeight - 8)
    }

    // MARK: - 배치 (순정 사진 앱: 두 칸 큰 카드, 또는 목록)

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            // 순정 iOS 27: 양옆 16, 카드 사이 8. 자동 분류 줄은 모음의 앨범 줄처럼 한 화면에 3칸 (약 115pt)
            let pad = environment.traitCollection.userInterfaceIdiom == .pad
            let regular = environment.traitCollection.horizontalSizeClass == .regular
            // 순정 아이패드: 탭 막대가 아래로 내려온 중간 폭 창(638pt)도 넓은 배치, 좁은 창(375pt)만 아이폰 배치
            let wide = pad ? environment.container.effectiveContentSize.width > 500 : regular
            // 순정 아이패드: 양옆 20, 사이 10
            let inset: CGFloat = wide ? 20 : 16
            let gap: CGFloat = wide ? 10 : 8
            let width = environment.container.effectiveContentSize.width
            // 카드 크기는 세로 화면 너비로 셈 (순정: 가로로 돌려도 카드 크기는 그대로, 한 줄에 더 많이)
            let screen = self?.view.window?.windowScene?.screen.bounds.size ?? environment.container.contentSize
            let portraitWidth = min(width, min(screen.width, screen.height))
            // 아이패드(넓은 화면): 순정처럼 줄 카드는 140pt 이상, 앨범 격자는 188pt 이상으로 한 줄에 꼭 맞게
            func fitted(_ target: CGFloat) -> CGFloat {
                let count = max(2, Int((width - inset * 2 + gap) / (target + gap)))
                return floor((width - inset * 2 - gap * CGFloat(count - 1)) / CGFloat(count))
            }
            let cardSide = wide ? fitted(140) : max(80, floor((portraitWidth - inset * 2 - gap * 2) / 3))
            let auto = self?.groups.indices.contains(index) == true && self?.groups[index].isAuto == true
            let list = self?.listMode ?? false

            let section: NSCollectionLayoutSection
            if self?.isPicking == true {
                // 순정 '앨범에 추가': 세 칸 (양옆 24, 사이 11)
                let margin: CGFloat = 24, space: CGFloat = 11
                let count = regular ? max(3, Int((width - margin * 2 + space) / (130 + space))) : 3
                let side = floor((width - margin * 2 - space * CGFloat(count - 1)) / CGFloat(count))
                let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(side),
                                                                                     heightDimension: .absolute(side)))
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1),
                                                                                                  heightDimension: .absolute(side)),
                                                               subitems: [item])
                group.interItemSpacing = .fixed(space)
                let pickSection = NSCollectionLayoutSection(group: group)
                pickSection.interGroupSpacing = space
                pickSection.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: margin, bottom: 24, trailing: margin)
                return pickSection
            } else if auto {
                // 자동 분류: 옆으로 넘기는 작은 카드
                let side = cardSide
                let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(side),
                                                                                     heightDimension: .absolute(side)))
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(side),
                                                                                                  heightDimension: .absolute(side)),
                                                               subitems: [item])
                section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = gap
                section.orthogonalScrollingBehavior = .continuous
                section.contentInsets = NSDirectionalEdgeInsets(top: pad ? 1.5 : 4, leading: inset, bottom: wide ? 25 : 22, trailing: inset)
            } else if list {
                let height: CGFloat = 100
                let rowWidth = max(100, width - inset * 2)
                let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(rowWidth),
                                                                                     heightDimension: .absolute(height)))
                let group = NSCollectionLayoutGroup.vertical(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(rowWidth),
                                                                                                heightDimension: .absolute(height)),
                                                             subitems: [item])
                section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: inset, bottom: 24, trailing: inset)
            } else {
                // 순정 iOS 27 '앨범' 화면: 두 칸 (양옆 16, 사이 8 — iPhone 14 Pro 에서 약 176pt)
                let side = wide ? fitted(188) : max(80, floor((portraitWidth - inset * 2 - gap) / 2))
                let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(side),
                                                                                     heightDimension: .absolute(side)))
                let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(side))
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitems: [item])
                group.interItemSpacing = .fixed(gap)
                section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = gap
                section.contentInsets = NSDirectionalEdgeInsets(top: pad ? 1.5 : 4, leading: inset, bottom: 24, trailing: inset)
            }
            let titled = self?.groups.indices.contains(index) == true && self?.groups[index].title.isEmpty == false
            if titled {
                let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(pad && index == 0 ? 45.5 : 40))
                section.boundarySupplementaryItems = [
                    NSCollectionLayoutBoundarySupplementaryItem(layoutSize: headerSize,
                                                                elementKind: UICollectionView.elementKindSectionHeader,
                                                                alignment: .top),
                ]
            } else {
                section.contentInsets.top = 16
            }
            return section
        }
    }

    // MARK: - 안내 화면 (권한 · 잠금)

    private func setUpMessageView() {
        messageView.backgroundColor = .systemGroupedBackground
        messageView.frame = view.bounds
        messageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        messageView.isHidden = true
        view.addSubview(messageView)

        messageLabel.numberOfLines = 0
        messageLabel.textAlignment = .center
        messageLabel.textColor = .secondaryLabel
        messageLabel.font = .systemFont(ofSize: 16)
        messageButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        messageButton.addTarget(self, action: #selector(messageButtonTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [messageLabel, messageButton])
        stack.axis = .vertical
        stack.spacing = 18
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        messageView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: messageView.centerYAnchor),
            // 안전 영역 기준 (아이패드 사이드바를 뺀 자리 가운데)
            stack.leadingAnchor.constraint(equalTo: messageView.safeAreaLayoutGuide.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: messageView.safeAreaLayoutGuide.trailingAnchor, constant: -32),
        ])
    }

    private func showMessage(_ text: String, button: String?, action: (() -> Void)?) {
        messageLabel.text = text
        messageButton.setTitle(button, for: .normal)
        messageButton.isHidden = button == nil
        messageAction = action
        messageView.isHidden = false
        view.bringSubviewToFront(messageView)
    }

    @objc private func messageButtonTapped() {
        messageAction?()
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - 숨긴 앨범 잠금

    /// 앱이 뒤로 가면 숨긴 앨범 화면을 닫음 (다시 들어올 때 또 인증)
    @objc func lock() {
        guard mode == .hidden, unlocked else { return }
        unlocked = false
        if let nav = navigationController, let index = nav.viewControllers.firstIndex(of: self), index > 0 {
            // 숨긴 앨범에서 띄운 슬라이드쇼·시트도 같이 닫음
            if nav.presentedViewController != nil { nav.dismiss(animated: false) }
            nav.popToViewController(nav.viewControllers[index - 1], animated: false)
        }
        if isViewLoaded { reload(force: true) }
    }

    /// 숨긴 앨범이 열려 있는지 (앱 전환 화면에서 가릴지 정함)
    var showsUnlockedHidden: Bool { mode == .hidden && unlocked }

    /// 숨긴 앨범 화면을 벗어나면 (뒤로·다른 탭) 그 안에서 연 화면까지 닫고 다시 잠금
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard mode == .hidden, let nav = navigationController else { return }
        // 이 화면 위에 앨범을 연 경우가 아니면 (다른 탭으로 감)
        if nav.topViewController === self || tabBarController?.selectedViewController !== nav { lock() }
    }

    private func authenticate() {
        guard isLocked, !authenticating else { return }
        authenticating = true
        // 순정 '가려진 항목' 잠금과 같은 문구·흐름 (취소하면 잠긴 화면에 그대로 머묾)
        Auth.verify(reason: "‘숨긴 앨범’ 보기") { [weak self] ok in
            guard let self else { return }
            self.authenticating = false
            if ok {
                self.unlocked = true
                self.reload(force: true)
            }
        }
    }

    // MARK: - 데이터

    @objc private func libraryChanged() {
        if transitioning {
            reloadPending = true
            return
        }
        reload(force: false)
    }

    private func photoCount(_ folder: Folder, _ snapshot: Snapshot) -> Int {
        if folder.isGroup {
            var total = 0
            for album in snapshot.albums(under: folder.id, skipping: Prefs.hiddenAlbums) {
                total += snapshot.items[album.id]?.count ?? 0
            }
            return total
        }
        return snapshot.items[folder.id]?.count ?? 0
    }

    private func newestDate(_ folder: Folder, _ snapshot: Snapshot) -> Date {
        if folder.isGroup {
            var newest = Date.distantPast
            for album in snapshot.albums(under: folder.id, skipping: Prefs.hiddenAlbums) {
                if let date = snapshot.items[album.id]?.first?.creationDate, date > newest { newest = date }
            }
            return newest
        }
        return snapshot.items[folder.id]?.first?.creationDate ?? .distantPast
    }

    /// 정렬 0: 사용자 설정 순(사진 앱 순서 그대로)
    private func sorted(_ list: [Folder], _ snapshot: Snapshot) -> [Folder] {
        switch Prefs.albumSort {
        case 1:
            return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case 2:
            return list.sorted { a, b in
                let ca = self.photoCount(a, snapshot)
                let cb = self.photoCount(b, snapshot)
                if ca != cb { return ca > cb }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
        case 3:
            return list.sorted { self.newestDate($0, snapshot) > self.newestDate($1, snapshot) }
        default:
            return list
        }
    }

    private func excludedFromPick(_ folder: Folder) -> Bool {
        isPicking && folder.albumID != nil && folder.albumID == options.pickExcludeAlbumID
    }

    private func currentGroups(_ snapshot: Snapshot) -> [Group] {
        let hidden = Prefs.hiddenAlbums
        let excluded = options.excludedIDs?() ?? []
        func nodes(in container: String) -> [Folder] {
            (snapshot.children[container] ?? []).compactMap { snapshot.nodes[$0] }.filter { folder in
                if excluded.isEmpty { return true }
                if excluded.contains(folder.id) { return false }
                // 안의 앨범이 모두 빠지는 폴더도 뺌 (원래 빈 폴더는 그대로)
                guard folder.isGroup else { return true }
                let inside = snapshot.albums(under: folder.id)
                return inside.isEmpty || !inside.allSatisfy { excluded.contains($0.id) }
            }
        }
        switch mode {
        case .top:
            let auto = options.showsAuto && !isPicking && Library.shared.autoClassify ? snapshot.autoFolders.filter { !hidden.contains($0.id) } : []
            let mine = sorted(nodes(in: Snapshot.top).filter { !hidden.contains($0.id) && !excludedFromPick($0) }, snapshot)
            var result: [Group] = []
            if !auto.isEmpty { result.append(Group(title: "자동 분류", folders: auto, isAuto: true)) }
            for extra in options.extraTopGroups?() ?? [] {
                let folders = extra.ids.compactMap { snapshot.nodes[$0] }
                if !folders.isEmpty { result.append(Group(title: extra.title, folders: folders, isAuto: false)) }
            }
            result.append(Group(title: isPicking ? "" : "나의 앨범", folders: mine, isAuto: false))
            return result
        case .folder(let id):
            let mine = sorted(nodes(in: id).filter { !hidden.contains($0.id) && !excludedFromPick($0) }, snapshot)
            return [Group(title: "", folders: mine, isAuto: false)]
        case .hidden:
            var list = snapshot.autoFolders.filter { hidden.contains($0.id) }
            list.append(contentsOf: snapshot.nodes.values.filter { hidden.contains($0.id) }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
            list = sorted(list, snapshot)
            return [Group(title: "", folders: list, isAuto: false)]
        }
    }

    /// 앨범이면 대표 사진 1장, 폴더면 안의 앨범 대표 사진 최대 4장
    private func covers(_ folder: Folder, _ snapshot: Snapshot) -> [PHAsset] {
        if folder.isGroup {
            var result: [PHAsset] = []
            // 열었을 때 안 보이는 앨범(숨김 목록)은 카드에도 안 나오게
            let excluded = options.excludedIDs?() ?? []
            for album in snapshot.albums(under: folder.id, skipping: excluded.union(Prefs.hiddenAlbums)) {
                if let cover = snapshot.cover(album.id) { result.append(cover) }
                if result.count == 4 { break }
            }
            return result
        }
        if let cover = snapshot.cover(folder.id) { return [cover] }
        return []
    }

    private func countText(_ folder: Folder, _ snapshot: Snapshot) -> String {
        if folder.isGroup {
            let excluded = (options.excludedIDs?() ?? []).union(Prefs.hiddenAlbums)
            return String(snapshot.children[folder.id]?.filter { !excluded.contains($0) }.count ?? 0)
        }
        // 켤 때의 임시 목록(자동 분류)은 장수를 모름: 전체 목록이 온 뒤에 (틀린 숫자를 보이지 않게)
        if snapshot.isProvisional(folder.id) { return "" }
        return String(snapshot.items[folder.id]?.count ?? 0)
    }

    private func signature(_ groups: [Group], _ snapshot: Snapshot) -> [String] {
        var result: [String] = []
        for group in groups {
            result.append("#" + group.title)
            for folder in group.folders {
                let ids = covers(folder, snapshot).map { $0.localIdentifier }.joined(separator: ",")
                result.append([folder.id, folder.title, ids].joined(separator: "|"))
            }
        }
        return result
    }

    private var menuShown = false
    private var reloadAfterMenu: Bool?

    private func reload(force: Bool) {
        guard isViewLoaded else { return }
        let library = Library.shared
        let snapshot = library.snapshot

        if case .folder(let id) = mode, snapshot.loaded {
            guard let node = snapshot.nodes[id] else {
                // 폴더가 없어짐 (켤 때의 목록도 사진 앱 구조는 진짜라 그대로 판단)
                if navigationController?.topViewController === self {
                    navigationController?.popViewController(animated: true)
                }
                return
            }
            navigationItem.title = node.title
        }

        if isLocked {
            groups = []
            lastSignature = []
            collectionView.reloadData()
            collectionView.isHidden = true
            navigationItem.rightBarButtonItems = nil
            showMessage("이 앨범을 보려면 Face ID를 사용하거나 암호를 입력하십시오.", button: "앨범 보기") { [weak self] in
                self?.authenticate()
            }
            return
        }
        // 꾹 눌러 뜬 메뉴가 열려 있거나 닫히는 중이면 다 닫힌 뒤에. 중간에 다시 그리면 메뉴가 엉뚱한 카드로 돌아가 그 앨범이 잠깐 사라져 보임
        if menuShown {
            reloadAfterMenu = (reloadAfterMenu ?? false) || force
            return
        }
        collectionView.isHidden = false
        if navigationItem.rightBarButtonItems == nil { refreshMenu() }

        switch library.status {
        case .denied, .restricted:
            showMessage("사진을 앨범으로 나눠 보여 주려면 사진 접근 권한이 필요해요.\n설정 › 사진에서 '전체 접근'을 골라 주세요.",
                        button: "설정 열기") { [weak self] in self?.openSettings() }
        case .notDetermined:
            // iOS 가 묻는 창이 떠 있는 동안은 아무 말도 하지 않음 (순정)
            showMessage("", button: nil, action: nil)
        default:
            messageView.isHidden = true
        }

        if mode == .top && library.status == .limited && !warnedLimited && presentedViewController == nil && view.window != nil {
            warnedLimited = true
            let alert = UIAlertController(title: "일부 사진만 허용됨",
                                          message: "지금은 고른 사진만 보여요. 전부 앨범으로 나눠 보려면 설정 › 사진에서 '전체 접근'으로 바꿔 주세요.",
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "나중에", style: .cancel))
            alert.addAction(UIAlertAction(title: "설정 열기", style: .default) { [weak self] _ in self?.openSettings() })
            present(alert, animated: true)
        }

        let newGroups = snapshot.loaded ? currentGroups(snapshot) : []
        // 구성과 대표 사진이 그대로면 다시 그리지 않음 (분류 도중 표지가 깜빡이지 않게)
        let newSignature = signature(newGroups, snapshot)
        let sameShape = !force && newSignature == lastSignature
        groups = newGroups
        lastSignature = newSignature
        // 숨긴 앨범·폴더 안이 비면 가운데에 안내 (제목 없는 칸이라 머리글 안내가 안 보임)
        if mode != .top || isPicking, snapshot.loaded, messageView.isHidden, newGroups.allSatisfy({ $0.folders.isEmpty }) {
            let empty = UILabel()
            empty.text = mode == .hidden ? "숨긴 앨범이 없어요" : (isPicking && !isVirtualContainer
                ? "고를 앨범이 없어요.\n오른쪽 위 + 로 만들 수 있어요." : "비어 있어요")
            empty.numberOfLines = 0
            empty.textColor = .secondaryLabel
            empty.font = .systemFont(ofSize: 17)
            empty.textAlignment = .center
            empty.translatesAutoresizingMaskIntoConstraints = false
            let holder = UIView()
            holder.addSubview(empty)
            NSLayoutConstraint.activate([
                empty.centerXAnchor.constraint(equalTo: holder.safeAreaLayoutGuide.centerXAnchor),
                empty.centerYAnchor.constraint(equalTo: holder.safeAreaLayoutGuide.centerYAnchor),
            ])
            collectionView.backgroundView = holder
        } else {
            collectionView.backgroundView = nil
        }
        if sameShape {
            refreshVisibleText()
        } else {
            collectionView.reloadData()
        }
    }

    private func folder(at indexPath: IndexPath) -> Folder? {
        guard indexPath.section < groups.count, indexPath.item < groups[indexPath.section].folders.count else { return nil }
        return groups[indexPath.section].folders[indexPath.item]
    }

    private func refreshVisibleText() {
        let kind = UICollectionView.elementKindSectionHeader
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
            if let header = collectionView.supplementaryView(forElementKind: kind, at: indexPath) as? SectionHeaderView {
                configure(header, section: indexPath.section)
            }
        }
        // 장수만 바꿈 (표지는 다시 받지 않음. 임시 목록에서 전체 목록으로 바뀔 때 숫자가 나타나게)
        let snapshot = Library.shared.snapshot
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard let folder = folder(at: indexPath),
                  let cell = collectionView.cellForItem(at: indexPath) as? AlbumCell else { continue }
            cell.setCountText(countText(folder, snapshot))
        }
    }

    private func configure(_ header: SectionHeaderView, section: Int) {
        guard section < groups.count else { return }
        let group = groups[section]
        let snapshot = Library.shared.snapshot
        header.label.text = group.title
        if group.isAuto && snapshot.pending > 0 {
            header.detail.text = "분류 중 \(snapshot.total - snapshot.pending) / \(snapshot.total)"
        } else if group.folders.isEmpty {
            switch mode {
            case .top: header.detail.text = "+ 로 앨범이나 폴더를 만들어요"
            case .folder: header.detail.text = "비어 있어요"
            case .hidden: header.detail.text = "숨긴 앨범이 없어요"
            }
        } else {
            header.detail.text = ""
        }
    }

    // MARK: - 격자

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        groups.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        groups[section].folders.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: AlbumCell.reuse, for: indexPath) as! AlbumCell
        let group = groups[indexPath.section]
        let folder = group.folders[indexPath.item]
        let snapshot = Library.shared.snapshot
        cell.style = isPicking ? .pick : ((listMode && !group.isAuto) ? .row : .card)
        cell.inShelf = group.isAuto
        cell.configure(title: folder.title, countText: countText(folder, snapshot), isFolder: folder.isGroup,
                       covers: covers(folder, snapshot), thumbSize: thumbSize)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: SectionHeaderView.reuse,
                                                                     for: indexPath) as! SectionHeaderView
        configure(header, section: indexPath.section)
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let folder = folder(at: indexPath) else { return }
        if isPicking, !folder.isGroup {
            options.onPick?(folder)
            return
        }
        let next: UIViewController
        if folder.isGroup {
            let inner = FoldersViewController(mode: .folder(folder.id))
            var inherited = options
            inherited.topHeader = nil
            inherited.title = nil
            inner.options = inherited
            next = inner
        } else {
            next = GridViewController(folder: folder)
        }
        // 꾹 누른 메뉴의 '사진 추가'·'슬라이드쇼'는 앨범을 연 뒤에 실행
        (next as? GridViewController)?.actionAfterOpening = pendingOpenAction
        pendingOpenAction = nil
        // 앨범은 카드에서 커지며 열림. 폴더는 순정처럼 오른쪽에서 밀려 들어옴 (순정 아이패드는 앨범도 밀려 들어옴)
        let pushes = folder.isGroup || (traitCollection.isWide && traitCollection.userInterfaceIdiom == .pad)
        if !pushes, #available(iOS 18.0, *) {
            let id = folder.id
            let options = UIViewController.Transition.ZoomOptions()
            // 여닫는 동안 뒤의 목록을 어둡고 흐리게 (순정 녹화와 맞춤)
            options.dimmingColor = UIColor.black.withAlphaComponent(0.78)
            options.dimmingVisualEffect = UIBlurEffect(style: .dark)
            // 카드(정사각형)를 앨범 화면 맨 위의 정사각형 표지에 맞춤. 닫힐 때 끝에서 크기가 덜컥 바뀌지 않게
            let grid = next as? GridViewController
            if let grid {
                options.alignmentRectProvider = { [weak grid] _ in
                    grid?.zoomCoverRect() ?? .zero
                }
                // 닫기는 오른쪽으로 쓸기(어디서든, 순정처럼) 또는 맨 위에서 아래로 끌기
                options.interactiveDismissShouldBegin = { [weak grid] context in
                    guard let grid else { return false }
                    return grid.allowsZoomDismiss(location: ZoomGesture.point(context.location),
                                                  velocity: ZoomGesture.point(context.velocity))
                }
            }
            next.preferredTransition = .zoom(options: options, sourceViewProvider: { [weak self] _ in
                self?.cardView(forFolderID: id)
            })
        }
        navigationController?.pushViewController(next, animated: true)
    }

    private func indexPath(forFolderID id: String) -> IndexPath? {
        for (section, group) in groups.enumerated() {
            if let item = group.folders.firstIndex(where: { $0.id == id }) { return IndexPath(item: item, section: section) }
        }
        return nil
    }

    /// 확대 전환이 시작하고 돌아올 자리 (그 앨범 카드)
    private func cardView(forFolderID id: String) -> UIView? {
        for (section, group) in groups.enumerated() {
            if let item = group.folders.firstIndex(where: { $0.id == id }) {
                return (collectionView.cellForItem(at: IndexPath(item: item, section: section)) as? AlbumCell)?.cardView
            }
        }
        return nil
    }

    private func liftPreview(at indexPath: IndexPath) -> UITargetedPreview? {
        guard let cell = collectionView.cellForItem(at: indexPath) as? AlbumCell else { return nil }
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = cell.liftPath
        return UITargetedPreview(view: cell.contentView, parameters: parameters)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
                        highlightPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        liftPreview(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
                        dismissalPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        liftPreview(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, dragPreviewParametersForItemAt indexPath: IndexPath) -> UIDragPreviewParameters? {
        guard let cell = collectionView.cellForItem(at: indexPath) as? AlbumCell else { return nil }
        let parameters = UIDragPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = cell.liftPath
        return parameters
    }

    func collectionView(_ collectionView: UICollectionView, dropPreviewParametersForItemAt indexPath: IndexPath) -> UIDragPreviewParameters? {
        guard let cell = collectionView.cellForItem(at: indexPath) as? AlbumCell else { return nil }
        let parameters = UIDragPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = cell.liftPath
        return parameters
    }

    // MARK: - 꾹 눌렀을 때 메뉴

    func collectionView(_ collectionView: UICollectionView, willDisplayContextMenu configuration: UIContextMenuConfiguration,
                        animator: (any UIContextMenuInteractionAnimating)?) {
        menuShown = true
    }

    func collectionView(_ collectionView: UICollectionView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration,
                        animator: (any UIContextMenuInteractionAnimating)?) {
        let finish = { [weak self] in
            guard let self else { return }
            self.menuShown = false
            if let force = self.reloadAfterMenu {
                self.reloadAfterMenu = nil
                self.reload(force: force)
            }
        }
        if let animator { animator.addCompletion(finish) } else { finish() }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard !isPicking, let indexPath = indexPaths.first, let folder = folder(at: indexPath) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            return UIMenu(children: self.menuElements(for: folder))
        }
    }

    /// 순정 iOS 27 의 앨범 카드 메뉴 짜임: [이름 · 사진 추가] / [슬라이드쇼 · 삭제] / 우리 앱만의 [폴더로 이동 · 숨기기]
    private func menuElements(for folder: Folder) -> [UIMenuElement] {
        // 맥: 맨 위에 '새 창에서 열기'
        if let newWindow = WindowOpener.action(for: folder.id) {
            return [UIMenu(options: .displayInline, children: [newWindow])] + baseMenuElements(for: folder)
        }
        return baseMenuElements(for: folder)
    }

    private func baseMenuElements(for folder: Folder) -> [UIMenuElement] {
        if folder.isVirtual {
            // 숨김 목록 앨범·폴더: 보통 앨범과 같은 메뉴. 실제 일은 사진 정리 앱이 함
            return virtualMenuElements(for: folder)
        }
        var elements: [UIMenuElement] = []
        let snapshot = Library.shared.snapshot
        var top: [UIMenuElement] = []
        var middle: [UIMenuElement] = []

        if !folder.isAuto {
            top.append(UIAction(title: folder.isGroup ? "폴더 이름 변경" : "앨범 이름 변경", image: UIImage(systemName: "pencil")) { [weak self] _ in
                self?.promptText(title: "이름 변경", initial: folder.title, placeholder: "이름", confirm: "저장") { name in
                    Library.shared.rename(folder.id, to: name)
                }
            })
        }
        if !folder.isGroup {
            if !folder.isAuto, folder.albumID != nil {
                top.append(UIAction(title: "사진 추가", image: UIImage(systemName: "plus")) { [weak self] _ in
                    self?.open(folder.id, then: .addPhotos)
                })
            }
            middle.append(UIAction(title: "슬라이드쇼 시작", image: UIImage(systemName: "play.rectangle")) { [weak self] _ in
                self?.open(folder.id, then: .slideshow)
            })
        }
        if !folder.isAuto {
            middle.append(UIAction(title: folder.isGroup ? "폴더 삭제" : "앨범 삭제", image: UIImage(systemName: "trash"),
                                   attributes: .destructive) { [weak self] _ in
                self?.deleteCollection(folder)
            })
        }

        if !folder.isAuto {

            // 폴더로 이동 ▸ (사진 앱의 폴더 목록)
            var targets: [UIMenuElement] = []
            let parent = snapshot.children.first { $0.value.contains(folder.id) }?.key
            if let parent, parent != Snapshot.top {
                targets.append(UIAction(title: "폴더 밖으로", image: UIImage(systemName: "arrow.up.left")) { _ in
                    Library.shared.moveCollection(folder.id, into: Snapshot.top)
                })
            }
            // 숨긴 폴더 이름은 여기 나오지 않게 (숨긴 앨범 화면에서는 이미 Face ID 를 거쳤으니 그대로)
            let hidden = mode == .hidden ? [] : snapshot.hiddenIDs
            // 숨김 목록 폴더와 이름이 같은 사진 앱 폴더는 아래 숨김 목록 쪽으로 한 번만 보여 줌
            let virtualTitles = Set(virtualFolders().map(\.title))
            let lists = snapshot.nodes.values.filter {
                $0.isGroup && !$0.isVirtual && $0.id != folder.id && $0.id != parent && !hidden.contains($0.id)
                    && !virtualTitles.contains($0.title)
            }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            for list in lists {
                targets.append(UIAction(title: list.title, image: UIImage(systemName: "folder")) { [weak self] _ in
                    Library.shared.moveCollection(folder.id, into: list.id) { ok in
                        if ok { self?.toast("'\(folder.title)' 을(를) '\(list.title)' 폴더로 옮겼어요") } else { self?.toastFailure("옮기지 못했어요") }
                    }
                })
            }
            // 숨김 목록 폴더로 (앨범만): 숨김 목록에 넣으면서 그 폴더로
            if !folder.isGroup, folder.albumID != nil, let move = Mover.virtualMove {
                for list in virtualFolders() {
                    targets.append(UIAction(title: list.title, image: UIImage(systemName: "eye.slash")) { [weak self] _ in
                        move(folder, list.id) { ok in
                            if ok { self?.toast("'\(folder.title)' 을(를) 숨김 목록의 '\(list.title)' 폴더로 옮겼어요") }
                        }
                    })
                }
            }
            targets.append(UIAction(title: "새로운 폴더…", image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in
                guard let self else { return }
                self.promptText(title: "새로운 폴더", placeholder: "폴더 이름", confirm: "만들기") { name in
                    Library.shared.createFolder(title: name, in: self.container, members: [folder.id])
                }
            })
            elements.append(UIMenu(title: "폴더로 이동", image: UIImage(systemName: "folder"), children: targets))
        }

        if !options.showsHiddenFeature {
            // 숨기기는 쓰는 쪽이 정함
        } else if mode == .hidden {
            elements.append(UIAction(title: "숨기기 해제", image: UIImage(systemName: "eye")) { [weak self] _ in
                self?.setHidden(folder, false)
            })
        } else {
            elements.append(UIAction(title: "숨기기", image: UIImage(systemName: "eye.slash")) { [weak self] _ in
                self?.setHidden(folder, true)
            })
        }
        if let extra = options.extraMenu?(folder) { elements.append(contentsOf: extra) }

        var sections: [UIMenuElement] = []
        if !top.isEmpty { sections.append(UIMenu(options: .displayInline, children: top)) }
        if !middle.isEmpty { sections.append(UIMenu(options: .displayInline, children: middle)) }
        if !elements.isEmpty { sections.append(UIMenu(options: .displayInline, children: elements)) }
        return sections
    }

    /// 숨김 목록 폴더들 (이름순)
    private func virtualFolders() -> [Folder] {
        Library.shared.snapshot.nodes.values.filter { $0.id.hasPrefix(Folder.listPrefix + "virtual-") }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// 숨김 목록 앨범·폴더의 메뉴: 보통 앨범과 같은 짜임 [이름 · 사진 추가] / [슬라이드쇼 · 삭제] / [폴더로 이동 · 쓰는 쪽 메뉴]
    private func virtualMenuElements(for folder: Folder) -> [UIMenuElement] {
        var top: [UIMenuElement] = []
        var middle: [UIMenuElement] = []
        var elements: [UIMenuElement] = []
        if let rename = Mover.virtualRename {
            top.append(UIAction(title: folder.isGroup ? "폴더 이름 변경" : "앨범 이름 변경", image: UIImage(systemName: "pencil")) { [weak self] _ in
                self?.promptText(title: "이름 변경", initial: folder.title, placeholder: "이름", confirm: "저장") { name in
                    rename(folder, name) { _ in }  // 실패는 쓰는 쪽(사진 정리 앱)이 알림
                }
            })
        }
        if !folder.isGroup {
            if Mover.virtualTarget != nil {
                top.append(UIAction(title: "사진 추가", image: UIImage(systemName: "plus")) { [weak self] _ in
                    self?.open(folder.id, then: .addPhotos)
                })
            }
            middle.append(UIAction(title: "슬라이드쇼 시작", image: UIImage(systemName: "play.rectangle")) { [weak self] _ in
                self?.open(folder.id, then: .slideshow)
            })
        }
        if let delete = Mover.virtualDelete {
            middle.append(UIAction(title: folder.isGroup ? "폴더 삭제" : "앨범 삭제", image: UIImage(systemName: "trash"),
                                   attributes: .destructive) { [weak self] _ in
                let message = folder.isGroup
                    ? "안의 앨범도 같이 지워져요. 사진은 지워지지 않고, 가려져 있던 사진은 다시 보이게 돼요."
                    : "사진은 지워지지 않고, 가려져 있던 사진은 다시 보이게 돼요."
                self?.confirm(title: "'\(folder.title)' 을(를) 삭제할까요?", message: message, action: "삭제") {
                    delete(folder) { _ in }  // 실패·취소는 쓰는 쪽이 알림
                }
            })
        }
        // 폴더로 이동 (앨범만. 숨김 목록 폴더 안에 폴더는 두지 않음)
        if !folder.isGroup, let move = Mover.virtualMove {
            var targets: [UIMenuElement] = []
            let parent = Library.shared.snapshot.children.first { $0.value.contains(folder.id) }?.key
            if parent != nil {
                targets.append(UIAction(title: "폴더 밖으로", image: UIImage(systemName: "arrow.up.left")) { _ in
                    move(folder, Snapshot.top) { _ in }
                })
            }
            for list in virtualFolders() where list.id != parent {
                targets.append(UIAction(title: list.title, image: UIImage(systemName: "folder")) { [weak self] _ in
                    move(folder, list.id) { ok in
                        if ok { self?.toast("'\(folder.title)' 을(를) '\(list.title)' 폴더로 옮겼어요") }
                    }
                })
            }
            targets.append(UIAction(title: "새로운 폴더…", image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in
                self?.promptText(title: "새로운 폴더", placeholder: "폴더 이름", confirm: "만들기") { name in
                    move(folder, Folder.listPrefix + "virtual-" + name) { _ in }
                }
            })
            elements.append(UIMenu(title: "폴더로 이동", image: UIImage(systemName: "folder"), children: targets))
        }
        if let extra = options.extraMenu?(folder) { elements.append(contentsOf: extra) }
        var sections: [UIMenuElement] = []
        if !top.isEmpty { sections.append(UIMenu(options: .displayInline, children: top)) }
        if !middle.isEmpty { sections.append(UIMenu(options: .displayInline, children: middle)) }
        if !elements.isEmpty { sections.append(UIMenu(options: .displayInline, children: elements)) }
        return sections
    }

    /// 메뉴에서 고른 동작을 앨범을 연 뒤에 실행
    private var pendingOpenAction: GridViewController.OpenAction?

    private func open(_ folderID: String, then action: GridViewController.OpenAction) {
        // 메뉴가 다 닫힌 뒤 카드에서 열리게. 그사이 목록이 바뀌었을 수 있어 자리는 그때 찾음
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, let indexPath = self.indexPath(forFolderID: folderID) else { return }
            self.pendingOpenAction = action
            self.collectionView(self.collectionView, didSelectItemAt: indexPath)
        }
    }

    private func setHidden(_ folder: Folder, _ on: Bool) {
        var hidden = Prefs.hiddenAlbums
        if on {
            hidden.insert(folder.id)
        } else {
            hidden.remove(folder.id)
        }
        Prefs.hiddenAlbums = hidden
        NotificationCenter.default.post(name: Library.didChange, object: nil)
        toast(on ? "'\(folder.title)' 을(를) 숨겼어요. 앨범 ⋯ 메뉴의 '숨긴 앨범'에서 볼 수 있어요" : "'\(folder.title)' 을(를) 다시 보이게 했어요")
    }

    /// 앨범은 iOS 가 직접 묻는 확인창 하나만 (순정처럼 한 번). 폴더는 안의 앨범까지 지워지니 먼저 알려 줌
    private func deleteCollection(_ folder: Folder) {
        guard folder.isGroup else {
            Library.shared.deleteCollection(folder.id)
            return
        }
        // 숨김 목록에 있는 앨범은 같이 지우지 않고 폴더 밖으로 뺌
        let kept = Library.shared.protectedAlbums(in: folder.id).count
        let note = kept > 0 ? "\n숨김 목록에 있는 앨범 \(kept)개는 지우지 않고 폴더 밖으로 빼요." : ""
        confirm(title: "'\(folder.title)' 을(를) 삭제할까요?", message: "폴더와 그 안의 앨범이 삭제돼요. 사진은 삭제되지 않아요." + note,
                action: "삭제") {
            Library.shared.deleteCollection(folder.id)
        }
    }

    // MARK: - 끌어서 순서 바꾸기 · 폴더에 넣기 (사진 앱의 앨범·폴더만)

    /// 끌어 옮길 수 있는 칸인지 (자동 분류와 숨긴 앨범 탭은 안 됨)
    private func canArrange(section: Int) -> Bool {
        mode != .hidden && section < groups.count && !groups[section].isAuto
            && !groups[section].folders.contains(where: \.isVirtual) && !isVirtualContainer
    }

    /// 가상 폴더 안 (숨김 목록 폴더)
    private var isVirtualContainer: Bool {
        if case .folder(let id) = mode { return id.hasPrefix(Folder.listPrefix + "virtual-") }
        return false
    }

    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession,
                        at indexPath: IndexPath) -> [UIDragItem] {
        guard canArrange(section: indexPath.section), let folder = folder(at: indexPath) else { return [] }
        let item = UIDragItem(itemProvider: NSItemProvider(object: folder.id as NSString))
        item.localObject = folder.id
        return [item]
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
        true
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionDidEnd session: UIDragSession) {
        if refusedBySort { toast("순서를 바꾸려면 ⋯ 에서 '사용자 설정 순으로 정렬'을 골라 주세요") }
        refusedBySort = false
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: UIDropSession,
                        withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        // 맥: 사진을 끌어 앨범 카드에 놓으면 그 앨범에 넣기
        if PhotoDrag.items(session) != nil || PhotoDrag.carriesPhotos(session) {
            guard !isPicking, let path = collectionView.indexPathForItem(at: session.location(in: collectionView)),
                  let target = folder(at: path), PhotoDrag.canDrop(session, on: target) else {
                return UICollectionViewDropProposal(operation: .forbidden)
            }
            return UICollectionViewDropProposal(operation: PhotoDrag.operation, intent: .insertIntoDestinationIndexPath)
        }
        guard let id = session.localDragSession?.items.first?.localObject as? String else {
            return UICollectionViewDropProposal(operation: .forbidden)
        }
        // 폴더 한가운데에 놓으면 그 폴더에 넣기
        let point = session.location(in: collectionView)
        if let path = collectionView.indexPathForItem(at: point), canArrange(section: path.section),
           let target = folder(at: path), target.isGroup, target.id != id,
           let frame = collectionView.layoutAttributesForItem(at: path)?.frame,
           frame.insetBy(dx: frame.width * 0.2, dy: frame.height * 0.2).contains(point) {
            refusedBySort = false
            return UICollectionViewDropProposal(operation: .move, intent: .insertIntoDestinationIndexPath)
        }
        // 순서 바꾸기는 '사용자 설정 순'일 때, 같은 칸 안에서만
        refusedBySort = Prefs.albumSort != 0 && destinationIndexPath.map { canArrange(section: $0.section) } == true
        guard Prefs.albumSort == 0, let destination = destinationIndexPath, canArrange(section: destination.section) else {
            return UICollectionViewDropProposal(operation: .forbidden)
        }
        return UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
        if PhotoDrag.items(coordinator.session) != nil || PhotoDrag.carriesPhotos(coordinator.session) {
            guard let path = coordinator.destinationIndexPath ?? collectionView.indexPathForItem(at: coordinator.session.location(in: collectionView)),
                  let target = folder(at: path) else { return }
            PhotoDrag.drop(coordinator.session, on: target, from: self)
            return
        }
        guard let item = coordinator.items.first, let id = item.dragItem.localObject as? String else { return }
        let snapshot = Library.shared.snapshot

        if coordinator.proposal.intent == .insertIntoDestinationIndexPath {
            guard let destination = coordinator.destinationIndexPath, let target = folder(at: destination),
                  target.isGroup, target.id != id else { return }
            let title = snapshot.nodes[id]?.title ?? ""
            Library.shared.moveCollection(id, into: target.id) { [weak self] ok in
                if ok { self?.toast("'\(title)' 을(를) '\(target.title)' 폴더로 옮겼어요") } else { self?.toastFailure("옮기지 못했어요") }
            }
            return
        }

        guard let destination = coordinator.destinationIndexPath, canArrange(section: destination.section),
              let from = groups[destination.section].folders.firstIndex(where: { $0.id == id }) else { return }
        let section = destination.section
        let to = min(max(0, destination.item), groups[section].folders.count - 1)
        guard to != from else { return }

        // 화면부터 옮기고
        let moved = groups[section].folders.remove(at: from)
        groups[section].folders.insert(moved, at: to)
        lastSignature = signature(groups, snapshot)
        let source = IndexPath(item: from, section: section)
        let target = IndexPath(item: to, section: section)
        collectionView.performBatchUpdates({
            collectionView.moveItem(at: source, to: target)
        }, completion: nil)
        coordinator.drop(item.dragItem, toItemAt: target)

        // 사진 앱의 실제 순서에 반영 (숨긴 것이 섞여 있을 수 있어 ID 로 자리를 찾음)
        var order = snapshot.children[container] ?? []
        guard let realFrom = order.firstIndex(of: id) else { return }
        order.remove(at: realFrom)
        var realTo = order.count
        if to + 1 < groups[section].folders.count {
            let nextID = groups[section].folders[to + 1].id
            realTo = order.firstIndex(of: nextID) ?? order.count
        }
        Library.shared.reorder(in: container, from: realFrom, to: realTo)
    }

    // MARK: - 위 버튼 (순정 사진 앱의 + 와 ⋯)

    private func refreshMenu() {
        guard !isLocked else { return }
        if isPicking {
            // 고르기: + 로 새 앨범만 (숨김 목록 폴더 안이면 사진 정리 앱이 만들 수 있을 때만)
            if let create = options.onPickCreate, !isVirtualContainer || Mover.virtualCreate != nil {
                let preview = options.pickPreview
                // 폴더 안에서 만들면 그 폴더에 생김
                let container = self.container
                let plus = UIBarButtonItem(image: UIImage(systemName: "plus"), primaryAction: UIAction { [weak self] _ in
                    // 순정: 표지 미리보기와 이름 칸이 있는 '새로운 앨범' 화면
                    self?.navigationController?.pushViewController(NewAlbumViewController(preview: preview, done: { create($0, container) }), animated: true)
                })
                if #available(iOS 26.0, *) { plus.style = .prominent }
                plus.tintColor = .systemBlue
                navigationItem.rightBarButtonItem = plus
            }
            return
        }
        if isVirtualContainer {
            // 숨김 목록 폴더: 사진 앱에 없을 수 있어서 정렬 메뉴 없음. 새 앨범은 사진 정리 앱이 만듦
            if Mover.virtualCreate != nil {
                let newAlbum = UIAction(title: "새로운 앨범", image: UIImage(systemName: "rectangle.stack.badge.plus")) { [weak self] _ in
                    self?.createVirtualAlbum()
                }
                navigationItem.rightBarButtonItems = [UIBarButtonItem(image: UIImage(systemName: "plus"), menu: UIMenu(children: [newAlbum]))]
            } else {
                navigationItem.rightBarButtonItems = nil
            }
            return
        }

        // ⋯ : 앨범 표시 / 목록 보기, 정렬
        let showCards = UIAction(title: "앨범 표시", image: UIImage(systemName: "photo"), state: listMode ? .off : .on) { [weak self] _ in
            self?.setListMode(false)
        }
        let showList = UIAction(title: "목록 보기", image: UIImage(systemName: "list.bullet"), state: listMode ? .on : .off) { [weak self] _ in
            self?.setListMode(true)
        }
        let viewMenu = UIMenu(title: "", options: .displayInline, children: [showCards, showList])
        viewMenu.preferredElementSize = .medium

        let sort = Prefs.albumSort
        let sortTitles = ["사용자 설정 순으로 정렬", "이름순으로 정렬", "사진 많은 순으로 정렬", "최근 사진 순으로 정렬"]
        var sortActions: [UIAction] = []
        for (index, name) in sortTitles.enumerated() {
            sortActions.append(UIAction(title: name, state: sort == index ? .on : .off) { [weak self] _ in
                Prefs.albumSort = index
                self?.refreshMenu()
                NotificationCenter.default.post(name: Library.didChange, object: nil)
            })
        }
        let sortMenu = UIMenu(title: "", options: .displayInline, children: sortActions)

        var sections: [UIMenu] = [viewMenu, sortMenu]
        if mode == .top, options.showsHiddenFeature {
            // 숨긴 앨범은 탭 대신 여기서만 들어감 (Face ID 로 잠김)
            let hidden = UIAction(title: "숨긴 앨범", image: UIImage(systemName: "eye.slash")) { [weak self] _ in
                self?.navigationController?.pushViewController(FoldersViewController(mode: .hidden), animated: true)
            }
            sections.append(UIMenu(title: "", options: .displayInline, children: [hidden]))
        }
        // 맥: 사진을 끌어 놓을 때 복사 / 옮기기
        if mode == .top, let dragMenu = PhotoDrag.settingMenu(onChange: { [weak self] in self?.refreshMenu() }) {
            sections.append(UIMenu(title: "", options: .displayInline, children: [dragMenu]))
        }
        if mode == .top, options.showsClassifierMenu {
            let hideMoved = UIAction(title: "앨범에 넣은 사진은 자동 분류에서 빼기", state: Library.shared.hideMoved ? .on : .off) { [weak self] _ in
                Library.shared.hideMoved.toggle()
                self?.refreshMenu()
            }
            let reclassify = UIAction(title: "사진 다시 분류", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                Library.shared.classifier.reset()
                self?.toast("다시 분류하고 있어요")
            }
            let diagnostics = UIAction(title: "진단 복사", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                UIPasteboard.general.string = Library.shared.diagnostics()
                self?.toast("진단 내용을 복사했어요")
            }
            let useAuto = UIAction(title: "자동 분류 사용", state: Library.shared.autoClassify ? .on : .off) { [weak self] _ in
                Library.shared.autoClassify.toggle()
                self?.refreshMenu()
                self?.toast(Library.shared.autoClassify ? "자동 분류를 켰어요" : "자동 분류를 껐어요. 사진 앱의 앨범은 그대로예요")
            }
            sections.append(UIMenu(title: "자동 분류", children: Library.shared.autoClassify
                                   ? [useAuto, hideMoved, reclassify, diagnostics] : [useAuto]))
        }
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: sections))

        var items = [more]
        if mode != .hidden {
            // + : 새로운 앨범 / 새로운 폴더
            let newAlbum = UIAction(title: "새로운 앨범", image: UIImage(systemName: "rectangle.stack.badge.plus")) { [weak self] _ in
                self?.createAlbum()
            }
            let newFolder = UIAction(title: "새로운 폴더", image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in
                self?.createFolder()
            }
            items.append(UIBarButtonItem(image: UIImage(systemName: "plus"), menu: UIMenu(children: [newAlbum, newFolder])))
        }
        // 아이패드: 오른쪽 끝에 검색 (순정 모음 화면 [⋯][검색])
        // (좁은 창에서도: 아이패드에는 검색 탭이 없음)
        if traitCollection.userInterfaceIdiom == .pad, mode == .top {
            items.insert(UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                let search = SearchViewController()
                search.onOpenFolder = { [weak self] id in
                    guard let self, let folder = Library.shared.snapshot.folders.first(where: { $0.id == id }) else { return }
                    self.navigationController?.pushViewController(GridViewController(folder: folder), animated: true)
                }
                if self.traitCollection.userInterfaceIdiom == .pad {
                    // 순정: 탭 막대와 제목은 두고 오른쪽 단추 자리에 검색창이 펼쳐짐
                    let hidden = self.navigationItem.rightBarButtonItems ?? []
                    search.homeStatusStyle = self.preferredStatusBarStyle
                    search.homeFieldWidth = !self.traitCollection.isWide ? 309 : min(309, self.view.window.map { $0.bounds.width / 2 - 153 } ?? 264)
                    search.onCover = { on in hidden.forEach { $0.isHidden = on } }
                }
                SearchViewController.present(search, from: self)
            }), at: 0)
        }
        navigationItem.rightBarButtonItems = items
    }

    private func setListMode(_ on: Bool) {
        guard listMode != on else { return }
        listMode = on
        Prefs.albumListMode = on
        refreshMenu()
        UIView.transition(with: collectionView, duration: 0.25, options: .transitionCrossDissolve, animations: {
            self.collectionView.setCollectionViewLayout(self.makeLayout(), animated: false)
            self.collectionView.reloadData()
        }, completion: nil)
    }

    private func createAlbum() {
        guard Library.shared.canRead else { return }
        promptText(title: "새로운 앨범", placeholder: "앨범 이름", confirm: "저장") { [weak self] name in
            guard let self else { return }
            Library.shared.createAlbum(title: name, in: self.container) { ok in
                if !ok { self.toastFailure("앨범을 만들지 못했어요") } else { self.noteLimitedCreation() }
            }
        }
    }

    /// 숨김 목록 폴더 안에 빈 앨범 만들기
    private func createVirtualAlbum() {
        guard let folderTitle = Mover.virtualFolderTitle(container), let create = Mover.virtualCreate else { return }
        promptText(title: "새로운 앨범", placeholder: "앨범 이름", confirm: "저장") { name in
            create(folderTitle, name, [], nil) { _ in }  // 실패는 쓰는 쪽이 알림
        }
    }

    /// '일부 사진만' 허용이면 만든 앨범을 iOS 가 우리 앱에 안 보여 줌: 안 만들어진 것처럼 보이지 않게
    private func noteLimitedCreation() {
        guard Library.shared.status == .limited else { return }
        toast("만들었어요. 여기에서 보려면 설정에서 '전체 접근'을 허용해 주세요")
    }

    private func createFolder() {
        guard Library.shared.canRead else { return }
        promptText(title: "새로운 폴더", placeholder: "폴더 이름", confirm: "저장") { [weak self] name in
            guard let self else { return }
            Library.shared.createFolder(title: name, in: self.container) { ok in
                if !ok { self.toastFailure("폴더를 만들지 못했어요") } else { self.noteLimitedCreation() }
            }
        }
    }
}


/// 순정 '새로운 앨범': 위에 고른 사진, 아래 이름 칸, 오른쪽 위 파란 확인
final class NewAlbumViewController: UIViewController, UITextFieldDelegate {
    private let preview: PHAsset?
    private let done: (String) -> Void
    private let field = UITextField()
    private let imageView = UIImageView()
    private var confirm: UIBarButtonItem!

    init(preview: PHAsset?, done: @escaping (String) -> Void) {
        self.preview = preview
        self.done = done
        super.init(nibName: nil, bundle: nil)
        title = "새로운 앨범"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .never
        confirm = UIBarButtonItem(image: UIImage(systemName: "checkmark"), primaryAction: UIAction { [weak self] _ in self?.commit() })
        if #available(iOS 26.0, *) { confirm.style = .prominent }
        confirm.tintColor = .systemBlue
        confirm.isEnabled = false
        navigationItem.rightBarButtonItem = confirm

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = 22
        imageView.layer.cornerCurve = .continuous
        imageView.backgroundColor = .systemGray5
        field.placeholder = "앨범 이름"
        field.font = .systemFont(ofSize: 17)
        field.backgroundColor = .secondarySystemGroupedBackground
        field.layer.cornerRadius = 26
        field.layer.cornerCurve = .continuous
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 18, height: 1))
        field.leftViewMode = .always
        field.returnKeyType = .done
        field.clearButtonMode = .whileEditing
        field.delegate = self
        field.addAction(UIAction { [weak self] _ in
            self?.confirm.isEnabled = !(self?.trimmed.isEmpty ?? true)
        }, for: .editingChanged)
        for v in [imageView, field] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            imageView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 200),
            imageView.heightAnchor.constraint(equalToConstant: 200),
            field.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 36),
            field.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            field.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            field.heightAnchor.constraint(equalToConstant: 52),
        ])
        if let preview {
            let side = 200 * traitCollection.displayScale
            Thumbs.manager.requestImage(for: preview, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill,
                                        options: Thumbs.options) { [weak self] image, _ in
                if let image { self?.imageView.image = image }
            }
        } else {
            imageView.isHidden = true
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        field.becomeFirstResponder()
    }

    private var trimmed: String { (field.text ?? "").trimmingCharacters(in: .whitespaces) }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        commit()
        return false
    }

    private func commit() {
        let name = trimmed
        guard !name.isEmpty else { return }
        done(name)
    }
}

// MARK: - 폴더 카드 색 (순정 화면에서 잰 값)

extension UIColor {
    /// 폴더 카드 바탕
    static let folderCard = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 44 / 255, green: 44 / 255, blue: 46 / 255, alpha: 1) : .white }
    /// 폴더 카드 안의 빈 칸
    static let folderTile = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 68 / 255, green: 68 / 255, blue: 71 / 255, alpha: 1) : .systemGray6 }
}
