import CryptoKit
import Observation
import PiypCore
import UIKit

/// Reads the photos saved on the server, a little at a time: the list first, thumbnails when they
/// come on screen, an original when it is opened.
@MainActor
@Observable
final class RemoteLibrary {
    private(set) var photos: [RemotePhoto] = []
    private(set) var isSyncing = false
    /// Why the last sync failed, if it did.
    private(set) var message: String?

    private nonisolated static let maximumOriginalsSize = 1_000_000_000

    private let directory: URL
    private let cacheDirectory: URL
    private let makeStore: @MainActor () -> (any RemoteStore)?
    private var store: (any RemoteStore)?
    private var catalog: RemoteCatalog?
    private var downloads: [String: Task<URL, any Error>] = [:]
    private let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 600
        return cache
    }()

    init(directory: URL, cacheDirectory: URL, makeStore: @escaping @MainActor () -> (any RemoteStore)?) {
        self.directory = directory
        self.cacheDirectory = cacheDirectory
        self.makeStore = makeStore
    }

    /// Shows what is already known, then asks the server for what is new.
    func refresh() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            guard let catalog = try openCatalog() else {
                photos = []
                message = nil
                return
            }
            if photos.isEmpty { photos = await catalog.cachedPhotos() }
            photos = try await catalog.sync()
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    /// To call when the account changes.
    func reset() {
        store = nil
        catalog = nil
        photos = []
        message = nil
        images.removeAllObjects()
    }

    /// A thumbnail that is already in memory, to show it without a flash.
    func cachedThumbnail(for photo: RemotePhoto) -> UIImage? {
        images.object(forKey: photo.id as NSString)
    }

    /// Nil when the photo has no thumbnail or when the server cannot be reached.
    func thumbnail(for photo: RemotePhoto) async -> UIImage? {
        if let image = cachedThumbnail(for: photo) { return image }
        guard let data = try? await catalog?.thumbnail(for: photo.id) else { return nil }
        guard let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        images.setObject(image, forKey: photo.id as NSString)
        return image
    }

    /// Downloads the file to show, unless it is still in the cache.
    func original(of photo: RemotePhoto) async throws -> URL {
        guard let file = photo.displayFile, let name = file.path.last, let store else {
            throw CocoaError(.fileNoSuchFile)
        }
        let folder = cacheDirectory.appending(path: "Originals/\(Self.folderName(for: store))")
        let url = folder.appending(path: name)
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { return url }

        if let download = downloads[name] { return try await download.value }
        let download = Task {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await store.download(file.path, to: url)
            return url
        }
        downloads[name] = download
        defer { downloads[name] = nil }
        return try await download.value
    }

    /// Removes the originals opened the longest ago once they take too much space.
    @concurrent
    nonisolated func trimCache() async {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentAccessDateKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(
            at: cacheDirectory.appending(path: "Originals"), includingPropertiesForKeys: Array(keys))
        else { return }
        let originals = files.allObjects.compactMap { file -> (url: URL, size: Int, date: Date)? in
            guard let url = file as? URL, let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true
            else { return nil }
            return (url, values.fileSize ?? 0, values.contentAccessDate ?? .distantPast)
        }
        var total = 0
        for original in originals.sorted(by: { $0.date > $1.date }) {
            total += original.size
            if total > Self.maximumOriginalsSize { try? FileManager.default.removeItem(at: original.url) }
        }
    }

    private func openCatalog() throws -> RemoteCatalog? {
        guard let store = makeStore() else {
            reset()
            return nil
        }
        if let catalog, store.destinationID == self.store?.destinationID { return catalog }
        reset()
        let folder = Self.folderName(for: store)
        let catalog = try RemoteCatalog(
            store: store, indexDirectory: directory.appending(path: "Index/\(folder)"),
            thumbnailDirectory: cacheDirectory.appending(path: "Thumbnails/\(folder)"))
        self.store = store
        self.catalog = catalog
        return catalog
    }

    private static func folderName(for store: any RemoteStore) -> String {
        SHA256.hash(data: Data(store.destinationID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
