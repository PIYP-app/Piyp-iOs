import Photos
import UIKit

final class PhotoGridViewController: UICollectionViewController, UICollectionViewDataSourcePrefetching {
    private static let columnChoices = [3, 5, 8]
    private static let spacing: CGFloat = 2

    private let imageManager = PHCachingImageManager()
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
    private var columns = columnChoices[0]

    init() {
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

    func update(timeline: PhotoTimeline, version: Int, backedUp: [String: Double]) {
        self.backedUp = backedUp
        if self.version != version {
            self.version = version
            self.timeline = timeline
            imageManager.stopCachingImagesForAllAssets()
            collectionView.reloadData()
        } else {
            for case let cell as PhotoCell in collectionView.visibleCells {
                cell.isBackedUp = cell.assetIdentifier.map { backedUp[$0] != nil } ?? false
            }
        }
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
        imageManager.stopCachingImagesForAllAssets()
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
        let asset = timeline.assets.object(at: timeline.index(at: indexPath))
        cell.show(asset, size: thumbnailSize, manager: imageManager, options: thumbnailOptions)
        cell.isBackedUp = backedUp[asset.localIdentifier] != nil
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
        imageManager.startCachingImages(
            for: assets(at: indexPaths), targetSize: thumbnailSize, contentMode: .aspectFill,
            options: thumbnailOptions)
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        imageManager.stopCachingImages(
            for: assets(at: indexPaths), targetSize: thumbnailSize, contentMode: .aspectFill,
            options: thumbnailOptions)
    }

    /// Prefetching may still ask about positions that a deletion has just removed.
    private func assets(at indexPaths: [IndexPath]) -> [PHAsset] {
        indexPaths.compactMap { indexPath in
            guard timeline.months.indices.contains(indexPath.section) else { return nil }
            let index = timeline.index(at: indexPath)
            return index < timeline.assets.count ? timeline.assets.object(at: index) : nil
        }
    }

    // MARK: - Viewer

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let viewer = PhotoViewerController(assets: timeline.assets, index: timeline.index(at: indexPath))
        let navigation = UINavigationController(rootViewController: viewer)
        navigation.modalPresentationStyle = .fullScreen
        navigation.preferredTransition = .zoom { [weak self, weak viewer] _ in
            guard let asset = viewer?.currentAsset else { return nil }
            return self?.thumbnail(for: asset)
        }
        present(navigation, animated: true)
    }

    /// The thumbnail the viewer shrinks back to, after scrolling to it if needed.
    private func thumbnail(for asset: PHAsset) -> UIView? {
        let index = timeline.assets.index(of: asset)
        guard index != NSNotFound, let indexPath = timeline.indexPath(for: index) else { return nil }
        if collectionView.cellForItem(at: indexPath) == nil {
            collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
            collectionView.layoutIfNeeded()
        }
        return collectionView.cellForItem(at: indexPath)
    }
}
