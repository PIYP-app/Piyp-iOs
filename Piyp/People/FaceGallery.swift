// Xcode 26 does not know this framework. The rest of the app still builds with it.
#if canImport(MediaIntelligence)
import CoreGraphics
import Foundation
import MediaIntelligence
import PiypCore

@available(iOS 27, macOS 27, *)
extension GroupedFace {
    init(_ face: FaceGroupAnalyzer.Face, in entityID: FaceGroupAnalyzer.Entity.ID) {
        // The documentation places the origin at the top left, but iOS 27 counts from the bottom.
        var bounds = face.bounds
        bounds.origin.y = 1 - bounds.maxY
        self.init(photoID: face.assetID.rawValue, bounds: bounds, groupID: "\(entityID)")
    }
}

/// The faces of the photos of one storage. Everything stays on this device.
@available(iOS 27, macOS 27, *)
actor FaceGallery {
    struct Picture: Sendable {
        let photoID: String
        /// The encoded thumbnail. Nil for a photo that has none, which is then never asked again.
        let thumbnail: Data?
    }

    private let analyzer: FaceGroupAnalyzer
    private let analyzedFile: URL
    /// Photos already looked at, including those without a face.
    private(set) var analyzed: Set<String> = []

    init(directory: URL) throws {
        let gallery = directory.appending(path: "Faces")
        try FileManager.default.createDirectory(at: gallery, withIntermediateDirectories: true)
        // Can be made again, and describes faces: it has no place in a backup of the iPhone.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = gallery
        try excluded.setResourceValues(values)
        analyzer = try FaceGroupAnalyzer(workingDirectory: gallery)
        // In the same folder tree, but outside the one that belongs to iOS.
        analyzedFile = directory.appending(path: "analyzed.json")
        if let data = try? Data(contentsOf: analyzedFile),
           let saved = try? JSONDecoder().decode(Set<String>.self, from: data)
        {
            analyzed = saved
        }
    }

    /// Looks for the faces of a few photos.
    func add(_ pictures: [Picture]) async throws {
        let folder = URL.temporaryDirectory.appending(path: "people-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var assets: [MediaIntelligenceImageAsset] = []
        for (index, picture) in pictures.enumerated() {
            guard let thumbnail = picture.thumbnail else { continue }
            let url = folder.appending(path: "\(index)")
            try thumbnail.write(to: url)
            assets.append(MediaIntelligenceImageAsset(id: .init(picture.photoID), kind: .url(url)))
        }
        do {
            try await insert(assets)
        } catch {
            try Task.checkCancellation()
            // One unreadable image fails the whole batch. Without it, the others go through.
            var failures = 0
            for asset in assets {
                do {
                    try await insert([asset])
                } catch {
                    try Task.checkCancellation()
                    failures += 1
                }
            }
            // Not a matter of images: this device cannot do it, or not now.
            if failures == assets.count { throw error }
        }
        analyzed.formUnion(pictures.map(\.photoID))
        try save()
    }

    private func insert(_ assets: [MediaIntelligenceImageAsset]) async throws {
        guard !assets.isEmpty else { return }
        for try await _ in try await analyzer.insertOrUpdateAssets(assets) {}
    }

    func remove(_ photoIDs: Set<String>) async throws {
        guard !photoIDs.isEmpty else { return }
        try await analyzer.deleteAssets(photoIDs.map { MediaIntelligenceImageAsset.ID($0) })
        analyzed.subtract(photoIDs)
        try save()
    }

    /// Every face, in groups that are up to date.
    func faces() async throws -> [GroupedFace] {
        if await analyzer.state != .ready { try await analyzer.update() }
        var faces: [GroupedFace] = []
        for try await (entityID, members) in analyzer.allFacesByEntityID {
            faces += members.map { GroupedFace($0, in: entityID) }
        }
        return faces
    }

    private func save() throws {
        try JSONEncoder().encode(analyzed).write(to: analyzedFile, options: .atomic)
    }
}
#endif
