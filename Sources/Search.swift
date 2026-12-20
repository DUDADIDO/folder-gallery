import CoreLocation
import Photos
import UIKit

// MARK: - 검색 (순정 iOS 27 짜임: 큰 "검색" 제목 · 최근 항목 · 아래쪽 검색창)
// 사진 속 내용(사람·사물)으로 찾는 것은 공개 API 가 없어서, 날짜 · 앨범 · 종류 · 장소 이름으로 찾음

/// 검색 결과 한 덩어리
struct SearchHit {
    enum Kind { case album, date, type, place }
    let kind: Kind
    let title: String
    let subtitle: String
    /// 앨범이면 폴더 ID (누르면 그 앨범), 아니면 사진들
    let folderID: String?
    let assets: [PHAsset]
}

enum PhotoSearch {
    private static let recentKey = "recentSearches"

    static var recent: [String] {
        get { UserDefaults.standard.stringArray(forKey: recentKey) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(10)), forKey: recentKey) }
    }

    /// 추천: 지난 계절 ("2025년 가을")
    static func seasonSuggestion(now: Date = Date()) -> String {
        let calendar = Calendar.current
        var c = calendar.dateComponents([.year, .month], from: calendar.date(byAdding: .month, value: -3, to: now) ?? now)
        let month = c.month ?? 1
        let name = [3, 4, 5].contains(month) ? "봄" : ([6, 7, 8].contains(month) ? "여름" : ([9, 10, 11].contains(month) ? "가을" : "겨울"))
        if name == "겨울", month <= 2 { c.year = (c.year ?? 0) - 1 }
        return "\(c.year ?? 0)년 \(name)"
    }

    static func remember(_ text: String) {
        var list = recent.filter { $0 != text }
        list.insert(text, at: 0)
        recent = list
    }

    /// 검색에 나와도 되는 앨범 (숨긴 앨범은 Face ID 를 거쳐야 하므로 이름·장수·사진 모두 나오지 않게). 메인 줄에서만
    static func visibleFolders() -> [Folder] {
        let snapshot = Library.shared.snapshot
        let hidden = snapshot.hiddenIDs
        return snapshot.folders.filter { !hidden.contains($0.id) }
    }

    /// assets 는 보관함 전체 (오래된 것이 앞). 뒤에서 부르므로 snapshot 은 메인 줄에서 미리 받아 온 것
    static func search(_ raw: String, assets: [PHAsset], folders: [Folder], snapshot: Snapshot) -> [SearchHit] {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        var hits: [SearchHit] = []
        let lower = text.lowercased()

        // 앨범 이름
        for folder in folders where folder.title.lowercased().contains(lower) {
            let count = snapshot.items[folder.id]?.count ?? 0
            hits.append(SearchHit(kind: .album, title: folder.title, subtitle: "앨범 · \(count.formatted())개의 항목",
                                  folderID: folder.id, assets: []))
        }

        // 종류
        let types: [(String, [String], (PHAsset) -> Bool)] = [
            ("비디오", ["동영상", "비디오", "영상", "video"], { $0.mediaType == .video }),
            ("스크린샷", ["스크린샷", "screenshot", "캡처"], { $0.mediaSubtypes.contains(.photoScreenshot) }),
            ("즐겨찾기", ["즐겨찾기", "좋아요", "favorite"], { $0.isFavorite }),
            ("Live Photo", ["live", "라이브"], { $0.mediaSubtypes.contains(.photoLive) }),
            ("인물 사진", ["인물", "portrait"], { $0.mediaSubtypes.contains(.photoDepthEffect) }),
            ("파노라마", ["파노라마", "panorama"], { $0.mediaSubtypes.contains(.photoPanorama) }),
        ]
        for (name, words, test) in types where words.contains(where: { $0.hasPrefix(lower) || lower.hasPrefix($0) }) {
            let found = assets.filter(test)
            if !found.isEmpty {
                hits.append(SearchHit(kind: .type, title: name, subtitle: "\(found.count.formatted())개의 항목", folderID: nil, assets: found))
            }
        }

        // 날짜: 2025년 · 9월 · 26일 · 2025년 9월 · 오늘 · 어제 · 올해 · 작년
        if let match = dateMatcher(text) {
            let found = assets.filter { $0.creationDate.map(match.test) ?? false }
            if !found.isEmpty {
                hits.append(SearchHit(kind: .date, title: match.title, subtitle: "\(found.count.formatted())개의 항목", folderID: nil, assets: found))
            }
        }

        // 장소: 이미 알아 둔 장소 이름에서만 (새로 알아보지는 않음)
        var places: [String: [PHAsset]] = [:]
        for asset in assets {
            guard let location = asset.location, let name = PlaceNames.shared.cachedName(location),
                  name.lowercased().contains(lower) else { continue }
            places[name, default: []].append(asset)
        }
        for (name, found) in places.sorted(by: { $0.value.count > $1.value.count }).prefix(8) {
            hits.append(SearchHit(kind: .place, title: name, subtitle: "장소 · \(found.count.formatted())개의 항목", folderID: nil, assets: found))
        }
        return hits
    }

    private struct DateMatch {
        let title: String
        let test: (Date) -> Bool
    }

    private static func dateMatcher(_ text: String) -> DateMatch? {
        let calendar = Calendar.current
        let now = Date()
        let thisYear = calendar.component(.year, from: now)
        if text == "오늘" { return DateMatch(title: "오늘") { calendar.isDateInToday($0) } }
        if text == "어제" { return DateMatch(title: "어제") { calendar.isDateInYesterday($0) } }
        if text == "올해" { return DateMatch(title: "\(thisYear)년") { calendar.component(.year, from: $0) == thisYear } }
        if text == "작년" { return DateMatch(title: "\(thisYear - 1)년") { calendar.component(.year, from: $0) == thisYear - 1 } }

        // 계절: "2025년 가을", "가을"
        let seasons: [(String, [Int])] = [("봄", [3, 4, 5]), ("여름", [6, 7, 8]), ("가을", [9, 10, 11]), ("겨울", [12, 1, 2])]
        if let season = seasons.first(where: { text.hasSuffix($0.0) }) {
            let yearText = text.dropLast(season.0.count).filter(\.isNumber)
            let year = Int(yearText)
            let title = (year.map { "\($0)년 " } ?? "") + season.0
            return DateMatch(title: title) { date in
                let c = calendar.dateComponents([.year, .month], from: date)
                guard let month = c.month, season.1.contains(month) else { return false }
                guard let year else { return true }
                // 겨울은 12월이 그해, 1·2월은 다음 해
                let seasonYear = (season.0 == "겨울" && month <= 2) ? (c.year ?? 0) - 1 : (c.year ?? 0)
                return seasonYear == year
            }
        }

        func number(before suffix: String) -> Int? {
            guard let range = text.range(of: "(\\d+)\\s*" + suffix, options: .regularExpression) else { return nil }
            return Int(text[range].filter(\.isNumber))
        }
        var year = number(before: "년")
        let month = number(before: "월")
        let day = number(before: "일")
        // "2025" 처럼 숫자만
        if year == nil, month == nil, day == nil, let value = Int(text), value >= 1900, value <= thisYear + 1 { year = value }
        guard year != nil || month != nil || day != nil else { return nil }
        if let month, !(1...12).contains(month) { return nil }
        if let day, !(1...31).contains(day) { return nil }
        var parts: [String] = []
        if let year { parts.append("\(year)년") }
        if let month { parts.append("\(month)월") }
        if let day { parts.append("\(day)일") }
        return DateMatch(title: parts.joined(separator: " ")) { date in
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            return (year == nil || c.year == year) && (month == nil || c.month == month) && (day == nil || c.day == day)
        }
    }
}

final class SearchViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate {
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let searchBar = UISearchBar()
    private var hits: [SearchHit] = []
    private var assets: [PHAsset] = []
    private var searchToken = 0

    /// 앨범 결과를 누름 (그 앨범을 엶)
    var onOpenFolder: ((String) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "검색"
        // 순정 iOS 27: 위 막대 없이 맨 위에 큰 "검색", 결과가 있으면 그 밑에 [사진(N) | 모음(N)]
        bigTitle.text = "검색"
        bigTitle.font = .systemFont(ofSize: 34, weight: .bold)
        bigTitle.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bigTitle)
        segment.translatesAutoresizingMaskIntoConstraints = false
        segment.selectedSegmentIndex = 0
        segment.isHidden = true
        segment.addAction(UIAction { [weak self] _ in self?.applyResultMode() }, for: .valueChanged)
        view.addSubview(segment)

        // 순정 검색 화면처럼 흰 바탕
        tableView.backgroundColor = .systemBackground
        tableView.dataSource = self
        tableView.delegate = self
        tableView.keyboardDismissMode = .interactive
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "hit")
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        // 순정처럼 검색창은 아래 (키보드 바로 위)
        searchBar.placeholder = "보관함 검색…"
        searchBar.searchBarStyle = .minimal
        searchBar.delegate = self
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(searchBar)
        // 검색창 옆 X (순정): 검색을 끝냄
        var close = UIButton.Configuration.plain()
        if #available(iOS 26.0, *) { close = .glass() }
        close.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium))
        close.cornerStyle = .capsule
        closeButton.configuration = close
        closeButton.tintColor = .label
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.addAction(UIAction { [weak self] _ in self?.endSearch() }, for: .primaryActionTriggered)
        view.addSubview(closeButton)
        resultsContainer.translatesAutoresizingMaskIntoConstraints = false
        resultsContainer.isHidden = true
        view.addSubview(resultsContainer)
        tableTop = tableView.topAnchor.constraint(equalTo: bigTitle.bottomAnchor, constant: 4)
        NSLayoutConstraint.activate([
            bigTitle.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 2),
            bigTitle.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            segment.topAnchor.constraint(equalTo: bigTitle.bottomAnchor, constant: 14),
            segment.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            segment.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            segment.heightAnchor.constraint(equalToConstant: 44),
            tableTop,
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: searchBar.topAnchor),
            resultsContainer.topAnchor.constraint(equalTo: segment.bottomAnchor, constant: 10),
            resultsContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            resultsContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            resultsContainer.bottomAnchor.constraint(equalTo: searchBar.topAnchor),
            searchBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            searchBar.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: 0),
            searchBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: 2),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: searchBar.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 48),
            closeButton.heightAnchor.constraint(equalToConstant: 48),
        ])

        loadAssets()
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged), name: Library.didChange, object: nil)
    }

    private var loadedVersion: Int?

    /// 보관함 전체를 뒤에서 읽어 둠. 끝나면 보이던 결과도 새 목록으로
    private func loadAssets() {
        let list = Library.shared.list(for: "all", newestFirst: false)
        loadedVersion = list.version
        DispatchQueue.global(qos: .userInitiated).async {
            let all = list.array()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadedVersion == list.version else { return }
                self.assets = all
                if self.showingRecent { self.refreshHome() } else { self.runSearch(after: 0) }
            }
        }
    }

    /// 새 사진·지운 사진·앨범 바뀜을 결과에 반영
    @objc private func libraryChanged() {
        if Library.shared.list(for: "all", newestFirst: false).version != loadedVersion {
            loadAssets()
        } else if !showingRecent {
            runSearch(after: 0.3)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 결과 사진을 열 때는 보기 화면이 제 막대를 씀
        navigationController?.setNavigationBarHidden(false, animated: animated)
        returningFromChild = navigationController?.topViewController !== self && navigationController?.viewControllers.contains(self) == true
        if returningFromChild { searchBar.resignFirstResponder() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 처음 들어올 때만 바로 입력 (결과 사진을 보고 돌아올 때는 키보드 없이)
        if !returningFromChild { searchBar.becomeFirstResponder() }
        returningFromChild = false
        refreshHome()
    }

    private var returningFromChild = false
    private let bigTitle = UILabel()
    private let closeButton = UIButton(type: .system)
    private let segment = UISegmentedControl(items: ["사진", "모음"])
    fileprivate let resultsContainer = UIView()
    fileprivate var resultsGrid: SearchResultsViewController?
    private var tableTop: NSLayoutConstraint!

    /// X: 검색을 끝냄 (따로 띄웠으면 닫고, 탭이면 글자를 지우고 보관함으로)
    private func endSearch() {
        searchBar.text = nil
        searchBar(searchBar, textDidChange: "")
        searchBar.resignFirstResponder()
        if navigationController?.presentingViewController != nil {
            dismiss(animated: true)
        } else {
            if let tabs = tabBarController, let first = tabs.tabNavigations.first { tabs.select(navigation: first) }
        }
    }

    /// 결과: [사진(N) | 모음(N)]. 사진은 맞는 사진을 모두 모은 격자, 모음은 앨범·날짜·장소·종류 줄
    private func updateResultMode(photos: [PHAsset]) {
        let searching = !showingRecent
        segment.isHidden = !searching
        segment.setTitle("사진(\(photos.count.formatted()))", forSegmentAt: 0)
        segment.setTitle("모음(\(hits.count.formatted()))", forSegmentAt: 1)
        tableTop.isActive = false
        tableTop = searching
            ? tableView.topAnchor.constraint(equalTo: segment.bottomAnchor, constant: 4)
            : tableView.topAnchor.constraint(equalTo: bigTitle.bottomAnchor, constant: 4)
        tableTop.isActive = true
        if let grid = resultsGrid {
            grid.update(photos)
            applyResultMode()
            return
        }
        let grid = SearchResultsViewController(title: searchBar.text ?? "", assets: photos)
        grid.onOpen = { [weak self] in
            guard let self, let text = self.searchBar.text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return }
            PhotoSearch.remember(text)
        }
        addChild(grid)
        grid.view.frame = resultsContainer.bounds
        grid.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        resultsContainer.addSubview(grid.view)
        grid.didMove(toParent: self)
        resultsGrid = grid
        applyResultMode()
    }

    private func applyResultMode() {
        let searching = !showingRecent
        let photos = searching && segment.selectedSegmentIndex == 0
        resultsContainer.isHidden = !photos
        tableView.isHidden = photos
    }

    // MARK: 첫 화면 (순정: 최근 항목 사진 카드 + 추천 칩)

    private let homeHeader = SearchHomeHeader()

    private func refreshHome() {
        guard showingRecent else { tableView.tableHeaderView = nil; return }
        let recent = PhotoSearch.recent.prefix(6)
        let folders = PhotoSearch.visibleFolders()
        let snapshot = Library.shared.snapshot
        let current = assets
        let suggestion = PhotoSearch.seasonSuggestion()
        let seen = Prefs.viewed
        DispatchQueue.global(qos: .userInitiated).async {
            let cards: [(String, PHAsset?)] = recent.map { text in
                let hit = PhotoSearch.search(text, assets: current, folders: folders, snapshot: snapshot).first
                return (text, hit?.assets.last ?? hit.flatMap { $0.folderID }.flatMap { snapshot.cover($0) })
            }
            var found: [String: PHAsset] = [:]
            if !seen.isEmpty {
                PHAsset.fetchAssets(withLocalIdentifiers: seen, options: nil).enumerateObjects { asset, _, _ in found[asset.localIdentifier] = asset }
            }
            let viewed = seen.compactMap { found[$0] }
            let hasSuggestion = !PhotoSearch.search(suggestion, assets: current, folders: [], snapshot: snapshot).isEmpty
            DispatchQueue.main.async { [weak self] in
                guard let self, self.showingRecent else { return }
                self.viewed = viewed
                self.tableView.reloadData()
                self.homeHeader.configure(cards: cards, suggestions: hasSuggestion ? [suggestion] : [])
                self.homeHeader.onPick = { [weak self] text in
                    guard let self else { return }
                    self.searchBar.text = text
                    self.searchBar(self.searchBar, textDidChange: text)
                }
                self.homeHeader.onClear = { [weak self] in
                    PhotoSearch.recent = []
                    Prefs.viewed = []
                    self?.refreshHome()
                    self?.tableView.reloadData()
                }
                let width = self.tableView.bounds.width
                self.homeHeader.frame = CGRect(x: 0, y: 0, width: width, height: self.homeHeader.preferredHeight)
                self.tableView.tableHeaderView = self.homeHeader
            }
        }
    }

    private var showingRecent: Bool { (searchBar.text ?? "").trimmingCharacters(in: .whitespaces).isEmpty }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        if searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            refreshHome()
        } else {
            tableView.tableHeaderView = nil
        }
        runSearch(after: 0.12)
    }

    /// 뒤에서 찾고 결과 사진까지 모은 뒤 한 번에 보임. 글자를 이어 치는 동안은 잠깐 기다림 (칠 때마다 전부 찾으면 입력이 버벅임)
    private func runSearch(after delay: TimeInterval) {
        searchToken += 1
        let token = searchToken
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, token == self.searchToken else { return }
            let text = self.searchBar.text ?? ""
            let folders = PhotoSearch.visibleFolders()
            let snapshot = Library.shared.snapshot
            let current = self.assets
            DispatchQueue.global(qos: .userInitiated).async {
                let found = PhotoSearch.search(text, assets: current, folders: folders, snapshot: snapshot)
                var seen = Set<String>()
                var photos: [PHAsset] = []
                for hit in found {
                    let list = hit.folderID.map { snapshot.items[$0]?.array() ?? [] } ?? hit.assets
                    for asset in list where seen.insert(asset.localIdentifier).inserted { photos.append(asset) }
                }
                photos.sort { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
                DispatchQueue.main.async { [weak self] in
                    guard let self, token == self.searchToken else { return }
                    self.hits = found
                    self.tableView.reloadData()
                    self.updateResultMode(photos: photos)
                }
            }
        }
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        let text = (searchBar.text ?? "").trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { PhotoSearch.remember(text) }
        searchBar.resignFirstResponder()
    }

    func numberOfSections(in tableView: UITableView) -> Int { 1 }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if showingRecent { return nil }
        return hits.isEmpty ? "결과 없음" : nil
    }

    /// 순정: 결과가 없으면 안내 문구
    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if showingRecent || !hits.isEmpty { return nil }
        let text = (searchBar.text ?? "").trimmingCharacters(in: .whitespaces)
        return "‘\(text)’에 관한 결과가 없습니다. 새로운 검색을 시도하십시오."
    }

    /// 최근 확인한 사진 (지운 사진은 빠짐, 새것이 앞). 숨긴 앨범에서 본 것은 애초에 적지 않음
    private var viewed: [PHAsset] = []

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        showingRecent ? (viewed.isEmpty ? 0 : 1) : hits.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "hit", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        if showingRecent {
            content.text = "최근 확인한 항목"
            content.image = UIImage(systemName: "eye")
            content.secondaryText = "\(viewed.count.formatted())개의 항목"
            content.secondaryTextProperties.color = .secondaryLabel
        } else {
            let hit = hits[indexPath.row]
            content.text = hit.title
            content.secondaryText = hit.subtitle
            content.secondaryTextProperties.color = .secondaryLabel
            switch hit.kind {
            case .album: content.image = UIImage(systemName: "rectangle.stack")
            case .date: content.image = UIImage(systemName: "calendar")
            case .type: content.image = UIImage(systemName: "photo.on.rectangle.angled")
            case .place: content.image = UIImage(systemName: "mappin.and.ellipse")
            }
        }
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if showingRecent {
            navigationController?.pushViewController(SearchResultsViewController(title: "최근 확인한 항목", assets: viewed), animated: true)
            return
        }
        let hit = hits[indexPath.row]
        if let text = searchBar.text?.trimmingCharacters(in: .whitespaces), !text.isEmpty { PhotoSearch.remember(text) }
        if let folderID = hit.folderID {
            if navigationController?.presentingViewController != nil {
                dismiss(animated: true) { [onOpenFolder] in onOpenFolder?(folderID) }
            } else {
                searchBar.resignFirstResponder()
                onOpenFolder?(folderID)
            }
            return
        }
        navigationController?.pushViewController(SearchResultsViewController(title: hit.title, assets: hit.assets), animated: true)
    }
}

/// 검색 결과 사진 (3칸, 누르면 보기 화면)
final class SearchResultsViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    private var assets: [PHAsset]
    private var collectionView: UICollectionView!
    /// 사진을 열 때 (최근 검색에 남기기)
    var onOpen: (() -> Void)?

    init(title: String, assets: [PHAsset]) {
        self.assets = assets
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 2
        layout.minimumLineSpacing = 2
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .onDrag   // 결과를 훑으면 자판이 내려감 (순정)
        collectionView.register(AssetCell.self, forCellWithReuseIdentifier: AssetCell.reuse)
        view.addSubview(collectionView)
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged), name: Library.didChange, object: nil)
    }

    /// 결과를 바꿈. 같은 사진들이면 새 값만 받고 다시 그리지 않음 (스크롤이 튀지 않게)
    func update(_ fresh: [PHAsset]) {
        let same = fresh.count == assets.count && zip(fresh, assets).allSatisfy { $0.localIdentifier == $1.localIdentifier }
        assets = fresh
        guard isViewLoaded else { return }
        if same {
            for path in collectionView.indexPathsForVisibleItems {
                (collectionView.cellForItem(at: path) as? AssetCell)?.setFavorite(fresh[path.item].isFavorite)
            }
        } else {
            collectionView.reloadData()
        }
    }

    /// 지운 사진은 빼고 바뀐 값(즐겨찾기)은 새로
    @objc private func libraryChanged() {
        let shown = assets
        DispatchQueue.global(qos: .userInitiated).async {
            var found: [String: PHAsset] = [:]
            PHAsset.fetchAssets(withLocalIdentifiers: shown.map(\.localIdentifier), options: nil)
                .enumerateObjects { asset, _, _ in found[asset.localIdentifier] = asset }
            let fresh = shown.compactMap { found[$0.localIdentifier] }
            DispatchQueue.main.async { [weak self] in
                // 그사이 다른 검색 결과로 바뀌었으면 버림
                guard let self, self.assets.count == shown.count, self.assets.first === shown.first, self.assets.last === shown.last else { return }
                self.update(fresh)
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // 아이폰 3칸, 아이패드(넓음) 5칸
        let perRow: CGFloat = traitCollection.isWide ? 5 : 3
        let side = floor((view.bounds.width - 2 * (perRow - 1)) / perRow)
        (collectionView.collectionViewLayout as? UICollectionViewFlowLayout)?.itemSize = CGSize(width: side, height: side)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { assets.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: AssetCell.reuse, for: indexPath) as! AssetCell
        let asset = assets[indexPath.item]
        let id = asset.localIdentifier
        cell.assetID = id
        cell.spokenAsset = asset
        cell.imageView.image = nil
        cell.setDuration(asset.mediaType == .video ? asset.duration : nil)
        cell.setFavorite(asset.isFavorite)
        let scale = traitCollection.displayScale
        let side = view.bounds.width / 3 * scale
        cell.requestID = Thumbs.manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                     contentMode: .aspectFill, options: Thumbs.options) { [weak cell] image, _ in
            guard let cell, cell.assetID == id, let image else { return }
            cell.imageView.image = image
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let viewer = ViewerViewController(list: AssetList.make(assets), index: indexPath.item, folderID: "search",
                                          newestFirst: false, sourceAlbumID: nil)
        onOpen?()
        viewer.fallbackBounds = navigationController?.view.bounds ?? view.bounds
        // 검색 결과는 보관함 목록에 없어서, 사진이 바뀌면 같은 사진들을 새 값으로 다시 받음 (안 그러면 빈 목록으로 보고 닫힘)
        let ids = assets.map(\.localIdentifier)
        viewer.listProvider = {
            var found: [String: PHAsset] = [:]
            PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in found[asset.localIdentifier] = asset }
            return AssetList.make(ids.compactMap { found[$0] })
        }
        navigationController?.pushViewController(viewer, animated: true)
    }
}

extension SearchResultsViewController: PhotoGridSource {
    var transitionScrollView: UIScrollView? { collectionView }

    func transitionSource(forAssetID id: String, near hint: Int?, reveal: Bool) -> (view: UIView, image: UIImage?)? {
        guard isViewLoaded, let item = assets.firstIndex(where: { $0.localIdentifier == id }) else { return nil }
        let path = IndexPath(item: item, section: 0)
        if reveal, let frame = collectionView.layoutAttributesForItem(at: path)?.frame {
            let inset = collectionView.adjustedContentInset
            let visible = collectionView.bounds.inset(by: inset)
            if !visible.contains(frame) {
                collectionView.scrollToItem(at: path, at: frame.minY < visible.minY ? .top : .bottom, animated: false)
                collectionView.layoutIfNeeded()
            }
        }
        guard let cell = collectionView.cellForItem(at: path) as? AssetCell else { return nil }
        return (cell.zoomSourceView, cell.imageView.image)
    }
}

/// 검색 화면 안에 든 결과 격자에서 열고 닫을 때 (맨 위 화면은 이 화면)
extension SearchViewController: PhotoGridSource {
    var transitionScrollView: UIScrollView? { resultsGrid?.transitionScrollView }

    func transitionSource(forAssetID id: String, near hint: Int?, reveal: Bool) -> (view: UIView, image: UIImage?)? {
        guard !resultsContainer.isHidden else { return nil }
        return resultsGrid?.transitionSource(forAssetID: id, near: hint, reveal: reveal)
    }
}

/// 검색 첫 화면 머리: "최근 항목 [지우기]" + 사진 카드 줄 + 추천 칩
final class SearchHomeHeader: UIView {
    var onPick: ((String) -> Void)?
    var onClear: (() -> Void)?
    private let title = UILabel()
    private let clear = UIButton(type: .system)
    private let scroll = UIScrollView()
    private let chips = UIStackView()
    private var hasCards = false

    var preferredHeight: CGFloat { (hasCards ? 44 + 132 : 0) + (chips.arrangedSubviews.isEmpty ? 0 : 60) + 8 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        // 단추·칩 높이가 정해져 있어 글자가 잘리지 않는 크기까지만
        maximumContentSizeCategory = .extraExtraLarge
        title.text = "최근 항목"
        title.font = .systemFont(ofSize: 22, weight: .bold)
        addSubview(title)
        var config = UIButton.Configuration.gray()
        config.title = "지우기"
        config.cornerStyle = .capsule
        config.buttonSize = .small
        clear.configuration = config
        clear.addAction(UIAction { [weak self] _ in self?.onClear?() }, for: .primaryActionTriggered)
        addSubview(clear)
        scroll.showsHorizontalScrollIndicator = false
        addSubview(scroll)
        chips.axis = .horizontal
        chips.spacing = 8
        addSubview(chips)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(cards: [(String, PHAsset?)], suggestions: [String]) {
        scroll.subviews.forEach { $0.removeFromSuperview() }
        hasCards = !cards.isEmpty
        title.isHidden = !hasCards
        clear.isHidden = !hasCards
        var x: CGFloat = 16
        for (text, asset) in cards {
            let card = UIButton(type: .custom)
            card.frame = CGRect(x: x, y: 0, width: 132, height: 132)
            card.layer.cornerRadius = 16
            card.layer.cornerCurve = .continuous
            card.clipsToBounds = true
            card.accessibilityLabel = "최근 검색, \(text)"
            card.backgroundColor = .secondarySystemBackground
            let image = UIImageView(frame: card.bounds)
            image.contentMode = .scaleAspectFill
            image.clipsToBounds = true
            card.addSubview(image)
            let shade = CAGradientLayer()
            shade.frame = CGRect(x: 0, y: 72, width: 132, height: 60)
            shade.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.5).cgColor]
            card.layer.addSublayer(shade)
            let label = UILabel(frame: CGRect(x: 10, y: 100, width: 112, height: 22))
            label.text = "‘\(text)’"
            label.font = .systemFont(ofSize: 15, weight: .semibold)
            label.textColor = .white
            card.addSubview(label)
            if let asset {
                Thumbs.manager.requestImage(for: asset, targetSize: CGSize(width: 300, height: 300), contentMode: .aspectFill,
                                            options: Thumbs.options) { result, _ in image.image = result }
            }
            card.addAction(UIAction { [weak self] _ in self?.onPick?(text) }, for: .primaryActionTriggered)
            scroll.addSubview(card)
            x += 140
        }
        scroll.contentSize = CGSize(width: x + 8, height: 132)
        chips.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for text in suggestions {
            var config = UIButton.Configuration.filled()
            config.title = text
            config.baseBackgroundColor = .secondarySystemBackground
            config.baseForegroundColor = .label
            config.cornerStyle = .capsule
            let chip = UIButton(configuration: config)
            chip.layer.shadowColor = UIColor.black.cgColor
            chip.layer.shadowOpacity = 0.12
            chip.layer.shadowRadius = 8
            chip.layer.shadowOffset = CGSize(width: 0, height: 2)
            chip.addAction(UIAction { [weak self] _ in self?.onPick?(text) }, for: .primaryActionTriggered)
            chips.addArrangedSubview(chip)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var y: CGFloat = 0
        if hasCards {
            title.frame = CGRect(x: 16, y: 4, width: 200, height: 30)
            clear.sizeToFit()
            clear.frame = CGRect(x: bounds.width - 16 - clear.bounds.width, y: 4, width: clear.bounds.width, height: 30)
            y = 44
            scroll.frame = CGRect(x: 0, y: y, width: bounds.width, height: 132)
            y += 132
        }
        chips.frame = CGRect(x: 16, y: y + 16, width: chips.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width, height: 36)
    }
}
