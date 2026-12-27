import Photos
import PiypCore
import SwiftUI
import UIKit

/// Full-screen viewer: swipe between photos, pinch to zoom, swipe down to close.
final class PhotoViewerController: UIViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate,
    PHPhotoLibraryChangeObserver
{
    private(set) var currentItem: PhotoItem
    private var timeline: PhotoTimeline
    private var assets: PHFetchResult<PHAsset>
    private let remotePhotos: [RemotePhoto]
    /// Photos of the server that are being deleted, or already are.
    private var deleted: Set<String> = []
    private var lastRequest = 0
    private let remote: RemoteLibrary
    private let collections: CollectionStore
    private let pages = UIPageViewController(
        transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 16])
    private var isChromeHidden = false

    private lazy var favoriteButton = UIBarButtonItem(
        image: nil, primaryAction: UIAction { [weak self] _ in self?.toggleFavorite() })
    private lazy var deleteButton = UIBarButtonItem(
        title: "Supprimer", image: UIImage(systemName: "trash"),
        primaryAction: UIAction { [weak self] _ in self?.delete() })
    private lazy var shareButton = UIBarButtonItem(
        title: "Partager", image: UIImage(systemName: "square.and.arrow.up"),
        primaryAction: UIAction { [weak self] _ in self?.share() })

    init(timeline: PhotoTimeline, index: Int, remote: RemoteLibrary, collections: CollectionStore) {
        self.timeline = timeline
        assets = timeline.assets
        remotePhotos = timeline.remote
        self.remote = remote
        self.collections = collections
        currentItem = timeline.item(at: index)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used with storyboards") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.accessibilityIdentifier = "viewer"

        pages.dataSource = self
        pages.delegate = self
        addChild(pages)
        pages.view.frame = view.bounds
        pages.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pages.view)
        pages.didMove(toParent: self)

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        toolbarItems = [
            shareButton,
            .flexibleSpace(),
            favoriteButton,
            UIBarButtonItem(
                title: "Informations", image: UIImage(systemName: "info.circle"),
                primaryAction: UIAction { [weak self] _ in self?.showInformation() }),
            UIBarButtonItem(
                title: "Ajouter à un album", image: UIImage(systemName: "rectangle.stack.badge.plus"),
                primaryAction: UIAction { [weak self] _ in self?.showAlbums() }),
            .flexibleSpace(),
            deleteButton,
        ]
        navigationController?.isToolbarHidden = false

        show(currentItem, direction: .forward, animated: false)
        if PhotoLibrary.isReadable { PHPhotoLibrary.shared().register(self) }
    }

    override var prefersStatusBarHidden: Bool { isChromeHidden }
    override var prefersHomeIndicatorAutoHidden: Bool { isChromeHidden }

    // MARK: - Pages

    private func page(for item: PhotoItem) -> PhotoPageController {
        PhotoPageController(item: item, remote: remote) { [weak self] in self?.toggleChrome() }
    }

    private func show(_ item: PhotoItem, direction: UIPageViewController.NavigationDirection, animated: Bool) {
        pages.setViewControllers([page(for: item)], direction: direction, animated: animated)
        didShow(item)
    }

    private func didShow(_ item: PhotoItem) {
        currentItem = item
        navigationItem.title = item.date?.formatted(date: .long, time: .shortened)
        let isFavorite = collections.isFavorite(item)
        favoriteButton.title = isFavorite ? "Retirer des favoris" : "Ajouter aux favoris"
        favoriteButton.image = UIImage(systemName: isFavorite ? "heart.fill" : "heart")
    }

    private func neighbor(of controller: UIViewController, offset: Int) -> UIViewController? {
        guard let page = controller as? PhotoPageController, let index = timeline.index(of: page.item),
              (0..<timeline.count).contains(index + offset)
        else { return nil }
        return self.page(for: timeline.item(at: index + offset))
    }

    func pageViewController(
        _ controller: UIPageViewController, viewControllerBefore page: UIViewController
    ) -> UIViewController? {
        neighbor(of: page, offset: -1)
    }

    func pageViewController(
        _ controller: UIPageViewController, viewControllerAfter page: UIViewController
    ) -> UIViewController? {
        neighbor(of: page, offset: 1)
    }

    func pageViewController(
        _ controller: UIPageViewController, didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController], transitionCompleted completed: Bool
    ) {
        guard completed, let page = controller.viewControllers?.first as? PhotoPageController else { return }
        didShow(page.item)
    }

    private func toggleChrome() {
        isChromeHidden.toggle()
        navigationController?.setNavigationBarHidden(isChromeHidden, animated: true)
        navigationController?.setToolbarHidden(isChromeHidden, animated: true)
        UIView.animate(withDuration: 0.25) {
            self.view.backgroundColor = self.isChromeHidden ? .black : .systemBackground
            self.setNeedsStatusBarAppearanceUpdate()
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
        }
    }

    // MARK: - Library changes

    nonisolated func photoLibraryDidChange(_ change: PHChange) {
        Task { @MainActor in await apply(change) }
    }

    private func apply(_ change: PHChange) async {
        guard let details = change.changeDetails(for: assets) else { return }
        assets = details.fetchResultAfterChanges
        await rebuild()
    }

    private func rebuild() async {
        lastRequest += 1
        let request = lastRequest
        let updated = await PhotoTimeline.make(
            assets: assets, remote: remotePhotos.filter { !deleted.contains($0.id) })
        // Several changes may overlap. Only the last one counts.
        guard request == lastRequest else { return }
        let previousIndex = timeline.index(of: currentItem)
        timeline = updated

        if let index = timeline.index(of: currentItem) {
            let updated = timeline.item(at: index)
            switch (currentItem, updated) {
            case (.local(let old), .local(let new))
            where old.modificationDate == new.modificationDate || old.isFavorite != new.isFavorite:
                didShow(updated)
            case (.remote, .remote): break
            default:
                // Edited, or deleted from the iPhone but still on the server.
                show(updated, direction: .forward, animated: false)
            }
        } else if let previousIndex, timeline.count > 0 {
            // Deleted: move on to the photo that took its place.
            show(timeline.item(at: min(previousIndex, timeline.count - 1)), direction: .forward, animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    // MARK: - Actions

    private func toggleFavorite() {
        switch currentItem {
        case .local(let asset):
            Task { await perform { PHAssetChangeRequest(for: asset).isFavorite = !asset.isFavorite } }
        case .remote(let photo):
            collections.setFavorite(photo, !collections.isFavorite(currentItem))
            didShow(currentItem)
        }
    }

    private func delete() {
        switch currentItem {
        case .remote(let photo):
            confirmDeletion(
                message: "Elle ira dans la corbeille de Piyp, sur ton stockage. Tu pourras la restaurer.",
                actions: [
                    UIAlertAction(title: "Supprimer du stockage", style: .destructive) { [weak self] _ in
                        Task { await self?.deleteFromServer(photo) }
                    }
                ])
        case .local(let asset):
            guard let copy = remotePhotos.first(where: { $0.id == asset.localIdentifier && !deleted.contains($0.id) })
            else {
                Task { await deleteFromPhone(asset) }
                return
            }
            confirmDeletion(
                message: "Cette photo est aussi sur ton stockage. Là-bas, elle irait dans la corbeille de Piyp.",
                actions: [
                    UIAlertAction(title: "Supprimer de l'iPhone", style: .destructive) { [weak self] _ in
                        Task { await self?.deleteFromPhone(asset) }
                    },
                    UIAlertAction(title: "Supprimer de l'iPhone et du stockage", style: .destructive) { [weak self] _ in
                        Task { await self?.deleteEverywhere(asset, copy: copy) }
                    },
                ])
        }
    }

    private func confirmDeletion(message: String, actions: [UIAlertAction]) {
        let sheet = UIAlertController(title: nil, message: message, preferredStyle: .actionSheet)
        for action in actions { sheet.addAction(action) }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        sheet.popoverPresentationController?.sourceItem = deleteButton
        present(sheet, animated: true)
    }

    /// iOS asks for confirmation itself and keeps the photo in "Recently Deleted" for 30 days.
    @discardableResult
    private func deleteFromPhone(_ asset: PHAsset) async -> Bool {
        await perform { PHAssetChangeRequest.deleteAssets([asset] as NSArray) }
    }

    /// Moves on to the next photo at once, and lists it again if the server refuses.
    private func deleteFromServer(_ photo: RemotePhoto) async {
        let host = navigationController?.presentingViewController
        let hidden = hide(photo)
        async let deletion: Void = remote.delete(photo)
        await rebuild()
        do {
            try await deletion
        } catch {
            deleted.subtract(hidden)
            await rebuild()
            // The viewer may be closed by now.
            show(error, on: viewIfLoaded?.window == nil ? host : self)
        }
    }

    /// First from the iPhone, because the person can still say no when iOS asks.
    private func deleteEverywhere(_ asset: PHAsset, copy: RemotePhoto) async {
        let hidden = hide(copy)
        if await deleteFromPhone(asset) {
            await deleteFromServer(copy)
        } else {
            deleted.subtract(hidden)
        }
    }

    /// With the entries that use the same files, which would otherwise take its place.
    private func hide(_ photo: RemotePhoto) -> [String] {
        let identifiers = [photo.id] + remotePhotos.filter { $0.sharesFile(with: photo) }.map(\.id)
        deleted.formUnion(identifiers)
        return identifiers
    }

    /// Returns false when the person refuses or when the change fails.
    private func perform(_ changes: @escaping @Sendable () -> Void) async -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges(changes)
            return true
        } catch let error as PHPhotosError where error.code == .userCancelled {
            return false
        } catch {
            show(error)
            return false
        }
    }

    private func share() {
        let item = currentItem
        shareButton.isEnabled = false
        Task {
            defer { shareButton.isEnabled = true }
            do {
                let folder = URL.temporaryDirectory.appending(path: "Share/\(UUID().uuidString)")
                let url = switch item {
                case .local(let asset): try await AssetExporter.exportCurrentVersion(of: asset, to: folder)
                case .remote(let photo): try await remote.original(of: photo)
                }
                let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                activity.completionWithItemsHandler = { _, _, _, _ in
                    try? FileManager.default.removeItem(at: folder)
                }
                activity.popoverPresentationController?.sourceItem = shareButton
                present(activity, animated: true)
            } catch {
                show(error)
            }
        }
    }

    private func showAlbums() {
        showSheet(AlbumPicker(photos: [currentItem.reference]).environment(collections).environment(remote))
    }

    private func showInformation() {
        showSheet(PhotoInformationView(item: currentItem, remote: remote))
    }

    private func showSheet(_ view: some View) {
        let sheet = UIHostingController(rootView: view)
        sheet.sheetPresentationController?.detents = [.medium(), .large()]
        sheet.sheetPresentationController?.prefersGrabberVisible = true
        present(sheet, animated: true)
    }

    private func show(_ error: any Error, on presenter: UIViewController? = nil) {
        let alert = UIAlertController(
            title: "Action impossible", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        (presenter ?? self).present(alert, animated: true)
    }
}
