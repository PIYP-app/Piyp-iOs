import ImageIO
import Photos
import PiypCore
import UIKit
import UniformTypeIdentifiers

/// Copies original files out of the photo library, downloading them from iCloud when the iPhone
/// only keeps a light version.
enum AssetExporter {
    struct ExportError: LocalizedError {
        let errorDescription: String? = "Cette photo n'a pas de fichier exportable."
    }

    /// The untouched originals (including the video of a Live Photo and the RAW file), and the
    /// edited version if there is one. Other resources only matter to Apple's Photos app.
    private static func role(of type: PHAssetResourceType) -> RemotePhoto.File.Role? {
        switch type {
        case .photo, .video: .original
        case .alternatePhoto: .raw
        case .pairedVideo: .pairedVideo
        case .fullSizePhoto, .fullSizeVideo: .edited
        case .fullSizePairedVideo: .editedPairedVideo
        default: nil
        }
    }

    /// Exports one file at a time, so that a long video and its edit never sit on disk together.
    @concurrent
    static func forEachFile(
        of asset: PHAsset, in folder: URL, 
        _ body: (BackupFile, RemotePhoto.File.Role, _ position: Int, _ count: Int) async throws -> Void
    ) async throws {
        let resources = PHAssetResource.assetResources(for: asset)
            .compactMap { resource in role(of: resource.type).map { (resource, $0) } }
        guard let first = (resources.first { $0.1 == .original } ?? resources.first)?.0 else {
            throw ExportError()
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let date = asset.creationDate ?? Date(timeIntervalSince1970: 0)
        for (position, (resource, role)) in resources.enumerated() {
            try Task.checkCancellation()
            let isEdited = role == .edited || role == .editedPairedVideo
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
            try await body(file, role, position, resources.count)
            try FileManager.default.removeItem(at: url)
        }
    }

    /// A small version for the index on the server, about 20 KB. Nil if Photos cannot make one.
    static func thumbnail(of asset: PHAsset) async -> Data? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = true
        // Sharp on a grid of three columns.
        let shortSide = min(asset.pixelWidth, asset.pixelHeight)
        let scale = min(1, 400 / CGFloat(max(shortSide, 1)))
        let size = CGSize(width: CGFloat(asset.pixelWidth) * scale, height: CGFloat(asset.pixelHeight) * scale)
        let image = await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            // With this delivery mode, the handler is called exactly once.
            PHImageManager.default().requestImage(
                for: asset, targetSize: size, contentMode: .aspectFit, options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
        guard let image = image?.cgImage else { return nil }
        return encode(image, as: .heic) ?? encode(image, as: .jpeg)
    }

    private static func encode(_ image: CGImage, as type: UTType) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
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
