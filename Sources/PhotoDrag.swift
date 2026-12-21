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

    static func dragItem(_ asset: PHAsset, from folderID: String) -> UIDragItem {
        let item = UIDragItem(itemProvider: NSItemProvider())
        item.localObject = Item(id: asset.localIdentifier, sourceFolderID: folderID)
        return item
    }

    /// 끌고 있는 사진들 (사진을 끄는 게 아니면 nil)
    static func items(_ session: UIDropSession) -> [Item]? {
        guard let local = session.localDragSession else { return nil }
        let items = local.items.compactMap { $0.localObject as? Item }
        return items.isEmpty ? nil : items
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
