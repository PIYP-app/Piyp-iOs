import Photos
import PiypCore
import UIKit

final class PhotoGridViewController: UICollectionViewController, UICollectionViewDataSourcePrefetching {
    private static let columnChoices = [3, 5, 8]
    private static let spacing: CGFloat = 2

    private let remote: RemoteLibrary
    private let collections: CollectionStore
    private lazy var imageManager = PHCachingImageManager()
    private let thumbnailOptions: PHImageRequestOptions = {
        let options = PHImageRequestOptions()
        // A blurry thumbnail straight away, then the sharp one.
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return options
    }()

    private var timeline = PhotoTimeline.empty
    private var version: Int?
    private var backedUp: [String: Double] = [:]
    private var favorites: Set<String> = []
    private var columns = columnChoices[0]

    private var isSelecting = false
    private var selected: [String: PhotoItem] = [:]
    var onSelectionChange: ([PhotoReference]) -> Void = { _ in }

    init(remote: RemoteLibrary, collections: CollectionStore) {
        self.remote = remote
        self.collections = collections
        super.init(collectionViewLayout: Self.layout(columns: Self.columnChoices[0]))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used with storyboards") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .systemBackground
        collectionView.prefetchDataSource = self
        collectionView.register(PhotoCell.self, forCellWithReuseIdentifier: PhotoCell.reuseIdentifier)
        collectionView.register(
            MonthHeader.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: MonthHeader.reuseIdentifier)
        collectionView.addGestureRecognizer(
            UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
    }

    func update(
        timeline: PhotoTimeline, version: Int, backedUp: [String: Double], favorites: Set<String>, isSelecting: Bool
    ) {
        self.backedUp = backedUp
        self.favorites = favorites
        if self.isSelecting != isSelecting {
            self.isSelecting = isSelecting
            selected = [:]
            collectionView.allowsMultipleSelection = isSelecting
            for indexPath in collectionView.indexPathsForSelectedItems ?? [] {
                collectionView.deselectItem(at: indexPath, animated: false)
            }
            for case let cell as PhotoCell in collectionView.visibleCells { cell.isSelecting = isSelecting }
        }
        if self.version != version {
            self.version = version
            self.timeline = timeline
            if PhotoLibrary.isReadable { imageManager.stopCachingImagesForAllAssets() }
            collectionView.reloadData()
            restoreSelection()
        } else {
            for case let cell as PhotoCell in collectionView.visibleCells {
                cell.updateBadges(backedUp: backedUp, favorites: favorites)
            }
        }
    }

    // MARK: - Selection

    /// `reloadData` forgets it, and some of the photos may be gone.
    private func restoreSelection() {
        guard !selected.isEmpty else { return }
        let count = selected.count
        for (id, item) in selected {
            if let index = timeline.index(of: item), let indexPath = timeline.indexPath(for: index) {
                collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
            } else {
                selected[id] = nil
            }
        }
        // Not in the middle of an update of SwiftUI.
        if selected.count < count { Task { reportSelection() } }
    }

    private func reportSelection() {
        onSelectionChange(selected.values.map(\.reference))
    }

    override func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        guard isSelecting else { return }
        selected[timeline.item(at: timeline.index(at: indexPath)).id] = nil
        reportSelection()
    }

    /// Sliding a finger sideways selects the photos on its way.
    override func collectionView(
        _ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath
    ) -> Bool {
        isSelecting
    }

    // MARK: - Layout

    private static func layout(columns: Int) -> UICollectionViewLayout {
        let side = NSCollectionLayoutDimension.fractionalWidth(1 / CGFloat(columns))
        let item = NSCollectionLayoutItem(
            layoutSize: .init(widthDimension: side, heightDimension: .fractionalHeight(1)))
        let row = NSCollectionLayoutGroup.horizontal(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: side),
            repeatingSubitem: item, count: columns)
        row.interItemSpacing = .fixed(spacing)
        let section = NSCollectionLayoutSection(group: row)
        section.interGroupSpacing = spacing
        section.boundarySupplementaryItems = [
            NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(48)),
                elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
        ]
        return UICollectionViewCompositionalLayout(section: section)
    }

    /// Spreading two fingers enlarges the thumbnails, pinching shows more of them.
    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .changed, let position = Self.columnChoices.firstIndex(of: columns) else { return }
        let next = gesture.scale > 1.3 ? position - 1 : gesture.scale < 0.75 ? position + 1 : position
        guard next != position, Self.columnChoices.indices.contains(next) else { return }
        gesture.scale = 1
        columns = Self.columnChoices[next]
        if PhotoLibrary.isReadable { imageManager.stopCachingImagesForAllAssets() }
        collectionView.setCollectionViewLayout(Self.layout(columns: columns), animated: true)
        // The visible cells keep an image made for their previous size.
        collectionView.reconfigureItems(at: collectionView.indexPathsForVisibleItems)
    }

    private var thumbnailSize: CGSize {
        let side = collectionView.bounds.width / CGFloat(columns) * traitCollection.displayScale
        return CGSize(width: side, height: side)
    }

    // MARK: - Data source

    override func numberOfSections(in collectionView: UICollectionView) -> Int {
        timeline.months.count
    }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        timeline.months[section].range.count
    }

    override func collectionView(
        _ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: PhotoCell.reuseIdentifier, for: indexPath) as! PhotoCell
        let item = timeline.item(at: timeline.index(at: indexPath))
        switch item {
        case .local(let asset):
            cell.show(asset, size: thumbnailSize, manager: imageManager, options: thumbnailOptions)
        case .remote(let photo):
            cell.show(photo, from: remote)
        }
        cell.isSelecting = isSelecting
        cell.updateBadges(backedUp: backedUp, favorites: favorites)
        return cell
    }

    override func collectionView(
        _ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath
    ) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind, withReuseIdentifier: MonthHeader.reuseIdentifier, for: indexPath) as! MonthHeader
        header.show(timeline.months[indexPath.section].date)
        return header
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let assets = assets(at: indexPaths)
        if !assets.isEmpty {
            imageManager.startCachingImages(
                for: assets, targetSize: thumbnailSize, contentMode: .aspectFill, options: thumbnailOptions)
        }
        for case .remote(let photo) in items(at: indexPaths) {
            Task { await remote.thumbnail(for: photo, reads: false) }
        }
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        let assets = assets(at: indexPaths)
        guard !assets.isEmpty else { return }
        imageManager.stopCachingImages(
            for: assets, targetSize: thumbnailSize, contentMode: .aspectFill, options: thumbnailOptions)
    }

    /// Prefetching may still ask about positions that a deletion has just removed.
    private func items(at indexPaths: [IndexPath]) -> [PhotoItem] {
        indexPaths.compactMap { indexPath in
            guard timeline.months.indices.contains(indexPath.section) else { return nil }
            let index = timeline.index(at: indexPath)
            return index < timeline.count ? timeline.item(at: index) : nil
        }
    }

    private func assets(at indexPaths: [IndexPath]) -> [PHAsset] {
        items(at: indexPaths).compactMap { if case .local(let asset) = $0 { asset } else { nil } }
    }

    // MARK: - Viewer

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if isSelecting {
            let item = timeline.item(at: timeline.index(at: indexPath))
            selected[item.id] = item
            return reportSelection()
        }
        let viewer = PhotoViewerController(
            timeline: timeline, index: timeline.index(at: indexPath), remote: remote, collections: collections)
        let navigation = UINavigationController(rootViewController: viewer)
        navigation.modalPresentationStyle = .fullScreen
        navigation.preferredTransition = .zoom { [weak self, weak viewer] _ in
            guard let item = viewer?.currentItem else { return nil }
            return self?.thumbnail(for: item)
        }
        present(navigation, animated: true)
    }

    /// The thumbnail the viewer shrinks back to, after scrolling to it if needed.
    private func thumbnail(for item: PhotoItem) -> UIView? {
        guard let index = timeline.index(of: item), let indexPath = timeline.indexPath(for: index) else { return nil }
        if collectionView.cellForItem(at: indexPath) == nil {
            collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
            collectionView.layoutIfNeeded()
        }
        return collectionView.cellForItem(at: indexPath)
    }
}
