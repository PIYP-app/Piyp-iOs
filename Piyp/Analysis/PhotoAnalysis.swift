import ImageIO
import Observation
import Photos
import PiypCore
import UIKit
import Vision

/// Looks at every photo once, on this iPhone, and keeps what it found.
///
/// It uses the thumbnails, for the photos of the iPhone as for those of the server.
@MainActor
@Observable
final class PhotoAnalysis {
    /// The results show up, and are saved, little by little. The first analysis can take minutes.
    private static let batchSize = 128
    private static let maximumConsecutiveFailures = 10

    /// By photo identifier.
    private(set) var findings: [String: PhotoFindings] = [:]
    /// Changes with the findings.
    private(set) var version = 0
    private(set) var pendingCount = 0
    private(set) var completedCount = 0
    /// Photos whose thumbnail is not on this iPhone, and that wait for Wi-Fi.
    private(set) var waitingCount = 0
    private(set) var message: String?
    var isRunning: Bool { run != nil }

    private let file: FindingsFile
    private let remote: RemoteLibrary
    private let allowsCellular: @MainActor () -> Bool
    private var isLoaded = false
    private var run: Task<Void, Never>?
    private var next: PhotoTimeline?

    init(directory: URL, remote: RemoteLibrary, allowsCellular: @escaping @MainActor () -> Bool) {
        file = FindingsFile(url: directory.appending(path: "Analysis/findings.jsonl"))
        self.remote = remote
        self.allowsCellular = allowsCellular
    }

    /// Never on cellular, unless that was allowed: a whole library of thumbnails is heavy.
    private var usesNetwork: Bool { allowsCellular() || !NetworkStatus.isCellular }

    /// Analyzes the photos that are new since the last time.
    func start(_ timeline: PhotoTimeline) {
        next = timeline
        guard run == nil else { return }
        message = nil
        run = Task {
            while let timeline = next, !Task.isCancelled {
                next = nil
                do {
                    try await update(timeline)
                } catch {
                    if !Task.isCancelled { message = error.localizedDescription }
                }
            }
            (pendingCount, completedCount) = (0, 0)
            run = nil
        }
    }

    /// What has been analyzed so far is kept.
    func stop() {
        next = nil
        run?.cancel()
    }

    private func update(_ timeline: PhotoTimeline) async throws {
        if !isLoaded {
            findings = await file.load()
            isLoaded = true
            version += 1
        }
        let done = Set(findings.lazy.filter { $0.value.isCurrent }.map(\.key))
        // The others have no thumbnail yet.
        let read = Set(remote.readPhotos.map(\.id))
        let pending = await Self.pending(in: timeline, done: done, read: read)
        (pendingCount, completedCount, waitingCount) = (pending.count, 0, 0)

        var batch: [String: PhotoFindings] = [:]
        var failures = 0
        var problem: (any Error)?
        for position in pending {
            // A newer list, or the end: what is done is saved first.
            if Task.isCancelled || next != nil { break }
            let item = timeline.item(at: position)
            do {
                switch try await image(of: item) {
                case .found(let image):
                    batch[item.id] = try await Self.analyze(image)
                    failures = 0
                case .missing: batch[item.id] = PhotoFindings(labels: [])
                case .waiting: waitingCount += 1
                case .unavailable: break
                }
            } catch {
                if Task.isCancelled { break }
                failures += 1
                // One bad photo is nothing. Several in a row mean no network, or an iPhone that cannot do it now.
                if failures == Self.maximumConsecutiveFailures {
                    problem = error
                    break
                }
            }
            completedCount += 1
            if batch.count == Self.batchSize {
                try await save(batch)
                batch = [:]
            }
        }
        try await save(batch)
        if let problem { throw problem }
    }

    private func save(_ batch: [String: PhotoFindings]) async throws {
        guard !batch.isEmpty else { return }
        findings.merge(batch) { _, new in new }
        version += 1
        try await file.append(batch)
    }

    @concurrent
    private nonisolated static func pending(
        in timeline: PhotoTimeline, done: Set<String>, read: Set<String>
    ) async -> [Int] {
        (0..<timeline.count).filter { position in
            autoreleasepool {
                switch timeline.item(at: position) {
                case .local(let asset): !done.contains(asset.localIdentifier)
                case .remote(let photo): !done.contains(photo.id) && read.contains(photo.id)
                }
            }
        }
    }

    // MARK: - One photo

    /// Everything that is looked for in a photo.
    /// - Parameter image: upright. Its short side has about 400 pixels.
    @concurrent
    nonisolated static func analyze(_ image: CGImage) async throws -> PhotoFindings {
        let observations = try await ClassifyImageRequest().perform(on: image)
        // iOS gives a confidence to each of its 1303 labels. This keeps those that are right most of the time.
        let labels = observations.filter { $0.hasMinimumRecall(0.01, forPrecision: 0.7) }.map(\.identifier)
        let confidences = Dictionary(observations.map { ($0.identifier, $0.confidence) }, uniquingKeysWith: max)
        return PhotoFindings(labels: labels, animals: try await AnimalFinder.animals(in: image, labels: confidences))
    }

    private enum Picture {
        case found(CGImage)
        /// There will never be one.
        case missing
        /// It needs Wi-Fi.
        case waiting
        /// To try again another time.
        case unavailable
    }

    /// The picture that was analyzed, if it is still at hand.
    func picture(of item: PhotoItem) async -> CGImage? {
        if case .found(let image) = try? await image(of: item) { image } else { nil }
    }

    private func image(of item: PhotoItem) async throws -> Picture {
        switch item {
        case .local(let asset):
            return await Self.thumbnail(of: asset).map { .found($0) } ?? .unavailable
        case .remote(let photo):
            let usesNetwork = usesNetwork
            guard let data = try await remote.thumbnailData(for: photo, usesNetwork: usesNetwork) else {
                return usesNetwork ? .missing : .waiting
            }
            return await Self.decode(data).map { .found($0) } ?? .missing
        }
    }

    @concurrent
    private nonisolated static func decode(_ data: Data) async -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// Never downloads a photo from iCloud. Its small version is enough.
    private static func thumbnail(of asset: PHAsset) async -> CGImage? {
        for mode in [PHImageRequestOptionsDeliveryMode.highQualityFormat, .fastFormat] {
            let options = PHImageRequestOptions()
            // Each of these modes answers exactly once.
            options.deliveryMode = mode
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false
            let image = await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
                PHImageManager.default().requestImage(
                    for: asset, targetSize: CGSize(width: 400, height: 400), contentMode: .aspectFill, options: options
                ) { image, _ in
                    continuation.resume(returning: image)
                }
            }
            if let image { return image.upright }
        }
        return nil
    }
}

extension UIImage {
    /// Its pixels in the direction in which it is shown.
    fileprivate var upright: CGImage? {
        if imageOrientation == .up, let cgImage { return cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(at: .zero) }.cgImage
    }
}
