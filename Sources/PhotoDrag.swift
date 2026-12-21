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

    /// 끌고 있는 사진들 (사진을 끄는 게 아니면 nil)
    static func items(_ session: UIDropSession) -> [Item]? {
        // 맥에서는 다른 창에서 온 끌기가 localDragSession 없이 올 수 있어 session.items 로도 봄
        var items = session.items.compactMap { $0.localObject as? Item }
        if items.isEmpty, let local = session.localDragSession {
            items = local.items.compactMap { $0.localObject as? Item }
        }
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
        group.notify(queue: .main) { done(found.keys.sorted().compactMap { found[$0] }) }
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

    /// 앨범에 넣기 (사진 앱처럼 원래 자리에서 빼지 않고 더함)
    static func add(_ items: [Item], to folder: Folder, from screen: UIViewController?) {
        let ids = items.map(\.id)
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var byID: [String: PHAsset] = [:]
        fetched.enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }
        let assets = ids.compactMap { byID[$0] }
        guard !assets.isEmpty else { return }
        let done: (Bool) -> Void = { [weak screen] ok in
            if ok { screen?.toast("\(assets.count)장을 '\(folder.title)' 앨범에 넣었어요") }
            else if !Library.lastChangeCancelled { screen?.toastFailure("앨범에 넣지 못했어요") }
        }
        if let albumID = folder.albumID, let album = Library.shared.album(id: albumID) {
            Library.shared.copy(assets, to: album, completion: done)
        } else if folder.id.hasPrefix(Folder.virtualPrefix) {
            Mover.virtualTarget?(folder, assets, nil, true, done)
        }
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
