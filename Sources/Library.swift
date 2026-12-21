import ImageIO
import MetalKit
import Photos
import UIKit

struct Folder: Hashable {
    enum Section: Int {
        case auto = 0, apps = 1, user = 2
    }
    let id: String
    let title: String
    let symbol: String
    let section: Section

    static let albumPrefix = "album:"
    static let listPrefix = "list:"
    /// 사진 보관함에 없는 가상 앨범 (사진 정리 앱의 숨김 목록)
    static let virtualPrefix = "virtual:"
    var isVirtual: Bool { id.hasPrefix(Folder.virtualPrefix) || id.hasPrefix(Folder.listPrefix + "virtual-") }

    /// 사진 앱의 폴더(앨범을 담는 것)인지
    var isGroup: Bool { id.hasPrefix(Folder.listPrefix) }
    /// 사진 앱의 앨범인지
    var isUser: Bool { id.hasPrefix(Folder.albumPrefix) }
    /// 자동 분류 앨범(카메라·스크린샷·앱별…)인지
    var isAuto: Bool { !isGroup && !isUser && !id.hasPrefix(Folder.virtualPrefix) }
    var albumID: String? { isUser ? String(id.dropFirst(Folder.albumPrefix.count)) : nil }
    var listID: String? { isGroup ? String(id.dropFirst(Folder.listPrefix.count)) : nil }
}

struct Snapshot {
    /// 자동 분류 앨범 + 사진 앱 앨범 전부(폴더 안에 있는 것도, 이름순)
    var folders: [Folder] = []
    /// 앨범 ID → 사진(최신순). "all" = 보관함, "unsorted" = 어느 앨범에도 없는 사진.
    /// 보관함·사진 앱 앨범·동영상·즐겨찾기는 사진 앱에서 바로 읽는 목록, 자동 분류는 배열
    var items: [String: AssetList] = [:]
    /// 사진 앱의 앨범·폴더 구조. "top" 또는 폴더 ID → 안에 든 것(사진 앱에서 정한 순서)
    var children: [String: [String]] = [:]
    /// 사진 앱의 앨범·폴더
    var nodes: [String: Folder] = [:]
    /// 사진 앱 앨범 ID → 대표 사진 (사진 앱이 정한 것)
    var covers: [String: PHAsset] = [:]
    var pending = 0
    var total = 0
    var loaded = false
    /// 켤 때 먼저 보여 주는 목록에서 아직 임시인 앨범 (자동 분류·미분류: 사진 목록이 비었거나 표지 한 장뿐).
    /// 이 앨범들은 비었다·몇 장이다를 판단하면 안 됨. 전체 목록이 오면 비어 있음
    var provisional: Set<String> = []

    static let top = "top"

    /// 이 앨범의 사진 목록이 아직 임시인지 (처음 목록이 오기 전에는 모두)
    func isProvisional(_ id: String) -> Bool {
        !loaded || provisional.contains(id)
    }

    var autoFolders: [Folder] { folders.filter { $0.isAuto } }

    /// 표지 사진: 사진 앱 앨범은 그 앨범의 대표 사진, 없으면 가장 최근 사진
    func cover(_ id: String) -> PHAsset? {
        covers[id] ?? items[id]?.first
    }

    /// 숨긴 앨범과, 숨긴 폴더 안에 든 것 모두 (검색·메뉴·사이드바처럼 Face ID 를 거치지 않는 곳에서 뺌)
    var hiddenIDs: Set<String> {
        var result = Prefs.hiddenAlbums
        var queue = Array(result)
        while let id = queue.popLast() {
            for child in children[id] ?? [] where result.insert(child).inserted { queue.append(child) }
        }
        return result
    }

    /// 폴더 안(하위 폴더 포함)의 앨범들. skipping 에 든 앨범·폴더는 그 안까지 건너뜀
    func albums(under id: String, skipping: Set<String> = []) -> [Folder] {
        var result: [Folder] = []
        for child in children[id] ?? [] where !skipping.contains(child) {
            guard let node = nodes[child] else { continue }
            if node.isGroup {
                result.append(contentsOf: albums(under: child, skipping: skipping))
            } else {
                result.append(node)
            }
        }
        return result
    }
}

/// 사진 보관함을 읽어 앨범별 목록을 만들고, 바뀌면 알림
final class Library: NSObject, PHPhotoLibraryChangeObserver {
    static let shared = Library()
    static let didChange = Notification.Name("Library.didChange")

    /// 메인 줄에서만. 대입할 때마다 밖에서 넣은 가상 앨범·폴더(Extras)를 덧붙임
    private(set) var snapshot = Snapshot() {
        didSet { if !applyingExtras { applyExtras() } }
    }

    /// 사진 보관함에 없는 앨범·폴더를 앨범 화면·격자·보기 화면에 그대로 쓰게 함 (사진 정리 앱의 숨김 목록).
    /// 앨범 id 는 Folder.virtualPrefix 로, 폴더 id 는 Folder.listPrefix + "virtual-" 로 시작
    struct Extras {
        var nodes: [String: Folder] = [:]
        var children: [String: [String]] = [:]
        var items: [String: AssetList] = [:]
        var covers: [String: PHAsset] = [:]
        /// 앨범에 넣은 순서 ('사용자 설정 순서'용)
        var ordered: [String: [PHAsset]] = [:]
    }
    /// 가상 앨범의 사진을 넣은 순서로 (가상 앨범이 아니면 nil)
    private(set) var extraOrder: [String: [PHAsset]] = [:]
    static var extrasProvider: (() -> Extras)?
    private var appliedExtraKeys: (nodes: [String], children: [String], items: [String]) = ([], [], [])
    private var applyingExtras = false

    private func applyExtras() {
        applyingExtras = true
        defer { applyingExtras = false }
        var snap = snapshot
        for key in appliedExtraKeys.nodes { snap.nodes[key] = nil; snap.covers[key] = nil }
        for key in appliedExtraKeys.children { snap.children[key] = nil }
        for key in appliedExtraKeys.items { snap.items[key] = nil }
        let extras = Library.extrasProvider?() ?? Extras()
        snap.nodes.merge(extras.nodes) { _, new in new }
        snap.children.merge(extras.children) { _, new in new }
        snap.items.merge(extras.items) { _, new in new }
        snap.covers.merge(extras.covers) { _, new in new }
        extraOrder = extras.ordered
        appliedExtraKeys = (Array(extras.nodes.keys), Array(extras.children.keys), Array(extras.items.keys))
        snapshot = snap
    }

    /// 가상 앨범이 바뀌었을 때 (밖에서 부름): 다시 덧붙이고 화면들에 알림
    func extrasChanged() {
        applyExtras()
        NotificationCenter.default.post(name: Library.didChange, object: nil)
    }
    private(set) var status: PHAuthorizationStatus = .notDetermined    // 메인 줄에서만
    let classifier = Classifier()

    private let work = DispatchQueue(label: "gallery.library", qos: .userInitiated)
    /// 날짜별 묶음 계산 (전체 목록 만들기를 기다리지 않게 따로)
    private let sectionWork = DispatchQueue(label: "gallery.sections", qos: .userInitiated)
    private var rebuildScheduled = false
    private var started = false

    /// 사진 앱에서 바로 읽는 목록 (보관함 "all", 사진 앱 앨범 "album:…", "videos", "favorites").
    /// 다시 만들 때도 그대로 두고, 사진 보관함이 바뀌면 바뀐 것만 갈아 끼움 (work 줄에서만)
    private struct HeldFetch {
        var result: PHFetchResult<PHAsset>
        var version: Int
    }
    private var heldFetches: [String: HeldFetch] = [:]
    private var nextVersion = 1
    /// 마지막으로 메인 줄에 보낸 목록과 그중 임시인 앨범 (work 줄에서만). 지우거나 옮길 때 여기서 바로 뺌
    private var workItems: [String: AssetList] = [:]
    private var workProvisional: Set<String> = []
    /// 날짜별 묶음: 목록 ID → (version, 묶음) (메인 줄에서만)
    private var sectionCache: [String: (version: Int, sections: DaySections)] = [:]

    /// 자동 분류를 쓸지 (끄면 분류 작업도 멈추고 첫 화면에서 자동 분류 칸을 감춤. 사진 앱은 원래 안 건드림)
    var autoClassify: Bool {
        get { UserDefaults.standard.object(forKey: "autoClassify") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "autoClassify")
            if newValue { scheduleRebuild() }
            NotificationCenter.default.post(name: Library.didChange, object: nil)
        }
    }

    /// 앨범에 넣은 사진을 자동 분류 앨범(카메라 등)에서 숨길지
    var hideMoved: Bool {
        get { UserDefaults.standard.object(forKey: "hideMoved") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "hideMoved")
            scheduleRebuild()
        }
    }

    var canRead: Bool { status == .authorized || status == .limited }

    func start() {
        guard !started else { return }
        started = true
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
                DispatchQueue.main.async {
                    self.status = newStatus
                    self.begin()
                }
            }
        } else {
            begin()
        }
    }

    private func begin() {
        NotificationCenter.default.post(name: Library.didChange, object: nil)
        guard canRead else { return }
        PHPhotoLibrary.shared().register(self)
        classifier.onProgress = { [weak self] in
            DispatchQueue.main.async { self?.scheduleRebuild() }
        }
        // 처음 한 번은 기다리지 않음: 앨범 구조·표지만으로 된 임시 목록을 바로 보여 주고, 이어서 전체 목록을 만듦
        let hide = hideMoved
        work.async {
            let quick = self.quickBuild()
            self.workItems = quick.items
            self.workProvisional = quick.provisional
            DispatchQueue.main.async {
                // 전체 목록이 이미 들어왔으면 임시 목록으로 덮지 않음
                guard !self.snapshot.loaded else { return }
                self.snapshot = quick
                NotificationCenter.default.post(name: Library.didChange, object: nil)
            }
            self.rebuildNow(hideMoved: hide)
        }
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        work.async {
            // 들고 있는 목록마다 바뀐 게 있으면 새 결과로. 사진이 들어오거나 빠지거나 옮겨졌을 때만 version 을 바꿈
            // (즐겨찾기·편집처럼 내용만 바뀌면 version 은 그대로, 사진은 새 값)
            var replaced: [String: AssetList] = [:]
            // 지워진 사진 (보관함에서 빠짐)과 사진 앱 앨범에 새로 들어간 사진
            var deletedIDs = Set<String>()
            var movedIDs = Set<String>()
            for (key, held) in self.heldFetches {
                guard let details = changeInstance.changeDetails(for: held.result) else { continue }
                if details.hasIncrementalChanges {
                    if key == "all" {
                        for asset in details.removedObjects { deletedIDs.insert(asset.localIdentifier) }
                    } else if key.hasPrefix(Folder.albumPrefix) {
                        for asset in details.insertedObjects { movedIDs.insert(asset.localIdentifier) }
                    }
                }
                var updated = held
                updated.result = details.fetchResultAfterChanges
                let reordered = !details.hasIncrementalChanges
                    || (details.insertedIndexes?.count ?? 0) > 0
                    || (details.removedIndexes?.count ?? 0) > 0
                    || details.hasMoves
                if reordered {
                    updated.version = self.nextVersion
                    self.nextVersion += 1
                }
                self.heldFetches[key] = updated
                replaced[key] = AssetList(fetch: updated.result, version: updated.version)
            }
            // 자동 분류·미분류(배열·ID 목록)에서도 바로 뺌: 지운 사진은 모두에서, 앨범에 넣은 사진은 미분류에서
            // (앨범에 넣은 사진 숨기기가 켜져 있으면 자동 분류에서도 — 전체 목록 만들기의 moved 와 같음).
            // 새로 생긴 사진·앨범에서 뺀 사진은 여기서 더하지 않음 (이어지는 다시 만들기가 더함)
            var patched: [String: (base: Int, list: AssetList)] = [:]
            if !deletedIDs.isEmpty || !movedIDs.isEmpty {
                let hide = self.hideMoved
                for (key, list) in self.workItems where !list.isFetchBacked && !self.workProvisional.contains(key) {
                    var drop = deletedIDs
                    if key == "unsorted" || hide { drop.formUnion(movedIDs) }
                    guard let next = list.removing(drop) else { continue }
                    patched[key] = (list.version, next)
                    self.workItems[key] = next
                }
            }
            DispatchQueue.main.async {
                // 사진 앱에서 바로 읽는 목록(보관함·앨범·동영상·즐겨찾기)은 전체 목록을 다시 만들기를 기다리지 않고 바로 바꿔 넣음
                // (지우거나 옮긴 것이 곧바로 보이게). 표지·앨범 구성·새 사진은 이어지는 다시 만들기가 맞춤
                if (!replaced.isEmpty || !patched.isEmpty), self.snapshot.loaded {
                    var snap = self.snapshot
                    var changed = false
                    for (key, list) in replaced where snap.items[key] != nil {
                        snap.items[key] = list
                        changed = true
                    }
                    // 뺀 목록은 그 사이 화면 쪽 목록이 바뀌지 않았을 때만 (같은 목록에서 뺀 것일 때만)
                    for (key, entry) in patched where snap.items[key]?.version == entry.base && !snap.provisional.contains(key) {
                        snap.items[key] = entry.list
                        // 켤 때 넣어 둔 표지는 지웠을 수 있어서 목록의 첫 사진으로
                        if !key.hasPrefix(Folder.albumPrefix) { snap.covers[key] = nil }
                        changed = true
                    }
                    if changed {
                        self.snapshot = snap
                        NotificationCenter.default.post(name: Library.didChange, object: nil)
                    }
                }
                self.scheduleRebuild()
            }
        }
    }

    /// 들고 있는 목록 (없으면 만들어 둠). work 줄에서만
    private func heldList(_ key: String, _ make: () -> PHFetchResult<PHAsset>) -> (result: PHFetchResult<PHAsset>, list: AssetList) {
        if let held = heldFetches[key] {
            return (held.result, AssetList(fetch: held.result, version: held.version))
        }
        let result = make()
        let version = nextVersion
        nextVersion += 1
        heldFetches[key] = HeldFetch(result: result, version: version)
        return (result, AssetList(fetch: result, version: version))
    }

    private static var newestFirstOptions: PHFetchOptions {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return options
    }

    /// 보관함·동영상·즐겨찾기 (사진 앱에서 바로. 지금까지 보관함 전체를 훑어 고르던 것과 같은 사진들)
    private func systemLists() -> (all: (result: PHFetchResult<PHAsset>, list: AssetList), videos: AssetList, favorites: AssetList) {
        let all = heldList("all") { PHAsset.fetchAssets(with: Library.newestFirstOptions) }
        let videos = heldList("videos") { PHAsset.fetchAssets(with: .video, options: Library.newestFirstOptions) }
        let favorites = heldList("favorites") {
            let options = Library.newestFirstOptions
            options.predicate = NSPredicate(format: "favorite == YES")
            return PHAsset.fetchAssets(with: options)
        }
        return (all, videos.list, favorites.list)
    }

    /// 사진 앱 앨범 하나의 목록 (들고 있는 것을 씀)
    private func albumList(_ id: String, _ album: PHAssetCollection) -> (result: PHFetchResult<PHAsset>, list: AssetList) {
        heldList(id) { PHAsset.fetchAssets(in: album, options: Library.newestFirstOptions) }
    }

    /// 없어진 사진 앱 앨범의 목록은 버림
    private func dropHeldAlbums(except ids: Set<String>) {
        for key in Array(heldFetches.keys) where key.hasPrefix(Folder.albumPrefix) && !ids.contains(key) {
            heldFetches[key] = nil
        }
    }

    /// 앨범 하나의 목록을 화면 차례로 (newestFirst 가 아니면 오래된 순 — 같은 저장소를 뒤집어 봄). 없으면 빈 목록
    func list(for folderID: String, newestFirst: Bool) -> AssetList {
        let base = snapshot.items[folderID] ?? .empty
        return newestFirst ? base : base.reversed()
    }

    /// 이미 계산해 둔 날짜별 묶음 (같은 목록·같은 version 일 때만)
    func cachedDaySections(_ key: String, version: Int) -> DaySections? {
        guard let cached = sectionCache[key], cached.version == version else { return nil }
        return cached.sections
    }

    /// 날짜별 묶음을 뒤에서 계산해 메인 줄로 돌려줌 (목록 ID + version 마다 한 번)
    func daySections(for list: AssetList, key: String, completion: @escaping (DaySections) -> Void) {
        let version = list.version
        if let cached = cachedDaySections(key, version: version) {
            completion(cached)
            return
        }
        sectionWork.async {
            let sections = list.daySections()
            DispatchQueue.main.async {
                self.sectionCache[key] = (version, sections)
                completion(sections)
            }
        }
    }

    func scheduleRebuild() {
        guard canRead, !rebuildScheduled else { return }
        rebuildScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            self.rebuildScheduled = false
            let hide = self.hideMoved
            self.work.async {
                self.rebuildNow(hideMoved: hide)
            }
        }
    }

    /// 전체 목록을 만들어 바꿔 넣음 (work 줄에서만)
    private func rebuildNow(hideMoved hide: Bool) {
        let (snap, pending) = build(hideMoved: hide)
        saveAutoSummary(snap)
        saveGroupIDs(snap)
        workItems = snap.items
        workProvisional = snap.provisional
        DispatchQueue.main.async {
            self.snapshot = snap
            NotificationCenter.default.post(name: Library.didChange, object: nil)
        }
        if UserDefaults.standard.object(forKey: "autoClassify") as? Bool ?? true { classifier.enqueue(pending) }
    }

    /// 사진 앱의 앨범·폴더 구조 (사진 수와 상관없이 빠름)
    private func readStructure() -> (children: [String: [String]], nodes: [String: Folder],
                                     albums: [(id: String, album: PHAssetCollection)]) {
        var children: [String: [String]] = [:]
        var nodes: [String: Folder] = [:]
        var albumObjects: [(id: String, album: PHAssetCollection)] = []
        var pendingLists: [(id: String, result: PHFetchResult<PHCollection>)] = [
            (Snapshot.top, PHCollection.fetchTopLevelUserCollections(with: nil)),
        ]
        while !pendingLists.isEmpty {
            let (container, result) = pendingLists.removeFirst()
            var ids: [String] = []
            result.enumerateObjects { collection, _, _ in
                if let album = collection as? PHAssetCollection {
                    let id = Folder.albumPrefix + album.localIdentifier
                    nodes[id] = Folder(id: id, title: album.localizedTitle ?? "이름 없음", symbol: "rectangle.stack", section: .user)
                    albumObjects.append((id, album))
                    ids.append(id)
                } else if let list = collection as? PHCollectionList {
                    let id = Folder.listPrefix + list.localIdentifier
                    nodes[id] = Folder(id: id, title: list.localizedTitle ?? "이름 없음", symbol: "folder", section: .user)
                    pendingLists.append((id, PHCollection.fetchCollections(in: list, options: nil)))
                    ids.append(id)
                }
            }
            children[container] = ids
        }
        return (children, nodes, albumObjects)
    }

    /// 켤 때 바로 보여 줄 목록 (work 줄에서만): 사진 앱 앨범 구조·표지와 사진 앱에서 바로 읽는 목록(보관함·앨범·
    /// 동영상·즐겨찾기 — 진짜 목록), 그리고 지난번 전체 목록에서 저장해 둔 자동 분류 앨범(이름·표지).
    /// 보관함 전체를 훑지 않아서 사진 수와 상관없이 빠름. 자동 분류 앨범과 미분류는 임시 (provisional)
    private func quickBuild() -> Snapshot {
        let (children, nodes, albumObjects) = readStructure()
        var items: [String: AssetList] = [:]
        var covers: [String: PHAsset] = [:]
        var userFolders: [Folder] = []
        for (id, album) in albumObjects {
            // 사진 앱의 대표 사진. 없으면 목록의 가장 최근 사진 (Snapshot.cover)
            let keyAssets: PHFetchResult<PHAsset>? = PHAsset.fetchKeyAssets(in: album, options: nil)
            if let key = keyAssets?.firstObject {
                covers[id] = key
            }
            // 사진 목록은 사진 앱에서 바로 읽는 것이라 만들어도 빠름 (장수도 처음부터 맞음)
            items[id] = albumList(id, album).list
            if let node = nodes[id] { userFolders.append(node) }
        }
        dropHeldAlbums(except: Set(albumObjects.map { $0.id }))
        userFolders.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }

        let system = systemLists()
        items["all"] = system.all.list

        var folders: [Folder] = []
        // 자동 분류 앨범·미분류는 지난번에 저장해 둔 사진 ID 목록으로 바로 보여 줌 (사진은 보이는 부분만 나중에 읽음).
        // 저장해 둔 것이 없으면(처음 켤 때 등) 전체 목록이 올 때까지 임시
        var provisional: Set<String> = []
        let groups = loadGroupIDs()
        // 저장해 둔 사진이 지워졌을 때 대신 보여 줄 사진 (보관함이 비었으면 ID 목록을 쓰지 않음)
        let placeholder = system.all.result.firstObject
        func savedList(_ id: String) -> AssetList? {
            guard let ids = groups[id] else { return nil }
            if ids.isEmpty { return AssetList.make([]) }
            guard let placeholder else { return nil }
            return AssetList.make(identifiers: ids, placeholder: placeholder)
        }
        if let unsorted = savedList("unsorted") {
            items["unsorted"] = unsorted
        } else {
            provisional.insert("unsorted")
        }
        let summary = loadAutoSummary()
        let coverIDs = summary.compactMap { $0.cover }
        var found: [String: PHAsset] = [:]
        if !coverIDs.isEmpty {
            PHAsset.fetchAssets(withLocalIdentifiers: coverIDs, options: nil).enumerateObjects { asset, _, _ in
                found[asset.localIdentifier] = asset
            }
        }
        for entry in summary {
            guard let section = Folder.Section(rawValue: entry.section), section != .user else { continue }
            if entry.id == "videos" || entry.id == "favorites" {
                // 동영상·즐겨찾기는 사진 앱에서 바로 읽는 진짜 목록 (임시 아님)
                let real = entry.id == "videos" ? system.videos : system.favorites
                guard !real.isEmpty else { continue }
                items[entry.id] = real
            } else if let saved = savedList(entry.id) {
                // 저장해 둔 ID 목록 (임시 아님). 표지는 이미 읽은 표지 사진으로 (메인 줄에서 목록을 읽지 않게)
                items[entry.id] = saved
                if let coverID = entry.cover, let asset = found[coverID] { covers[entry.id] = asset }
            } else if let coverID = entry.cover {
                // 표지 사진이 없어졌으면 그 앨범은 전체 목록이 올 때까지 뺌
                guard let asset = found[coverID] else { continue }
                items[entry.id] = AssetList(array: [asset], version: 0)
                provisional.insert(entry.id)
            } else {
                items[entry.id] = .empty
                provisional.insert(entry.id)
            }
            folders.append(Folder(id: entry.id, title: entry.title, symbol: entry.symbol, section: section))
        }
        folders.append(contentsOf: userFolders)
        return Snapshot(folders: folders, items: items, children: children, nodes: nodes, covers: covers,
                        pending: 0, total: system.all.list.count, loaded: true, provisional: provisional)
    }

    // MARK: - 자동 분류 앨범 요약 (다음 실행 때 임시 목록에 씀. 앨범 ID·이름·기호·구역·표지 사진 ID 만)

    private struct AutoSummary: Codable, Equatable {
        let id: String
        let title: String
        let symbol: String
        let section: Int
        let cover: String?
    }

    private static let summaryURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("auto-folders-v1.json")
    }()

    /// 마지막으로 저장한 요약 (work 줄에서만). 같으면 다시 쓰지 않음
    private var savedSummary: [AutoSummary]?

    private func loadAutoSummary() -> [AutoSummary] {
        guard let data = try? Data(contentsOf: Library.summaryURL),
              let list = try? JSONDecoder().decode([AutoSummary].self, from: data) else { return [] }
        savedSummary = list
        return list
    }

    private func saveAutoSummary(_ snap: Snapshot) {
        let list = snap.autoFolders.map { folder in
            AutoSummary(id: folder.id, title: folder.title, symbol: folder.symbol, section: folder.section.rawValue,
                        cover: snap.items[folder.id]?.first?.localIdentifier)
        }
        guard list != savedSummary, let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: Library.summaryURL, options: .atomic)
        savedSummary = list
    }

    // MARK: - 자동 분류 앨범·미분류의 사진 ID 목록 (다음 실행 때 바로 보여 줌. 앨범 ID → 사진 ID 들(최신순)만)

    private static let groupsURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("auto-folder-items-v1.json")
    }()

    /// 마지막으로 저장한(또는 읽은) 목록의 version (work 줄에서만). 같으면 다시 쓰지 않음
    private var savedGroupVersions: [String: Int]?
    /// 마지막으로 파일에 쓴 때 (work 줄에서만). 분류가 진행되는 동안은 자주 바뀌므로 띄엄띄엄 씀
    private var lastGroupSave = Date.distantPast

    private func loadGroupIDs() -> [String: [String]] {
        guard let data = try? Data(contentsOf: Library.groupsURL),
              let groups = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return groups
    }

    /// 전체 목록을 만든 뒤 배열 목록(자동 분류·미분류)의 사진 ID 를 저장 (work 줄에서만)
    private func saveGroupIDs(_ snap: Snapshot) {
        var versions: [String: Int] = [:]
        for (id, list) in snap.items where !list.isFetchBacked {
            versions[id] = list.version
        }
        // 켤 때 읽은 목록과 version 이 같으면(같은 사진·같은 차례) 쓰지 않음
        let previous = savedGroupVersions ?? workItems.filter { !$0.value.isFetchBacked && !workProvisional.contains($0.key) }
            .mapValues(\.version)
        guard versions != previous else {
            savedGroupVersions = versions
            return
        }
        // 분류가 아직 남아 있으면 다시 만들 때마다 목록이 바뀜: 그때마다 몇 MB 를 쓰지 않게 20초에 한 번만
        // (안 쓴 것은 다음 다시 만들기에서 다시 비교해서 씀. 분류가 끝나면 바로 씀)
        if snap.pending > 0, Date().timeIntervalSince(lastGroupSave) < 20 { return }
        var groups: [String: [String]] = [:]
        for (id, list) in snap.items {
            if let ids = list.identifiers() { groups[id] = ids }
        }
        guard let data = try? JSONEncoder().encode(groups) else { return }
        try? data.write(to: Library.groupsURL, options: .atomic)
        savedGroupVersions = versions
        lastGroupSave = Date()
    }

    private func build(hideMoved: Bool) -> (Snapshot, [PHAsset]) {
        // 보관함·동영상·즐겨찾기·사진 앱 앨범은 들고 있는 목록 그대로 (사진 보관함이 안 바뀌었으면 같은 version)
        let system = systemLists()
        var items: [String: AssetList] = [:]

        // 사진 앱의 앨범·폴더 구조를 그대로 읽음 (사진 앱에서 묶어 둔 폴더가 그대로 폴더)
        let (children, nodes, albumObjects) = readStructure()

        var moved = Set<String>()
        var userFolders: [Folder] = []
        var covers: [String: PHAsset] = [:]
        for (id, album) in albumObjects {
            // 사진 앱이 앨범 표지로 쓰는 사진 (순정 카드와 같은 사진이 나오게)
            let keyAssets: PHFetchResult<PHAsset>? = PHAsset.fetchKeyAssets(in: album, options: nil)
            if let key = keyAssets?.firstObject {
                covers[id] = key
            }
            let inAlbum = albumList(id, album)
            // 앨범에 든 사진은 자동 분류에서 뺄 수 있게 기억 (이 work 줄에서만 훑음)
            inAlbum.result.enumerateObjects { asset, _, _ in
                moved.insert(asset.localIdentifier)
            }
            items[id] = inAlbum.list
            if let node = nodes[id] { userFolders.append(node) }
        }
        dropHeldAlbums(except: Set(albumObjects.map { $0.id }))
        userFolders.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }

        var camera: [PHAsset] = [], screenshots: [PHAsset] = [], recordings: [PHAsset] = []
        var saved: [PHAsset] = [], unsorted: [PHAsset] = []
        var apps: [String: [PHAsset]] = [:]
        var pending: [PHAsset] = []
        let cache = classifier.snapshotCache()

        system.all.result.enumerateObjects { asset, _, _ in
            let inAlbum = moved.contains(asset.localIdentifier)
            if !inAlbum { unsorted.append(asset) }
            let hidden = hideMoved && inAlbum
            if asset.mediaSubtypes.contains(.photoScreenshot) {
                if !hidden { screenshots.append(asset) }
                return
            }
            guard let entry = cache[asset.localIdentifier] else {
                pending.append(asset)
                return
            }
            if hidden { return }
            switch entry.cat {
            case .camera:
                camera.append(asset)
            case .recording:
                recordings.append(asset)
            case .saved:
                // 갤럭시처럼 저장한 앱마다 앨범 하나. 앱을 모르는 것만 '저장한 사진'
                if let app = entry.app {
                    apps[app, default: []].append(asset)
                } else {
                    saved.append(asset)
                }
            }
        }

        var folders: [Folder] = []
        func add(_ id: String, _ title: String, _ symbol: String, _ list: AssetList, always: Bool = true) {
            guard always || !list.isEmpty else { return }
            folders.append(Folder(id: id, title: title, symbol: symbol, section: .auto))
            items[id] = list
        }
        // 자동 분류는 배열 목록 (차례·version 을 여기서 같이 만듦)
        add("camera", "카메라", "camera", AssetList.make(camera))
        add("screenshots", "스크린샷", "camera.viewfinder", AssetList.make(screenshots))
        add("saved", "저장한 사진", "square.and.arrow.down", AssetList.make(saved))
        add("recordings", "화면 녹화", "record.circle", AssetList.make(recordings), always: false)
        // 동영상·즐겨찾기는 사진 앱에서 바로 (예전처럼 앨범에 넣었는지와 상관없이 전부)
        add("videos", "비디오", "video", system.videos, always: false)
        add("favorites", "즐겨찾기", "heart", system.favorites, always: false)
        items["all"] = system.all.list                // 보관함 탭
        items["unsorted"] = AssetList.make(unsorted)  // 미분류 탭

        let appOrder = apps.sorted { a, b in
            a.value.count != b.value.count ? a.value.count > b.value.count : a.key < b.key
        }
        for (name, list) in appOrder {
            let folder = Folder(id: "app:" + name, title: name, symbol: "app", section: .apps)
            folders.append(folder)
            items[folder.id] = AssetList.make(list)
        }
        folders.append(contentsOf: userFolders)

        let snap = Snapshot(folders: folders, items: items, children: children, nodes: nodes, covers: covers,
                            pending: pending.count, total: system.all.result.count, loaded: true)
        return (snap, pending)
    }

    // MARK: - 바꾸기 (전부 사진 보관함에 직접 반영, 끝나면 메인 줄에서 알림)

    /// 바꾸기 시작·끝에 부름 (사진 정리 앱: 그동안 앱을 나가도 계속 돌게). 메인 줄에서
    static var onChangeBegan: (() -> Void)?
    static var onChangeEnded: (() -> Void)?

    /// 바로 앞의 바꾸기를 사용자가 iOS 확인 창에서 직접 '허용 안 함' 했는지 (이때는 실패라고 알리지 않음. 메인 줄에서만)
    private(set) static var lastChangeCancelled = false

    private func change(_ changes: @escaping () -> Void, completion: ((Bool) -> Void)?) {
        Library.onChangeBegan?()
        PHPhotoLibrary.shared().performChanges(changes) { ok, error in
            DispatchQueue.main.async {
                Library.onChangeEnded?()
                Library.lastChangeCancelled = !ok && (error as? PHPhotosError)?.code == .userCancelled
                if let completion {
                    completion(ok)
                } else if !ok {
                    // 결과를 따로 보지 않는 곳도 실패하면 알림
                    UIViewController.topmost?.toastFailure("바꾸지 못했어요. 다시 해 주세요")
                }
            }
        }
    }

    /// 사진의 새 값 (가린 사진은 보통 찾기로 안 나와서 쓰는 쪽이 준 방법으로 한 번 더)
    static var hiddenLookup: ((String) -> PHAsset?)?
    static func freshAsset(_ id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject ?? hiddenLookup?(id)
    }

    func album(id: String) -> PHAssetCollection? {
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }

    func list(id: String) -> PHCollectionList? {
        PHCollectionList.fetchCollectionLists(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// 앨범·폴더 ID("album:…", "list:…")로 사진 앱의 실제 모음을 찾음
    private func collection(for folderID: String) -> PHCollection? {
        if folderID.hasPrefix(Folder.albumPrefix) {
            return album(id: String(folderID.dropFirst(Folder.albumPrefix.count)))
        }
        if folderID.hasPrefix(Folder.listPrefix) {
            return list(id: String(folderID.dropFirst(Folder.listPrefix.count)))
        }
        return nil
    }

    /// 폴더 안의 것들(사진 앱 순서). container 는 "top" 또는 "list:…"
    private func childFetch(of container: String) -> (list: PHCollectionList?, result: PHFetchResult<PHCollection>)? {
        if container == Snapshot.top {
            return (nil, PHCollection.fetchTopLevelUserCollections(with: nil))
        }
        guard let parent = collection(for: container) as? PHCollectionList else { return nil }
        return (parent, PHCollection.fetchCollections(in: parent, options: nil))
    }

    private func listRequest(for container: String) -> PHCollectionListChangeRequest? {
        guard let fetch = childFetch(of: container) else { return nil }
        if let parent = fetch.list {
            return PHCollectionListChangeRequest(for: parent, childCollections: fetch.result)
        }
        return PHCollectionListChangeRequest(forTopLevelCollectionListUserCollections: fetch.result)
    }

    /// 지우기 — iOS 가 확인 창을 한 번 띄움. 지운 사진은 '최근 삭제된 항목'으로
    func delete(_ assets: [PHAsset], completion: ((Bool) -> Void)? = nil) {
        change({ PHAssetChangeRequest.deleteAssets(assets as NSArray) }, completion: completion)
    }

    /// 옮기기 — 대상 앨범에 넣고, 앨범에서 온 거면 원래 앨범에서 뺌(사진은 안 지워짐)
    func move(_ assets: [PHAsset], to album: PHAssetCollection, from source: PHAssetCollection?, completion: ((Bool) -> Void)? = nil) {
        // 컴퓨터에서 동기화한 앨범 등은 iOS 가 받지 않음 (그냥 넣으면 앱이 죽음)
        guard album.canPerform(.addContent) else { completion?(false); return }
        change({
            PHAssetCollectionChangeRequest(for: album)?.addAssets(assets as NSArray)
            if let source, source.canPerform(.removeContent), source.localIdentifier != album.localIdentifier {
                PHAssetCollectionChangeRequest(for: source)?.removeAssets(assets as NSArray)
            }
        }, completion: completion)
    }

    /// 복사 — 원래 자리는 그대로 두고 대상 앨범에도 넣음 (파일이 늘지는 않음)
    func copy(_ assets: [PHAsset], to album: PHAssetCollection, completion: ((Bool) -> Void)? = nil) {
        guard album.canPerform(.addContent) else { completion?(false); return }
        change({ PHAssetCollectionChangeRequest(for: album)?.addAssets(assets as NSArray) }, completion: completion)
    }

    func setFavorite(_ asset: PHAsset, _ on: Bool, completion: ((Bool) -> Void)? = nil) {
        setFavorite([asset], on, completion: completion)
    }

    /// 여러 장을 한 번에
    func setFavorite(_ assets: [PHAsset], _ on: Bool, completion: ((Bool) -> Void)? = nil) {
        change({ for asset in assets { PHAssetChangeRequest(for: asset).isFavorite = on } }, completion: completion)
    }

    /// 찍은 날짜·시간 바꾸기 (정보 화면의 '조정'). iOS 가 확인 창을 한 번 띄움
    func setCreationDate(_ asset: PHAsset, _ date: Date, completion: ((Bool) -> Void)? = nil) {
        change({ PHAssetChangeRequest(for: asset).creationDate = date }, completion: completion)
    }

    /// 여러 장의 날짜를 같은 만큼 옮김. 날짜가 없던 사진은 missing 으로
    func shiftCreationDates(_ assets: [PHAsset], by delta: TimeInterval, missing: Date, completion: ((Bool) -> Void)? = nil) {
        change({
            for asset in assets {
                PHAssetChangeRequest(for: asset).creationDate = asset.creationDate?.addingTimeInterval(delta) ?? missing
            }
        }, completion: completion)
    }

    /// 가리기 (순정의 "가리기": 가려진 항목으로 옮겨져 보관함에서 안 보임)
    func setHidden(_ assets: [PHAsset], _ hidden: Bool, completion: ((Bool) -> Void)? = nil) {
        change({
            for asset in assets { PHAssetChangeRequest(for: asset).isHidden = hidden }
        }, completion: completion)
    }

    /// 복제 (순정의 "복제": 원본 파일을 그대로 새 항목으로. 날짜·위치·즐겨찾기도 같게).
    /// 가린 사진의 사본도 가린 채로. 끝나면 새 사진의 id (실패하면 nil)
    func duplicate(_ asset: PHAsset, completion: ((String?) -> Void)? = nil) {
        let wanted: [PHAssetResourceType] = [.photo, .video, .pairedVideo, .fullSizePhoto, .fullSizeVideo]
        var resources = PHAssetResource.assetResources(for: asset).filter { wanted.contains($0.type) }
        // 편집본이 있으면 편집본으로 (순정도 지금 보이는 모습으로 복제)
        if resources.contains(where: { $0.type == .fullSizePhoto }) { resources.removeAll { $0.type == .photo } }
        if resources.contains(where: { $0.type == .fullSizeVideo }) { resources.removeAll { $0.type == .video } }
        guard !resources.isEmpty else {
            completion?(nil)
            return
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dup-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let group = DispatchGroup()
        var files: [(PHAssetResourceType, URL)] = []
        var failed = false
        for resource in resources {
            let url = folder.appendingPathComponent(resource.originalFilename)
            group.enter()
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                DispatchQueue.main.async {
                    if error != nil { failed = true }
                    // 편집본은 원본 자리로 (새 항목에서는 그게 원본)
                    let type: PHAssetResourceType = resource.type == .fullSizePhoto ? .photo
                        : (resource.type == .fullSizeVideo ? .video : resource.type)
                    files.append((type, url))
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            guard !failed else {
                try? FileManager.default.removeItem(at: folder)
                completion?(nil)
                return
            }
            // 사진 → 짝 영상 순서가 맞아야 Live Photo 로 들어감
            let order: [PHAssetResourceType] = [.photo, .video, .pairedVideo]
            let sorted = files.sorted { (order.firstIndex(of: $0.0) ?? 9) < (order.firstIndex(of: $1.0) ?? 9) }
            var newID: String?
            self.change({
                let request = PHAssetCreationRequest.forAsset()
                for (type, url) in sorted { request.addResource(with: type, fileURL: url, options: nil) }
                request.creationDate = asset.creationDate
                request.location = asset.location
                request.isFavorite = asset.isFavorite
                if asset.isHidden { request.isHidden = true }
                newID = request.placeholderForCreatedAsset?.localIdentifier
            }, completion: { ok in
                try? FileManager.default.removeItem(at: folder)
                completion?(ok ? newID : nil)
            })
        }
    }

    /// 찍은 자리 바꾸기 (정보의 "위치 추가…")
    func setLocation(_ asset: PHAsset, _ location: CLLocation, completion: ((Bool) -> Void)? = nil) {
        change({ PHAssetChangeRequest(for: asset).location = location }, completion: completion)
    }

    func setLocation(_ assets: [PHAsset], _ location: CLLocation, completion: ((Bool) -> Void)? = nil) {
        change({ for asset in assets { PHAssetChangeRequest(for: asset).location = location } }, completion: completion)
    }

    /// 앨범 만들기. container 가 폴더면 그 안에 만듦
    func createAlbum(title: String, in container: String = Snapshot.top, adding assets: [PHAsset] = [],
                     from source: PHAssetCollection? = nil, completion: ((Bool) -> Void)? = nil) {
        change({
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            if !assets.isEmpty {
                request.addAssets(assets as NSArray)
                if let source {
                    PHAssetCollectionChangeRequest(for: source)?.removeAssets(assets as NSArray)
                }
            }
            if container != Snapshot.top, let parent = self.collection(for: container) as? PHCollectionList {
                PHCollectionListChangeRequest(for: parent)?.addChildCollections([request.placeholderForCreatedAssetCollection] as NSArray)
            }
        }, completion: completion)
    }

    /// 폴더 만들기 (사진 앱의 폴더). members 를 주면 만들면서 그 안으로 옮김
    func createFolder(title: String, in container: String = Snapshot.top, members: [String] = [], completion: ((Bool) -> Void)? = nil) {
        change({
            let request = PHCollectionListChangeRequest.creationRequestForCollectionList(withTitle: title)
            if container != Snapshot.top, let parent = self.collection(for: container) as? PHCollectionList {
                PHCollectionListChangeRequest(for: parent)?.addChildCollections([request.placeholderForCreatedCollectionList] as NSArray)
            }
            let moving = members.compactMap { self.collection(for: $0) }
            if !moving.isEmpty {
                request.addChildCollections(moving as NSArray)
            }
        }, completion: completion)
    }

    /// 앨범·폴더를 다른 폴더 안으로(container = "list:…") 또는 맨 바깥으로("top") 옮김
    func moveCollection(_ folderID: String, into container: String, completion: ((Bool) -> Void)? = nil) {
        change({
            guard let item = self.collection(for: folderID) else { return }
            if container == Snapshot.top {
                self.listRequest(for: Snapshot.top)?.addChildCollections([item] as NSArray)
            } else if let parent = self.collection(for: container) as? PHCollectionList {
                PHCollectionListChangeRequest(for: parent)?.addChildCollections([item] as NSArray)
            }
        }, completion: completion)
    }

    /// 같은 화면 안에서 순서 바꾸기 (사진 앱의 '사용자 설정 순'에 그대로 반영)
    func reorder(in container: String, from: Int, to: Int, completion: ((Bool) -> Void)? = nil) {
        change({
            self.listRequest(for: container)?.moveChildCollections(at: IndexSet(integer: from), to: to)
        }, completion: completion)
    }

    /// 앨범에서만 빼기 (사진은 남음)
    func remove(_ assets: [PHAsset], from album: PHAssetCollection, completion: ((Bool) -> Void)? = nil) {
        guard album.canPerform(.removeContent) else { completion?(false); return }
        change({ PHAssetCollectionChangeRequest(for: album)?.removeAssets(assets as NSArray) }, completion: completion)
    }

    func rename(_ folderID: String, to title: String, completion: ((Bool) -> Void)? = nil) {
        change({
            if let album = self.collection(for: folderID) as? PHAssetCollection {
                let request = PHAssetCollectionChangeRequest(for: album)
                request?.title = title
            } else if let list = self.collection(for: folderID) as? PHCollectionList {
                let request = PHCollectionListChangeRequest(for: list)
                request?.title = title
            }
        }, completion: completion)
    }

    /// 폴더를 지울 때 같이 지워지면 안 되는 앨범 id (사진 정리 앱의 숨김 목록)
    static var protectedAlbumIDs: (() -> Set<String>)?

    /// 폴더 안(안쪽 폴더까지)의 지키는 앨범들
    func protectedAlbums(in folderID: String) -> [PHAssetCollection] {
        guard let keep = Library.protectedAlbumIDs?(), !keep.isEmpty,
              let root = collection(for: folderID) as? PHCollectionList else { return [] }
        var found: [PHAssetCollection] = []
        var queue = [root]
        while !queue.isEmpty {
            PHCollection.fetchCollections(in: queue.removeFirst(), options: nil).enumerateObjects { child, _, _ in
                if let list = child as? PHCollectionList { queue.append(list) }
                if let album = child as? PHAssetCollection, keep.contains(album.localIdentifier) { found.append(album) }
            }
        }
        return found
    }

    /// 앨범이나 폴더를 지움 (사진은 남음. 폴더를 지우면 안의 앨범도 같이 지워짐. 지키는 앨범은 먼저 밖으로 뺌)
    func deleteCollection(_ folderID: String, completion: ((Bool) -> Void)? = nil) {
        let rescued = protectedAlbums(in: folderID)
        guard rescued.isEmpty else {
            let failed = {
                if let completion { completion(false) } else { UIViewController.topmost?.toastFailure("지우지 못했어요. 다시 해 주세요") }
            }
            // 한 번에 바꾸면 iOS 가 앨범까지 지우므로, 밖으로 뺀 것이 끝난 다음에만 폴더를 지움
            change({ self.listRequest(for: Snapshot.top)?.addChildCollections(rescued as NSArray) }) { ok in
                // 남아 있으면 지우지 않음 (숨김 목록 앨범을 잃지 않게)
                guard ok, self.protectedAlbums(in: folderID).isEmpty else { failed(); return }
                self.deleteNow(folderID) { ok in
                    // 삭제를 취소했으면 뺐던 앨범을 폴더에 도로 넣음
                    if !ok {
                        let cancelled = Library.lastChangeCancelled
                        self.change({ self.listRequest(for: folderID)?.addChildCollections(rescued as NSArray) }) { _ in
                            Library.lastChangeCancelled = cancelled
                            failed()
                        }
                        return
                    }
                    completion?(true)
                }
            }
            return
        }
        deleteNow(folderID, completion: completion)
    }

    private func deleteNow(_ folderID: String, completion: ((Bool) -> Void)?) {
        change({
            if let album = self.collection(for: folderID) as? PHAssetCollection {
                PHAssetCollectionChangeRequest.deleteAssetCollections([album] as NSArray)
            } else if let list = self.collection(for: folderID) as? PHCollectionList {
                PHCollectionListChangeRequest.deleteCollectionLists([list] as NSArray)
            }
        }, completion: completion)
    }

    // MARK: - 진단 (사진 내용·파일 이름·앨범 이름은 안 넣음. 장수와 판별 통계만)

    func diagnostics() -> String {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String ?? "?") + " (" + (info?["CFBundleVersion"] as? String ?? "?") + ")"
        let lists = snapshot.nodes.values.filter { $0.isGroup }.count
        let albums = snapshot.nodes.values.filter { $0.isUser }.count
        var lines = [
            "[갤러리 진단] \(version) iOS \(UIDevice.current.systemVersion)",
            "권한: \(status.rawValue)  전체 \(snapshot.total)  분류 대기 \(snapshot.pending)",
            "사진 앱 앨범 \(albums)개 · 폴더 \(lists)개 · 맨 바깥 \(snapshot.children[Snapshot.top]?.count ?? 0)개 · 미분류 \(snapshot.items["unsorted"]?.count ?? 0)장",
            "출처 정보: \(ImportProbe.state)",
            "자동 분류:",
        ]
        for folder in snapshot.autoFolders {
            lines.append("  \(snapshot.items[folder.id]?.count ?? 0)  \(folder.title)")
        }
        lines.append("판별 통계(이번 실행):")
        lines.append(classifier.statsText())
        return lines.joined(separator: "\n")
    }
}

enum Thumbs {
    static let manager = PHCachingImageManager()
    /// 뷰어의 화면 크기 사진 전용 (그리드 썸네일 캐시와 섞이지 않게). 뷰어가 닫히면 비움
    static let viewerManager = PHCachingImageManager()
    static let options: PHImageRequestOptions = {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        // 순정 PXPhotoKitUIMediaProvider _setupRequestOptions: 흐린 그림 2장까지, BGRA 선호(loadingMode 0x40000)
        options.setValue(2, forKey: "opportunisticDegradedImagesToReturn")
        let mode = (options.value(forKey: "loadingMode") as? Int) ?? 0
        options.setValue(mode | 0x40000, forKey: "loadingMode")
        return options
    }()
}

/// 촘촘한 칸(15·31칸)용 작은 썸네일을 디스크에 저장해 둠. 순정 사진 앱처럼 켜자마자 바로 보이게.
/// 앱 캐시 폴더라 기기 밖으로 나가지 않고, 공간이 모자라면 시스템이 지울 수 있음 (그러면 다시 만듦)
final class ThumbStore {
    static let shared = ThumbStore()
    /// 저장하는 한 변 (화소). 15칸(약 79화소)과 31칸(약 38화소) 둘 다 이것 하나로
    static let pixel: CGFloat = 80

    private let folder: URL
    private let builder = DispatchQueue(label: "gallery.thumbstore.build", qos: .utility)
    private let memory = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var token = 0
    /// 촘촘한 칸이 그림 없이 나온 횟수 (빠른 스크롤에서 빈 칸이 보이는 정도. 측정용)
    static var misses = 0

    private init() {
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        memory.countLimit = 12000
        memory.totalCostLimit = 120 << 20   // 풀어 둔 그림 120MB 까지
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.memory.removeAllObjects() }
    }

    /// 사진이 바뀌면(편집) 이름이 바뀌어 새로 만들어짐
    private func name(_ asset: PHAsset) -> String {
        let id = asset.localIdentifier.replacingOccurrences(of: "/", with: "_")
        let stamp = Int(asset.modificationDate?.timeIntervalSince1970 ?? 0)
        return "\(id)_\(stamp).jpg"
    }

    /// 메모리에 둘 한 변 (화소): 31칸(약 39화소)은 절반으로 줄여 풀어 둠 (메모리 1/4, 풀기도 빠름)
    static func side(for size: CGSize) -> Int { size.width <= 40 ? 40 : Int(pixel) }

    private func memoryKey(_ name: String, _ side: Int) -> NSString { "\(side)|\(name)" as NSString }

    /// 풀린 화소 표에 있는 아주 작은 그림 (읽거나 푸는 일 없이 바로)
    func instant(_ asset: PHAsset) -> UIImage? { ThumbTable.shared.image(name(asset)) }

    func hasInstant(_ asset: PHAsset) -> Bool { ThumbTable.shared.has(name(asset)) }
    func instantSlot(_ asset: PHAsset) -> Int? { ThumbTable.shared.slot(name(asset)) }

    /// 이미 메모리에 풀어 둔 것 (바로)
    func cached(_ asset: PHAsset, side: Int) -> UIImage? {
        memory.object(forKey: memoryKey(name(asset), side))
    }

    // MARK: 디스크에서 읽기
    // 애플 문서(UIImage.preparingForDisplay): 많은 그림을 동시 큐에서 풀면 스레드가 너무 많아져 느려짐 → 직렬 큐 하나.
    // 지금 화면이 부른 것(급한 것)은 나중에 부른 것부터, 스크롤 앞쪽 미리 올리기는 그 뒤에 차례로.

    private struct Job { let asset: PHAsset; let side: Int; let key: String? }
    private let work = DispatchQueue(label: "gallery.thumbstore.decode", qos: .userInitiated)
    private var urgent: [Job] = []          // lock
    private var ahead: [Job] = []           // lock
    private var aheadAt = 0                 // lock
    private var wanted = Set<String>()      // lock
    private var running = false             // lock
    private var callbacks: [String: [(UIImage?) -> Void]] = [:]   // 메인 스레드만

    /// 디스크에서 읽음 (없으면 nil). done 은 메인 스레드에서
    func load(_ asset: PHAsset, side: Int, done: @escaping (UIImage?) -> Void) {
        let key = memoryKey(name(asset), side)
        if let image = memory.object(forKey: key) {
            done(image)
            return
        }
        let id = key as String
        if callbacks[id] != nil {
            callbacks[id]?.append(done)
            return
        }
        callbacks[id] = [done]
        lock.lock()
        wanted.insert(id)
        urgent.append(Job(asset: asset, side: side, key: id))
        let start = !running
        running = true
        lock.unlock()
        if start { work.async { [weak self] in self?.drain() } }
    }

    /// 화면에서 나간 칸이 부른 것은 읽지 않음
    func cancel(_ asset: PHAsset, side: Int) {
        let id = memoryKey(name(asset), side) as String
        // 그 칸만 기다리던 것일 때만 (다른 곳도 기다리면 그대로 읽음)
        guard callbacks[id]?.count == 1 else { return }
        callbacks[id] = nil
        lock.lock(); wanted.remove(id); lock.unlock()
    }

    /// 스크롤 앞쪽을 미리 메모리에 (차례 = 급한 순서). 새로 부르면 앞의 목록은 버림
    func preheat(_ assets: [PHAsset], side: Int) {
        lock.lock()
        ahead = assets.map { Job(asset: $0, side: side, key: nil) }
        aheadAt = 0
        let start = !running && !ahead.isEmpty
        if start { running = true }
        lock.unlock()
        if start { work.async { [weak self] in self?.drain() } }
    }

    private func drain() {
        var finished: [(String, UIImage?)] = []
        func flush() {
            guard !finished.isEmpty else { return }
            let batch = finished
            finished.removeAll()
            // 한 장마다 메인으로 넘기면 2천 번 → 한 번에 묶어서
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                for (id, image) in batch { self.callbacks.removeValue(forKey: id)?.forEach { $0(image) } }
            }
        }
        while true {
            lock.lock()
            var job: Job?
            while let last = urgent.popLast() {
                if let key = last.key, wanted.remove(key) != nil { job = last; break }
            }
            let isUrgent = job != nil
            if job == nil, aheadAt < ahead.count {
                job = ahead[aheadAt]
                aheadAt += 1
            }
            if job == nil { running = false }
            lock.unlock()
            if !isUrgent || finished.count >= 64 { flush() }
            guard let job else { return }
            autoreleasepool {
                let file = name(job.asset)
                let key = memoryKey(file, job.side)
                var image = memory.object(forKey: key)
                if image == nil, let made = decode(folder.appendingPathComponent(file), side: job.side) {
                    memory.setObject(made, forKey: key, cost: job.side * job.side * 4)
                    image = made
                }
                if let id = job.key { finished.append((id, image)) }
            }
        }
    }

    /// Metal 텍스처에 올릴 화소 (BGRX, side×side, 가운데를 정사각형으로). 디스크 썸네일이 없으면 nil. done 은 메인 스레드에서
    func pixels(_ asset: PHAsset, side: Int, done: @escaping (Data?) -> Void) {
        let url = folder.appendingPathComponent(name(asset))
        work.async { [weak self] in
            var result: Data?
            autoreleasepool {
                guard let self, let image = self.decode(url, side: side * 2)?.cgImage,
                      let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                      let bytes = context.data else { return }
                let width = CGFloat(image.width), height = CGFloat(image.height)
                let scale = max(CGFloat(side) / width, CGFloat(side) / height)
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: (CGFloat(side) - width * scale) / 2, y: (CGFloat(side) - height * scale) / 2,
                                               width: width * scale, height: height * scale))
                result = Data(bytes: bytes, count: side * side * 4)
            }
            DispatchQueue.main.async { done(result) }
        }
    }

    /// 화면에 바로 그릴 수 있게 풀어서 (작은 칸은 풀 때부터 절반 크기로)
    private func decode(_ url: URL, side: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: side]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// 없는 것만 뒤에서 조금씩 만듦 (최신 사진부터). 다 만들면 지워진 사진의 파일을 정리.
    /// 새로 부르면 하던 것은 멈추고 새 목록으로
    func build(_ list: AssetList) {
        lock.lock(); token += 1; let mine = token; lock.unlock()
        let folder = self.folder
        builder.async { [weak self] in
            guard let self else { return }
            let assets = list.array()
            let names = assets.map(self.name)
            let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            let options = PHImageRequestOptions()
            options.isSynchronous = true
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false
            let size = CGSize(width: ThumbStore.pixel, height: ThumbStore.pixel)
            for index in stride(from: assets.count - 1, through: 0, by: -1) {
                if self.cancelled(mine) { return }
                let name = names[index]
                if existing.contains(name) {
                    // 전에 만든 JPEG 은 있는데 바로 그리는 표에는 없으면 채움
                    if !ThumbTable.shared.has80(name) {
                        autoreleasepool {
                            if let image = self.decode(folder.appendingPathComponent(name), side: Int(ThumbStore.pixel) * 2) {
                                ThumbTable.shared.put(name, image)
                            }
                        }
                    }
                    continue
                }
                autoreleasepool {
                    var made: UIImage?
                    PHImageManager.default().requestImage(for: assets[index], targetSize: size, contentMode: .aspectFill,
                                                          options: options) { image, _ in made = image }
                    if let made, let data = made.jpegData(compressionQuality: 0.6) {
                        try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
                        ThumbTable.shared.put(name, made)
                    }
                }
            }
            ThumbTable.shared.keepOnly(Set(names))
            // 보관함에서 빠진 사진(지움·편집 전 것)의 파일 정리
            let keep = Set(names)
            for file in existing where !keep.contains(file) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
            }
        }
    }

    private func cancelled(_ mine: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return mine != token
    }
}

/// 아주 작은 썸네일(한 변 40화소)을 풀린 화소 그대로 한 파일에 줄지어 두고, 메모리에 비춰(mmap) 바로 그림.
/// JPEG 을 읽어 푸는 일이 없어서 31칸(화면에 2천 장)을 아무리 빨리 넘겨도 빈 칸이 안 나옴.
/// 15칸에서는 선명한 그림이 오기 전에 먼저 보여 줄 그림으로 씀
/// (애플 문서: 받는 동안은 바로 그릴 수 있는 작은 그림을 먼저 보여 줄 것).
final class ThumbTable {
    static let shared = ThumbTable()
    static let side = 40
    private static let slotBytes = side * side * 4
    private static let grow = 4096   // 한 번에 늘리는 칸 수

    private let dataURL: URL
    private let indexURL: URL
    /// 80화소 표 (순정처럼 압축 안 푼 화소를 바로 텍스처로. 칸 번호는 40화소 표와 같음).
    /// 한 칸 2바이트(RGB565)라 사진 1만 장에 약 128MB
    static let side80 = 80
    private static let slotBytes80 = side80 * side80 * 2
    private let data80URL: URL
    private var fd80: Int32 = -1
    private var base80: UnsafeMutableRawPointer?
    private var capacity80 = 0
    /// 칸마다 80화소가 적혔는지 (1 = 있음)
    private var has80: [UInt8] = []
    private let lock = NSLock()
    private var slots: [String: Int] = [:]
    private var free: [Int] = []
    private var count = 0            // 다음 새 칸 번호
    private var fd: Int32 = -1
    private var base: UnsafeMutableRawPointer?
    private var capacity = 0         // 비춰 둔 칸 수
    private var unsaved = 0
    private let images = NSCache<NSNumber, UIImage>()
    private let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private let bitmap = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)

    private init() {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dataURL = folder.appendingPathComponent("thumbtable40.bin")
        indexURL = folder.appendingPathComponent("thumbtable40.plist")
        data80URL = folder.appendingPathComponent("thumbtable80.bin")
        images.countLimit = 6000
        fd = open(dataURL.path, O_RDWR | O_CREAT, 0o644)
        fd80 = open(data80URL.path, O_RDWR | O_CREAT, 0o644)
        if fd >= 0, let data = try? Data(contentsOf: indexURL),
           let saved = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let map = saved["slots"] as? [String: Int] {
            var size = stat()
            let onDisk = fstat(fd, &size) == 0 ? Int(size.st_size) / ThumbTable.slotBytes : 0
            // 파일보다 큰 번호는 버림 (파일이 지워졌거나 잘린 때)
            slots = map.filter { $0.value < onDisk }
            free = (saved["free"] as? [Int] ?? []).filter { $0 < onDisk }
            count = min(saved["count"] as? Int ?? 0, onDisk)
            if let bits = saved["has80"] as? Data { has80 = [UInt8](bits) }
        }
        if fd >= 0 { map(count + ThumbTable.grow) }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.images.removeAllObjects() }
    }

    /// lock 을 잡은 채로 (또는 init 에서) 부름. 앞서 비춘 곳은 그대로 둠 (이미 만든 그림이 가리키고 있음)
    private func map(_ wanted: Int) {
        let bytes = wanted * ThumbTable.slotBytes
        var size = stat()
        if fstat(fd, &size) == 0, Int(size.st_size) < bytes { ftruncate(fd, off_t(bytes)) }
        guard let pointer = mmap(nil, bytes, PROT_READ, MAP_SHARED, fd, 0), pointer != MAP_FAILED else { return }
        base = pointer
        capacity = wanted
        if fd80 >= 0 {
            let bytes80 = wanted * ThumbTable.slotBytes80
            var size80 = stat()
            if fstat(fd80, &size80) == 0, Int(size80.st_size) < bytes80 { ftruncate(fd80, off_t(bytes80)) }
            if let pointer80 = mmap(nil, bytes80, PROT_READ, MAP_SHARED, fd80, 0), pointer80 != MAP_FAILED {
                base80 = pointer80
                capacity80 = wanted
            }
        }
        if has80.count < wanted { has80.append(contentsOf: [UInt8](repeating: 0, count: wanted - has80.count)) }
    }

    /// 그 사진의 80화소가 표에 있는지
    func has80(_ name: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let slot = slots[name], slot < has80.count else { return false }
        return has80[slot] != 0
    }

    /// 그 칸의 80화소 그림을 BGRA 로 (없으면 nil). 사진 앱·JPEG 없이 바로
    func pixels80(slot: Int) -> Data? {
        lock.lock()
        guard let base80, slot >= 0, slot < capacity80, slot < has80.count, has80[slot] != 0 else { lock.unlock(); return nil }
        let source = UnsafeRawPointer(base80 + slot * ThumbTable.slotBytes80).assumingMemoryBound(to: UInt16.self)
        lock.unlock()
        let count = ThumbTable.side80 * ThumbTable.side80
        var out = Data(count: count * 4)
        out.withUnsafeMutableBytes { raw in
            let p = raw.bindMemory(to: UInt8.self).baseAddress!
            for i in 0..<count {
                let v = source[i]
                let r = UInt8((v >> 11) & 0x1F), g = UInt8((v >> 5) & 0x3F), b = UInt8(v & 0x1F)
                p[i * 4] = (b << 3) | (b >> 2)
                p[i * 4 + 1] = (g << 2) | (g >> 4)
                p[i * 4 + 2] = (r << 3) | (r >> 2)
                p[i * 4 + 3] = 255
            }
        }
        return out
    }

    func has(_ name: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return slots[name] != nil
    }

    /// 그 사진의 칸 번호 (Metal 텍스처에 올릴 때 씀)
    func slot(_ name: String) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return slots[name]
    }

    /// 그 칸의 화소 (BGRX, 40×40). 파일이 늘면 자리가 바뀌니 받아서 바로 쓸 것
    func pixels(slot: Int) -> UnsafeRawPointer? {
        lock.lock(); defer { lock.unlock() }
        guard let base, slot >= 0, slot < capacity else { return nil }
        return UnsafeRawPointer(base + slot * ThumbTable.slotBytes)
    }

    /// 칸의 그림이 새로 적힘 (뒤 스레드에서 부름)
    /// 격자마다 하나씩 있으므로 모두에게 (하나만 기억하면 나중에 연 앨범 격자가 보관함 격자의 알림을 가로챔)
    private let viewers = NSHashTable<GridMetalView>.weakObjects()   // 메인 스레드만
    func add(_ viewer: GridMetalView) { viewers.add(viewer) }

    /// 칸이 새로 적힘. reused 면 지워진 사진의 칸이 다른 사진에 다시 쓰인 것 (그 번호로 기억해 둔 것은 다른 사진임)
    private func tellViewers(_ slot: Int, reused: Bool) {
        DispatchQueue.main.async {
            for viewer in self.viewers.allObjects {
                viewer.slotWritten(slot)
                if reused { viewer.slotReused(slot) }
            }
        }
    }

    /// 바로 그릴 수 있는 그림 (없으면 nil). 메인 스레드에서
    func image(_ name: String) -> UIImage? {
        lock.lock()
        let slot = slots[name]
        let base = self.base, capacity = self.capacity
        lock.unlock()
        guard let slot, let base, slot < capacity else { return nil }
        let key = NSNumber(value: slot)
        if let made = images.object(forKey: key) { return made }
        let side = ThumbTable.side
        guard let provider = CGDataProvider(dataInfo: nil, data: base + slot * ThumbTable.slotBytes, size: ThumbTable.slotBytes,
                                            releaseData: { _, _, _ in }),
              let cg = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                               space: space, bitmapInfo: bitmap, provider: provider, decode: nil,
                               shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let image = UIImage(cgImage: cg)
        images.setObject(image, forKey: key)
        return image
    }

    /// 가운데를 정사각형으로 잘라 40화소로 줄여 적음 (뒤 스레드에서)
    func put(_ name: String, _ source: UIImage) {
        let side = ThumbTable.side
        guard fd >= 0, source.size.width > 0, source.size.height > 0 else { return }
        // 방향까지 반영해 정사각형으로
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let scale = max(CGFloat(side) / source.size.width, CGFloat(side) / source.size.height)
            let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
            source.draw(in: CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2,
                                   width: size.width, height: size.height))
        }
        guard let cg = square.cgImage,
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: space, bitmapInfo: bitmap.rawValue) else { return }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let pixels = context.data else { return }
        // 80화소 (RGB565)
        var packed80: [UInt16]?
        let side80 = ThumbTable.side80
        let square80 = UIGraphicsImageRenderer(size: CGSize(width: side80, height: side80), format: format).image { _ in
            let scale = max(CGFloat(side80) / source.size.width, CGFloat(side80) / source.size.height)
            let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
            source.draw(in: CGRect(x: (CGFloat(side80) - size.width) / 2, y: (CGFloat(side80) - size.height) / 2,
                                   width: size.width, height: size.height))
        }
        if let cg80 = square80.cgImage,
           let context80 = CGContext(data: nil, width: side80, height: side80, bitsPerComponent: 8, bytesPerRow: side80 * 4,
                                     space: space, bitmapInfo: bitmap.rawValue) {
            context80.draw(cg80, in: CGRect(x: 0, y: 0, width: side80, height: side80))
            if let raw = context80.data {
                let p = raw.assumingMemoryBound(to: UInt8.self)
                var packed = [UInt16](repeating: 0, count: side80 * side80)
                for i in 0..<packed.count {
                    let b = UInt16(p[i * 4]), g = UInt16(p[i * 4 + 1]), r = UInt16(p[i * 4 + 2])
                    packed[i] = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
                }
                packed80 = packed
            }
        }

        lock.lock()
        let slot: Int
        var reusedSlot = false
        if let old = slots[name] {
            slot = old
        } else if let reused = free.popLast() {
            slot = reused
            reusedSlot = true
        } else {
            slot = count
            count += 1
        }
        if slot >= capacity { map(slot + ThumbTable.grow) }
        lock.unlock()
        images.removeObject(forKey: NSNumber(value: slot))
        guard pwrite(fd, pixels, ThumbTable.slotBytes, off_t(slot * ThumbTable.slotBytes)) == ThumbTable.slotBytes else { return }
        if fd80 >= 0, let packed80 {
            let wrote = packed80.withUnsafeBytes { pwrite(fd80, $0.baseAddress!, ThumbTable.slotBytes80, off_t(slot * ThumbTable.slotBytes80)) }
            if wrote == ThumbTable.slotBytes80 {
                lock.lock()
                if slot < has80.count { has80[slot] = 1 }
                lock.unlock()
            }
        }
        // 적는 사이 메인이 옛 화소로 만든 그림이 있으면 버림
        images.removeObject(forKey: NSNumber(value: slot))
        lock.lock()
        slots[name] = slot
        unsaved += 1
        let saveNow = unsaved >= 500
        lock.unlock()
        tellViewers(slot, reused: reusedSlot)
        if saveNow { save() }
    }

    /// 보관함에 없는 사진의 칸은 비워 다음에 다시 씀
    func keepOnly(_ names: Set<String>) {
        lock.lock()
        for (name, slot) in slots where !names.contains(name) {
            slots[name] = nil
            free.append(slot)
            if slot < has80.count { has80[slot] = 0 }
        }
        lock.unlock()
        save()
    }

    func save() {
        lock.lock()
        let plist: [String: Any] = ["slots": slots, "free": free, "count": count, "has80": Data(has80)]
        unsaved = 0
        lock.unlock()
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}


/// 사진 칸을 뷰 없이 Metal 로 직접 그림 (순정 사진 앱처럼). 칸이 수천 개여도 뷰를 만들고 자리 잡는 일이 없음.
/// 그림은 세 층: 40화소(ThumbTable 전체, 쪽마다 1만 장) · 80화소(2500장) · 240화소(256장). 뒤 둘은 오래 안 쓴 것부터 비움.
/// 칸마다 투명도가 있어서 두 배치를 겹쳐 섞을 수 있음 (핀치로 칸 수를 바꿀 때)
final class GridMetalView: MTKView, MTKViewDelegate {
    struct Tile {
        var frame: CGRect       // 이 뷰의 pt
        var slot: Int32         // ThumbTable 칸 번호 (없으면 음수 → 빈 칸 색)
        var alpha: Float = 1
        var layer: Int = 0      // 작은 것부터 그림 (위에 겹침)
        var blur: Float = 0     // 흐림 반경 (pt)
        /// 사진 원래 비율로 그리는 칸 (1칸 배치). 비율대로 담은 큰 그림이 있으면 그걸 칸 모양으로 잘라 그림
        var fit = false
        /// 모서리 둥글기 (pt). 순정: 사진 한 장씩 보이는 단계(1·3·5칸)만 1.5pt
        var radius: Float = 0
        /// 그림 대신 바탕색으로 꽉 칠함 (핀치 중 위 레이어 밑에 까는 판. 틈으로 밑 레이어가 안 비치게)
        var solid = false
        /// 목록 차례 (순정 썸네일 표를 읽을 사진을 찾을 때)
        var index: Int32 = -1
    }

    private struct Instance {
        var rect: SIMD4<Float>    // 화소: x, y, 너비, 높이
        var uv: SIMD4<Float>      // 텍스처 좌표: u0, v0, u1, v1
        var color: SIMD4<Float>   // a < 2: 그림 (a = 투명도) / a >= 2: 이 색으로 칠함 (a - 2 = 투명도)
        var shape = SIMD4<Float>(0, 0, 0, 0)   // 모서리 둥글기(화소), 너비, 높이
    }

    /// 크기가 정해진 그림을 정해진 장수만큼 들고 있는 텍스처 한 장
    private final class Tier {
        let tile: Int, perRow: Int, capacity: Int, page: Int
        var format: MTLPixelFormat = .bgra8Unorm
        var texture: MTLTexture?
        var placeOf: [Int: Int] = [:]
        var owner: [Int] = []
        var used: [Int] = []
        init(tile: Int, page: Int = GridMetalView.pageSide) {
            self.tile = tile
            self.page = page
            perRow = page / tile
            capacity = perRow * perRow
        }

        func uv(_ place: Int) -> SIMD4<Float> {
            let step = 1 / Float(page), side = Float(tile)
            let x = Float(place % perRow) * side, y = Float(place / perRow) * side
            return SIMD4((x + 0.5) * step, (y + 0.5) * step, (x + side - 0.5) * step, (y + side - 0.5) * step)
        }

        /// 덮어쓸 자리: 시계 바늘처럼 돌며 최근에 안 그린 자리를 찾음 (전체를 매번 훑지 않음)
        private var hand = 0
        private func freePlace(now: Int) -> Int? {
            guard !owner.isEmpty else { return nil }
            for _ in 0..<owner.count {
                hand = (hand + 1) % owner.count
                if used[hand] < now - 3 { return hand }
            }
            return nil
        }

        /// 그 번호의 그림을 잊음 (자리는 다음에 다른 그림이 씀)
        func forget(_ key: Int) {
            guard let place = placeOf[key] else { return }
            placeOf[key] = nil
            owner[place] = -1
            used[place] = 0
        }

        /// 넣었으면 true. 빈 자리가 없으면(최근에 그린 자리뿐) false
        @discardableResult
        func put(_ key: Int, _ data: Data, device: MTLDevice, now: Int, bytesPerRow: Int? = nil) -> Bool {
            let rowBytes = bytesPerRow ?? tile * 4
            let needed = bytesPerRow == nil ? tile * tile * 4 : rowBytes * ((tile + 3) / 4)
            guard data.count >= needed, bytesPerRow != nil || data.count == needed else { return true }
            if texture == nil {
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: page,
                                                                          height: page, mipmapped: false)
                descriptor.usage = .shaderRead
                texture = device.makeTexture(descriptor: descriptor)
            }
            guard let texture else { return true }
            var place = placeOf[key]
            if place == nil {
                if owner.count < capacity {
                    place = owner.count
                    owner.append(key)
                    used.append(now)
                } else if let free = freePlace(now: now) {
                    // 최근 3프레임 안에 그린 자리는 덮지 않음 (GPU 가 아직 그 자리를 읽는 중일 수 있음 → 폰에서 검게 깨지며 깜빡임)
                    if owner[free] >= 0 { placeOf[owner[free]] = nil }
                    owner[free] = key
                    used[free] = now
                    place = free
                }
            }
            guard let place else { return false }
            placeOf[key] = place
            let region = MTLRegionMake2D(place % perRow * tile, place / perRow * tile, tile, tile)
            data.withUnsafeBytes { texture.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: rowBytes) }
            return true
        }
    }

    /// 자리가 없어 아직 못 올린 그림 (다음 프레임에 다시)
    private var waiting: [(key: Int, data: Data, side: Int, aspect: Float?)] = [] {
        didSet { waitingKeys = Set(waiting.map { $0.key &* 4 &+ ($0.side == GridMetalView.fullTile ? 2 : ($0.side == GridMetalView.bigTile ? 1 : 0)) }) }
    }
    private var waitingKeys = Set<Int>()
    private func isWaiting(_ key: Int, _ side: Int) -> Bool {
        waitingKeys.contains(key &* 4 &+ (side == GridMetalView.fullTile ? 2 : (side == GridMetalView.bigTile ? 1 : 0)))
    }

    private func retryWaiting() {
        guard !waiting.isEmpty, let device else { return }
        let batch = waiting.prefix(24)
        waiting.removeFirst(batch.count)
        for item in batch {
            let tier = item.side == GridMetalView.fullTile ? full : (item.side == GridMetalView.bigTile ? big : hi)
            if tier.put(item.key, item.data, device: device, now: drawCount) {
                if let aspect = item.aspect { fullAspect[item.key] = aspect }
            } else if waiting.count < 300 {
                waiting.append(item)
            }
        }
    }

    private static let tile = ThumbTable.side, perRow = 100
    fileprivate static let pageSide = tile * perRow
    private static let perPage = perRow * perRow
    static let hiTile = 80, bigTile = 240, fullTile = 512
    /// 이 번호부터는 ThumbTable 에 없는 사진 (화면 쪽에서 차례로 만든 번호). 40화소 표 대신 고화질 층에서만 그림
    static let looseBase = 1_000_000_000
    private static let hiPage = 1000, bigPage = 1001, fullPage = 1002, solidPage = -2

    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var pages: [MTLTexture] = []
    private var uploaded: [Bool] = []
    private var buffer: MTLBuffer?
    /// 칸 버퍼 묶음. GPU 가 아직 읽는 버퍼는 덮지 않고 다른 버퍼에 씀 (순정: 프레임마다 버퍼를 풀에서 꺼내 쓰고 GPU 가 끝나면 돌려놓음).
    /// 버퍼 하나를 매 프레임 덮으면 직전 프레임을 그리는 중에 칸 자리·그림이 바뀌어 폰에서 깜빡임
    private var bufferPool: [(buffer: MTLBuffer, inUse: Int)] = []
    private var currentBuffer = -1
    private var ranges: [(page: Int, start: Int, count: Int)] = []
    private let hi = Tier(tile: GridMetalView.hiTile)
    private let big = Tier(tile: GridMetalView.bigTile, page: GridMetalView.bigTile * 18)   // 324장 (여러 단계를 겹쳐 그려도 모자라지 않게)
    /// 1칸 배치용: 사진을 원래 비율로 512 화소 안에 담은 그림 (가운데, 남는 곳은 비움)
    private let full = Tier(tile: GridMetalView.fullTile, page: GridMetalView.fullTile * 8)   // 64장 (5칸 한 화면 넉넉히)
    private var fullAspect: [Int: Float] = [:]
    /// 순정 썸네일 표 그림 (ASTC). 표 크기마다 하나 (작은 표·큰 표)
    private var stockTiers: [Int: Tier] = [:]
    private static let stockSmallPage = 1003, stockBigPage = 1004
    /// 목록 차례 → 사진 (화면 쪽이 정함)
    var assetAt: ((Int) -> PHAsset?)?
    /// 뒤에서 표 그림이 왔음 → 다시 그려 달라고
    var onStockArrived: (() -> Void)?
    private var stockPending = Set<Int>()
    private let stockQueue = DispatchQueue(label: "gallery.stockthumbs", qos: .userInitiated)

    private func stockTier(_ side: Int, format: MTLPixelFormat) -> Tier {
        if let tier = stockTiers[side] { return tier }
        let perRow = max(1, 4096 / side)
        let tier = Tier(tile: side, page: side * perRow)
        tier.format = format
        stockTiers[side] = tier
        return tier
    }

    /// 순정 썸네일 표에서 칸 크기(화소)에 맞는 그림. 있으면 (쪽 번호, 텍스처 좌표), 없으면 뒤에서 읽어 둠
    private func stockPlace(_ slot: Int, index: Int32, pixels: Float) -> (page: Int, uv: SIMD4<Float>, side: Int)? {
        let sides = StockThumbs.shared.sides
        guard !sides.isEmpty else { return nil }
        let side = sides.first { Float($0) >= pixels } ?? sides.last!
        let page = side == sides.first ? GridMetalView.stockSmallPage : GridMetalView.stockBigPage
        if let tier = stockTiers[side], let place = tier.placeOf[slot] {
            tier.used[place] = drawCount
            return (page, tier.uv(place), side)
        }
        // 한 단계 작은 표 그림이라도 있으면 그걸 (순정: 큰 것이 올 때까지 작은 표)
        if side != sides.first, let small = stockTiers[sides.first!], let place = small.placeOf[slot] {
            small.used[place] = drawCount
            return (GridMetalView.stockSmallPage, small.uv(place), sides.first!)
        }
        return nil
    }
    private var stockSyncBudget = 0
    private var slotReusedQueued = false

    /// 보이는 칸에서 표 그림이 없는 것들을 크기별로 묶어 한 번에 읽어 올림.
    /// 한 프레임에 동기로는 stockSyncLimit 장까지(순정처럼 보이는 칸을 기다림), 나머지는 뒤에서 묶음으로
    private var stockMissing = Set<Int>()   // 표에 없던 것 (다시 읽지 않음)
    private var stockQueued = Set<Int>()
    private let stockSyncLimit = 60   // 한 장 0.3ms 안팎 → 한 프레임 약 18ms 까지
    private func fillStockSync(_ tiles: [Tile], scale: Float, device: MTLDevice, limit: Int) {
        guard let assetAt, !StockThumbs.shared.sides.isEmpty else { return }
        var bySide: [Int: [(slot: Int, asset: PHAsset)]] = [:]
        var seen = Set<Int>()
        for tile in tiles where !tile.solid && tile.index >= 0 && tile.slot >= 0 && tile.alpha > 0.003 {
            let slot = Int(tile.slot)
            let pixels = Float(max(tile.frame.width, tile.frame.height)) * scale
            guard let side = StockThumbs.shared.side(for: CGFloat(pixels)) else { continue }
            let key = slot &* 4096 &+ side
            guard !seen.contains(key), !stockMissing.contains(key), !stockQueued.contains(key) else { continue }
            seen.insert(key)
            if let tier = stockTiers[side], tier.placeOf[slot] != nil { continue }
            guard let asset = assetAt(Int(tile.index)) else { continue }
            bySide[side, default: []].append((slot, asset))
        }
        var budget = limit
        for (side, items) in bySide {
            let now = Array(items.prefix(budget))
            let later = Array(items.dropFirst(now.count))
            budget -= now.count
            if !now.isEmpty { readStock(now, side: side, device: device) }
            if !later.isEmpty {
                for item in later { stockQueued.insert(item.slot &* 4096 &+ side) }
                stockQueue.async { [weak self] in
                    let got = StockThumbs.shared.entries(later.map(\.asset), pixels: CGFloat(side))
                    DispatchQueue.main.async {
                        guard let self, let device = self.device else { return }
                        for (i, item) in later.enumerated() {
                            let key = item.slot &* 4096 &+ side
                            self.stockQueued.remove(key)
                            guard let entry = got[i] else { self.stockMissing.insert(key); continue }
                            self.stockTier(entry.side, format: entry.format)
                                .put(item.slot, entry.data, device: device, now: self.drawCount, bytesPerRow: entry.bytesPerRow)
                        }
                        self.stockArrivedQueued()
                    }
                }
            }
        }
    }

    private func readStock(_ items: [(slot: Int, asset: PHAsset)], side: Int, device: MTLDevice) {
        let got = StockThumbs.shared.entries(items.map(\.asset), pixels: CGFloat(side))
        for (i, entry) in got.enumerated() {
            let key = items[i].slot &* 4096 &+ side
            guard let entry else { stockMissing.insert(key); continue }
            stockTier(entry.side, format: entry.format).put(items[i].slot, entry.data, device: device, now: drawCount, bytesPerRow: entry.bytesPerRow)
        }
    }

    private func requestStock(_ slot: Int, index: Int32, pixels: Float) {
        let key = slot &* 2 &+ (pixels > 44 ? 1 : 0)
        guard index >= 0, !stockPending.contains(key), stockPending.count < 800, let asset = assetAt?(Int(index)) else { return }
        stockPending.insert(key)
        stockQueue.async { [weak self] in
            let entry = StockThumbs.shared.entry(asset, pixels: CGFloat(pixels))
            DispatchQueue.main.async {
                guard let self else { return }
                self.stockPending.remove(key)
                guard let entry, let device = self.device else { return }
                let tier = self.stockTier(entry.side, format: entry.format)
                if tier.put(slot, entry.data, device: device, now: self.drawCount, bytesPerRow: entry.bytesPerRow) {
                    self.stockArrivedQueued()
                }
            }
        }
    }

    private var stockRedrawQueued = false
    private func stockArrivedQueued() {
        guard !stockRedrawQueued else { return }
        stockRedrawQueued = true
        DispatchQueue.main.async { [weak self] in
            self?.stockRedrawQueued = false
            self?.onStockArrived?()
        }
    }
    /// 표의 칸이 다른 사진에 다시 쓰였음 (화면 쪽이 사진 → 칸 번호 기억을 비우게)
    var onSlotReused: (() -> Void)?
    private var drawCount = 0

    static func make() -> GridMetalView? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let view = GridMetalView(frame: .zero, device: device)
        return view.setUp() ? view : nil
    }

    private func setUp() -> Bool {
        guard let device else { return false }
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        struct Inst { float4 rect; float4 uv; float4 color; float4 shape; };
        struct Uni { float2 size; };
        struct VOut { float4 pos [[position]]; float2 uv; float4 color; float4 bounds [[flat]]; float2 local; float4 shape [[flat]]; };
        vertex VOut vs(uint vid [[vertex_id]], uint iid [[instance_id]],
                       const device Inst *inst [[buffer(0)]], constant Uni &u [[buffer(1)]]) {
            Inst i = inst[iid];
            float2 c = float2(vid & 1, vid >> 1);
            float2 p = i.rect.xy + c * i.rect.zw;
            VOut o;
            o.pos = float4(p.x / u.size.x * 2 - 1, 1 - p.y / u.size.y * 2, 0, 1);
            o.uv = mix(i.uv.xy, i.uv.zw, c);
            o.color = i.color;
            o.bounds = i.uv;
            o.local = c * i.rect.zw;
            o.shape = i.shape;
            return o;
        }
        // 둥근 모서리 덮임 (1 안, 0 밖)
        float cover(VOut in) {
            float r = in.shape.x;
            if (r <= 0) return 1;
            float2 h = in.shape.yz * 0.5;
            float2 q = abs(in.local - h) - (h - r);
            float d = length(max(q, 0.0)) - r;
            return clamp(0.5 - d, 0.0, 1.0);
        }
        fragment float4 fs(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]], sampler s [[sampler(0)]]) {
            float k = cover(in);
            if (in.color.a >= 2) return float4(in.color.rgb, (in.color.a - 2) * k);
            float r = in.color.x;   // 흐림 반경 (텍스처 좌표)
            if (r <= 0) return float4(tex.sample(s, in.uv).rgb, in.color.a * k);
            // 둘레 8곳 + 가운데 평균 (옆 칸 그림으로 넘어가지 않게 칸 안으로 묶음)
            float3 sum = tex.sample(s, in.uv).rgb * 2;
            for (int k = 0; k < 8; k++) {
                float a = 0.7853982 * k;
                float2 q = clamp(in.uv + float2(cos(a), sin(a)) * r * (k % 2 == 0 ? 1.0 : 0.6), in.bounds.xy, in.bounds.zw);
                sum += tex.sample(s, q).rgb;
            }
            return float4(sum / 10, in.color.a * k);
        }
        """
        guard let library = try? device.makeLibrary(source: source, options: nil),
              let queue = device.makeCommandQueue() else { return false }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "vs")
        descriptor.fragmentFunction = library.makeFunction(name: "fs")
        let color = descriptor.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .sourceAlpha
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.sourceAlphaBlendFactor = .one
        color.destinationAlphaBlendFactor = .one
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return false }
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        self.queue = queue
        self.pipeline = pipeline
        sampler = device.makeSamplerState(descriptor: samplerDescriptor)
        colorPixelFormat = .bgra8Unorm
        framebufferOnly = true
        isPaused = true
        enableSetNeedsDisplay = false
        // 불투명 판 (투명 가능하게 하면 사진 사이 틈으로 뒤가 비침). 처음 바탕은 흰색
        isOpaque = true
        clearColor = MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1)
        isUserInteractionEnabled = false
        delegate = self
        // 칸 셀이 빠지고 들어오는 것과 같은 프레임에 나오게 (안 그러면 한 프레임 하얗게 번쩍임)
        (layer as? CAMetalLayer)?.presentsWithTransaction = true
        ThumbTable.shared.add(self)
        return true
    }

    /// 그림이 새로 적힌 칸은 다시 올림
    func slotWritten(_ slot: Int) {
        if slot < uploaded.count { uploaded[slot] = false }
    }

    /// 칸이 다른 사진에 다시 쓰이면 그 칸 번호로 올려 둔 큰 그림들도 버림 (안 그러면 옛 사진이 보임)
    func slotReused(_ slot: Int) {
        hi.forget(slot)
        big.forget(slot)
        full.forget(slot)
        stockTiers.values.forEach { $0.forget(slot) }
        for side in StockThumbs.shared.sides { stockMissing.remove(slot &* 4096 &+ side) }
        fullAspect[slot] = nil
        // 뒤에서 표를 만들며 칸이 한꺼번에 수천 번 다시 쓰일 수 있음 → 다시 그리기는 한 번만
        guard !slotReusedQueued else { return }
        slotReusedQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.slotReusedQueued = false
            self?.onSlotReused?()
        }
    }

    /// 그 칸의 40화소 그림을 텍스처에 올려 둠 (이미 올렸으면 아무 일 없음). 올릴 수 없으면 false
    private func upload(_ slot: Int) -> Bool {
        if slot < uploaded.count, uploaded[slot] { return true }
        guard let device, let pixels = ThumbTable.shared.pixels(slot: slot) else { return false }
        let page = slot / GridMetalView.perPage
        while pages.count <= page {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: GridMetalView.pageSide,
                                                                      height: GridMetalView.pageSide, mipmapped: false)
            descriptor.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: descriptor) else { return false }
            pages.append(texture)
        }
        let index = slot % GridMetalView.perPage, side = GridMetalView.tile
        let region = MTLRegionMake2D(index % GridMetalView.perRow * side, index / GridMetalView.perRow * side, side, side)
        pages[page].replace(region: region, mipmapLevel: 0, withBytes: pixels, bytesPerRow: side * 4)
        if uploaded.count <= slot { uploaded.append(contentsOf: [Bool](repeating: false, count: slot + 1 - uploaded.count)) }
        uploaded[slot] = true
        return true
    }

    /// 고화질 그림을 올림 (key: ThumbTable 칸 번호, side: 80 또는 240)
    func put(_ key: Int, _ data: Data, side: Int) {
        guard let device else { return }
        if !(side == GridMetalView.bigTile ? big : hi).put(key, data, device: device, now: drawCount), waiting.count < 300 {
            waiting.append((key, data, side, nil))
        }
    }

    /// 그 칸의 그 크기 그림이 아직 없음 (side: 80 · 240 · 512)
    func lacks(_ slot: Int32, side: Int) -> Bool {
        let key = Int(slot)
        switch side {
        case GridMetalView.fullTile: return full.placeOf[key] == nil
        case GridMetalView.bigTile: return big.placeOf[key] == nil
        default: return hi.placeOf[key] == nil
        }
    }

    /// 1칸용 큰 그림을 올림 (aspect: 사진의 너비 ÷ 높이)
    func putFull(_ key: Int, _ data: Data, aspect: CGFloat) {
        guard let device else { return }
        if full.put(key, data, device: device, now: drawCount) {
            fullAspect[key] = Float(aspect)
        } else if waiting.count < 300 {
            waiting.append((key, data, GridMetalView.fullTile, Float(aspect)))
        }
    }

    /// 그림(비율 aspect)을 칸 모양(너비 ÷ 높이 = shape)으로 가운데를 잘라 그리는 텍스처 좌표
    private static func crop(_ uv: SIMD4<Float>, aspect: Float, shape: Float) -> SIMD4<Float> {
        guard aspect > 0, shape > 0, abs(aspect - shape) > 0.001 else { return uv }
        var r = uv
        if shape > aspect {
            let h = (uv.w - uv.y) * aspect / shape, mid = (uv.y + uv.w) / 2
            r.y = mid - h / 2; r.w = mid + h / 2
        } else {
            let w = (uv.z - uv.x) * shape / aspect, mid = (uv.x + uv.z) / 2
            r.x = mid - w / 2; r.z = mid + w / 2
        }
        return r
    }

    /// 이번에 그릴 칸들. 돌려주는 값: 칸이 커서 더 큰 그림이 필요한데 아직 없는 칸 번호들 (80화소용, 240화소용)
    @discardableResult
    /// emptyClear: 그림이 없는 칸을 칠하지 않음 (순정: 줌 중에는 투명 → 밑 레이어가 보임, 쉴 때만 회색)
    func show(_ tiles: [Tile], background: UIColor, empty: UIColor, emptyClear: Bool = false) -> (hi: [Int32], big: [Int32], full: [Int32]) {
        guard let device else { return ([], [], []) }
        drawCount += 1
        retryWaiting()
        // 순정 _blockOnThumbnailsIfNeeded: 보이는 칸 중 표 그림이 없는 것을 한 번에 묶어 그 자리에서 읽음
        #if DEBUG
        let fillStart = CACurrentMediaTime()
        #endif
        // 칸 크기를 바꾸는 중에는 밑 배치가 비쳐 보이므로 한 프레임에 적게 읽음 (60장이면 13ms 안팎이라 프레임을 놓침)
        fillStockSync(tiles, scale: Float(contentScaleFactor), device: device, limit: emptyClear ? 30 : stockSyncLimit)
        #if DEBUG
        let fillTime = CACurrentMediaTime() - fillStart
        if fillTime > 0.008 { NSLog("GALDBG fill %.1fms tiles %d", fillTime * 1000, tiles.count) }
        #endif
        // 한 프레임에 표에서 바로 올리는 80화소 수 (한 장 약 25KB 복사)
        var syncBudget = 300
        var wantHi: [Int32] = [], wantBig: [Int32] = [], wantFull: [Int32] = []
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        background.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        clearColor = MTLClearColor(red: Double(red), green: Double(green), blue: Double(blue), alpha: 1)
        let backColor = SIMD3(Float(red), Float(green), Float(blue))
        empty.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let emptyColor = SIMD3(Float(red), Float(green), Float(blue))
        let scale = Float(contentScaleFactor)
        let step = 1 / Float(GridMetalView.pageSide), side = Float(GridMetalView.tile)
        // 층마다, 그 안에서는 텍스처마다 모음 (쪽 -1 = 그림 없는 칸)
        var groups: [Int: [Int: [Instance]]] = [:]
        for tile in tiles where tile.alpha > 0.003 {
            let rect = SIMD4(Float(tile.frame.minX) * scale, Float(tile.frame.minY) * scale,
                             Float(tile.frame.width) * scale, Float(tile.frame.height) * scale)
            let slot = Int(tile.slot)
            let shape4 = SIMD4<Float>(tile.radius * scale, rect.z, rect.w, 0)
            if tile.solid {
                groups[tile.layer, default: [:]][GridMetalView.solidPage, default: []].append(
                    Instance(rect: rect, uv: .zero, color: SIMD4(backColor, 2 + min(1, tile.alpha)), shape: shape4))
                continue
            }
            // 흐림 반경을 그 텍스처의 좌표로: pt → 화면 화소 → 칸 그림의 화소 → 텍스처 좌표
            func color(_ texels: Int) -> SIMD4<Float> {
                let radius = tile.blur > 0 ? tile.blur * scale / max(1, rect.z) * Float(texels) * step : 0
                return SIMD4(radius, 0, 0, min(1, tile.alpha))
            }
            var placed = false
            let inTable = slot >= 0 && slot < GridMetalView.looseBase
            let shape = rect.w > 0 ? rect.z / rect.w : 1
            if slot >= 0, tile.fit {
                if let place = full.placeOf[slot], let aspect = fullAspect[slot] {
                    full.used[place] = drawCount
                    // 담은 그림이 차지하는 곳 → 칸 모양으로 자름
                    var uv = full.uv(place)
                    let width = uv.z - uv.x, height = uv.w - uv.y
                    if aspect >= 1 {
                        let h = height / aspect
                        uv.y += (height - h) / 2; uv.w = uv.y + h
                    } else {
                        let w = width * aspect
                        uv.x += (width - w) / 2; uv.z = uv.x + w
                    }
                    groups[tile.layer, default: [:]][GridMetalView.fullPage, default: []].append(
                        Instance(rect: rect, uv: GridMetalView.crop(uv, aspect: aspect, shape: shape), color: color(GridMetalView.fullTile), shape: shape4))
                    placed = true
                } else if !isWaiting(slot, GridMetalView.fullTile) {
                    wantFull.append(tile.slot)
                }
            }
            // 3·5칸처럼 큰 칸: 순정처럼 칸 크기의 사진(512 안에 비율대로 담은 그림)을 칸 모양으로 잘라 그림
            if slot >= 0, !placed, !tile.fit, rect.z > 260 {
                if let place = full.placeOf[slot], let aspect = fullAspect[slot] {
                    full.used[place] = drawCount
                    var uv = full.uv(place)
                    let width = uv.z - uv.x, height = uv.w - uv.y
                    if aspect >= 1 { let h = height / aspect; uv.y += (height - h) / 2; uv.w = uv.y + h }
                    else { let w = width * aspect; uv.x += (width - w) / 2; uv.z = uv.x + w }
                    groups[tile.layer, default: [:]][GridMetalView.fullPage, default: []].append(
                        Instance(rect: rect, uv: GridMetalView.crop(uv, aspect: aspect, shape: shape), color: color(GridMetalView.fullTile), shape: shape4))
                    placed = true
                } else if !isWaiting(slot, GridMetalView.fullTile) {
                    wantFull.append(tile.slot)
                }
            }
            if slot >= 0, !placed {
                // 한 칸이 클수록 큰 그림. 없으면 한 단계 작은 그림을 늘려 그리고 요청함
                if rect.z > 120 {
                    if let place = big.placeOf[slot] {
                        big.used[place] = drawCount
                        groups[tile.layer, default: [:]][GridMetalView.bigPage, default: []].append(Instance(rect: rect, uv: GridMetalView.crop(big.uv(place), aspect: 1, shape: shape), color: color(GridMetalView.bigTile), shape: shape4))
                        placed = true
                    } else if !isWaiting(slot, GridMetalView.bigTile) {
                        wantBig.append(tile.slot)
                    }
                }
                // 순정: 칸 크기에 맞는 썸네일 표 그림 (디코딩 없이 바로)
                if !placed, tile.index >= 0, let got = stockPlace(slot, index: tile.index, pixels: max(rect.z, rect.w)) {
                    groups[tile.layer, default: [:]][got.page, default: []].append(
                        Instance(rect: rect, uv: GridMetalView.crop(got.uv, aspect: 1, shape: shape), color: color(got.side), shape: shape4))
                    placed = true
                }
                if !placed, rect.z > 44 || !inTable {
                    // 표에 80화소가 있으면 바로 올림 (순정: 압축 안 푼 표 → 텍스처. 기다리거나 흐린 그림 없이)
                    if hi.placeOf[slot] == nil, inTable, syncBudget > 0, let data = ThumbTable.shared.pixels80(slot: slot),
                       hi.put(slot, data, device: device, now: drawCount) {
                        syncBudget -= 1
                    }
                    if let place = hi.placeOf[slot] {
                        hi.used[place] = drawCount
                        groups[tile.layer, default: [:]][GridMetalView.hiPage, default: []].append(Instance(rect: rect, uv: GridMetalView.crop(hi.uv(place), aspect: 1, shape: shape), color: color(GridMetalView.hiTile), shape: shape4))
                        placed = true
                    } else if !isWaiting(slot, GridMetalView.hiTile) {
                        wantHi.append(tile.slot)
                    }
                }
                if !placed, inTable, upload(slot) {
                    let index = slot % GridMetalView.perPage
                    let x = Float(index % GridMetalView.perRow) * side, y = Float(index / GridMetalView.perRow) * side
                    // 옆 칸 그림이 번지지 않게 반 화소 안쪽
                    let uv = SIMD4((x + 0.5) * step, (y + 0.5) * step, (x + side - 0.5) * step, (y + side - 0.5) * step)
                    groups[tile.layer, default: [:]][slot / GridMetalView.perPage, default: []].append(Instance(rect: rect, uv: GridMetalView.crop(uv, aspect: 1, shape: shape), color: color(GridMetalView.tile), shape: shape4))
                    placed = true
                }
            }
            if !placed, !emptyClear {
                groups[tile.layer, default: [:]][-1, default: []].append(
                    Instance(rect: rect, uv: .zero, color: SIMD4(emptyColor, 2 + min(1, tile.alpha)), shape: shape4))
            }
        }
        var all: [Instance] = []
        all.reserveCapacity(tiles.count)
        ranges.removeAll()
        for layer in groups.keys.sorted() {
            // 같은 층 안에서는 바탕 판(-2) → 빈 칸(-1) → 그림 차례 (바탕이 그림을 덮지 않게)
            for (page, list) in groups[layer]!.sorted(by: { $0.key < $1.key }) {
                ranges.append((page, all.count, list.count))
                all.append(contentsOf: list)
            }
        }
        let bytes = max(1, all.count) * MemoryLayout<Instance>.stride
        // GPU 가 쓰지 않는 버퍼 (없으면 새로)
        var pick = bufferPool.indices.first { bufferPool[$0].inUse == 0 && bufferPool[$0].buffer.length >= bytes }
        if pick == nil, let free = bufferPool.indices.first(where: { bufferPool[$0].inUse == 0 }),
           let made = device.makeBuffer(length: bytes * 2, options: .storageModeShared) {
            bufferPool[free] = (made, 0)
            pick = free
        }
        if pick == nil, let made = device.makeBuffer(length: bytes * 2, options: .storageModeShared) {
            bufferPool.append((made, 0))
            pick = bufferPool.count - 1
        }
        guard let index = pick else { return (wantHi, wantBig, wantFull) }
        currentBuffer = index
        buffer = bufferPool[index].buffer
        if !all.isEmpty { all.withUnsafeBytes { buffer?.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) } }
        // 바로 그림 (스크롤·핀치와 같은 프레임에 나오게)
        if bounds.width > 0, bounds.height > 0, !isHidden {
            if drawableSize.width <= 0 { layoutIfNeeded() }   // 막 붙어서 그릴 판 크기가 아직 0
            if drawableSize.width > 0 { draw() }
        }
        return (wantHi, wantBig, wantFull)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    /// 크기가 정해지면(처음 붙을 때·화면 회전) 다시 그림
    override func layoutSubviews() {
        super.layoutSubviews()
        if !isHidden, bounds.width > 0, drawableSize.width > 0 { draw() }
    }

    func draw(in view: MTKView) {
        guard let queue, let pipeline, let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let buffer, !ranges.isEmpty {
            var size = SIMD2(Float(drawableSize.width), Float(drawableSize.height))
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            if let sampler { encoder.setFragmentSamplerState(sampler, index: 0) }
            for range in ranges where range.count > 0 {
                var texture: MTLTexture?
                let sides = StockThumbs.shared.sides
                if range.page == GridMetalView.stockSmallPage, let side = sides.first { texture = stockTiers[side]?.texture }
                else if range.page == GridMetalView.stockBigPage, let side = sides.last { texture = stockTiers[side]?.texture }
                else if range.page == GridMetalView.fullPage { texture = full.texture }
                else if range.page == GridMetalView.bigPage { texture = big.texture }
                else if range.page == GridMetalView.hiPage { texture = hi.texture }
                else if range.page >= 0, range.page < pages.count { texture = pages[range.page] }
                guard let bound = texture ?? pages.first ?? hi.texture ?? big.texture else { continue }
                encoder.setFragmentTexture(bound, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                                       instanceCount: range.count, baseInstance: range.start)
            }
        }
        encoder.endEncoding()
        // 이 버퍼는 GPU 가 다 그릴 때까지 쓰는 중
        let used = currentBuffer
        if bufferPool.indices.contains(used) {
            bufferPool[used].inUse += 1
            commands.addCompletedHandler { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, self.bufferPool.indices.contains(used) else { return }
                    self.bufferPool[used].inUse = max(0, self.bufferPool[used].inUse - 1)
                }
            }
        }
        commands.commit()
        commands.waitUntilScheduled()
        drawable.present()
    }
}
