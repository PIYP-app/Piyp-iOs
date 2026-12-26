import Photos
import UIKit

final class PhotoCell: UICollectionViewCell {
    static let reuseIdentifier = "photo"

    private static let durationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.minute, .second]
        formatter.zeroFormattingBehavior = .pad
        return formatter
    }()

    private(set) var assetIdentifier: String?
    var isBackedUp = false {
        didSet { backupBadge.isHidden = !isBackedUp }
    }

    private let imageView = UIImageView()
    private let durationLabel = UILabel()
    private let backupBadge = UIImageView(image: UIImage(systemName: "checkmark.icloud.fill"))
    private let favoriteBadge = UIImageView(image: UIImage(systemName: "heart.fill"))
    private var manager: PHImageManager?
    private var request: PHImageRequestID?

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
        NSLayoutConstraint.activate([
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

    override func prepareForReuse() {
        super.prepareForReuse()
        cancelRequest()
        imageView.image = nil
        assetIdentifier = nil
    }

    func show(_ asset: PHAsset, size: CGSize, manager: PHImageManager, options: PHImageRequestOptions) {
        cancelRequest()
        self.manager = manager
        assetIdentifier = asset.localIdentifier
        favoriteBadge.isHidden = !asset.isFavorite
        durationLabel.isHidden = asset.mediaType != .video
        durationLabel.text = Self.durationFormatter.string(from: asset.duration)
        let kind = asset.mediaType == .video ? "Vidéo" : "Photo"
        accessibilityLabel = asset.creationDate.map {
            "\(kind), \($0.formatted(date: .long, time: .shortened))"
        } ?? kind

        let identifier = asset.localIdentifier
        request = manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) {
            [weak self] image, _ in
            // The cell may show another photo by now.
            guard let self, let image, assetIdentifier == identifier else { return }
            imageView.image = image
        }
    }

    private func cancelRequest() {
        if let request { manager?.cancelImageRequest(request) }
        request = nil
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
