import Photos
import UIKit

/// 숨긴 앨범 목록을 iCloud(키-값 저장소)로 아이폰·아이패드·맥에서 맞춤.
/// 앨범·폴더는 기기 공용 id(PHCloudIdentifier)로 적고, 못 바꾸면 이름으로 찾음. 자동 분류 앨범 id 는 기기마다 같아서 그대로.
/// 목록 전체를 한 덩어리로: 더 나중에 바꾼 쪽이 이김 (한 사람이 쓰는 목록이라 이걸로 충분)
final class HiddenSync {
    static let shared = HiddenSync()

    private struct Entry: Codable, Hashable {
        var id: String      // "album:"/"list:" + 기기 공용 id, 또는 자동 분류 id, 못 바꾸면 "local:" + 원래 id
        var title: String?  // 공용 id 로 못 찾을 때 이름으로 찾음
    }
    private struct State: Codable {
        var updated: Double
        var entries: [Entry]
    }

    private static let key = "hiddenAlbums.v1"
    private static let stampKey = "hiddenAlbums.updated"
    private static let pendingKey = "hiddenAlbums.pending"
    private let store: HiddenStore
    private var started = false

    private init() {
        #if DEBUG
        // 시뮬레이터는 iCloud 가 없어 파일로 대신 (-fakeCloud <경로>)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-fakeCloud"), i + 1 < args.count {
            store = HiddenFileStore(path: args[i + 1])
            return
        }
        #endif
        store = HiddenCloudStore()
    }

    /// 이 기기에서 마지막으로 목록을 바꾼 때 (다른 기기 것을 받아도 그때로 맞춤)
    private var localStamp: Double {
        get { UserDefaults.standard.double(forKey: HiddenSync.stampKey) }
        set { UserDefaults.standard.set(newValue, forKey: HiddenSync.stampKey) }
    }

    /// 다른 기기에서 숨겼는데 이 기기에서 아직 못 찾은 앨범 (사진이 내려오면 다시 찾음)
    private var pending: [Entry] {
        get { (UserDefaults.standard.data(forKey: HiddenSync.pendingKey)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: HiddenSync.pendingKey) }
    }

    func start() {
        guard !started else { return }
        started = true
        store.onChange = { [weak self] in DispatchQueue.main.async { self?.sync() } }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.store.synchronize()
            self?.sync()
        }
        // 사진이 내려와 못 찾던 앨범이 생겼을 수 있음
        NotificationCenter.default.addObserver(forName: Library.didChange, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.pending.isEmpty else { return }
            self.resolvePending()
        }
        store.synchronize()
        sync()
    }

    /// 이 기기에서 목록을 바꿨을 때 (Prefs.hiddenAlbums 가 부름)
    func localChanged() {
        localStamp = Date().timeIntervalSince1970
        // 이 기기에 없는 앨범(pending)은 그대로 두고 같이 보냄
        push()
    }

    private func remote() -> State? {
        store.data(forKey: HiddenSync.key).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
    }

    private func sync() {
        let remote = remote()
        if let remote, remote.updated > localStamp {
            adopt(remote)
        } else if localStamp > (remote?.updated ?? 0), localStamp > 0 {
            push()
        }
    }

    private func push() {
        let ids = Prefs.hiddenAlbums
        let entries = ids.sorted().map { toCloud($0) } + pending
        let state = State(updated: localStamp, entries: entries)
        guard let data = try? JSONEncoder().encode(state) else { return }
        store.set(data, forKey: HiddenSync.key)
        store.synchronize()
    }

    private func adopt(_ remote: State) {
        var ids = Set<String>()
        var missing: [Entry] = []
        for entry in remote.entries {
            if let id = toLocal(entry) { ids.insert(id) } else { missing.append(entry) }
        }
        Prefs.setHiddenAlbumsQuietly(ids)
        pending = missing
        localStamp = remote.updated
        NotificationCenter.default.post(name: Library.didChange, object: nil)
    }

    private func resolvePending() {
        var ids = Prefs.hiddenAlbums
        var still: [Entry] = []
        for entry in pending {
            if let id = toLocal(entry) { ids.insert(id) } else { still.append(entry) }
        }
        guard still.count != pending.count else { return }
        pending = still
        Prefs.setHiddenAlbumsQuietly(ids)
        NotificationCenter.default.post(name: Library.didChange, object: nil)
    }

    // MARK: - id 바꾸기

    private func split(_ id: String) -> (prefix: String, local: String)? {
        for prefix in [Folder.albumPrefix, Folder.listPrefix] where id.hasPrefix(prefix) {
            return (prefix, String(id.dropFirst(prefix.count)))
        }
        return nil
    }

    private func title(of id: String) -> String? {
        Library.shared.snapshot.nodes[id]?.title
    }

    private func toCloud(_ id: String) -> Entry {
        guard let (prefix, local) = split(id) else { return Entry(id: id, title: nil) }
        let title = title(of: id)
        if let cloud = try? PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: [local])[local]?.get() {
            return Entry(id: prefix + cloud.stringValue, title: title)
        }
        return Entry(id: prefix + "local:" + local, title: title)
    }

    private func toLocal(_ entry: Entry) -> String? {
        guard let (prefix, rest) = split(entry.id) else { return entry.id }  // 자동 분류 id
        if rest.hasPrefix("local:") {
            // 이 기기에서 적은 것이면 그대로 (다른 기기면 아래에서 이름으로 찾음)
            let local = String(rest.dropFirst("local:".count))
            if exists(prefix, local) { return prefix + local }
        } else {
            let cloud = PHCloudIdentifier(stringValue: rest)
            if let local = try? PHPhotoLibrary.shared().localIdentifierMappings(for: [cloud])[cloud]?.get(),
               exists(prefix, local) {
                return prefix + local
            }
        }
        // 이름으로: 같은 종류에서 그 이름이 하나뿐일 때만
        guard let title = entry.title else { return nil }
        let matches = Library.shared.snapshot.nodes.values.filter { $0.id.hasPrefix(prefix) && $0.title == title }
        return matches.count == 1 ? matches[0].id : nil
    }

    private func exists(_ prefix: String, _ local: String) -> Bool {
        if prefix == Folder.albumPrefix {
            return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [local], options: nil).count > 0
        }
        return PHCollectionList.fetchCollectionLists(withLocalIdentifiers: [local], options: nil).count > 0
    }
}

// MARK: - 저장소

class HiddenStore {
    var onChange: (() -> Void)?
    func data(forKey key: String) -> Data? { nil }
    func set(_ data: Data, forKey key: String) {}
    func synchronize() {}
}

/// 진짜 iCloud 키-값 저장소
final class HiddenCloudStore: HiddenStore {
    private let kvs = NSUbiquitousKeyValueStore.default

    override init() {
        super.init()
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: kvs, queue: nil) { [weak self] _ in self?.onChange?() }
    }
    override func data(forKey key: String) -> Data? { kvs.data(forKey: key) }
    override func set(_ data: Data, forKey key: String) { kvs.set(data, forKey: key) }
    override func synchronize() { kvs.synchronize() }
}

#if DEBUG
/// 시뮬레이터 시험용: 여러 시뮬레이터가 같은 파일을 iCloud 처럼 씀 (2초마다 바뀌었는지 봄)
final class HiddenFileStore: HiddenStore {
    private let url: URL
    private var stamp: Date?
    private var timer: Timer?

    init(path: String) {
        url = URL(fileURLWithPath: path)
        super.init()
        stamp = modified()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = self.modified()
            if now != self.stamp { self.stamp = now; self.onChange?() }
        }
    }
    private func modified() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
    private func read() -> [String: Data] {
        (try? Data(contentsOf: url)).flatMap { try? PropertyListDecoder().decode([String: Data].self, from: $0) } ?? [:]
    }
    override func data(forKey key: String) -> Data? { read()[key] }
    override func set(_ data: Data, forKey key: String) {
        var all = read()
        all[key] = data
        try? PropertyListEncoder().encode(all).write(to: url)
        stamp = modified()
    }
}
#endif
