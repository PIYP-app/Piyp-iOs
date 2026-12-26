import AVKit
import Photos
import PhotosUI
import UIKit

/// One photo, Live Photo or video inside the viewer.
final class PhotoPageController: UIViewController, UIScrollViewDelegate {
    let asset: PHAsset
    private let onTap: () -> Void
    private let scrollView = UIScrollView()
    private let content = UIView()
    private let imageView = UIImageView()
    private let livePhotoView = PHLivePhotoView()
    private let progress = UIProgressView(progressViewStyle: .bar)
    private var requests: [PHImageRequestID] = []
    private var layoutSize = CGSize.zero

    init(asset: PHAsset, onTap: @escaping () -> Void) {
        self.asset = asset
        self.onTap = onTap
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used with storyboards") }

    override func viewDidLoad() {
        super.viewDidLoad()
        scrollView.delegate = self
        scrollView.maximumZoomScale = asset.mediaType == .image ? 8 : 1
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

        if asset.mediaType == .video { addPlayButton() }
        loadImage()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Only on rotation: laying out during a zoom would cancel it.
        guard layoutSize != view.bounds.size else { return }
        layoutSize = view.bounds.size
        scrollView.zoomScale = 1
        let ratio = min(
            layoutSize.width / CGFloat(max(asset.pixelWidth, 1)),
            layoutSize.height / CGFloat(max(asset.pixelHeight, 1)))
        content.frame.size = CGSize(
            width: CGFloat(asset.pixelWidth) * ratio, height: CGFloat(asset.pixelHeight) * ratio)
        scrollView.contentSize = content.frame.size
        center()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        scrollView.zoomScale = 1
    }

    deinit {
        for request in requests { PHImageManager.default().cancelImageRequest(request) }
    }

    // MARK: - Loading

    private func loadImage() {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        options.progressHandler = { [weak self] value, _, _, _ in
            Task { @MainActor in self?.showDownload(value) }
        }
        // Sharp up to a 3x zoom. A full 48-megapixel bitmap would take about 200 MB of memory.
        let side = max(view.bounds.width, view.bounds.height) * traitCollection.displayScale * 3
        requests.append(
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: options
            ) { [weak self] image, info in
                guard let self, let image else { return }
                imageView.image = image
                let isPreview = info?[PHImageResultIsDegradedKey] as? Bool ?? false
                if !isPreview {
                    progress.isHidden = true
                    loadLivePhoto()
                }
            })
    }

    private func loadLivePhoto() {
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
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.progressHandler = { [weak self] value, _, _, _ in
            Task { @MainActor in self?.showDownload(value) }
        }
        requests.append(
            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { [weak self] item, _ in
                guard let item else { return }
                Task { @MainActor in
                    // Play the sound even when the phone is on silent, like Photos does.
                    try? AVAudioSession.sharedInstance().setCategory(.playback)
                    let player = AVPlayerViewController()
                    player.player = AVPlayer(playerItem: item)
                    self?.present(player, animated: true) { player.player?.play() }
                }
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
