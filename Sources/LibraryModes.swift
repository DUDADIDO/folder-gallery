import Photos
import UIKit

// MARK: - 보관함 보기 단위 (순정 iOS 27: 끝까지 오므리면 아래에 [년 | 월 | 전체])

enum LibraryMode: Int {
    case years, months, all
}

/// 날짜별로 묶은 보관함 (오래된 것이 앞). 뒤에서 한 번 계산
struct MomentsData {
    struct Day {
        let day: Int
        let cover: PHAsset
        /// 보관함 목록에서 이 날 첫 사진의 ID (전체 보기로 갈 때)
        let firstID: String
        let count: Int
        /// 순정이 매긴 중요도. 달 안에서 가장 높은 날이 큰 카드
        var weight: Double = 0
    }

    struct Month {
        let year: Int
        let month: Int
        let days: [Day]
    }

    struct Year {
        let year: Int
        let cover: PHAsset
        /// 표지 사진의 달 ("5월"처럼 표지 아래 작게)
        let coverMonth: Int
        /// months 안의 첫 달 차례
        let firstMonthIndex: Int
    }

    var months: [Month] = []
    var years: [Year] = []
    /// 모든 날 (yyyymmdd → 그날). 순정 자료로 달 화면을 다시 짤 때 그날 첫 사진·장수를 찾음
    var allDays: [Int: Day] = [:]

    /// assets 는 오래된 것이 앞
    static func build(_ assets: [PHAsset]) -> MomentsData {
        let calendar = Calendar.current
        var months: [Month] = []
        var currentKey: (Int, Int)?
        var days: [Day] = []
        var dayKey = -1
        var dayFirst: PHAsset?
        var dayBest: PHAsset?
        var dayCount = 0

        func closeDay() {
            guard let first = dayFirst, let best = dayBest else { return }
            days.append(Day(day: dayKey, cover: best, firstID: first.localIdentifier, count: dayCount))
            dayFirst = nil
            dayBest = nil
            dayCount = 0
        }
        func closeMonth() {
            closeDay()
            if let key = currentKey, !days.isEmpty {
                months.append(Month(year: key.0, month: key.1, days: days))
            }
            days = []
        }

        for asset in assets {
            guard let date = asset.creationDate else { continue }
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let key = (parts.year ?? 0, parts.month ?? 0)
            if currentKey == nil || currentKey! != key {
                closeMonth()
                currentKey = key
                dayKey = -1
            }
            let day = parts.day ?? 0
            if day != dayKey {
                closeDay()
                dayKey = day
                dayFirst = asset
                dayBest = asset
            } else if dayBest?.mediaSubtypes.contains(.photoScreenshot) == true, !asset.mediaSubtypes.contains(.photoScreenshot) {
                // 순정처럼 표지에 스크린샷은 피함
                dayBest = asset
            }
            dayCount += 1
        }
        closeMonth()

        var years: [Year] = []
        var index = 0
        while index < months.count {
            let year = months[index].year
            var end = index
            while end < months.count, months[end].year == year { end += 1 }
            // 표지: 그해 사진이 가장 많은 달의 가장 많은 날
            let busiest = (index..<end).max { a, b in
                months[a].days.reduce(0) { $0 + $1.count } < months[b].days.reduce(0) { $0 + $1.count }
            } ?? index
            let clean = months[busiest].days.filter { !$0.cover.mediaSubtypes.contains(.photoScreenshot) }
            let day = (clean.isEmpty ? months[busiest].days : clean).max { $0.count < $1.count } ?? months[busiest].days[0]
            years.append(Year(year: year, cover: day.cover, coverMonth: months[busiest].month, firstMonthIndex: index))
            index = end
        }
        // 순정 월 보기 (같은 사진으로 맞춰 봄): 5장 이상 찍은 날만 많아야 4날 (날짜 순).
        // 그런 날이 없으면 가장 많이 찍은 하루 (같으면 앞날)
        let ids = Set(assets.map(\.localIdentifier))
        let shownMonths = months.map { month -> Month in
            let busy = month.days.filter { $0.count >= 5 }
            var picked = busy.count > 4
                ? Array(busy.enumerated().sorted { $0.element.count != $1.element.count ? $0.element.count > $1.element.count : $0.offset < $1.offset }
                    .prefix(4).map(\.element))
                : busy
            if picked.isEmpty, let one = month.days.max(by: { $0.count != $1.count ? $0.count < $1.count : $0.day > $1.day }) {
                picked = [one]
            }
            picked.sort { $0.day < $1.day }
            return Month(year: month.year, month: month.month, days: picked)
        }
        _ = ids
        var allDays: [Int: Day] = [:]
        for month in months { for day in month.days { allDays[month.year * 10000 + month.month * 100 + day.day] = day } }
        return MomentsData(months: shownMonths, years: years, allDays: allDays)
    }

    /// 순정 달 화면 자료(PXCuratedLibraryAssetsDataSourceManager, 달 단계)를 그대로 씀:
    /// 순정이 고른 날 카드와 그 대표 사진. 못 받으면 nil
    static func withStockMonths(_ data: MomentsData, ids: Set<String>) -> MomentsData? {
        guard let sections = StockLibrary.sections(forZoomLevel: 2, timeout: 10), !sections.isEmpty else { return nil }
        let calendar = Calendar.current
        var months: [Month] = []
        var current: (year: Int, month: Int, days: [Day])?
        func close() {
            if let c = current, !c.days.isEmpty { months.append(Month(year: c.year, month: c.month, days: c.days)) }
            current = nil
        }
        for section in sections where section.itemCount > 0 {
            guard let key = section.keyAssets.first, ids.contains(key.localIdentifier), let date = key.creationDate else { continue }
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            let y = c.year ?? 0, m = c.month ?? 0, d = c.day ?? 0
            guard let day = data.allDays[y * 10000 + m * 100 + d] else { continue }
            if current == nil || current!.year != y || current!.month != m { close(); current = (y, m, []) }
            if current!.days.contains(where: { $0.day == d }) { continue }
            current!.days.append(Day(day: d, cover: key, firstID: day.firstID, count: day.count, weight: section.weight))
        }
        close()
        guard !months.isEmpty else { return nil }
        var result = data
        result.months = months
        // 해 카드의 대표 사진도 순정 것으로. 못 받은 해는 우리가 고른 것 그대로
        var covers: [Int: PHAsset] = [:]
        for key in StockLibrary.yearKeyAssets() {
            guard ids.contains(key.localIdentifier), let date = key.creationDate else { continue }
            let year = calendar.component(.year, from: date)
            if covers[year] == nil { covers[year] = key }
        }
        result.years = data.years.map { year in
            let first = months.firstIndex { $0.year == year.year } ?? min(year.firstMonthIndex, months.count - 1)
            let cover = covers[year.year] ?? year.cover
            let month = cover.creationDate.map { calendar.component(.month, from: $0) } ?? year.coverMonth
            return Year(year: year.year, cover: cover, coverMonth: month, firstMonthIndex: first)
        }
        #if DEBUG
        for y in result.years.suffix(3) {
            NSLog("GALDBG year %d cover %@ stock %d", y.year, "\(y.cover.creationDate ?? .distantPast)", covers[y.year] == nil ? 0 : 1)
        }
        for m in months.suffix(3) { NSLog("GALDBG month %d-%d %@", m.year, m.month, m.days.map { "\($0.day):\($0.weight)" }.joined(separator: " ")) }
        #endif
        return result
    }

    /// 순정 월 카드 사진 = 그날 '하이라이트'의 큐레이션 대표 사진
    /// (+[PHAsset fetchKeyCuratedAssetInAssetCollection:referenceAsset:] — 시뮬레이터에서 순정 화면과 4장 모두 일치 확인).
    /// 혼자 쓰는 앱이라 PhotoKit 내부 API 사용. 오래 걸릴 수 있어 뒤에서 부르고, 못 읽은 날은 그날 첫 사진 그대로
    static func withCuratedCovers(_ data: MomentsData, ids: Set<String>) -> MomentsData {
        guard let highlightClass = NSClassFromString("PHPhotosHighlight") as AnyObject?,
              let highlights = highlightClass.perform(NSSelectorFromString("fetchHighlightsWithOptions:"), with: nil)?
                .takeUnretainedValue() as? PHFetchResult<PHAssetCollection>, highlights.count > 0 else { return data }
        let assetClass: AnyObject = PHAsset.self
        let calendar = Calendar.current
        func uuid(_ id: String) -> String { String(id.split(separator: "/").first ?? Substring(id)) }
        var wantedDays = Set<Int>()
        for month in data.months { for day in month.days { wantedDays.insert(month.year * 10000 + month.month * 100 + day.day) } }
        // 하이라이트 → 날짜 (대표 사진의 날짜). 한 번 읽은 건 저장해 둠
        let cache = HighlightDays.shared
        let curatedSel = NSSelectorFromString("fetchKeyCuratedAssetInAssetCollection:referenceAsset:")
        var coverByDay: [Int: PHAsset] = [:]
        highlights.enumerateObjects { highlight, _, _ in
            let id = uuid(highlight.localIdentifier)
            var day = cache.day(id)
            if day == nil, let key = PHAsset.fetchKeyAssets(in: highlight, options: nil)?.firstObject, let date = key.creationDate {
                let c = calendar.dateComponents([.year, .month, .day], from: date)
                day = (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
                cache.set(id, day!)
            }
            guard let d = day, wantedDays.contains(d), coverByDay[d] == nil,
                  let got = assetClass.perform(curatedSel, with: highlight, with: nil)?.takeUnretainedValue() else { return }
            let cover = (got as? PHAsset) ?? (got as? PHFetchResult<PHAsset>)?.firstObject
            if let cover, ids.contains(cover.localIdentifier) { coverByDay[d] = cover }
        }
        cache.save()
        guard !coverByDay.isEmpty else { return data }
        var result = data
        result.months = data.months.map { month in
            Month(year: month.year, month: month.month, days: month.days.map { day in
                guard let cover = coverByDay[month.year * 10000 + month.month * 100 + day.day] else { return day }
                return Day(day: day.day, cover: cover, firstID: day.firstID, count: day.count)
            })
        }
        return result
    }
}

/// 하이라이트 UUID → 날짜(yyyymmdd). 앱 캐시 폴더에 저장
final class HighlightDays {
    static let shared = HighlightDays()
    private var map: [String: Int]
    private var dirty = false
    private let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("highlightDays.plist")
    private let lock = NSLock()

    private init() {
        map = (NSDictionary(contentsOf: url) as? [String: Int]) ?? [:]
    }

    func day(_ id: String) -> Int? { lock.lock(); defer { lock.unlock() }; return map[id] }
    func set(_ id: String, _ day: Int) { lock.lock(); map[id] = day; dirty = true; lock.unlock() }
    func save() {
        lock.lock(); defer { lock.unlock() }
        guard dirty else { return }
        (map as NSDictionary).write(to: url, atomically: true)
        dirty = false
    }
}

// MARK: - 아래의 [보관함] [년 | 월 | 전체] [검색] 막대

final class LibraryModeBar: UIView {
    let segments = UISegmentedControl(items: ["년", "월", "전체"])
    let libraryButton = UIButton(type: .system)
    let searchButton = UIButton(type: .system)
    private let capsule: UIVisualEffectView

    var onMode: ((LibraryMode) -> Void)?
    var onLibrary: (() -> Void)?
    var onSearch: (() -> Void)?

    override init(frame: CGRect) {
        if #available(iOS 26.0, *) {
            capsule = UIVisualEffectView(effect: UIGlassEffect())
        } else {
            capsule = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
        }
        super.init(frame: frame)
        capsule.layer.cornerCurve = .continuous
        capsule.clipsToBounds = true
        addSubview(capsule)

        // 순정 iOS 27: 따로 떨어진 유리 셋 (사진 동그라미 · [년 | 월 | 전체] · 검색 동그라미)
        libraryButton.configuration = Self.circle("photo.on.rectangle.fill", color: Self.selectedTint)
        libraryButton.accessibilityLabel = "보관함"
        libraryButton.addAction(UIAction { [weak self] _ in self?.onLibrary?() }, for: .primaryActionTriggered)
        addSubview(libraryButton)

        segments.selectedSegmentIndex = LibraryMode.all.rawValue
        Self.useGlass(segments)
        showCapsuleGlass(false)
        segments.addAction(UIAction { [weak self] _ in
            guard let self, let mode = LibraryMode(rawValue: self.segments.selectedSegmentIndex) else { return }
            self.onMode?(mode)
        }, for: .valueChanged)
        capsule.contentView.addSubview(segments)

        searchButton.configuration = Self.circle("magnifyingglass", color: .label)
        searchButton.accessibilityLabel = "검색"
        searchButton.addAction(UIAction { [weak self] _ in self?.onSearch?() }, for: .primaryActionTriggered)
        addSubview(searchButton)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 시스템 탭 막대가 고른 아이콘에 쓰는 색: 밝은 유리에서는 파랑, 어두운 유리에서는 하늘색 (순정 화면에서 잼)
    private static let selectedTint = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.29, green: 0.82, blue: 1, alpha: 1) : .systemBlue
    }

    private static func circle(_ symbol: String, color: UIColor) -> UIButton.Configuration {
        var config: UIButton.Configuration
        if #available(iOS 26.0, *) { config = .glass() } else { config = .gray() }
        // 유리가 흰 바탕 위에서 색을 검정으로 바꾸지 않게 그림에 색을 넣음
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold))?
            .withTintColor(color, renderingMode: .alwaysOriginal)
        config.baseForegroundColor = color
        config.cornerStyle = .capsule
        config.contentInsets = .zero
        return config
    }

    /// 평소에는 [년 | 월 | 전체] 가 스스로 유리라 캡슐 유리는 끔 (두 장이 겹치면 테두리가 두 줄). 모양이 바뀌는 동안만 켬
    private func showCapsuleGlass(_ on: Bool) {
        guard #available(iOS 26.0, *) else { return }
        capsule.effect = on ? UIGlassEffect() : nil
        capsule.clipsToBounds = on
    }

    /// 순정 PXCuratedLibraryZoomLevelControl: _setUseGlass:YES (회색 바탕 없는 유리 스타일), _setAlwaysEmitValueChanged:YES
    static func useGlass(_ s: UISegmentedControl) {
        typealias SetBool = @convention(c) (AnyObject, Selector, Bool) -> Void
        for name in ["_setUseGlass:", "_setAlwaysEmitValueChanged:", "setAdjustsForContentSizeCategory:"] {
            let sel = NSSelectorFromString(name)
            if s.responds(to: sel) { unsafeBitCast(s.method(for: sel), to: SetBool.self)(s, sel, true) }
        }
    }

    // MARK: 탭 막대와 서로 바뀌는 모양 (순정 iOS 27)
    // 유리는 이 막대의 캡슐 한 장만 씀 (유리 두 장을 겹치면 하얗게 떠서 깜빡임).
    // 캡슐이 늘어나 탭 막대 캡슐 자리·모양이 된 그 프레임에 진짜 탭 막대와 바꿔 끼움

    private var morphingShape = false

    private func setCapsule(_ frame: CGRect) {
        capsule.frame = frame
        capsule.layer.cornerRadius = frame.height / 2
    }

    /// 막대 → 탭 막대 모양. target 은 탭 막대 캡슐 자리, searchTarget 은 탭 막대 검색 자리 (이 막대 좌표).
    /// swap 은 모양이 같아졌을 때(진짜 탭 막대로 바꿔 끼울 때) 한 번
    func morphToTabs(target: CGRect, searchTarget: CGRect?, swap: @escaping () -> Void, done: @escaping () -> Void) {
        morphingShape = true
        showCapsuleGlass(true)
        let anim = UIViewPropertyAnimator(duration: 0.3, dampingRatio: 0.9) {
            self.setCapsule(target)
            if let searchTarget { self.searchButton.frame = searchTarget }
            self.segments.alpha = 0
            self.libraryButton.alpha = 0
        }
        anim.addCompletion { _ in
            swap()
            done()
        }
        anim.startAnimation()
    }

    /// 탭 막대 모양 → 막대. from 은 탭 막대 캡슐 자리, searchFrom 은 탭 막대 검색 자리 (이 막대 좌표)
    func morphFromTabs(from: CGRect, searchFrom: CGRect?) {
        morphingShape = true
        showCapsuleGlass(true)
        let capsuleHome = capsule.frame, searchHome = searchButton.frame
        setCapsule(from)
        if let searchFrom { searchButton.frame = searchFrom }
        segments.alpha = 0
        libraryButton.alpha = 0
        let anim = UIViewPropertyAnimator(duration: 0.32, dampingRatio: 0.9) {
            self.setCapsule(capsuleHome)
            self.searchButton.frame = searchHome
        }
        // 거의 다 줄어들 즈음 년·월·전체가 나타남
        anim.addAnimations({ self.segments.alpha = 1; self.libraryButton.alpha = 1 }, delayFactor: 0.4)
        anim.addCompletion { [weak self] _ in self?.endMorph() }
        anim.startAnimation()
    }

    /// 바뀌는 중 모양을 지우고 평소대로
    func endMorph() {
        morphingShape = false
        showCapsuleGlass(false)
        segments.alpha = 1
        libraryButton.alpha = 1
        setNeedsLayout()
    }

    /// 아이패드: 보관함·검색 단추 없이 [년 | 월 | 모든 사진]만 (순정)
    var segmentsOnly = false {
        didSet {
            libraryButton.isHidden = segmentsOnly
            searchButton.isHidden = segmentsOnly
            segments.setTitle(segmentsOnly ? "모든 사진" : "전체", forSegmentAt: LibraryMode.all.rawValue)
            setNeedsLayout()
        }
    }

    var mode: LibraryMode {
        get { LibraryMode(rawValue: segments.selectedSegmentIndex) ?? .all }
        set { segments.selectedSegmentIndex = newValue.rawValue }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if morphingShape { return }   // 모양이 바뀌는 중에는 애니메이션이 정한 자리 그대로
        let height = bounds.height
        if segmentsOnly {
            capsule.frame = bounds
            capsule.layer.cornerRadius = height / 2
            segments.frame = capsule.bounds
            return
        }
        let gap: CGFloat = 13.5
        libraryButton.frame = CGRect(x: 0, y: 0, width: height, height: height)
        searchButton.frame = CGRect(x: bounds.width - height, y: 0, width: height, height: height)
        capsule.frame = CGRect(x: height + gap, y: 0, width: bounds.width - (height + gap) * 2, height: height)
        capsule.layer.cornerRadius = height / 2
        segments.frame = capsule.bounds
    }
}

// MARK: - 년 · 월 보기

/// 년·월 보기의 바탕 (순정 iOS 27): 화면에 고정된 아주 옅은 색 그라데이션. 스크롤해도 움직이지 않음.
/// 값은 순정 화면에서 잼 (위에서 아래로, 왼쪽 끝·오른쪽 끝). 다크는 그대로, 라이트는 243 을 더한 값
final class MomentsBackdropView: UIImageView {
    private static let left: [[Int]] = [
        [12, 12, 12], [12, 12, 12], [12, 12, 12], [12, 12, 12], [12, 12, 11], [10, 11, 10], [8, 10, 8], [8, 10, 6], [9, 10, 7], [10, 10, 8],
        [11, 11, 11], [12, 12, 12], [12, 12, 11], [11, 10, 9], [10, 9, 8], [11, 9, 9], [11, 11, 11], [9, 11, 11], [7, 9, 10], [7, 7, 9], [8, 5, 8],
    ]
    private static let right: [[Int]] = [
        [9, 7, 10], [9, 7, 10], [8, 5, 9], [9, 7, 10], [11, 10, 10], [10, 11, 9], [9, 10, 6], [8, 9, 5], [8, 8, 5], [8, 7, 6],
        [8, 6, 7], [7, 7, 7], [5, 8, 8], [5, 7, 9], [5, 6, 9], [6, 6, 9], [5, 6, 9], [5, 6, 9], [5, 7, 9], [5, 6, 9], [6, 5, 9],
    ]
    private static var made: [Bool: UIImage] = [:]

    private static func image(dark: Bool) -> UIImage? {
        if let done = made[dark] { return done }
        let rows = left.count, add = dark ? 0 : 243
        var bytes: [UInt8] = []
        for y in 0..<rows {
            for side in [left[y], right[y]] { bytes += side.map { UInt8(min(255, $0 + add)) } + [255] }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: 2, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let image = UIImage(cgImage: cg)
        made[dark] = image
        return image
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .scaleToFill
        layer.magnificationFilter = .linear
        update()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: MomentsBackdropView, _: UITraitCollection) in view.update() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func update() { image = Self.image(dark: traitCollection.userInterfaceStyle == .dark) }
}

final class MomentsViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    private(set) var mode: LibraryMode
    private var data = MomentsData()
    private(set) var collectionView: UICollectionView!

    /// 연도 카드를 누름 → 그해 첫 달로 월 보기
    var onPickYear: ((Int) -> Void)?
    /// 날짜 칸을 누름 → 그날 첫 사진으로 전체 보기. 누른 칸 자리(이 화면 좌표)·그림·모서리도 같이 (날아가는 애니메이션)
    var onPickDay: ((String, CGRect, UIImage?, CGFloat) -> Void)?

    /// 지금 보이는 날 칸들 (사진 id, 이 화면 좌표 자리, 칸, 모서리)
    func visibleCovers() -> [(id: String, day: [Int], frame: CGRect, cell: MomentCell)] {
        guard isViewLoaded, mode == .months else { return [] }
        collectionView.layoutIfNeeded()
        return collectionView.indexPathsForVisibleItems.compactMap { path in
            guard let cell = collectionView.cellForItem(at: path) as? MomentCell, let id = cell.assetID,
                  data.months.indices.contains(path.section), data.months[path.section].days.indices.contains(path.item) else { return nil }
            let month = data.months[path.section]
            return (id, [month.year, month.month, month.days[path.item].day], cell.convert(cell.bounds, to: view), cell)
        }
    }

    /// 화면에 보이는 카드 전부 (년·월 어느 쪽이든). frame 은 이 화면 기준
    func visibleCards() -> [(id: String, frame: CGRect, cell: MomentCell)] {
        guard isViewLoaded else { return [] }
        collectionView.layoutIfNeeded()
        return collectionView.visibleCells.compactMap { cell in
            guard let cell = cell as? MomentCell, let id = cell.assetID else { return nil }
            let frame = cell.convert(cell.bounds, to: view)
            return view.bounds.intersects(frame) ? (id, frame, cell) : nil
        }
    }

    /// 이 화면을 띄운 뒤 손으로 스크롤했는지 (안 했으면 전체로 돌아갈 때 보던 자리 그대로 — 순정)
    private(set) var userScrolled = false

    /// 손으로 스크롤하기 시작함
    var onDrag: (() -> Void)?
    /// 스크롤될 때마다 (아래 막대의 밝기를 맞춤)
    var onScroll: (() -> Void)?

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        notePosition()
        onScroll?()
    }

    /// 이 높이(이 화면 좌표)에 카드 사진이 있는지
    func hasCard(atY y: CGFloat) -> Bool {
        guard isViewLoaded else { return false }
        return collectionView.visibleCells.contains { cell in
            let frame = cell.convert(cell.bounds, to: view)
            return frame.minY < y && frame.maxY > y
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        userScrolled = true
        onDrag?()
    }

    /// 맨 아래(최신)로
    func scrollToEnd() {
        let inset = collectionView.adjustedContentInset
        let y = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
        collectionView.setContentOffset(CGPoint(x: 0, y: y), animated: true)
    }

    /// 화면 가운데에 가장 가까운 카드 (년·월 어느 쪽이든)
    func centerCard() -> (id: String, frame: CGRect, cell: MomentCell)? {
        guard isViewLoaded else { return nil }
        collectionView.layoutIfNeeded()
        let mid = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        return collectionView.visibleCells.compactMap { cell -> (String, CGRect, MomentCell)? in
            guard let cell = cell as? MomentCell, let id = cell.assetID else { return nil }
            return (id, cell.convert(cell.bounds, to: view), cell)
        }.min { a, b in
            // 똑같이 가까우면 앞의 것 (아이패드 년 보기는 두 칸이라 늘 생김)
            let p = hypot(a.1.midX - mid.x, a.1.midY - mid.y), q = hypot(b.1.midX - mid.x, b.1.midY - mid.y)
            return abs(p - q) > 2 ? p < q : (a.1.minY, a.1.minX) < (b.1.minY, b.1.minX)
        }
            .map { (id: $0.0, frame: $0.1, cell: $0.2) }
    }

    /// 그 사진(또는 그 날짜)이 들어 있는 카드를 가운데로 놓고 그 칸을 돌려줌
    func focus(id: String, date: Date) -> MomentCell? {
        guard isViewLoaded else { return nil }
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        var path: IndexPath?
        if mode == .years {
            if let i = data.years.firstIndex(where: { $0.year == c.year }) { path = IndexPath(item: i, section: 0) }
        } else if let s = monthIndex(year: c.year ?? 0, month: c.month ?? 0) {
            let days = data.months[s].days
            let i = days.firstIndex { $0.cover.localIdentifier == id } ?? days.firstIndex { $0.day == c.day } ?? 0
            path = IndexPath(item: i, section: s)
        }
        collectionView.layoutIfNeeded()
        guard let path, let attributes = collectionView.layoutAttributesForItem(at: path) else { return nil }
        let inset = collectionView.adjustedContentInset
        let maxY = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
        let y = min(maxY, max(-inset.top, attributes.frame.midY - collectionView.bounds.height / 2))
        collectionView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        collectionView.layoutIfNeeded()
        return collectionView.cellForItem(at: path) as? MomentCell
    }

    /// 그날 칸이 화면 가운데쯤 오게 (없으면 그 달)
    func centerDay(year: Int, month: Int, day: Int) {
        guard mode == .months, let section = monthIndex(year: year, month: month) else { return }
        let item = data.months[section].days.firstIndex { $0.day == day } ?? 0
        collectionView.layoutIfNeeded()
        guard let attributes = collectionView.layoutAttributesForItem(at: IndexPath(item: item, section: section)) else { return }
        let inset = collectionView.adjustedContentInset
        let maxY = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
        let y = min(maxY, max(-inset.top, attributes.frame.midY - collectionView.bounds.height / 2))
        collectionView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        collectionView.layoutIfNeeded()
    }

    /// 월 보기에서 그 달이 화면 가운데쯤 오게
    func centerMonth(_ month: Int) {
        guard mode == .months, data.months.indices.contains(month) else { return }
        collectionView.layoutIfNeeded()
        let path = IndexPath(item: 0, section: month)
        guard let attributes = collectionView.layoutAttributesForItem(at: path) else { return }
        let inset = collectionView.adjustedContentInset
        let maxY = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
        let y = min(maxY, max(-inset.top, attributes.frame.midY - collectionView.bounds.height / 2))
        collectionView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        collectionView.layoutIfNeeded()
    }

    /// 그 해·달의 위치
    func monthIndex(year: Int, month: Int) -> Int? {
        data.months.firstIndex { $0.year == year && $0.month == month }
    }

    /// 연도 카드를 눌러 월로 넘어갈 때: 그 사진이 같은 자리에 머물고 나머지만 겹쳐 바뀜 (순정)
    private struct Anchor { let assetID: String; let y: CGFloat; let image: UIImage?; let snapshot: UIView? }
    private var anchor: Anchor?

    init(mode: LibraryMode) {
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let backdrop = MomentsBackdropView(frame: view.bounds)
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdrop)
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: makeLayout())
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(MomentCell.self, forCellWithReuseIdentifier: MomentCell.reuse)
        collectionView.register(MonthHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                withReuseIdentifier: MonthHeaderView.reuse)
        view.addSubview(collectionView)
        setContentScrollView(collectionView, for: [.top, .bottom])
        if #available(iOS 26.0, *), traitCollection.userInterfaceIdiom == .pad {
            // 순정 아이패드: 위 탭 막대 밑까지 카드가 흐려짐. 흐림은 안에 든 요소 자리를 따르므로 안 보이는 글자를 하나 둠
            topEdge.isUserInteractionEnabled = false
            topEdge.accessibilityElementsHidden = true
            let filler = UILabel(frame: topEdge.bounds)
            filler.text = " "
            filler.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            topEdge.addSubview(filler)
            let interaction = UIScrollEdgeElementContainerInteraction()
            interaction.scrollView = collectionView
            interaction.edge = .top
            collectionView.topEdgeEffect.style = .soft
            topEdge.addInteraction(interaction)
            // 시스템 흐림만으로는 순정보다 옅어, 보관함 격자와 같은 흐림을 밑에 한 겹 더
            view.addSubview(topBlur)
            view.addSubview(topEdge)
        }
    }

    private lazy var topBlur = FadingBlurView()
    private var laidSize: CGSize = .zero
    /// 회전·창 크기·사이드바로 폭이 바뀌면 카드 배치를 다시. 맨 아래였으면 맨 아래, 아니면 가운데 카드를 그대로 가운데에
    private func relayoutForSize() {
        let size = CGSize(width: view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right, height: view.bounds.height)
        guard size != laidSize else { return }
        let first = laidSize == .zero
        let wasTall = collectionView.contentSize.height
        laidSize = size
        guard !first, wasTall > 0 else { return }
        let keep = lastCenter
        let atEnd = lastAtEnd
        if isPadWide { collectionView.contentInset.bottom = 80 - view.safeAreaInsets.bottom }
        else { collectionView.contentInset.bottom = mode == .months ? 49 + 10 : 49 }
        collectionView.setCollectionViewLayout(makeLayout(), animated: false)
        collectionView.reloadData()
        collectionView.layoutIfNeeded()
        let inset = collectionView.adjustedContentInset
        let maxY = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
        if atEnd {
            collectionView.contentOffset = CGPoint(x: 0, y: maxY)
        } else if let keep, let attributes = collectionView.layoutAttributesForItem(at: keep) {
            collectionView.contentOffset = CGPoint(x: 0, y: min(maxY, max(-inset.top, attributes.frame.midY - collectionView.bounds.height / 2)))
        }
        lastCenter = keep
        lastAtEnd = atEnd
    }

    /// 마지막으로 멈춰 있던 자리 (크기가 바뀐 뒤에는 잴 수 없어 스크롤할 때마다 적어 둠)
    private var lastCenter: IndexPath?
    private var lastAtEnd = false
    private func notePosition() {
        guard collectionView != nil, collectionView.bounds.size.height == laidSize.height, laidSize.width > 0,
              abs(collectionView.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right - laidSize.width) < 1 else { return }
        let offset = collectionView.contentOffset.y, height = collectionView.bounds.height
        lastAtEnd = offset + height >= collectionView.contentSize.height + collectionView.adjustedContentInset.bottom - 4
        let mid = offset + height / 2
        var best: (path: IndexPath, gap: CGFloat)?
        // 보이는 칸 목록은 스크롤 뒤 한 박자 늦게 바뀌므로 배치에 직접 물음
        let shown = collectionView.collectionViewLayout.layoutAttributesForElements(in: CGRect(origin: collectionView.contentOffset, size: collectionView.bounds.size)) ?? []
        for item in shown.filter({ $0.representedElementCategory == .cell }).sorted(by: { $0.indexPath < $1.indexPath }) {
            let gap = abs(item.frame.midY - mid)
            if best == nil || gap < best!.gap - 2 { best = (item.indexPath, gap) }
        }
        lastCenter = best?.path
    }

    private let topEdge = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 60))

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        relayoutForSize()
        guard topEdge.superview != nil else { return }
        topEdge.isHidden = !traitCollection.isWide
        topEdge.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 104)
        topBlur.isHidden = topEdge.isHidden
        topBlur.frame = topEdge.frame
    }

    /// 뒤에서 순정 대표 사진을 다 찾음: 배치는 그대로, 카드 사진만 바꿈
    func updateCovers(_ data: MomentsData) {
        guard isViewLoaded else { return }
        self.data = data
        collectionView.setCollectionViewLayout(makeLayout(), animated: false)
        let offset = collectionView.contentOffset
        collectionView.reloadData()
        collectionView.layoutIfNeeded()
        collectionView.contentOffset = offset
    }

    func show(_ data: MomentsData, mode: LibraryMode, scrollToMonth: Int? = nil) {
        self.data = data
        self.mode = mode
        // 년 ↔ 월을 오가도 움직인 것은 그대로. 해를 골라 들어온 것도 움직인 것 (순정: 전체로 가면 보던 카드 자리로)
        if scrollToMonth != nil { userScrolled = true }
        loadViewIfNeeded()
        // 순정: 마지막 카드가 아래 막대(탭 막대 49) 위에서 끝남. 월은 아래 패딩 10 (PXMonthsLayoutMetrics padding.bottom)
        collectionView.contentInset.bottom = mode == .months ? 49 + 10 : 49
        if isPadWide { collectionView.contentInset.bottom = 80 - view.safeAreaInsets.bottom }   // 순정 아이패드: 화면 끝에서 80
        collectionView.setCollectionViewLayout(makeLayout(), animated: false)
        collectionView.reloadData()
        collectionView.layoutIfNeeded()
        if mode == .months, let anchor, let month = scrollToMonth, month < data.months.count {
            self.anchor = nil
            // 누른 연도 카드의 사진이 들어 있는 날 칸을, 카드가 있던 높이에 맞춰 놓음
            let item = data.months[month].days.firstIndex { $0.cover.localIdentifier == anchor.assetID } ?? 0
            let path = IndexPath(item: item, section: month)
            if let attributes = collectionView.layoutAttributesForItem(at: path) {
                let inset = collectionView.adjustedContentInset
                let maxY = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
                let y = min(maxY, max(-inset.top, attributes.frame.minY - anchor.y))
                collectionView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
                collectionView.layoutIfNeeded()
                (collectionView.cellForItem(at: path) as? MomentCell)?.prefill(anchor.image)
            }
            // 앞 화면(연도 카드들)을 위에 얹어 0.27초 동안 겹쳐 사라지게
            if let snapshot = anchor.snapshot {
                snapshot.frame = view.bounds
                view.addSubview(snapshot)
                UIView.animate(withDuration: 0.27, delay: 0, options: [.curveEaseInOut]) {
                    snapshot.alpha = 0
                } completion: { _ in snapshot.removeFromSuperview() }
            }
        } else if mode == .months, let month = scrollToMonth, month < data.months.count {
            let path = IndexPath(item: 0, section: month)
            if let attributes = collectionView.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader, at: path) {
                let y = attributes.frame.minY - collectionView.adjustedContentInset.top
                collectionView.setContentOffset(CGPoint(x: 0, y: max(-collectionView.adjustedContentInset.top, y)), animated: false)
            }
        } else {
            // 순정처럼 최신(맨 아래)부터
            let inset = collectionView.adjustedContentInset
            let y = max(-inset.top, collectionView.contentSize.height + inset.bottom - collectionView.bounds.height)
            collectionView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        }
    }

    /// 순정 계산기에 물은 날 카드 자리 (달마다). 폭이나 자료가 바뀌면 다시
    private var cardRects: [[CGRect]]?
    private var cardRectsSize: CGSize = .zero
    private func stockRects(section: Int, size: CGSize, inset: CGFloat, gap: CGFloat) -> [CGRect]? {
        if cardRectsSize != size {
            cardRectsSize = size
            cardRects = StockLibrary.monthCardRects(forWeights: data.months.map { $0.days.map { NSNumber(value: $0.weight) } }, size: size, inset: inset, gap: gap,
                                                      regular: isPadWide)?
                .map { $0.map(\.cgRectValue) }
        }
        guard let rects = cardRects, rects.indices.contains(section), data.months.indices.contains(section),
              rects[section].count == data.months[section].days.count else { return nil }
        return rects[section]
    }

    private var isPadWide: Bool { traitCollection.userInterfaceIdiom == .pad && traitCollection.isWide }

    /// 카드 양옆 여백. 아이패드는 순정 11인치에서 잼 (세로 834 → 46.3, 가로 1194 → 38.1, 사이드바 뺀 914 → 63.5, 창 729 → 65.4, 좁은 창 → 58)
    private func sideInset(width: CGFloat, phone: CGFloat) -> CGFloat {
        guard traitCollection.userInterfaceIdiom == .pad else { return phone }
        guard traitCollection.isWide else { return 58 }
        if width >= 1100 { return 38 }
        if abs(width - view.bounds.width) < 1, width >= 800 { return 46.3 }
        return 64
    }

    private func makeLayout() -> UICollectionViewLayout {
        let mode = self.mode
        let padWide = isPadWide
        cardRectsSize = .zero
        return UICollectionViewCompositionalLayout { [weak self] section, environment in
            let width = environment.container.effectiveContentSize.width
            if mode == .years {
                // 연도 카드 (순정 PXCuratedLibraryLayout 아이폰 세로): 양옆 17.85, 4:3, 사이 30, 위 8 · 아래 10,
                // 높이는 화면 높이의 80% 까지
                let side = self?.sideInset(width: width, phone: 17.85) ?? 17.85
                if padWide {
                    // 아이패드: 정사각형 카드. 세로 두 칸·가로 세 칸, 사이 36.3. 모자라는 자리는 첫 줄 앞에 비워 최신이 오른쪽 아래에 옴
                    let gap: CGFloat = 36.3
                    let columns = width > environment.container.contentSize.height ? 3 : 2
                    let card = (width - side * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns)
                    let total = max(1, self?.data.years.count ?? 1)
                    let lead = (columns - total % columns) % columns
                    let rows = (total + lead) / columns
                    let group = NSCollectionLayoutGroup.custom(layoutSize: .init(widthDimension: .absolute(width),
                        heightDimension: .absolute(CGFloat(rows) * (card + gap) - gap))) { _ in
                        (0..<total).map { index in
                            let slot = index + lead
                            return NSCollectionLayoutGroupCustomItem(frame: CGRect(x: side + CGFloat(slot % columns) * (card + gap),
                                                                                   y: CGFloat(slot / columns) * (card + gap), width: card, height: card))
                        }
                    }
                    let layout = NSCollectionLayoutSection(group: group)
                    layout.contentInsets.top = 60
                    return layout
                }
                let cardWidth = width - side * 2
                let screenHeight = environment.container.contentSize.height
                let cardHeight = min((cardWidth * 0.75).rounded(), (screenHeight * 0.8).rounded())
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
                let group = NSCollectionLayoutGroup.vertical(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                              heightDimension: .absolute(cardHeight)),
                                                             subitems: [item])
                let layout = NSCollectionLayoutSection(group: group)
                layout.interGroupSpacing = 30
                layout.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: side, bottom: 10, trailing: side)
                return layout
            }
            // 월 (순정 PXMonthsLayoutGenerator, 메모 screens.md + 순정 화면 측정):
            //  사이 6, 양옆 17.846, W = 너비 − 양옆, 작은 칸 t = (W − 12)/3, 큰 칸 2t + 6
            //  1날: W × W/1.5 / 2날: (W−6)/2 × W/1.5 두 장 / 3날: 왼쪽 큰 정사각형 + 오른쪽 작은 정사각형 2장 세로
            let gap: CGFloat = padWide ? 24.3 : 6
            let inset = self?.sideInset(width: width, phone: 20.1) ?? 20.1   // 순정 iOS 27 화면에서 잼
            let full = width - inset * 2
            let third = (full - gap * 2) / 3
            let big = third * 2 + gap
            let tall = full / 1.5
            let half = (full - gap) / 2
            let count = self?.data.months.indices.contains(section) == true ? self!.data.months[section].days.count : 0
            var groups: [NSCollectionLayoutGroup] = []
            func item(_ w: CGFloat, _ h: CGFloat) -> NSCollectionLayoutItem {
                NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(w), heightDimension: .absolute(h)))
            }
            func row(_ items: [NSCollectionLayoutItem], height: CGFloat) -> NSCollectionLayoutGroup {
                let g = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .absolute(full), heightDimension: .absolute(height)), subitems: items)
                g.interItemSpacing = .fixed(gap)
                return g
            }
            func bigWithTwo() -> NSCollectionLayoutGroup {
                let column = NSCollectionLayoutGroup.vertical(layoutSize: .init(widthDimension: .absolute(third), heightDimension: .absolute(big)),
                                                              subitems: [item(third, third), item(third, third)])
                column.interItemSpacing = .fixed(gap)
                let g = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .absolute(full), heightDimension: .absolute(big)),
                                                           subitems: [item(big, big), column])
                g.interItemSpacing = .fixed(gap)
                return g
            }
            switch count {
            case 0: break
            case 1: groups.append(row([item(full, tall)], height: tall))
            case 2: groups.append(row([item(half, tall), item(half, tall)], height: tall))
            case 3: groups.append(bigWithTwo())
            default:
                // 4날 이상: 순정 규칙 아직 해독 전 (메모: fg_ann.txt +1636…+3868). 임시로 큰 칸 묶음 + 작은 칸 줄
                groups.append(bigWithTwo())
                var rest = count - 3
                while rest > 0 {
                    let k = min(3, rest)
                    groups.append(row(Array(repeating: item(third, third), count: k), height: third))
                    rest -= k
                }
            }
            let total = groups.reduce(CGFloat(0)) { $0 + $1.layoutSize.heightDimension.dimension } + CGFloat(max(0, groups.count - 1)) * gap
            // 순정 계산기가 준 자리가 있으면 그대로 (큰 카드는 그 달의 가장 중요한 날, 달마다 좌우가 번갈아 바뀜)
            let stock = self?.stockRects(section: section, size: CGSize(width: width, height: environment.container.contentSize.height),
                                         inset: inset, gap: gap)
            let whole = stock.map { rects in
                NSCollectionLayoutGroup.custom(layoutSize: .init(widthDimension: .absolute(full),
                                                                 heightDimension: .absolute(max(1, rects.map(\.maxY).max() ?? 1)))) { _ in
                    rects.map { NSCollectionLayoutGroupCustomItem(frame: $0.offsetBy(dx: -inset, dy: 0)) }
                }
            } ?? NSCollectionLayoutGroup.vertical(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(max(1, total))),
                                                         subitems: groups.isEmpty ? [NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1)))] : groups)
            whole.interItemSpacing = .fixed(gap)
            let layout = NSCollectionLayoutSection(group: whole)
            layout.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset)
            // 순정 chapterHeaderHeight 26.254, 위 32 · 아래 10 (첫 달은 안전 영역 위에서 20)
            let headerHeight = (section == 0 ? 20 : 32) + 26.254 + 10
            let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(headerHeight)),
                                                                     elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
            layout.boundarySupplementaryItems = [header]
            return layout
        }
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        mode == .years ? 1 : data.months.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        mode == .years ? data.years.count : data.months[section].days.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: MomentCell.reuse, for: indexPath) as! MomentCell
        let scale = traitCollection.displayScale
        if mode == .years {
            let year = data.years[indexPath.item]
            cell.configure(asset: year.cover, title: "\(year.year)년", subtitle: nil, large: true, pad: traitCollection.userInterfaceIdiom == .pad,
                           size: CGSize(width: collectionView.bounds.width * scale, height: collectionView.bounds.width * 0.7 * scale))
        } else {
            let day = data.months[indexPath.section].days[indexPath.item]
            let shown = collectionView.layoutAttributesForItem(at: indexPath)?.size ?? .zero
            let side = max(collectionView.bounds.width * 0.34, shown.width, shown.height)
            cell.configure(asset: day.cover, title: "\(day.day)일", subtitle: nil, large: false, pad: traitCollection.userInterfaceIdiom == .pad,
                           size: CGSize(width: side * scale, height: side * scale))
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: MonthHeaderView.reuse,
                                                                     for: indexPath) as! MonthHeaderView
        if data.months.indices.contains(indexPath.section) {
            let month = data.months[indexPath.section]
            header.label.text = "\(month.year)년 \(month.month)월"
        }
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        if mode == .years {
            let year = data.years[indexPath.item]
            // 대표 사진이 있는 달로 (순정: 누른 카드의 사진이 그 달 카드로 이어짐)
            let month = data.months.firstIndex { $0.year == year.year && $0.month == year.coverMonth } ?? year.firstMonthIndex
            if let cell = collectionView.cellForItem(at: indexPath) as? MomentCell {
                let frame = cell.convert(cell.bounds, to: view)
                anchor = Anchor(assetID: year.cover.localIdentifier, y: frame.minY,
                                image: cell.image, snapshot: view.snapshotView(afterScreenUpdates: false))
            }
            onPickYear?(month)
        } else {
            let day = data.months[indexPath.section].days[indexPath.item]
            let cell = collectionView.cellForItem(at: indexPath) as? MomentCell
            let frame = cell.map { $0.convert($0.bounds, to: view) } ?? .zero
            // 카드에 보이는 사진(순정 대표 사진)이 격자의 그 사진 자리로 날아감
            let id = cell?.assetID ?? day.firstID
            onPickDay?(id, frame, cell?.image, cell?.contentView.layer.cornerRadius ?? 0)
        }
    }
}

/// 년·월 보기의 칸: 사진이 꽉 차고 왼쪽 위에 흰 글자
final class MomentCell: UICollectionViewCell {
    static let reuse = "MomentCell"
    private let imageView = UIImageView()
    private let shade = CAGradientLayer()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var requestID: PHImageRequestID = PHInvalidImageRequestID
    private(set) var assetID: String?
    private var large = false
    private var pad = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.clipsToBounds = true
        contentView.layer.cornerCurve = .continuous
        contentView.backgroundColor = .secondarySystemBackground
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        contentView.addSubview(imageView)
        shade.colors = [UIColor.black.withAlphaComponent(0.35).cgColor, UIColor.clear.cgColor]
        contentView.layer.addSublayer(shade)
        for label in [titleLabel, subtitleLabel] {
            label.textColor = .white
            label.layer.shadowColor = UIColor.black.cgColor
            label.layer.shadowOpacity = 0.3
            label.layer.shadowRadius = 3
            label.layer.shadowOffset = .zero
            contentView.addSubview(label)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 년·월 칸 그림 기억 (바꿀 때마다 다시 받지 않게)
    static let images: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 600
        return c
    }()

    /// 그 자리에서 선명한 그림 하나만 (흐린 그림 먼저 보내지 않음)
    static let instant: PHImageRequestOptions = {
        let o = PHImageRequestOptions()
        o.isSynchronous = true
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = false
        return o
    }()

    /// 지금 보이는 그림 (넘어가는 애니메이션이 이어 씀)
    var image: UIImage? {
        guard zoomed, let image = imageView.image, let cg = image.cgImage else { return imageView.image }
        // 당겨 자른 카드는 보이는 부분만 (날아가는 그림이 커졌다 작아지지 않게)
        let side = CGFloat(min(cg.width, cg.height)) / 1.195
        let rect = CGRect(x: (CGFloat(cg.width) - side) / 2, y: (CGFloat(cg.height) - side) / 2, width: side, height: side)
        return cg.cropping(to: rect).map { UIImage(cgImage: $0, scale: image.scale, orientation: image.imageOrientation) } ?? image
    }
    private var zoomed: Bool { pad && large && abs(contentView.bounds.width - contentView.bounds.height) < 1 }

    /// 넘어오는 애니메이션: 받기 전에 앞 화면의 같은 사진을 미리 (회색 칸이 보이지 않게)
    func prefill(_ image: UIImage?) {
        if imageView.image == nil { imageView.image = image }
    }

    func configure(asset: PHAsset, title: String, subtitle: String?, large: Bool, pad: Bool = false, size: CGSize) {
        titleLabel.text = title
        self.large = large
        self.pad = pad
        titleLabel.font = pad ? .systemFont(ofSize: large ? 28 : 17, weight: large ? .bold : .semibold) : .systemFont(ofSize: large ? 22 : 16, weight: .bold)
        if pad {
            // 순정 아이패드: 위쪽이 고르게 어둡다가 풀림. 카드 밑에 옅은 그림자
            shade.colors = [0.42, 0.4, 0.18, 0].map { UIColor.black.withAlphaComponent($0).cgColor }
            shade.locations = [0, 0.34, 0.62, 1]
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.14
            layer.shadowRadius = 14
            layer.shadowOffset = CGSize(width: 0, height: 8)
        }
        subtitleLabel.text = subtitle
        subtitleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        subtitleLabel.isHidden = subtitle == nil
        contentView.layer.cornerRadius = pad ? 11.5 : (large ? 26 : 10)
        let id = asset.localIdentifier
        guard assetID != id else { return }
        assetID = id
        if requestID != PHInvalidImageRequestID { Thumbs.manager.cancelImageRequest(requestID) }
        requestID = PHInvalidImageRequestID
        // 한 번 받은 그림은 기억해 바로 씀. 없으면 선명한 그림을 그 자리에서 받음
        // (흐린 그림이 먼저 왔다가 선명한 그림으로 바뀌면 년·월로 바꿀 때 모든 칸이 깜빡여 보였음)
        let key = "\(id)|\(Int(size.width))" as NSString
        if let cached = Self.images.object(forKey: key) {
            imageView.image = cached
        } else {
            var got: UIImage?
            Thumbs.manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: Self.instant) { image, _ in
                got = image
            }
            imageView.image = got
            if let got {
                Self.images.setObject(got, forKey: key)
            } else {
                // 기기에 없는 사진(iCloud): 받아서 채움
                requestID = Thumbs.manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: Thumbs.options) { [weak self] image, info in
                    guard let self, self.assetID == id, let image else { return }
                    self.imageView.image = image
                    if (info?[PHImageResultIsDegradedKey] as? Bool) != true { Self.images.setObject(image, forKey: key) }
                }
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 순정 아이패드: 년 보기의 정사각형 카드는 사진을 1.2배로 당겨 자름
        imageView.frame = zoomed
            ? contentView.bounds.insetBy(dx: -contentView.bounds.width * 0.0975, dy: -contentView.bounds.height * 0.0975) : contentView.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = CGRect(x: 0, y: 0, width: contentView.bounds.width, height: self.pad ? (large ? 88 : 74) : min(90, contentView.bounds.height * 0.5))
        if self.pad { layer.shadowPath = UIBezierPath(roundedRect: contentView.bounds, cornerRadius: 11.5).cgPath }
        CATransaction.commit()
        if self.pad {
            titleLabel.sizeToFit()
            titleLabel.frame.origin = large ? CGPoint(x: 23, y: 18) : CGPoint(x: 11, y: 8)
            return
        }
        let pad: CGFloat = large ? 20 : 10
        titleLabel.sizeToFit()
        titleLabel.frame.origin = CGPoint(x: pad, y: pad - (large ? 2 : 3))
        subtitleLabel.sizeToFit()
        subtitleLabel.frame.origin = CGPoint(x: pad, y: titleLabel.frame.maxY)
    }
}

final class MonthHeaderView: UICollectionReusableView {
    static let reuse = "MonthHeaderView"
    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 22, weight: .bold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            // 순정: 제목 줄 높이 26.254, 카드까지 10
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            label.heightAnchor.constraint(equalToConstant: 26.254),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
