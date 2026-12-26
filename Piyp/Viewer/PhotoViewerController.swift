import Photos
import SwiftUI
import UIKit

/// Full-screen viewer: swipe between photos, pinch to zoom, swipe down to close.
final class PhotoViewerController: UIViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate,
    PHPhotoLibraryChangeObserver
{
    private(set) var currentAsset: PHAsset
    private var assets: PHFetchResult<PHAsset>
    private let pages = UIPageViewController(
        transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 16])
    private var isChromeHidden = false

    private lazy var favoriteButton = UIBarButtonItem(
        image: nil, primaryAction: UIAction { [weak self] _ in self?.toggleFavorite() })
    private lazy var shareButton = UIBarButtonItem(
        title: "Partager", image: UIImage(systemName: "square.and.arrow.up"),
        primaryAction: UIAction { [weak self] _ in self?.share() })

    init(assets: PHFetchResult<PHAsset>, index: Int) {
        self.assets = assets
        currentAsset = assets.object(at: index)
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
            UIBarButtonItem(
                title: "Supprimer", image: UIImage(systemName: "trash"),
                primaryAction: UIAction { [weak self] _ in self?.delete() }),
        ]
        navigationController?.isToolbarHidden = false

        show(currentAsset, direction: .forward, animated: false)
        PHPhotoLibrary.shared().register(self)
    }

    override var prefersStatusBarHidden: Bool { isChromeHidden }
    override var prefersHomeIndicatorAutoHidden: Bool { isChromeHidden }

    // MARK: - Pages

    private func page(for asset: PHAsset) -> PhotoPageController {
        PhotoPageController(asset: asset) { [weak self] in self?.toggleChrome() }
    }

    private func show(_ asset: PHAsset, direction: UIPageViewController.NavigationDirection, animated: Bool) {
        pages.setViewControllers([page(for: asset)], direction: direction, animated: animated)
        didShow(asset)
    }

    private func didShow(_ asset: PHAsset) {
        currentAsset = asset
        navigationItem.title = asset.creationDate?.formatted(date: .long, time: .shortened)
        favoriteButton.title = asset.isFavorite ? "Retirer des favoris" : "Ajouter aux favoris"
        favoriteButton.image = UIImage(systemName: asset.isFavorite ? "heart.fill" : "heart")
    }

    private func neighbor(of controller: UIViewController, offset: Int) -> UIViewController? {
        guard let page = controller as? PhotoPageController else { return nil }
        let index = assets.index(of: page.asset)
        guard index != NSNotFound, (0..<assets.count).contains(index + offset) else { return nil }
        return self.page(for: assets.object(at: index + offset))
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
        didShow(page.asset)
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
        Task { @MainActor in apply(change) }
    }

    private func apply(_ change: PHChange) {
        guard let details = change.changeDetails(for: assets) else { return }
        let previousIndex = assets.index(of: currentAsset)
        assets = details.fetchResultAfterChanges
        let index = assets.index(of: currentAsset)
        if index != NSNotFound {
            let updated = assets.object(at: index)
            if updated.modificationDate != currentAsset.modificationDate, updated.isFavorite == currentAsset.isFavorite {
                show(updated, direction: .forward, animated: false)
            } else {
                didShow(updated)
            }
        } else if assets.count == 0 || previousIndex == NSNotFound {
            dismiss(animated: true)
        } else {
            // The photo was deleted: move on to the one that took its place.
            show(assets.object(at: min(previousIndex, assets.count - 1)), direction: .forward, animated: true)
        }
    }

    // MARK: - Actions

    private func toggleFavorite() {
        let asset = currentAsset
        perform { PHAssetChangeRequest(for: asset).isFavorite = !asset.isFavorite }
    }

    /// iOS asks for confirmation itself and keeps the photo in "Recently Deleted" for 30 days.
    private func delete() {
        let asset = currentAsset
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
        let asset = currentAsset
        shareButton.isEnabled = false
        Task {
            defer { shareButton.isEnabled = true }
            do {
                let folder = URL.temporaryDirectory.appending(path: "Share/\(UUID().uuidString)")
                let url = try await AssetExporter.exportCurrentVersion(of: asset, to: folder)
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
        let sheet = UIHostingController(rootView: PhotoInformationView(asset: currentAsset))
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
