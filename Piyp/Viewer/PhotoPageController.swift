import AVKit
import Photos
import PhotosUI
import PiypCore
import UIKit

/// One photo, Live Photo or video inside the viewer.
final class PhotoPageController: UIViewController, UIScrollViewDelegate {
    let item: PhotoItem
    private let remote: RemoteLibrary
    private let onTap: () -> Void
    /// A part of the photo to frame, between 0 and 1 from its top left corner.
    private let highlight: CGRect?
    private let highlightView = UIView()
    private let scrollView = UIScrollView()
    private let content = UIView()
    private let imageView = UIImageView()
    private let livePhotoView = PHLivePhotoView()
    private let progress = UIProgressView(progressViewStyle: .bar)
    private let spinner = UIActivityIndicatorView(style: .large)
    private var requests: [PHImageRequestID] = []
    private var loading: Task<Void, Never>?
    private var layoutSize = CGSize.zero
    /// Dimensions of the photo. Unknown for one that has never been read.
    private var pixelSize: CGSize
    private var video: RemoteVideo?

    init(item: PhotoItem, remote: RemoteLibrary, highlight: CGRect? = nil, onTap: @escaping () -> Void) {
        self.item = item
        pixelSize = item.pixelSize
        self.remote = remote
        self.highlight = highlight
        self.onTap = onTap
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used with storyboards") }

    override func viewDidLoad() {
        super.viewDidLoad()
        scrollView.delegate = self
        scrollView.maximumZoomScale = item.isVideo ? 1 : 8
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scrollView)
        scrollView.addSubview(content)

        imageView.contentMode = .scaleAspectFit
        imageView.preferredImageDynamicRange = .high
        livePhotoView.isHidden = true
        for view in [imageView, livePhotoView] {
            view.frame = content.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            content.addSubview(view)
        }

        if highlight != nil {
            highlightView.isUserInteractionEnabled = false
            highlightView.layer.borderColor = UIColor.systemYellow.cgColor
            highlightView.layer.borderWidth = 2
            highlightView.layer.cornerRadius = 6
            content.addSubview(highlightView)
        }

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.require(toFail: doubleTap)
        view.addGestureRecognizer(doubleTap)
        view.addGestureRecognizer(tap)

        progress.isHidden = true
        progress.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(progress)
        NSLayoutConstraint.activate([
            progress.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progress.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        spinner.hidesWhenStopped = true
        spinner.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        spinner.autoresizingMask = [
            .flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin, .flexibleRightMargin,
        ]
        view.addSubview(spinner)

        if item.isVideo { addPlayButton() }
        switch item {
        case .local(let asset): loadImage(of: asset)
        case .remote(let photo): loading = Task { [weak self] in await self?.loadImage(of: photo) }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Only on rotation: laying out during a zoom would cancel it.
        guard layoutSize != view.bounds.size else { return }
        layoutSize = view.bounds.size
        scrollView.zoomScale = 1
        let ratio = min(layoutSize.width / max(pixelSize.width, 1), layoutSize.height / max(pixelSize.height, 1))
        content.frame.size = CGSize(width: max(pixelSize.width, 1) * ratio, height: max(pixelSize.height, 1) * ratio)
        scrollView.contentSize = content.frame.size
        if let highlight {
            let size = content.bounds.size
            highlightView.frame = CGRect(
                x: highlight.minX * size.width, y: highlight.minY * size.height,
                width: highlight.width * size.width, height: highlight.height * size.height
            ).insetBy(dx: -4, dy: -4)
        }
        center()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        scrollView.zoomScale = 1
    }

    deinit {
        loading?.cancel()
        for request in requests { PHImageManager.default().cancelImageRequest(request) }
    }

    // MARK: - Loading

    /// Sharp up to a 3x zoom. A full 48-megapixel bitmap would take about 200 MB of memory.
    private var maximumPixelSide: CGFloat {
        max(view.bounds.width, view.bounds.height) * traitCollection.displayScale * 3
    }

    /// The thumbnail at once, then the original.
    private func loadImage(of photo: RemotePhoto) async {
        spinner.startAnimating()
        // A photo that was never read is about to be downloaded anyway.
        show(await remote.thumbnail(for: photo, reads: photo.kind == .video))
        guard photo.kind != .video else {
            spinner.stopAnimating()
            return
        }
        defer { spinner.stopAnimating() }
        do {
            let url = try await remote.original(of: photo)
            let image = await Self.decode(url, maximumPixelSide: maximumPixelSide)
            if !Task.isCancelled { show(image) }
        } catch {
            // The thumbnail stays on screen.
            if !Task.isCancelled { showFailure(error) }
        }
    }

    private func show(_ image: UIImage?) {
        guard let image else { return }
        imageView.image = image
        if item.pixelSize.width == 0, pixelSize != image.size {
            pixelSize = image.size
            // Lays the photo out again with its real proportions.
            layoutSize = .zero
            view.setNeedsLayout()
        }
    }

    @concurrent
    private nonisolated static func decode(_ url: URL, maximumPixelSide: CGFloat) async -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSide,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }

    private func showFailure(_ error: any Error) {
        let label = UILabel()
        label.text = "Original indisponible. \(error.localizedDescription)"
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            label.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
        ])
    }

    private func loadImage(of asset: PHAsset) {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        options.progressHandler = { [weak self] value, _, _, _ in
            Task { @MainActor in self?.showDownload(value) }
        }
        let side = maximumPixelSide
        requests.append(
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: options
            ) { [weak self] image, info in
                guard let self, let image else { return }
                imageView.image = image
                let isPreview = info?[PHImageResultIsDegradedKey] as? Bool ?? false
                if !isPreview {
                    progress.isHidden = true
                    loadLivePhoto(of: asset)
                }
            })
    }

    private func loadLivePhoto(of asset: PHAsset) {
        guard asset.mediaSubtypes.contains(.photoLive), livePhotoView.livePhoto == nil else { return }
        let options = PHLivePhotoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        let size = CGSize(
            width: content.bounds.width * traitCollection.displayScale,
            height: content.bounds.height * traitCollection.displayScale)
        requests.append(
            PHImageManager.default().requestLivePhoto(
                for: asset, targetSize: size, contentMode: .aspectFit, options: options
            ) { [weak self] livePhoto, _ in
                guard let self, let livePhoto else { return }
                livePhotoView.livePhoto = livePhoto
                livePhotoView.isHidden = false
            })
    }

    private func showDownload(_ value: Double) {
        progress.isHidden = value >= 1
        progress.progress = Float(value)
    }

    // MARK: - Video

    private func addPlayButton() {
        var configuration = UIButton.Configuration.glass()
        configuration.image = UIImage(systemName: "play.fill")
        configuration.preferredSymbolConfigurationForImage = .init(pointSize: 28)
        configuration.contentInsets = .init(top: 20, leading: 22, bottom: 20, trailing: 18)
        configuration.cornerStyle = .capsule
        let button = UIButton(
            configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.play() })
        button.accessibilityLabel = "Lire la vidéo"
        button.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    private func play() {
        switch item {
        case .local(let asset): play(asset)
        case .remote(let photo):
            guard !spinner.isAnimating else { return }
            spinner.startAnimating()
            loading = Task { [weak self, remote] in
                let result = await Result(catching: { try await remote.video(for: photo) })
                guard let self, !Task.isCancelled else { return }
                spinner.stopAnimating()
                switch result {
                case .success(let (asset, video)):
                    self.video = video
                    present(AVPlayerItem(asset: asset))
                case .failure(let error): showFailure(error)
                }
            }
        }
    }

    private func present(_ item: AVPlayerItem) {
        // Play the sound even when the phone is on silent, like Photos does.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        let player = AVPlayerViewController()
        player.player = AVPlayer(playerItem: item)
        present(player, animated: true) { player.player?.play() }
    }

    private func play(_ asset: PHAsset) {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.progressHandler = { [weak self] value, _, _, _ in
            Task { @MainActor in self?.showDownload(value) }
        }
        requests.append(
            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { [weak self] item, _ in
                guard let item else { return }
                Task { @MainActor in self?.present(item) }
            })
    }

    // MARK: - Zoom

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

    private func center() {
        let horizontal = max(0, (scrollView.bounds.width - content.frame.width) / 2)
        let vertical = max(0, (scrollView.bounds.height - content.frame.height) / 2)
        scrollView.contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }

    @objc private func tapped() { onTap() }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        guard scrollView.zoomScale == 1 else {
            scrollView.setZoomScale(1, animated: true)
            return
        }
        let point = gesture.location(in: content)
        let size = CGSize(width: scrollView.bounds.width / 3, height: scrollView.bounds.height / 3)
        scrollView.zoom(
            to: CGRect(
                x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
            animated: true)
    }
}

extension Result where Failure == any Error {
    fileprivate init(catching body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
