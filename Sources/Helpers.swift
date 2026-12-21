import LinkPresentation
import Photos
import UIKit
import UniformTypeIdentifiers

final class Flag {
    var on = false
}

extension UIViewController {
    /// 글자 입력 창 (폴더 이름 등)
    func promptText(title: String, message: String? = nil, initial: String = "", placeholder: String = "",
                    confirm: String = "확인", done: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = initial
            field.placeholder = placeholder
            field.clearButtonMode = .whileEditing
            field.autocapitalizationType = .none
        }
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        let ok = UIAlertAction(title: confirm, style: .default) { [weak alert] _ in
            let text = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { done(text) }
        }
        // 이름이 비어 있으면 누를 수 없게 (순정과 같음)
        ok.isEnabled = !initial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        alert.textFields?.first?.addAction(UIAction { [weak ok] action in
            let text = (action.sender as? UITextField)?.text ?? ""
            ok?.isEnabled = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }, for: .editingChanged)
        alert.addAction(ok)
        present(alert, animated: true)
    }

    func confirm(title: String, message: String?, action: String, destructive: Bool = true, done: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        alert.addAction(UIAlertAction(title: action, style: destructive ? .destructive : .default) { _ in done() })
        present(alert, animated: true)
    }

    /// 지금 맨 위에 떠 있는 화면 (잠금·가림 창은 빼고)
    static var topmost: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.windowLevel == .normal && !$0.isHidden && $0.rootViewController != nil }
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    /// 실패 안내. iOS 확인 창에서 직접 '허용 안 함'을 누른 것은 알리지 않음
    func toastFailure(_ text: String) {
        if !Library.lastChangeCancelled { toast(text) }
    }

    /// 잠깐 떴다 사라지는 안내
    func toast(_ text: String) {
        UIAccessibility.post(notification: .announcement, argument: text)
        let host: UIView = view.window ?? view
        // 아이패드: 사이드바를 뺀 내용 자리 가운데, 아래 막대보다 위
        let isPad = traitCollection.userInterfaceIdiom == .pad
        let sideShift = isPad && view.window != nil ? (view.safeAreaInsets.left - view.safeAreaInsets.right) / 2 : 0
        // 앞 안내가 아직 떠 있으면 지움 (겹쳐 보이지 않게)
        host.subviews.filter { $0 is ToastLabel }.forEach { $0.removeFromSuperview() }
        let label = ToastLabel()
        label.text = text
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        label.textAlignment = .center
        label.numberOfLines = 0
        label.layer.cornerRadius = 14
        label.layer.masksToBounds = true
        label.alpha = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: host.centerXAnchor, constant: sideShift),
            label.bottomAnchor.constraint(equalTo: host.safeAreaLayoutGuide.bottomAnchor, constant: isPad ? -92 : -72),
            label.widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor, constant: -48),
        ])
        UIView.animate(withDuration: 0.2, animations: { label.alpha = 1 }, completion: { _ in
            UIView.animate(withDuration: 0.3, delay: 1.6, options: [], animations: { label.alpha = 0 }, completion: { _ in
                label.removeFromSuperview()
            })
        })
    }
}

private final class ToastLabel: PaddedLabel {}

extension UIViewController {
    /// 아이패드: 다른 앱에 갔다 오면 (iOS 가 앱 전환 그림을 좁은 폭으로도 그려 봄) 오른쪽 위 단추들이
    /// '⋯' 하나로 접힌 채 남음. 돌아올 때 같은 단추를 다시 넣어 폄
    func restoreBarItemsOnReturn() {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(restoreBarItems),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @objc private func restoreBarItems() {
        // 열려 있는 창이 단추에 붙어 있으면 그대로 둠
        guard viewIfLoaded?.window != nil, presentedViewController == nil,
              let items = navigationItem.rightBarButtonItems, items.count > 1 else { return }
        UIView.performWithoutAnimation {
            navigationItem.rightBarButtonItems = nil
            navigationController?.navigationBar.layoutIfNeeded()
            navigationItem.rightBarButtonItems = items
            navigationController?.navigationBar.layoutIfNeeded()
        }
    }
}

class PaddedLabel: UILabel {
    private let insets = UIEdgeInsets(top: 9, left: 16, bottom: 9, right: 16)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    /// 여러 줄일 때 여백을 뺀 폭으로 줄을 나눠야 마지막 줄이 잘리지 않음
    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        let text = super.textRect(forBounds: bounds.inset(by: insets), limitedToNumberOfLines: numberOfLines)
        return text.inset(by: UIEdgeInsets(top: -insets.top, left: -insets.left, bottom: -insets.bottom, right: -insets.right))
    }
}

// MARK: - 앨범으로 이동 · 복사

enum Prefs {
    private static let defaults = UserDefaults.standard

    /// 사진 격자 칸 수
    static var aspectGrid: Bool {
        get { defaults.bool(forKey: "aspectGrid") }
        set { defaults.set(newValue, forKey: "aspectGrid") }
    }

    /// 넓은 아이패드의 앨범 격자는 따로 기억 (순정: 기본이 종횡비 격자)
    static var wideAlbumAspectGrid: Bool {
        get { defaults.object(forKey: "wideAlbumAspectGrid") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "wideAlbumAspectGrid") }
    }

    static var libraryShowsScreenshots: Bool {
        get { defaults.object(forKey: "libraryShowsScreenshots") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "libraryShowsScreenshots") }
    }

    /// 보관함을 '추가됨'(보관함에 들어온 순) 으로 볼지. 꺼져 있으면 '캡처됨'(찍은 날짜 순)
    static var libraryByAdded: Bool {
        get { defaults.bool(forKey: "libraryByAdded") }
        set { defaults.set(newValue, forKey: "libraryByAdded") }
    }

    /// 최근 확인한 사진의 ID (새것이 앞). 켠 앱(갤러리)에서만 기록
    static var keepsViewed = false
    static var viewed: [String] {
        get { defaults.stringArray(forKey: "viewedAssets") ?? [] }
        set { defaults.set(Array(newValue.prefix(100)), forKey: "viewedAssets") }
    }

    static var gridColumns: Int {
        get { defaults.integer(forKey: "gridColumns") }
        set { defaults.set(newValue, forKey: "gridColumns") }
    }

    /// 앨범 안 사진 격자 칸 수 (순정처럼 기본 5. 보관함·미분류 탭은 gridColumns)
    static var albumGridColumns: Int {
        get {
            let value = defaults.integer(forKey: "albumGridColumns")
            return value > 0 ? value : (UIDevice.current.userInterfaceIdiom == .pad ? 5 : 3)   // 순정 iOS 27 앨범 기본 3칸 (아이패드 5칸)
        }
        set { defaults.set(newValue, forKey: "albumGridColumns") }
    }
    /// 아이패드의 좁은 창에서 앨범 칸 수 (순정 캡처: 5칸. 넓은 창의 칸 수와 따로 기억)
    static var narrowAlbumGridColumns: Int {
        get {
            let value = defaults.integer(forKey: "narrowAlbumGridColumns")
            return value > 0 ? value : 5
        }
        set { defaults.set(newValue, forKey: "narrowAlbumGridColumns") }
    }

    /// 끄기 전에 열려 있던 사진: [폴더 ID, 사진 ID, 시각]
    static var lastOpenPhoto: [String]? {
        get { defaults.stringArray(forKey: "lastOpenPhoto") }
        set { defaults.set(newValue, forKey: "lastOpenPhoto") }
    }

    /// 최신 항목 순으로 보는 앨범 ID (나머지는 순정처럼 오래된 항목 순)
    /// 화면(폴더 ID)마다 정렬 (GridSort 의 rawValue)
    static var gridSorts: [String: String] {
        get { defaults.dictionary(forKey: "gridSorts") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "gridSorts") }
    }

    static var newestFirstAlbums: Set<String> {
        get { Set(defaults.stringArray(forKey: "newestFirstAlbums") ?? []) }
        set { defaults.set(Array(newValue), forKey: "newestFirstAlbums") }
    }

    /// 'Live 끔' 으로 둔 사진 ID (사진 자체는 안 바꾸고 이 앱에서만)
    static var liveOffAssets: Set<String> {
        get { Set(defaults.stringArray(forKey: "liveOffAssets") ?? []) }
        set { defaults.set(Array(newValue), forKey: "liveOffAssets") }
    }

    /// 앨범 격자 칸 수 (기본 3)
    static var albumColumns: Int {
        get {
            let value = defaults.integer(forKey: "albumColumns")
            return (2...4).contains(value) ? value : 3
        }
        set { defaults.set(newValue, forKey: "albumColumns") }
    }

    /// 앨범 정렬: 0 기본, 1 이름, 2 장수 많은 순
    static var albumSort: Int {
        get { defaults.integer(forKey: "albumSort") }
        set { defaults.set(newValue, forKey: "albumSort") }
    }

    /// 숨긴 앨범 ID
    static var hiddenAlbums: Set<String> {
        get { Set(defaults.stringArray(forKey: "hiddenAlbums") ?? []) }
        set {
            defaults.set(Array(newValue), forKey: "hiddenAlbums")
            onHiddenAlbumsChanged?()
        }
    }
    /// 사용자가 숨긴 앨범을 바꿨을 때 (갤러리 앱: iCloud 로 보냄)
    static var onHiddenAlbumsChanged: (() -> Void)?
    /// 다른 기기에서 받은 목록으로 바꿈 (다시 보내지 않음)
    static func setHiddenAlbumsQuietly(_ ids: Set<String>) {
        defaults.set(Array(ids), forKey: "hiddenAlbums")
    }
}

/// 내 앨범 고르기 시트
/// 앨범 고르기: 앨범 탭과 같은 카드 화면 (폴더는 들어가서 고름)
enum AlbumPickerSheet {
    static func make(title: String, excludeAlbumID: String?, preview: PHAsset? = nil,
                     onPick: @escaping (PHAssetCollection) -> Void,
                     onPickVirtual: ((Folder) -> Void)? = nil,
                     onCreate: @escaping (_ name: String, _ container: String) -> Void) -> UINavigationController {
        let picker = FoldersViewController(mode: .top)
        var options = FoldersViewController.Options()
        options.showsAuto = false
        options.showsHiddenFeature = false
        options.showsClassifierMenu = false
        options.title = title
        options.pickExcludeAlbumID = excludeAlbumID
        // 가상 앨범(사진 정리 앱의 숨김 목록)도 앨범 화면과 같은 자리에 보여 주고 고를 수 있게
        if onPickVirtual != nil {
            options.extraTopGroups = FoldersViewController.defaultOptions.extraTopGroups
            options.excludedIDs = FoldersViewController.defaultOptions.excludedIDs
        }
        options.onPick = { folder in
            if folder.isVirtual {
                onPickVirtual?(folder)
                return
            }
            guard let id = folder.albumID, let album = Library.shared.album(id: id) else { return }
            onPick(album)
        }
        options.onPickCreate = onCreate
        options.pickPreview = preview
        picker.options = options
        picker.navigationItem.leftBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "xmark"), primaryAction: UIAction { [weak picker] _ in
            picker?.dismiss(animated: true)
        })
        let nav = UINavigationController(rootViewController: picker)
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.large()]
        }
        return nav
    }
}

enum Mover {
    /// 가상 앨범(숨김 목록)을 골랐을 때 (사진 정리 앱이 정함): 앨범, 사진, 원래 앨범 id, 복사인지, 끝나면 done
    static var virtualTarget: ((Folder, [PHAsset], String?, Bool, @escaping (Bool) -> Void) -> Void)?
    /// 가상 앨범에서 사진을 뺌 (사진 정리 앱이 정함)
    static var virtualRemove: ((Folder, [PHAsset], @escaping (Bool) -> Void) -> Void)?
    /// 가상 앨범에서 빼기 전에 본인 확인이 필요하면 확인 (숨기는 중이면 빼는 순간 다시 보이므로)
    static var virtualGate: ((@escaping (Bool) -> Void) -> Void)?
    /// 가상 앨범에 새 사진(복제한 것)을 넣음
    static var virtualInsert: ((Folder, [String]) -> Void)?
    /// 가상 폴더(숨김 목록 폴더) 안에 새 앨범 만들기 (사진 정리 앱이 정함): 폴더 이름, 앨범 이름, 넣을 사진, 원래 앨범 id, 끝나면 done
    static var virtualCreate: ((_ folderTitle: String, _ name: String, _ assets: [PHAsset], _ sourceAlbumID: String?,
                               _ done: @escaping (Bool) -> Void) -> Void)?

    /// 가상 앨범·폴더 이름 바꾸기 (사진 정리 앱이 정함)
    static var virtualRename: ((Folder, String, @escaping (Bool) -> Void) -> Void)?
    /// 앨범을 숨김 목록 폴더로(또는 폴더 밖으로) 옮김. 보통 앨범이면 숨김 목록에 넣으며 그 폴더로.
    /// 대상: Snapshot.top(폴더 밖) 또는 가상 폴더 id (없는 이름이면 새 폴더)
    static var virtualMove: ((Folder, String, @escaping (Bool) -> Void) -> Void)?
    /// 가상 앨범·폴더 지우기: 사진은 지우지 않고 다시 보이게, 앨범(폴더)만 없앰
    static var virtualDelete: ((Folder, @escaping (Bool) -> Void) -> Void)?

    /// 가상 폴더 id 면 그 폴더 이름
    static func virtualFolderTitle(_ container: String) -> String? {
        let prefix = Folder.listPrefix + "virtual-"
        return container.hasPrefix(prefix) ? String(container.dropFirst(prefix.count)) : nil
    }

    /// 가상 앨범에서 사진 빼기 (본인 확인 → 빼기)
    static func removeFromVirtual(_ folder: Folder, _ assets: [PHAsset], host: UIViewController, done: @escaping (Bool) -> Void) {
        let remove = { [weak host] in
            virtualRemove?(folder, assets) { ok in
                if ok { host?.toast("\(assets.count)장을 '\(folder.title)' 앨범에서 뺐어요. 사진은 그대로 있어요") }
                done(ok)
            }
        }
        if let virtualGate { virtualGate { if $0 { remove() } } } else { remove() }
    }

    /// 고른 사진을 내 앨범으로 이동(copy: false)하거나 복사(copy: true)하는 시트. 끝나면 done(성공 여부)
    /// source: 지금 보고 있는 앨범 (가상 앨범에서 '이동'하면 옮긴 뒤 거기서 뺌)
    static func present(from host: UIViewController, assets: [PHAsset], sourceAlbumID: String?, source folder: Folder? = nil,
                        copy: Bool, done: @escaping (Bool) -> Void) {
        guard !assets.isEmpty else { return }
        if !copy, let folder, folder.isVirtual {
            let open = { [weak host] in
                guard let host else { return }
                showPicker(from: host, assets: assets, sourceAlbumID: nil, leaving: folder, copy: false, done: done)
            }
            if let virtualGate { virtualGate { if $0 { open() } } } else { open() }
            return
        }
        showPicker(from: host, assets: assets, sourceAlbumID: sourceAlbumID, leaving: nil, copy: copy, done: done)
    }

    private static func showPicker(from host: UIViewController, assets: [PHAsset], sourceAlbumID: String?, leaving: Folder?,
                                   copy: Bool, done finished: @escaping (Bool) -> Void) {
        // 가상 앨범에서 옮기는 것이면 대상에 넣은 뒤 그 앨범에서 뺌
        let done: (Bool) -> Void = { ok in
            guard ok, let leaving, let virtualRemove else { finished(ok); return }
            virtualRemove(leaving, assets, finished)
        }
        // 복사는 원래 앨범에서 빼지 않음
        let source: PHAssetCollection? = copy ? nil : sourceAlbumID.flatMap { Library.shared.album(id: $0) }
        // 순정 메뉴 이름에 맞춤: '앨범에 추가' → 추가, '앨범으로 이동' → 이동
        let verb = copy ? "추가" : "이동"
        let particle = copy ? "에" : "으로"
        let count = assets.count
        var onPick: ((PHAssetCollection) -> Void)?
        var onCreate: ((String, String) -> Void)?
        onPick = { [weak host] album in
            host?.dismiss(animated: true)
            let name = album.localizedTitle ?? ""
            let finish: (Bool) -> Void = { ok in
                if ok { host?.toast("\(count)장을 '\(name)' 앨범\(particle) \(verb)했어요") } else { host?.toastFailure("\(verb)하지 못했어요") }
                done(ok)
            }
            if copy {
                Library.shared.copy(assets, to: album, completion: finish)
            } else {
                Library.shared.move(assets, to: album, from: source, completion: finish)
            }
        }
        onCreate = { [weak host] name, container in
            host?.dismiss(animated: true)
            // 숨김 목록 폴더 안에서 만들면 숨김 목록 앨범으로
            if let folderTitle = virtualFolderTitle(container), let virtualCreate {
                virtualCreate(folderTitle, name, assets, copy ? nil : sourceAlbumID) { ok in
                    if ok { host?.toast("'\(name)' 앨범을 만들고 \(count)장을 \(verb)했어요") }
                    done(ok)
                }
                return
            }
            Library.shared.createAlbum(title: name, in: container, adding: assets, from: source) { ok in
                if ok { host?.toast("'\(name)' 앨범을 만들고 \(count)장을 \(verb)했어요") } else { host?.toastFailure("앨범을 만들지 못했어요") }
                done(ok)
            }
        }
        var onPickVirtual: ((Folder) -> Void)?
        if let virtualTarget {
            onPickVirtual = { [weak host] folder in
                host?.dismiss(animated: true)
                if folder.id == leaving?.id {
                    host?.toast("이미 이 앨범에 있어요")
                    return
                }
                virtualTarget(folder, assets, copy ? nil : sourceAlbumID, copy) { ok in
                    // 실패는 쓰는 쪽(사진 정리 앱)이 알림
                    if ok { host?.toast("\(count)장을 숨김 목록의 '\(folder.title)' 앨범\(particle) \(verb)했어요") }
                    done(ok)
                }
            }
        }
        let nav = AlbumPickerSheet.make(title: copy ? "앨범에 추가" : "앨범으로 이동", excludeAlbumID: sourceAlbumID,
                                        preview: assets.first,
                                        onPick: { onPick?($0) }, onPickVirtual: onPickVirtual, onCreate: { onCreate?($0, $1) })
        host.present(nav, animated: true)
    }
}

// MARK: - 공유

enum Sharer {
    /// 원본 파일을 임시 폴더에 꺼낸 뒤 공유 시트를 띄움
    /// addToAlbum: 순정 공유 시트의 '앨범에 추가' 자리 (시트가 닫힌 뒤 부름)
    static func share(_ assets: [PHAsset], from host: UIViewController, barButtonItem: UIBarButtonItem?,
                      addToAlbum: (() -> Void)? = nil) {
        guard !assets.isEmpty else { return }
        let total = assets.count
        let cancelled = Flag()
        let finished = Flag()
        // 순정처럼 바로 공유 시트를 띄움. 꺼내는 게 0.5초 넘게 걸릴 때만 '공유 준비 중' 을 보여 줌 (큰 비디오·여러 장)
        let progress = UIAlertController(title: "공유 준비 중", message: "0 / \(total)", preferredStyle: .alert)
        progress.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in cancelled.on = true })
        var progressShown = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard !finished.on, !cancelled.on, host.presentedViewController == nil else { return }
            progressShown = true
            host.present(progress, animated: true)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("share", isDirectory: true)
            try? FileManager.default.removeItem(at: root)
            var urls: [URL] = []
            var exported: [PHAsset] = []
            for (index, asset) in assets.enumerated() {
                if cancelled.on { break }
                let dir = root.appendingPathComponent(String(index), isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                if let url = export(asset, to: dir) {
                    urls.append(url)
                    exported.append(asset)
                }
                DispatchQueue.main.async { progress.message = "\(index + 1) / \(total)" }
            }
            let result = urls, ready = exported
            DispatchQueue.main.async {
                finished.on = true
                if cancelled.on { return }
                let show = { present(result, assets: ready, missing: total - ready.count, from: host, barButtonItem: barButtonItem, addToAlbum: addToAlbum) }
                if progressShown {
                    // 알림창이 다 뜬 뒤에 닫아야 닫기가 무시되지 않음
                    func dismissWhenReady() {
                        if progress.presentingViewController != nil, progress.transitionCoordinator == nil {
                            progress.dismiss(animated: true, completion: show)
                        } else {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: dismissWhenReady)
                        }
                    }
                    dismissWhenReady()
                } else {
                    show()
                }
            }
        }
    }

    private static func present(_ urls: [URL], assets: [PHAsset], missing: Int, from host: UIViewController,
                                barButtonItem: UIBarButtonItem?, addToAlbum: (() -> Void)?) {
        guard !urls.isEmpty else {
            host.toast("공유할 파일을 준비하지 못했어요")
            return
        }
        // 머리글은 파일 이름 대신 순정처럼 "사진 N장 선택됨" + 첫 사진
        let photos = assets.filter { $0.mediaType == .image }.count
        let videos = assets.filter { $0.mediaType == .video }.count
        let title: String
        if videos == 0 {
            title = "사진 \(photos)장 선택됨"
        } else if photos == 0 {
            title = "비디오 \(videos)개 선택됨"
        } else {
            title = "항목 \(assets.count)개 선택됨"
        }
        let items = urls.enumerated().map { index, url in
            ShareFileSource(url: url, title: index == 0 ? title : nil)
        }
        var activities: [UIActivity] = []
        if let addToAlbum { activities.append(AddToAlbumActivity(action: addToAlbum)) }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: activities)
        // 사진 앱 안에서 '이미지 저장'은 같은 사진을 하나 더 만들 뿐이라 뺌 (순정에도 없음)
        sheet.excludedActivityTypes = [.saveToCameraRoll]
        if let popover = sheet.popoverPresentationController {
            if let barButtonItem {
                popover.barButtonItem = barButtonItem
            } else {
                popover.sourceView = host.view
                popover.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.maxY - 60, width: 1, height: 1)
            }
        }
        host.present(sheet, animated: true) {
            // 준비하지 못해 빠진 것이 있으면 알림 (장수가 모르게 줄지 않게)
            if missing > 0 { sheet.toast("\(missing)개는 준비하지 못해서 빠졌어요") }
        }
    }

    /// 클립보드에 복사. 비디오도 같이, 고른 순서 그대로. 하나도 못 꺼냈으면 클립보드는 그대로 둠
    static func copy(_ assets: [PHAsset], from host: UIViewController) {
        guard !assets.isEmpty else { return }
        let total = assets.count
        DispatchQueue.global(qos: .userInitiated).async { [weak host] in
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("copy-" + UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            var items: [[String: Any]] = []
            for (index, asset) in assets.enumerated() {
                let dir = root.appendingPathComponent(String(index), isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                guard let url = export(asset, to: dir),
                      let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
                let type = UTType(filenameExtension: url.pathExtension) ?? (asset.mediaType == .video ? .movie : .jpeg)
                items.append([type.identifier: data])
            }
            if !items.isEmpty { UIPasteboard.general.items = items }
            let copied = items.count
            DispatchQueue.main.async {
                if copied == total {
                    host?.toast(total == 1 ? "복사했어요" : "\(total)개를 복사했어요")
                } else {
                    host?.toast(copied == 0 ? "복사하지 못했어요" : "\(total)개 중 \(copied)개만 복사했어요")
                }
            }
        }
    }

    private static func export(_ asset: PHAsset, to dir: URL) -> URL? {
        let resources = PHAssetResource.assetResources(for: asset)
        let isVideo = asset.mediaType == .video
        let originalType: PHAssetResourceType = isVideo ? .video : .photo
        let editedType: PHAssetResourceType = isVideo ? .fullSizeVideo : .fullSizePhoto
        let original = resources.first { $0.type == originalType }
        // 편집한 사진은 편집본을 보냄
        let edited = resources.first { $0.type == editedType }
        guard let resource = edited ?? original ?? resources.first else { return nil }

        var name = original?.originalFilename ?? resource.originalFilename
        if resource.originalFilename != name {
            let base = (name as NSString).deletingPathExtension
            let ext = (resource.originalFilename as NSString).pathExtension
            name = ext.isEmpty ? base : base + "." + ext
        }
        if name.isEmpty { name = isVideo ? "video.mov" : "photo.jpg" }
        let url = dir.appendingPathComponent(name)

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let ok = Flag()
        let moved = Flag()
        let done = DispatchSemaphore(value: 0)
        options.progressHandler = { _ in moved.on = true }
        PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
            ok.on = (error == nil)
            done.signal()
        }
        // iCloud 에만 있는 원본을 못 받아 오면 끝없이 기다리지 않게: 2분 동안 조금도 못 받았을 때만 포기 (큰 영상은 오래 걸림)
        while done.wait(timeout: .now() + 120) == .timedOut {
            guard moved.on else { return nil }
            moved.on = false
        }
        return ok.on ? url : nil
    }
}

/// 확대 전환(iOS 18) 끌기의 위치·속도를 CGPoint 로.
/// UIZoomTransitionInteractionContext.velocity 가 SDK 에 따라 CGVector 일 수도 CGPoint 일 수도 있어서 둘 다 받음
enum ZoomGesture {
    static func point(_ value: CGVector) -> CGPoint { CGPoint(x: value.dx, y: value.dy) }
    static func point(_ value: CGPoint) -> CGPoint { value }

    /// 아래로 끄는지 판단할 때 세로가 가로의 몇 배 이상이어야 하는지. 순정 1.5 (거의 수직만).
    /// 사진 정리 앱은 0.6 (대각선까지 아래로 봄)
    static var downwardRatio: CGFloat = 1.5

    /// 분명히 아래로 끄는 중인지 (옆으로 넘기기는 절대 아님)
    static func isDownward(_ velocity: CGPoint) -> Bool {
        velocity.y > 0 && velocity.y >= abs(velocity.x) * downwardRatio
    }

    /// 사진 보기 화면용: 옆으로 넘기기가 있어서 늘 거의 수직만
    static func isStrictlyDownward(_ velocity: CGPoint) -> Bool {
        velocity.y > 0 && velocity.y >= abs(velocity.x) * 1.5
    }
}

/// '밀어서 뒤로'를 막고 있는 화면들 (화면마다 따로 기억해서, 한 화면이 풀어도 다른 화면이 막은 건 그대로)
private final class BackSwipeBlockers {
    /// 막은 화면(약하게 잡음) → 막은 정도
    let table = NSMapTable<AnyObject, NSNumber>.weakToStrongObjects()
}

private var backSwipeBlockersKey: UInt8 = 0

extension UINavigationController {
    enum BackSwipeBlock: Int {
        /// iOS 26 의 '화면 어디서나 밀어서 뒤로'만 막음 (왼쪽 가장자리에서 밀기는 그대로)
        case anywhere = 1
        /// 가장자리 + 어디서나 둘 다 막음
        case all = 2
    }

    /// owner 가 '밀어서 뒤로'를 막거나(kind) 풀어 줌(nil). 막은 화면이 하나도 없을 때만 다시 켜짐
    func setBackSwipe(blocked kind: BackSwipeBlock?, by owner: AnyObject) {
        let blockers: BackSwipeBlockers
        if let existing = objc_getAssociatedObject(self, &backSwipeBlockersKey) as? BackSwipeBlockers {
            blockers = existing
        } else {
            blockers = BackSwipeBlockers()
            objc_setAssociatedObject(self, &backSwipeBlockersKey, blockers, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        if let kind {
            blockers.table.setObject(NSNumber(value: kind.rawValue), forKey: owner)
        } else {
            blockers.table.removeObject(forKey: owner)
        }
        var strongest = 0
        for key in blockers.table.keyEnumerator().allObjects {
            if let value = blockers.table.object(forKey: key as AnyObject) {
                strongest = max(strongest, value.intValue)
            }
        }
        interactivePopGestureRecognizer?.isEnabled = strongest < BackSwipeBlock.all.rawValue
        // iOS 26 에만 있는 것이라 예전 SDK 로도 빌드되게 이름으로 찾음
        let contentPop = NSSelectorFromString("interactiveContentPopGestureRecognizer")
        if responds(to: contentPop), let recognizer = perform(contentPop)?.takeUnretainedValue() as? UIGestureRecognizer {
            recognizer.isEnabled = strongest < BackSwipeBlock.anywhere.rawValue
        }
    }

    /// 둘러보는 화면(격자·앨범 목록)이 다 보인 뒤의 안전장치: 아래 막대는 숨기고 탭 막대는 보이게.
    /// 이미 맞으면 아무것도 안 함. screen 이 맨 위가 아니거나, 탭 막대를 스스로 숨기는 화면이 쌓여 있으면 건드리지 않음
    func ensureBrowsingBars(of screen: UIViewController) {
        guard topViewController === screen else { return }
        if !isToolbarHidden { setToolbarHidden(true, animated: false) }
        guard !viewControllers.contains(where: { $0.hidesBottomBarWhenPushed }) else { return }
        if #available(iOS 18.0, *), let tabs = tabBarController, tabs.isTabBarHidden {
            tabs.setTabBarHidden(false, animated: false)
        }
    }
}

/// 공유할 파일 하나. 첫 파일은 시트 머리글(제목·미리보기)을 순정처럼 채움
final class ShareFileSource: NSObject, UIActivityItemSource {
    private let url: URL
    private let title: String?

    init(url: URL, title: String?) {
        self.url = url
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        url
    }

    func activityViewController(_ activityViewController: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        url
    }

    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        guard let title else { return nil }
        let metadata = LPLinkMetadata()
        metadata.title = title
        metadata.originalURL = url
        metadata.url = url
        if let image = UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: 240, height: 240)) {
            let provider = NSItemProvider(object: image)
            metadata.imageProvider = provider
            metadata.iconProvider = provider
        }
        return metadata
    }
}

/// 공유 시트의 '앨범에 추가' (순정 사진 앱 공유 시트에 있는 것)
final class AddToAlbumActivity: UIActivity {
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        super.init()
    }

    override class var activityCategory: UIActivity.Category { .action }
    override var activityType: UIActivity.ActivityType? { UIActivity.ActivityType("com.dudadido.gallery.addToAlbum") }
    override var activityTitle: String? { "앨범에 추가" }
    override var activityImage: UIImage? { UIImage(systemName: "rectangle.stack.badge.plus") }
    override func canPerform(withActivityItems activityItems: [Any]) -> Bool { true }

    override func perform() {
        activityDidFinish(true)
        // 공유 시트가 다 닫힌 뒤 앨범 고르기를 띄움
        let action = self.action
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { action() }
    }
}

extension UITabBarController {
    /// 탭마다의 내비게이션. iOS 18 부터 UITab 으로 꾸리면 viewControllers 가 비어 있어서 탭에서 꺼냄
    var tabNavigations: [UINavigationController] {
        if #available(iOS 18.0, *), !tabs.isEmpty {
            return tabs.filter { !($0 is UISearchTab) && !($0 is UITabGroup) }.compactMap { $0.viewController as? UINavigationController }
        }
        return (viewControllers ?? []).compactMap { $0 as? UINavigationController }
    }

    /// 그 내비게이션이 든 탭으로
    func select(navigation: UINavigationController) {
        if #available(iOS 18.0, *), let tab = tabs.first(where: {
            !($0 is UISearchTab) && !($0 is UITabGroup) && $0.viewController === navigation
        }) {
            selectedTab = tab
        } else if let index = viewControllers?.firstIndex(where: { $0 === navigation }) {
            selectedIndex = index
        }
    }
}

extension UITraitCollection {
    /// 아이패드처럼 넓은 화면 (순정 사진 앱이 위 막대·사이드바 배치로 바뀌는 크기)
    var isWide: Bool { horizontalSizeClass == .regular }
}

/// 한 손가락으로 끌어 고르는 동안, 다른 손가락으로 위아래 스크롤 (순정 사진 앱처럼).
/// 끌어 고르기가 잡혀 있을 때 새로 닿은 손가락만 받음. 놓으면 스크롤처럼 미끄러지다 멈춤
final class SecondFingerScroller: NSObject, UIGestureRecognizerDelegate {
    let pan = UIPanGestureRecognizer()
    private weak var scrollView: UIScrollView?
    private let isActive: () -> Bool
    private let didScroll: () -> Void
    private var link: CADisplayLink?
    private var speed: CGFloat = 0
    private var last: CFTimeInterval = 0

    init(scrollView: UIScrollView, isActive: @escaping () -> Bool, didScroll: @escaping () -> Void) {
        self.scrollView = scrollView
        self.isActive = isActive
        self.didScroll = didScroll
        super.init()
        pan.addTarget(self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        scrollView.addGestureRecognizer(pan)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        isActive()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    /// 스크롤 위치를 범위 안으로 옮김. 끝에 닿으면 false
    @discardableResult
    private func move(by dy: CGFloat) -> Bool {
        guard let scrollView, dy != 0 else { return false }
        let inset = scrollView.adjustedContentInset
        let minY = -inset.top
        let maxY = max(minY, scrollView.contentSize.height + inset.bottom - scrollView.bounds.height)
        let old = scrollView.contentOffset.y
        let y = min(max(minY, old + dy), maxY)
        guard y != old else { return false }
        scrollView.contentOffset.y = y
        didScroll()
        return true
    }

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        guard let scrollView else { return }
        switch gesture.state {
        case .began:
            stop()
            gesture.setTranslation(.zero, in: scrollView)
        case .changed:
            let dy = gesture.translation(in: scrollView).y
            gesture.setTranslation(.zero, in: scrollView)
            move(by: -dy)
        case .ended:
            speed = -gesture.velocity(in: scrollView).y
            guard abs(speed) > 50 else { return }
            last = 0
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        default:
            stop()
        }
    }

    /// 놓은 뒤 미끄러짐 (스크롤 기본 감속과 같은 비율)
    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = last > 0 ? min(0.05, now - last) : 1.0 / 60
        last = now
        speed *= CGFloat(pow(Double(UIScrollView.DecelerationRate.normal.rawValue), dt * 1000))
        if abs(speed) < 10 || !move(by: speed * CGFloat(dt)) { stop() }
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}
