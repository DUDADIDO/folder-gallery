import Photos
import UIKit

/// 맥에서 사진을 끌어 앨범에 넣기 (같은 앱의 다른 창으로도). 아이폰·아이패드에서는 쓰지 않음
enum PhotoDrag {
    /// 맥에서 돌릴 때만 (시뮬레이터 시험용: 실행 인자 -macDrag)
    static var enabled: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-macDrag") { return true }
        #endif
        return ProcessInfo.processInfo.isiOSAppOnMac
    }

    /// 끄는 사진 하나 (같은 앱 안에서만 쓰는 표시)
    final class Item: NSObject {
        let id: String
        let sourceFolderID: String
        init(id: String, sourceFolderID: String) {
            self.id = id
            self.sourceFolderID = sourceFolderID
        }
    }

    /// 우리 앱 안에서만 보이는 형식 (맥은 내용이 빈 끌기를 시작하지 않거나 놓을 때 버림)
    static let typeID = "com.dudadido.photo-ref"

    static func dragItem(_ asset: PHAsset, from folderID: String) -> UIDragItem {
        let provider = NSItemProvider()
        let payload = Data((asset.localIdentifier + "\n" + folderID).utf8)
        provider.registerDataRepresentation(forTypeIdentifier: typeID, visibility: .ownProcess) { done in
            done(payload, nil)
            return nil
        }
        let item = UIDragItem(itemProvider: provider)
        item.localObject = Item(id: asset.localIdentifier, sourceFolderID: folderID)
        return item
    }

    /// 지금 끌기에 이미 내준 사진
    private static var handedOut: (session: ObjectIdentifier, ids: Set<String>)?

    /// 이번 끌기에 아직 안 실린 사진만 끌 항목으로 (시스템이 고른 칸마다 다시 물어봄)
    static func newItems(_ assets: [PHAsset], from folderID: String, in session: UIDragSession) -> [UIDragItem] {
        // 맥은 시작할 때 고른 칸마다 묻는데 그동안 session.items 가 비어 있음 → 이 끌기에 낸 것도 기억
        let key = ObjectIdentifier(session)
        if handedOut?.session != key { handedOut = (key, []) }
        var have = Set(session.items.compactMap { ($0.localObject as? Item)?.id }).union(handedOut?.ids ?? [])
        var result: [UIDragItem] = []
        for asset in assets where !have.contains(asset.localIdentifier) {
            have.insert(asset.localIdentifier)
            result.append(dragItem(asset, from: folderID))
        }
        handedOut?.ids.formUnion(result.compactMap { ($0.localObject as? Item)?.id })
        return result
    }

    /// 끌고 있는 사진들 (사진을 끄는 게 아니면 nil). 같은 사진은 한 번만
    static func items(_ session: UIDropSession) -> [Item]? {
        // 맥에서는 다른 창에서 온 끌기가 localDragSession 없이 올 수 있어 session.items 로도 봄
        var items = session.items.compactMap { $0.localObject as? Item }
        if items.isEmpty, let local = session.localDragSession {
            items = local.items.compactMap { $0.localObject as? Item }
        }
        var seen = Set<String>()
        items = items.filter { seen.insert($0.id).inserted }
        return items.isEmpty ? nil : items
    }

    /// localObject 가 안 넘어온 끌기: 우리 형식만 들었는지 (놓을 때 내용을 읽어 옴)
    static func carriesPhotos(_ session: UIDropSession) -> Bool {
        !session.items.isEmpty && session.hasItemsConforming(toTypeIdentifiers: [typeID])
    }

    /// 우리 형식의 내용을 읽어 사진 목록으로
    static func load(_ session: UIDropSession, _ done: @escaping ([Item]) -> Void) {
        let group = DispatchGroup()
        var found: [Int: Item] = [:]
        let lock = NSLock()
        for (index, dragItem) in session.items.enumerated() {
            guard dragItem.itemProvider.hasItemConformingToTypeIdentifier(typeID) else { continue }
            group.enter()
            dragItem.itemProvider.loadDataRepresentation(forTypeIdentifier: typeID) { data, _ in
                defer { group.leave() }
                guard let data, let text = String(data: data, encoding: .utf8) else { return }
                let parts = text.components(separatedBy: "\n")
                guard parts.count == 2 else { return }
                lock.lock(); found[index] = Item(id: parts[0], sourceFolderID: parts[1]); lock.unlock()
            }
        }
        group.notify(queue: .main) {
            var seen = Set<String>()
            done(found.keys.sorted().compactMap { found[$0] }.filter { seen.insert($0.id).inserted })
        }
    }

    /// 놓기 처리 한곳: 바로 알 수 있으면 바로, 아니면 내용을 읽어서
    static func drop(_ session: UIDropSession, on folder: Folder, from screen: UIViewController?) {
        if let items = items(session) {
            if accepts(folder, items) { add(items, to: folder, from: screen) }
            return
        }
        load(session) { [weak screen] items in
            guard !items.isEmpty, accepts(folder, items) else { return }
            add(items, to: folder, from: screen)
        }
    }

    /// 끄는 중에 이 앨범이 받을 수 있는지 (내용을 아직 못 읽었으면 앨범 종류만 봄)
    static func canDrop(_ session: UIDropSession, on folder: Folder) -> Bool {
        if let items = items(session) { return accepts(folder, items) }
        guard carriesPhotos(session) else { return false }
        return folder.isUser || (folder.id.hasPrefix(Folder.virtualPrefix) && Mover.virtualTarget != nil)
    }

    /// 놓을 수 있는 앨범: 사진 앱 앨범, 숨김 목록 앨범 (폴더·자동 분류·미분류는 안 됨). 끌어온 앨범 자신도 안 됨
    static func accepts(_ folder: Folder, _ items: [Item]) -> Bool {
        guard !items.allSatisfy({ $0.sourceFolderID == folder.id }) else { return false }
        if folder.isUser { return true }
        return folder.id.hasPrefix(Folder.virtualPrefix) && Mover.virtualTarget != nil
    }

    /// 끌어 놓을 때 옮기기(원래 앨범에서 뺌)인지 복사(원래 앨범에도 남김)인지. 기본은 복사 (사진 앱과 같음)
    static var moves: Bool {
        get { UserDefaults.standard.bool(forKey: "photoDrag.moves") }
        set { UserDefaults.standard.set(newValue, forKey: "photoDrag.moves") }
    }

    /// 놓을 때 보일 표시 (옮기기면 + 없이)
    static var operation: UIDropOperation { moves ? .move : .copy }

    /// 설정 메뉴용: 복사 / 옮기기 고르기
    static func settingMenu(onChange: (() -> Void)? = nil) -> UIMenu? {
        guard enabled else { return nil }
        let copy = UIAction(title: "복사 (원래 앨범에도 남김)", state: moves ? .off : .on) { _ in moves = false; onChange?() }
        let move = UIAction(title: "옮기기 (원래 앨범에서 뺌)", state: moves ? .on : .off) { _ in moves = true; onChange?() }
        return UIMenu(title: "사진을 끌어 놓을 때", image: UIImage(systemName: "hand.draw"), children: [copy, move])
    }

    /// 앨범에 넣기. 옮기기로 해 두었으면 원래 앨범에서도 뺌 (미분류·보관함처럼 앨범이 아닌 곳에서 온 건 그냥 넣기)
    static func add(_ items: [Item], to folder: Folder, from screen: UIViewController?) {
        let ids = items.map(\.id)
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var byID: [String: PHAsset] = [:]
        fetched.enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }
        let assets = ids.compactMap { byID[$0] }
        guard !assets.isEmpty else { return }
        // 원래 앨범 (끈 사진은 한 화면에서 오므로 첫 사진 기준)
        let sourceID = items.first?.sourceFolderID ?? ""
        let source = Library.shared.snapshot.nodes[sourceID]
        let movesOut = moves && source != nil && source?.id != folder.id && (source!.isUser || source!.isVirtual)
        let verb = movesOut ? "옮겼어요" : "넣었어요"
        let done: (Bool) -> Void = { [weak screen] ok in
            if ok { screen?.toast("\(assets.count)장을 '\(folder.title)' 앨범으로 \(verb)") }
            else if !Library.lastChangeCancelled { screen?.toastFailure("앨범에 넣지 못했어요") }
        }
        // 숨김 목록 앨범에서 빼는 건 숨긴 사진이 다시 보이게 되므로 확인부터
        let start: (@escaping (Bool) -> Void) -> Void = { next in
            if movesOut, source?.isVirtual == true, let gate = Mover.virtualGate { gate(next) } else { next(true) }
        }
        start { allowed in
            guard allowed else { return }
            if let albumID = folder.albumID, let album = Library.shared.album(id: albumID) {
                if movesOut, let sourceAlbumID = source?.albumID, let sourceAlbum = Library.shared.album(id: sourceAlbumID) {
                    Library.shared.move(assets, to: album, from: sourceAlbum, completion: done)
                } else if movesOut, let source, source.isVirtual {
                    Library.shared.copy(assets, to: album) { ok in
                        guard ok, let remove = Mover.virtualRemove else { done(ok); return }
                        remove(source, assets) { done($0) }
                    }
                } else {
                    Library.shared.copy(assets, to: album, completion: done)
                }
            } else if folder.isVirtual, let target = Mover.virtualTarget {
                if movesOut, let source, source.isVirtual {
                    target(folder, assets, nil, true) { ok in
                        guard ok, let remove = Mover.virtualRemove else { done(ok); return }
                        remove(source, assets) { done($0) }
                    }
                } else {
                    target(folder, assets, movesOut ? source?.albumID : nil, !movesOut, done)
                }
            }
        }
    }
}

/// 맥: 창 크기를 자유롭게 (화면 왼쪽·오른쪽 절반 채우기, 최대화가 되게)
enum MacWindows {
    private static var observing = false

    static func start() {
        guard ProcessInfo.processInfo.isiOSAppOnMac, !observing else { return }
        observing = true
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { relax(scene) }
        NotificationCenter.default.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: .main) { note in
            if let scene = note.object as? UIWindowScene { relax(scene) }
        }
        NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { note in
            if let scene = note.object as? UIWindowScene { relax(scene) }
        }
    }

    private static func relax(_ scene: UIWindowScene) {
        guard let limits = scene.sizeRestrictions else { return }
        limits.minimumSize = CGSize(width: 420, height: 480)
        limits.maximumSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    }
}

/// 새 창으로 앨범·폴더 열기 (맥). 앱이 창을 만들 때 openNewWindow 를 채움
enum WindowOpener {
    /// 새 창이 처음 그려질 때 열 화면 (앨범·폴더 ID, 또는 "unsorted")
    static var pendingFolderID: String?
    /// 앱이 정함: 새 창을 띄우는 방법
    static var openNewWindow: ((String) -> Void)?

    static var available: Bool { PhotoDrag.enabled && openNewWindow != nil }

    static func action(for folderID: String) -> UIAction? {
        guard available else { return nil }
        return UIAction(title: "새 창에서 열기", image: UIImage(systemName: "macwindow.badge.plus")) { _ in
            openNewWindow?(folderID)
        }
    }

    static func take() -> String? {
        defer { pendingFolderID = nil }
        return pendingFolderID
    }
}

/// 클릭하는 순간 눌려 있던 ⌘·Shift 를 읽어 둠 (아무 동작도 가로채지 않고 바로 물러남)
/// 맥: 주르륵 고르기용 끌기. 오른쪽 버튼으로 누른 것도 받음 (기본은 왼쪽 버튼만 받음)
final class SlidePickPan: UIPanGestureRecognizer {
    private(set) var rightButton = false

    override func shouldReceive(_ event: UIEvent) -> Bool {
        if event.type == .touches, state == .possible { rightButton = event.buttonMask.contains(.secondary) }
        return super.shouldReceive(event) || (event.type == .touches && event.buttonMask.contains(.secondary))
    }

    /// 맥에서 주르륵 고르기로 시작할 누름: 오른쪽 버튼, 또는 ⌥ 누른 채 끌기
    var wantsSlidePick: Bool {
        rightButton || buttonMask.contains(.secondary) || modifierFlags.contains(.alternate)
    }
}

final class ClickModifierWatcher: UIGestureRecognizer {
    private(set) var flags: UIKeyModifierFlags = []
    private var at: CFTimeInterval = 0
    /// 방금 누른 자리 (붙은 뷰 기준)
    private(set) var point: CGPoint?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    /// 방금(1초 안) 누른 자리
    var recentPoint: CGPoint? {
        CACurrentMediaTime() - at < 1 ? point : nil
    }

    /// 방금(1초 안) 한 클릭의 수식키
    var recent: UIKeyModifierFlags? {
        CACurrentMediaTime() - at < 1 ? flags : nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        flags = modifierFlags.intersection([.command, .shift])
        at = CACurrentMediaTime()
        point = touches.first?.location(in: view)
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
