// Xcode 26 does not know this framework. The rest of the app still builds with it.
#if canImport(MediaIntelligence)
import ImageIO
import MediaIntelligence
import Observation
import PiypCore
import UIKit
import UniformTypeIdentifiers

/// Answers one question: are the thumbnails enough to group photos by person, or does that take the
/// originals? It works on a sample of the photos of the server and keeps nothing once it is over.
@available(iOS 27, *)
@MainActor
@Observable
final class FaceTrial {
    enum Step: Equatable {
        case idle
        case loading(Int, of: Int)
        case analyzing(Int, of: Int)
        case grouping
    }

    /// Faces that belong together according to iOS.
    struct Group: Identifiable, Sendable {
        let id: String
        let photoCount: Int
        let faces: [Portrait]
    }

    /// A face cut out of its photo.
    struct Portrait: Identifiable, Sendable {
        let id: Int
        let photoID: String
        let bounds: CGRect
        let image: UIImage
    }

    struct Result: Sendable {
        let photoCount: Int
        let unreadablePhotoCount: Int
        let faces: [GroupedFace]
        /// Largest first, without the faces that are alone.
        let groups: [Group]
        /// Time spent on the analysis, downloads left out.
        let seconds: Double
        /// Median width of the faces, in pixels of the analyzed images.
        let faceWidth: Int
    }

    private enum TrialError: LocalizedError {
        case noThumbnails
        case cellular
        case tooManyFailures(String)

        var errorDescription: String? {
            switch self {
            case .noThumbnails: "Aucune miniature à analyser. Prépare d'abord les miniatures dans Sauvegarde."
            case .cellular: "Les originaux attendent le Wi-Fi."
            case .tooManyFailures(let message): "Trop d'originaux illisibles. \(message)"
            }
        }
    }

    private struct Picture: Sendable {
        let photoID: String
        let url: URL
    }

    private static let batchSize = 16
    private static let parallelDownloads = 3
    private nonisolated static let originalSide = 3000
    private nonisolated static let faceSide = 200.0

    private(set) var step = Step.idle
    private(set) var message: String?
    private(set) var thumbnails: Result?
    private(set) var originals: Result?
    private(set) var comparison: FaceComparison?
    private(set) var sample: [RemotePhoto] = []

    private let remote: RemoteLibrary
    private let allowsCellular: @MainActor () -> Bool
    private var run: Task<Void, Never>?

    init(remote: RemoteLibrary, allowsCellular: @escaping @MainActor () -> Bool) {
        self.remote = remote
        self.allowsCellular = allowsCellular
    }

    var isRunning: Bool { run != nil }

    var originalsSize: Int64 { sample.reduce(0) { $0 + ($1.displayFile?.size ?? 0) } }

    func analyzeThumbnails() {
        start { [self] folder in
            (thumbnails, originals, comparison) = (nil, nil, nil)
            sample = []
            let candidates = remote.thumbnailSample()
            var pictures: [Picture] = []
            var photos: [RemotePhoto] = []
            for (index, photo) in candidates.enumerated() {
                try Task.checkCancellation()
                step = .loading(index, of: candidates.count)
                guard let data = try await remote.thumbnailData(for: photo) else { continue }
                let url = folder.appending(path: "\(index)")
                try data.write(to: url)
                pictures.append(Picture(photoID: photo.id, url: url))
                photos.append(photo)
            }
            guard !pictures.isEmpty else { throw TrialError.noThumbnails }
            let result = try await analyze(pictures, in: folder)
            (sample, thumbnails) = (photos, result)
        }
    }

    /// Does the same with the originals of the same photos, then compares.
    func analyzeOriginals() {
        guard let thumbnails else { return }
        start { [self] folder in
            let pictures = try await downloadOriginals(to: folder)
            let result = try await analyze(pictures, in: folder)
            // A photo whose original could not be read says nothing about its thumbnail.
            let compared = Set(pictures.map(\.photoID))
            comparison = FaceComparison(
                thumbnails: thumbnails.faces.filter { compared.contains($0.photoID) }, originals: result.faces)
            originals = result
        }
    }

    func stop() { run?.cancel() }

    private func start(_ work: @escaping @MainActor (URL) async throws -> Void) {
        guard run == nil else { return }
        message = nil
        // Nothing here continues in the background, so the screen has to stay on.
        UIApplication.shared.isIdleTimerDisabled = true
        run = Task {
            let folder = URL.temporaryDirectory.appending(path: "faces-\(UUID().uuidString)")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try await work(folder)
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
            try? FileManager.default.removeItem(at: folder)
            UIApplication.shared.isIdleTimerDisabled = false
            step = .idle
            run = nil
        }
    }

    private func downloadOriginals(to folder: URL) async throws -> [Picture] {
        var remaining = sample.enumerated().makeIterator()
        var pictures: [Picture] = []
        var (completed, failures) = (0, 0)
        let count = sample.count
        step = .loading(0, of: count)
        try await withThrowingTaskGroup(of: Swift.Result<Picture, any Error>.self) { group in
            @MainActor func startNext() throws {
                guard let (index, photo) = remaining.next() else { return }
                try Task.checkCancellation()
                if !allowsCellular(), NetworkStatus.isCellular { throw TrialError.cellular }
                let remote = remote
                group.addTask {
                    let file = folder.appending(path: "\(index)-original")
                    defer { try? FileManager.default.removeItem(at: file) }
                    do {
                        try await remote.download(photo, to: file)
                        let url = folder.appending(path: "\(index).jpg")
                        try Self.writeUpright(file, to: url)
                        return .success(Picture(photoID: photo.id, url: url))
                    } catch {
                        return .failure(error)
                    }
                }
            }
            for _ in 0..<Self.parallelDownloads { try startNext() }
            while let result = try await group.next() {
                switch result {
                case .success(let picture): pictures.append(picture)
                case .failure(let error):
                    failures += 1
                    if failures > max(count / 10, 3) { throw TrialError.tooManyFailures(error.localizedDescription) }
                }
                completed += 1
                step = .loading(completed, of: count)
                try startNext()
            }
        }
        return pictures
    }

    private func analyze(_ pictures: [Picture], in folder: URL) async throws -> Result {
        let start = ContinuousClock.now
        let directory = folder.appending(path: "gallery")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let analyzer = try FaceGroupAnalyzer(workingDirectory: directory)
        var failures = 0
        for first in stride(from: 0, to: pictures.count, by: Self.batchSize) {
            step = .analyzing(first, of: pictures.count)
            let batch = pictures[first..<min(first + Self.batchSize, pictures.count)]
            var remaining = Set(batch.map(\.photoID))
            do {
                let assets = batch.map { MediaIntelligenceImageAsset(id: .init($0.photoID), kind: .url($0.url)) }
                for try await (id, _) in try await analyzer.insertOrUpdateAssets(assets) {
                    remaining.remove(id.rawValue)
                }
            } catch {
                failures += remaining.count
                // Not a bad photo: this iPhone cannot do it at all.
                if failures >= pictures.count || first == 0, remaining.count == batch.count { throw error }
            }
            try Task.checkCancellation()
        }
        step = .grouping
        try await analyzer.update()

        var faces: [GroupedFace] = []
        for try await (entityID, members) in analyzer.allFacesByEntityID {
            faces += members.map {
                // The documentation places the origin at the top left, but iOS 27 counts from the bottom.
                var bounds = $0.bounds
                bounds.origin.y = 1 - bounds.maxY
                return GroupedFace(photoID: $0.assetID.rawValue, bounds: bounds, groupID: "\(entityID)")
            }
        }
        let elapsed = start.duration(to: .now)
        let (groups, width) = await Self.illustrate(faces, with: pictures)
        return Result(
            photoCount: pictures.count, unreadablePhotoCount: failures, faces: faces, groups: groups,
            seconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18,
            faceWidth: width)
    }

    /// Cuts the faces out of the photos. Also gives their median width, in pixels.
    @concurrent
    private nonisolated static func illustrate(
        _ faces: [GroupedFace], with pictures: [Picture]
    ) async -> (groups: [Group], faceWidth: Int) {
        let members = Dictionary(grouping: faces, by: \.groupID).filter { $0.value.count > 1 }
        let all = Dictionary(grouping: faces, by: \.photoID)
        var portraits: [String: [Portrait]] = [:]
        var count = 0
        var widths: [Double] = []
        for picture in pictures {
            guard let found = all[picture.photoID] else { continue }
            autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(picture.url as CFURL, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
                else { return }
                widths += found.map { $0.bounds.width * Double(image.width) }
                for face in found where members[face.groupID] != nil {
                    guard let cut = cut(face.bounds, from: image) else { continue }
                    count += 1
                    portraits[face.groupID, default: []].append(
                        Portrait(id: count, photoID: face.photoID, bounds: face.bounds, image: cut))
                }
            }
        }
        let groups = members.map { id, faces in
            Group(id: id, photoCount: Set(faces.map(\.photoID)).count, faces: portraits[id] ?? [])
        }
        widths.sort()
        return (
            groups.sorted { ($0.photoCount, $0.id) > ($1.photoCount, $1.id) },
            widths.isEmpty ? 0 : Int(widths[widths.count / 2]))
    }

    private nonisolated static func cut(_ bounds: CGRect, from image: CGImage) -> UIImage? {
        let (width, height) = (Double(image.width), Double(image.height))
        // A square, a little larger than the face.
        let side = max(bounds.width * width, bounds.height * height) * 1.3
        let square = CGRect(
            x: bounds.midX * width - side / 2, y: bounds.midY * height - side / 2, width: side, height: side)
        guard let face = image.cropping(to: square.integral) else { return nil }
        let scale = min(faceSide / Double(max(face.width, face.height)), 1)
        let size = CGSize(width: Double(face.width) * scale, height: Double(face.height) * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: face).draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Turns the photo upright, like its thumbnail, so that faces are at the same place in both.
    private nonisolated static func writeUpright(_ file: URL, to url: URL) throws {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: originalSide,
        ]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileReadCorruptFile) }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
#endif
