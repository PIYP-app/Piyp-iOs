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
    private let remote: RemoteLibrary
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

    init(timeline: PhotoTimeline, index: Int, remote: RemoteLibrary) {
        self.timeline = timeline
        self.remote = remote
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
        var isFavorite = false
        var isLocal = false
        if case .local(let asset) = item { (isFavorite, isLocal) = (asset.isFavorite, true) }
        favoriteButton.title = isFavorite ? "Retirer des favoris" : "Ajouter aux favoris"
        favoriteButton.image = UIImage(systemName: isFavorite ? "heart.fill" : "heart")
        // Piyp never changes what is on the server.
        favoriteButton.isEnabled = isLocal
        deleteButton.isEnabled = isLocal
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
        guard let details = change.changeDetails(for: timeline.assets) else { return }
        let previousIndex = timeline.index(of: currentItem)
        timeline = await PhotoTimeline.make(assets: details.fetchResultAfterChanges, remote: timeline.remote)

        if let index = timeline.index(of: currentItem) {
            let updated = timeline.item(at: index)
            switch (currentItem, updated) {
            case (.local(let old), .local(let new))
            where old.modificationDate == new.modificationDate || old.isFavorite != new.isFavorite:
                didShow(updated)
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
        guard case .local(let asset) = currentItem else { return }
        perform { PHAssetChangeRequest(for: asset).isFavorite = !asset.isFavorite }
    }

    /// iOS asks for confirmation itself and keeps the photo in "Recently Deleted" for 30 days.
    private func delete() {
        guard case .local(let asset) = currentItem else { return }
        perform { PHAssetChangeRequest.deleteAssets([asset] as NSArray) }
    }

    private func perform(_ changes: @escaping @Sendable () -> Void) {
        Task {
            do {
                try await PHPhotoLibrary.shared().performChanges(changes)
            } catch let error as PHPhotosError where error.code == .userCancelled {
                return
            } catch {
                show(error)
            }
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

    private func showInformation() {
        let sheet = UIHostingController(rootView: PhotoInformationView(item: currentItem, remote: remote))
        sheet.sheetPresentationController?.detents = [.medium(), .large()]
        sheet.sheetPresentationController?.prefersGrabberVisible = true
        present(sheet, animated: true)
    }

    private func show(_ error: any Error) {
        let alert = UIAlertController(
            title: "Action impossible", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
