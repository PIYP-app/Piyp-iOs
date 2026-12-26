import Photos
import PiypCore
import UniformTypeIdentifiers

/// Copies original files out of the photo library, downloading them from iCloud when the iPhone
/// only keeps a light version.
enum AssetExporter {
    struct ExportError: LocalizedError {
        let errorDescription: String? = "Cette photo n'a pas de fichier exportable."
    }

    /// The untouched originals (including the video of a Live Photo and the RAW file), then the
    /// edited version if there is one.
    private static let originals: [PHAssetResourceType] = [.photo, .video, .alternatePhoto, .pairedVideo]
    private static let edits: [PHAssetResourceType] = [.fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo]

    /// Exports one file at a time, so that a long video and its edit never sit on disk together.
    @concurrent
    static func forEachFile(
        of asset: PHAsset, in folder: URL, _ body: (BackupFile, _ position: Int, _ count: Int) async throws -> Void
    ) async throws {
        let resources = PHAssetResource.assetResources(for: asset)
            .filter { originals.contains($0.type) || edits.contains($0.type) }
        guard let first = resources.first(where: { originals.contains($0.type) }) ?? resources.first else {
            throw ExportError()
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let date = asset.creationDate ?? Date(timeIntervalSince1970: 0)
        for (position, resource) in resources.enumerated() {
            try Task.checkCancellation()
            let isEdited = edits.contains(resource.type)
            let url = folder.appending(path: "\(position)")
            try await write(resource, to: url)

            // iOS names every edited file "FullSizeRender", so use the name of the original.
            let stem = (first.originalFilename as NSString).deletingPathExtension
            let pathExtension = (resource.originalFilename as NSString).pathExtension
            let name = isEdited ? "\(stem).\(pathExtension)" : resource.originalFilename
            let file = BackupFile(
                localURL: url,
                name: BackupNaming.fileName(
                    originalName: name, date: date, isEdited: isEdited, sha256: try ContentHash.sha256(of: url)),
                folder: BackupNaming.folder(for: date),
                mimeType: UTType(resource.uniformTypeIdentifier)?.preferredMIMEType ?? "application/octet-stream",
                size: Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0))
            try await body(file, position, resources.count)
            try FileManager.default.removeItem(at: url)
        }
    }

    /// The photo or video as it looks in the library, with its edits, under its original name.
    @concurrent
    static func exportCurrentVersion(of asset: PHAsset, to folder: URL) async throws -> URL {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferred: [PHAssetResourceType] = asset.mediaType == .video
            ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
        guard let resource = preferred.lazy.compactMap({ type in resources.first { $0.type == type } }).first else {
            throw ExportError()
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: resource.originalFilename)
        try await write(resource, to: url)
        return url
    }

    private static func write(_ resource: PHAssetResource, to url: URL) async throws {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
    }
}
