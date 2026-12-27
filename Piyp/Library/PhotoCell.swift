import Photos
import PiypCore
import UIKit

final class PhotoCell: UICollectionViewCell {
    static let reuseIdentifier = "photo"

    private static let durationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.minute, .second]
        formatter.zeroFormattingBehavior = .pad
        return formatter
    }()

    private static let savedSymbol = UIImage(systemName: "checkmark.icloud.fill")
    private static let remoteSymbol = UIImage(systemName: "icloud.and.arrow.down")

    private var item: PhotoItem?
    private let imageView = UIImageView()
    private let durationLabel = UILabel()
    private let backupBadge = UIImageView()
    private let favoriteBadge = UIImageView(image: UIImage(systemName: "heart.fill"))
    private let selectionMark = UIImageView(
        image: UIImage(
            systemName: "checkmark.circle.fill",
            withConfiguration: UIImage.SymbolConfiguration(paletteColors: [.white, .systemBlue])))
    /// Otherwise a cell is only selected for the time of a tap.
    var isSelecting = false { didSet { updateSelection() } }
    private var manager: PHImageManager?
    private var request: PHImageRequestID?
    private var loading: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .secondarySystemBackground
        imageView.frame = contentView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(imageView)

        durationLabel.font = .preferredFont(forTextStyle: .caption2)
        durationLabel.textColor = .white
        for badge in [backupBadge, favoriteBadge] {
            badge.tintColor = .white
            badge.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .caption2)
        }
        let badges = [favoriteBadge, durationLabel, backupBadge]
        for badge in badges {
            // White on any photo, including a white one.
            badge.layer.shadowOpacity = 0.6
            badge.layer.shadowRadius = 2
            badge.layer.shadowOffset = .zero
            badge.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(badge)
            badge.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4).isActive = true
        }
        selectionMark.isHidden = true
        selectionMark.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(selectionMark)
        NSLayoutConstraint.activate([
            selectionMark.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            selectionMark.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            favoriteBadge.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            backupBadge.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            durationLabel.trailingAnchor.constraint(equalTo: backupBadge.leadingAnchor, constant: -4),
        ])
        isAccessibilityElement = true
        accessibilityTraits = [.button, .image]
        accessibilityIdentifier = "photo"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used with storyboards") }

    override var isSelected: Bool { didSet { updateSelection() } }

    private func updateSelection() {
        let isMarked = isSelecting && isSelected
        selectionMark.isHidden = !isMarked
        imageView.alpha = isMarked ? 0.6 : 1
        accessibilityTraits = isMarked ? [.button, .image, .selected] : [.button, .image]
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancelRequest()
        imageView.image = nil
        item = nil
    }

    func show(_ asset: PHAsset, size: CGSize, manager: PHImageManager, options: PHImageRequestOptions) {
        prepare(for: .local(asset))
        self.manager = manager
        let identifier = asset.localIdentifier
        request = manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) {
            [weak self] image, _ in
            // The cell may show another photo by now.
            guard let self, let image, item?.id == identifier else { return }
            imageView.image = image
        }
    }

    func show(_ photo: RemotePhoto, from remote: RemoteLibrary) {
        prepare(for: .remote(photo))
        imageView.image = remote.cachedThumbnail(for: photo)
        guard imageView.image == nil else { return }
        loading = Task { [weak self] in
            let image = await remote.thumbnail(for: photo)
            guard let self, let image, !Task.isCancelled, item?.id == photo.id else { return }
            imageView.image = image
        }
    }

    /// A tick for a local photo that is also on the server, an arrow for one that is only there.
    /// - Parameter favorites: the ones of the server. iOS knows those of the iPhone.
    func updateBadges(backedUp: [String: Double], favorites: Set<String>) {
        favoriteBadge.isHidden = switch item {
        case .local(let asset): !asset.isFavorite
        case .remote(let photo): !favorites.contains(photo.id)
        case nil: true
        }
        switch item {
        case .local(let asset): backupBadge.image = backedUp[asset.localIdentifier] == nil ? nil : Self.savedSymbol
        case .remote: backupBadge.image = Self.remoteSymbol
        case nil: backupBadge.image = nil
        }
        accessibilityValue = switch backupBadge.image {
        case nil: nil
        case Self.remoteSymbol: "Sur le stockage uniquement"
        default: "Sauvegardée"
        }
    }

    private func prepare(for item: PhotoItem) {
        cancelRequest()
        self.item = item
        durationLabel.isHidden = !item.isVideo
        // Unknown until the video has been read once.
        durationLabel.text = item.duration > 0 ? Self.durationFormatter.string(from: item.duration) : "▶\u{FE0E}"
        let kind = item.isVideo ? "Vidéo" : "Photo"
        accessibilityLabel = item.date.map { "\(kind), \($0.formatted(date: .long, time: .shortened))" } ?? kind
    }

    private func cancelRequest() {
        if let request { manager?.cancelImageRequest(request) }
        request = nil
        loading?.cancel()
        loading = nil
    }
}

final class MonthHeader: UICollectionReusableView {
    static let reuseIdentifier = "month"

    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .preferredFont(forTextStyle: .title2, compatibleWith: UITraitCollection(legibilityWeight: .bold))
        label.adjustsFontForContentSizeCategory = true
        label.accessibilityTraits = .header
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used with storyboards") }

    func show(_ date: Date) {
        label.text = date == .distantPast
            ? "Sans date"
            : date.formatted(.dateTime.month(.wide).year()).localizedCapitalized
    }
}
