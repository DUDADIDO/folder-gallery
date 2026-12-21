import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate, UITabBarControllerDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)

        let library = GridViewController(folder: Folder(id: "all", title: "보관함", symbol: "photo.on.rectangle", section: .auto),
                                         isRoot: true)
        let libraryNav = TopStyledNavigationController(rootViewController: library)
        libraryNav.navigationBar.prefersLargeTitles = true
        libraryNav.tabBarItem = UITabBarItem(title: "보관함", image: UIImage(systemName: "photo.on.rectangle"), tag: 0)

        let albumsNav = TopStyledNavigationController(rootViewController: FoldersViewController(mode: .top))
        albumsNav.navigationBar.prefersLargeTitles = true
        albumsNav.tabBarItem = UITabBarItem(title: "앨범", image: UIImage(systemName: "rectangle.stack"), tag: 1)

        let unsorted = GridViewController(folder: Folder(id: "unsorted", title: "미분류", symbol: "tray", section: .auto),
                                          isRoot: true)
        let unsortedNav = TopStyledNavigationController(rootViewController: unsorted)
        unsortedNav.navigationBar.prefersLargeTitles = true
        unsortedNav.tabBarItem = UITabBarItem(title: "미분류", image: UIImage(systemName: "tray"), tag: 3)

        // 숨긴 앨범은 탭에 두지 않음 (앨범 탭 ⋯ 메뉴에서 들어감)

        // 격자 ↔ 사진 보기 화면만 우리 전환 (사진만 날아가고 둘레는 서서히). 나머지 전환은 지금 그대로
        for nav in [libraryNav, albumsNav, unsortedNav] {
            nav.delegate = PhotoNavigationDelegate.shared
        }

        Prefs.keepsViewed = true
        PhotoNavigationDelegate.attachesOnDemand = true
        let tabs = UITabBarController()
        self.mainNavs = [libraryNav, albumsNav, unsortedNav]
        if #available(iOS 26.0, *) {
            // 순정 iOS 27 처럼 탭 막대 오른쪽에 따로 떨어진 둥근 검색 버튼 (search 역할 탭)
            func tab(_ nav: UINavigationController, _ id: String) -> UITab {
                UITab(title: nav.tabBarItem.title ?? "", image: nav.tabBarItem.image, identifier: id) { _ in nav }
            }
            let search = UISearchTab { [weak self] _ in
                let controller = SearchViewController()
                controller.onOpenFolder = { id in self?.openFolder(id) }
                let nav = TopStyledNavigationController(rootViewController: controller)
                nav.navigationBar.prefersLargeTitles = true
                nav.delegate = PhotoNavigationDelegate.shared
                return nav
            }
            search.automaticallyActivatesSearch = true
            if windowScene.traitCollection.userInterfaceIdiom == .pad {
                // 아이패드 (순정 iOS 27): 위 탭 막대 + 왼쪽 사이드바 단추. 검색은 탭이 아니라 각 화면 오른쪽 위 단추
                tabs.tabs = [tab(libraryNav, "library"), tab(albumsNav, "albums"), tab(unsortedNav, "unsorted")]
                tabs.mode = .tabSidebar
                tabs.sidebar.delegate = self
                self.sidebarTabs = tabs
                refreshSidebarAlbums()
                // 좁은 창에서는 사이드바가 없어 앨범 묶음이 아래 탭으로 나오므로 뺐다가 넓어지면 다시 넣음
                tabs.registerForTraitChanges([UITraitHorizontalSizeClass.self]) { [weak self] (tabs: UITabBarController, _: UITraitCollection) in
                    guard let self else { return }
                    let selected = tabs.selectedTab?.identifier ?? ""
                    self.sidebarIDs = []
                    self.refreshSidebarAlbums()
                    // 묶음 안의 앨범을 보고 있었으면 앨범 탭에서 이어 보임
                    if tabs.traitCollection.horizontalSizeClass != .regular, selected.hasPrefix("folder:") {
                        self.openFolder(String(selected.dropFirst("folder:".count)))
                    }
                }
                NotificationCenter.default.addObserver(forName: Library.didChange, object: nil, queue: .main) { [weak self] _ in
                    self?.refreshSidebarAlbums()
                }
            } else {
                tabs.tabs = [tab(libraryNav, "library"), tab(albumsNav, "albums"), tab(unsortedNav, "unsorted"), search]
                // iOS 27: 검색 탭을 따로 떨어진 둥근 버튼으로 (순정과 같은 자리)
                // (iOS 27 SDK 가 없는 Xcode 26 에서도 빌드되게. GitHub 빌드가 아직 Xcode 26)
                #if compiler(>=6.4)
                if #available(iOS 27.0, *) {
                    tabs.prominentTabIdentifier = search.identifier
                }
                #endif
            }
        } else {
            tabs.viewControllers = [libraryNav, albumsNav, unsortedNav]
        }
        // 순정: 마지막에 보던 탭으로 (처음이면 보관함)
        let saved = UserDefaults.standard.object(forKey: "lastSelectedTab") as? Int ?? 0
        let start = min(max(0, saved), 2)
        if #available(iOS 26.0, *), tabs.tabs.indices.contains(start) {
            tabs.selectedTab = tabs.tabs[start]
        } else {
            tabs.selectedIndex = start
        }
        tabs.delegate = self
        self.tabs = tabs
        self.libraryGrid = library
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        self.window = window
        Library.shared.start()
        // 숨긴 앨범 목록을 다른 기기와 맞춤
        Prefs.onHiddenAlbumsChanged = { HiddenSync.shared.localChanged() }
        HiddenSync.shared.start()
        // 맥: 앨범을 새 창으로 열기 (새 창이면 그 앨범부터, 아니면 끄기 전에 보던 사진)
        WindowOpener.openNewWindow = { id in
            WindowOpener.pendingFolderID = id
            UIApplication.shared.requestSceneSessionActivation(nil, userActivity: nil, options: nil) { _ in
                WindowOpener.pendingFolderID = nil
            }
        }
        if let pending = WindowOpener.take() {
            openInThisWindow(pending)
        } else {
            reopenLastPhoto()
        }
    }

    /// 새 창(맥)에서 앨범·폴더를 앨범 탭 안에 엶
    private func openInThisWindow(_ id: String) {
        guard let tabs, mainNavs.count > 1, let folder = Library.shared.snapshot.nodes[id] else { return }
        let albums = mainNavs[1]
        tabs.select(navigation: albums)
        albums.popToRootViewController(animated: false)
        if folder.isGroup {
            albums.pushViewController(FoldersViewController(mode: .folder(folder.id)), animated: false)
        } else {
            albums.pushViewController(GridViewController(folder: folder), animated: false)
        }
    }

    // MARK: 끄기 전에 보던 사진 (순정 iOS 27: 사진을 연 채 앱이 꺼졌으면 그 사진으로. 사진을 안 열었으면 첫 화면)

    /// 뒤로 갈 때마다 지금 보는 사진을 적어 둠. 사진을 안 열었으면 지움
    private func rememberOpenPhoto() {
        Prefs.lastOpenPhoto = nil
        guard let nav = mainNavs.first(where: { $0.viewControllers.last is ViewerViewController && $0.viewIfLoaded?.window != nil }),
              let viewer = nav.viewControllers.last as? ViewerViewController, !viewer.visibleAssetID.isEmpty else { return }
        // 숨긴 앨범 안에서 보던 사진은 남기지 않음
        let screens = nav.viewControllers
        if screens.contains(where: { ($0 as? FoldersViewController)?.showsUnlockedHidden == true }) { return }
        let folder = (screens.dropLast().last as? GridViewController)?.folderID ?? "all"
        guard !Library.shared.snapshot.hiddenIDs.contains(folder) else { return }
        Prefs.lastOpenPhoto = [folder, viewer.visibleAssetID, String(Date().timeIntervalSince1970)]
    }

    private var reopenToken: NSObjectProtocol?

    private func reopenLastPhoto() {
        guard let saved = Prefs.lastOpenPhoto, saved.count == 3 else { return }
        Prefs.lastOpenPhoto = nil
        // 순정: 8분 넘게 지났으면 첫 화면 (아래 sceneWillEnterForeground 와 같은 기준)
        guard let at = TimeInterval(saved[2]), Date().timeIntervalSince1970 - at <= 480 else { return }
        let folderID = saved[0], photo = saved[1]
        let tried = Date()
        let attempt: () -> Bool = { [weak self] in
            guard let self, let tabs = self.tabs, self.mainNavs.count == 3 else { return true }
            // 그 사이 다른 화면을 열었거나 너무 늦었으면 그만둠
            if Date().timeIntervalSince(tried) > 10 { return true }
            if self.mainNavs.contains(where: { $0.viewControllers.count > 1 && !(($0.topViewController as? GridViewController)?.folderID == folderID) }) { return true }
            let snapshot = Library.shared.snapshot
            if let root = [self.mainNavs[0], self.mainNavs[2]].first(where: { ($0.viewControllers.first as? GridViewController)?.folderID == folderID }),
               let grid = root.viewControllers.first as? GridViewController {
                guard grid.isListReady else { grid.loadViewIfNeeded(); return false }
                tabs.select(navigation: root)
                _ = grid.reopen(assetID: photo)
                return true
            }
            guard !snapshot.hiddenIDs.contains(folderID) else { return true }
            guard let folder = snapshot.folders.first(where: { $0.id == folderID }), !snapshot.isProvisional(folderID) else { return false }
            let albums = self.mainNavs[1]
            tabs.select(navigation: albums)
            let grid = GridViewController(folder: folder)
            albums.pushViewController(grid, animated: false)
            albums.view.layoutIfNeeded()
            _ = grid.reopen(assetID: photo)
            return true
        }
        if attempt() { return }
        reopenToken = NotificationCenter.default.addObserver(forName: Library.didChange, object: nil, queue: .main) { [weak self] _ in
            // 격자가 같은 알림으로 목록을 먼저 받게 한 박자 뒤
            DispatchQueue.main.async {
                guard let self, let token = self.reopenToken, attempt() else { return }
                NotificationCenter.default.removeObserver(token)
                self.reopenToken = nil
            }
        }
    }

    private weak var tabs: UITabBarController?
    private var mainNavs: [UINavigationController] = []
    private weak var libraryGrid: GridViewController?
    private var backgroundedAt: Date?

    /// 고른 탭을 기억 (다음에 켤 때 그 탭으로)
    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        if let index = mainNavs.firstIndex(where: { $0 === viewController }) {
            UserDefaults.standard.set(index, forKey: "lastSelectedTab")
        }
        lockHidden(except: viewController)
    }

    /// UITab 으로 꾸린 탭 막대(iOS 18+)는 위가 아니라 이쪽이 불림
    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        let ids = ["library", "albums", "unsorted"]
        if let index = ids.firstIndex(of: selectedTab.identifier) {
            UserDefaults.standard.set(index, forKey: "lastSelectedTab")
        }
        lockHidden(except: ids.firstIndex(of: selectedTab.identifier).map { mainNavs[$0] })
    }

    /// 다른 탭으로 가면 열려 있던 숨긴 앨범을 닫고 다시 잠금
    private func lockHidden(except current: UIViewController?) {
        for nav in mainNavs where nav !== current {
            for screen in nav.viewControllers { (screen as? FoldersViewController)?.lock() }
        }
    }

    // MARK: 앱 전환 화면 가리개 (숨긴 앨범이 열려 있을 때만)

    private var shield: UIView?

    func sceneWillResignActive(_ scene: UIScene) {
        let open = mainNavs.contains { $0.viewControllers.contains { ($0 as? FoldersViewController)?.showsUnlockedHidden == true } }
        guard open, shield == nil, let window else { return }
        let cover = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        cover.frame = window.bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(cover)
        shield = cover
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        shield?.removeFromSuperview()
        shield = nil
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        backgroundedAt = Date()
        rememberOpenPhoto()
    }

    /// 순정 PXKitSettings.viewResetTimeoutDuration: 백그라운드에 8분(480초) 넘게 있다 돌아오면
    /// 탭마다 첫 화면으로, 보관함은 최신 사진(맨 아래)으로
    func sceneWillEnterForeground(_ scene: UIScene) {
        defer { backgroundedAt = nil }
        guard let since = backgroundedAt, Date().timeIntervalSince(since) > 480 else { return }
        for nav in mainNavs where nav.viewControllers.count > 1 {
            nav.popToRootViewController(animated: false)
        }
        libraryGrid?.scrollToLatest(animated: false)
    }

    /// UITab 으로 꾸린 탭 막대(iOS 18+)는 이쪽으로 옴
    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        // 순정 아이패드: 사이드바에서 앨범을 고르면 모음(앨범) 탭 안에서 뒤로 단추와 함께 열림
        if tab.identifier.hasPrefix("folder:") {
            openFolder(String(tab.identifier.dropFirst("folder:".count)), animated: false)
            UserDefaults.standard.set(1, forKey: "lastSelectedTab")
            // 세로에서는 사이드바가 위에 겹쳐 있으므로 닫음
            if tabBarController.view.bounds.width < tabBarController.view.bounds.height { tabBarController.sidebar.isHidden = true }
            return false
        }
        if tab === tabBarController.selectedTab, let vc = tab.viewController {
            reselect(vc)
        }
        return true
    }

    /// 순정처럼 지금 탭을 다시 누르면: 안쪽 화면이면 맨 처음 화면으로, 처음 화면이면 최신 사진(끝)으로 스크롤
    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        if viewController === tabBarController.selectedViewController { reselect(viewController) }
        return true
    }

    private func reselect(_ viewController: UIViewController) {
        if let nav = viewController as? UINavigationController, nav.viewControllers.count == 1,
           let grid = nav.topViewController as? GridViewController {
            if grid.tabBarIsMinimized {
                // 줄어든 탭 막대(사진 아이콘 동그라미)를 누르면 그 자리에서 펴지기만 함 (순정)
                grid.tabBarWillExpandFromTap()
            } else {
                grid.scrollToLatest(animated: true)
            }
        }
    }

    /// 검색에서 앨범을 고름: 앨범 탭에서 그 앨범을 엶
    // MARK: 아이패드 사이드바의 '앨범' 묶음 (순정처럼 앨범마다 한 줄, 누르면 앨범 탭에서 그 앨범)

    private weak var sidebarTabs: UITabBarController?
    private var sidebarIDs: [String] = []

    private func refreshSidebarAlbums() {
        guard #available(iOS 26.0, *), let tabs = sidebarTabs else { return }
        let folders = Library.shared.snapshot.folders.filter { !$0.isGroup && !Library.shared.snapshot.hiddenIDs.contains($0.id) }
        let ids = folders.map { $0.id + "|" + $0.title } + [tabs.traitCollection.horizontalSizeClass == .regular ? "wide" : "narrow"]
        guard ids != sidebarIDs else { return }
        sidebarIDs = ids
        // 앨범 묶음은 비어 있으면 넣지 않음 (빈 묶음은 UIKit 이 받지 않음)
        var list = tabs.tabs.filter { $0.identifier != "albumGroup" }
        if !folders.isEmpty, tabs.traitCollection.horizontalSizeClass == .regular {
            let children = folders.map { folder -> UITab in
                // 그 앨범 격자를 오른쪽 넓은 자리에 (순정 사이드바의 앨범처럼)
                let tab = UITab(title: folder.title, image: UIImage(systemName: folder.isUser ? "rectangle.stack" : folder.symbol),
                                identifier: "folder:" + folder.id) { _ in GridViewController(folder: folder) }
                tab.preferredPlacement = .sidebarOnly
                return tab
            }
            // 묶음이 내비게이션을 맡아 고른 앨범 격자를 그 안에 띄움 (사진을 열면 그 안에서 우리 전환으로)
            let group = UITabGroup(title: "앨범", image: nil, identifier: "albumGroup", children: children, viewControllerProvider: nil)
            let nav = TopStyledNavigationController()
            nav.delegate = PhotoNavigationDelegate.shared
            group.managingNavigationController = nav
            group.preferredPlacement = .sidebarOnly
            list.append(group)
        }
        tabs.setTabs(list, animated: false)
    }

    private func openFolder(_ id: String, animated: Bool = true) {
        guard let folder = Library.shared.snapshot.folders.first(where: { $0.id == id }),
              !Library.shared.snapshot.hiddenIDs.contains(id),
              let tabs, mainNavs.count > 1 else { return }
        // UITab 으로 꾸리면 tabs.viewControllers 가 비어 있으므로 우리가 들고 있는 것을 씀
        let albums = mainNavs[1]
        tabs.select(navigation: albums)
        albums.popToRootViewController(animated: false)
        albums.pushViewController(GridViewController(folder: folder), animated: animated)
    }
}

@available(iOS 18.0, *)
extension SceneDelegate: UITabBarController.Sidebar.Delegate {
    /// 순정 사진 앱 사이드바: 줄 높이 47, 그림은 시스템 기본보다 조금 작게
    func tabBarController(_ tabBarController: UITabBarController, sidebar: UITabBarController.Sidebar,
                          itemFor request: UITabSidebarItem.Request) -> UITabSidebarItem {
        let item = UITabSidebarItem(request: request)
        if case .tab(let tab) = request.content, !(tab is UITabGroup) {
            var content = item.defaultContentConfiguration()
            content.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 16.5)
            content.imageProperties.reservedLayoutSize = CGSize(width: 24, height: 0)
            content.imageToTextPadding = 11
            // 돌린 뒤에는 시스템 기본 여백이 달라져서 값을 정해 둠
            content.directionalLayoutMargins.top = 12.5
            content.directionalLayoutMargins.bottom = 12.5
            item.contentConfiguration = content
        }
        return item
    }
}

/// 상태 막대 모양(흰/검은 글자)을 맨 위 화면이 정하게 (보관함 위 어두운 제목에서 흰 글자)
final class TopStyledNavigationController: UINavigationController {
    override var childForStatusBarStyle: UIViewController? { topViewController }
}

// MARK: - 맥: 사진을 끌어 사이드바의 앨범에 놓기

@available(iOS 18.0, *)
extension SceneDelegate {
    private func sidebarFolder(_ tab: UITab) -> Folder? {
        guard tab.identifier.hasPrefix("folder:") else { return nil }
        return Library.shared.snapshot.nodes[String(tab.identifier.dropFirst("folder:".count))]
    }

    func tabBarController(_ tabBarController: UITabBarController, tab: UITab,
                          operationForAcceptingItemsFrom session: UIDropSession) -> UIDropOperation {
        guard let folder = sidebarFolder(tab), let items = PhotoDrag.items(session), PhotoDrag.accepts(folder, items) else { return .cancel }
        return .copy
    }

    func tabBarController(_ tabBarController: UITabBarController, tab: UITab, acceptItemsFrom session: UIDropSession) {
        guard let folder = sidebarFolder(tab), let items = PhotoDrag.items(session), PhotoDrag.accepts(folder, items) else { return }
        PhotoDrag.add(items, to: folder, from: UIViewController.topmost)
    }
}
