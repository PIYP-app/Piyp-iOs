import AVFoundation
import CryptoKit
import Observation
import PiypCore
import UIKit

/// The photos on the server, read a little at a time: the list first, thumbnails when they come on
/// screen, an original when it is opened.
///
/// Photos that Piyp did not send have no thumbnail yet. It is made the first time the photo is
/// needed, then stored on the server so that this happens only once.
@MainActor
@Observable
final class RemoteLibrary: BackgroundWork {
    private enum PreparationError: LocalizedError {
        case cellular
        case tooManyFailures(String)
        case unknownFolders(String)

        var errorDescription: String? {
            switch self {
            case .cellular: "En pause : pas de Wi-Fi."
            case .tooManyFailures(let message): "Trop d'échecs à la suite. \(message)"
            case .unknownFolders(let message): "Impossible de lire les photos déjà sur le stockage. \(message)"
            }
        }
    }

    private struct CachedScan: Codable {
        let folders: [RemotePath]
        let photos: [RemotePhoto]
    }

    private nonisolated static let maximumOriginalsSize = 1_000_000_000
    private static let parallelPreparations = 3
    private static let maximumConsecutiveFailures = 10
    private static let scanInterval: TimeInterval = 15 * 60

    private(set) var photos: [RemotePhoto] = []
    var isSyncing: Bool { syncing != nil }
    /// Why the last sync or preparation stopped, if it failed.
    private(set) var message: String?
    /// Photos whose thumbnail has not been made yet.
    private(set) var unreadCount = 0

    // Progress of `start()`.
    private(set) var pendingCount = 0
    private(set) var completedCount = 0
    private(set) var isSuccessful = false

    private let directory: URL
    private let cacheDirectory: URL
    private let sourceFolders: @MainActor () -> [RemotePath]
    private let allowsCellular: @MainActor () -> Bool
    private let makeStore: @MainActor () -> (any RemoteStore)?

    private var syncing: Task<Void, Never>?
    private var store: (any RemoteStore)?
    private var catalog: RemoteCatalog?
    private var listed: [RemotePhoto] = []
    private var scan = CachedScan(folders: [], photos: [])
    private var lastScan = Date.distantPast
    private var unread: [RemotePhoto] = []
    /// Read, but not stored on the server yet.
    private var prepared: [String: RemoteCatalog.NewPhoto] = [:]
    private var preparing: [String: Task<RemoteCatalog.NewPhoto, any Error>] = [:]
    private var downloads: [String: Task<URL, any Error>] = [:]
    private var run: Task<Void, Never>?
    private let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 600
        return cache
    }()

    init(
        directory: URL, cacheDirectory: URL, sourceFolders: @escaping @MainActor () -> [RemotePath] = { [] },
        allowsCellular: @escaping @MainActor () -> Bool = { true },
        makeStore: @escaping @MainActor () -> (any RemoteStore)?
    ) {
        self.directory = directory
        self.cacheDirectory = cacheDirectory
        self.sourceFolders = sourceFolders
        self.allowsCellular = allowsCellular
        self.makeStore = makeStore
        NetworkStatus.start()
    }

    // MARK: - Listing

    /// Shows what is already known, then asks the server for what is new.
    /// - Parameter rescans: lists the folders again even if that was done a moment ago.
    func refresh(rescans: Bool = false) async {
        while let syncing {
            await syncing.value
            if !rescans { return }
        }
        let task = Task {
            await sync(rescans: rescans)
            // Before the task ends, so that those who wait for it never see it again.
            syncing = nil
        }
        syncing = task
        await task.value
    }

    private func sync(rescans: Bool) async {
        do {
            guard let catalog = try openCatalog(), let store else { return }
            if photos.isEmpty {
                listed = await catalog.cachedPhotos()
                loadLocalState()
                await merge()
            }
            listed = try await catalog.sync()
            let folders = sourceFolders()
            if folders != scan.folders || rescans || lastScan.timeIntervalSinceNow < -Self.scanInterval {
                scan = CachedScan(folders: folders, photos: try await ExistingPhotos.scan(folders, on: store))
                lastScan = .now
                try? JSONEncoder().encode(scan).write(to: localFile("scan.json"), options: .atomic)
            }
            await merge()
            if !isRunning { message = nil }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Files that were on the server before Piyp, by size, to avoid sending a photo again.
    func existingFiles() async throws -> [Int64: [RemotePath]] {
        let folders = sourceFolders()
        guard !folders.isEmpty else { return [:] }
        if folders != scan.folders { await refresh(rescans: true) }
        // Without the list, the backup would send again what is already there.
        guard folders == scan.folders else { throw PreparationError.unknownFolders(message ?? "") }
        return ExistingPhotos.filesBySize(scan.photos)
    }

    private func merge() async {
        let (catalog, scanned) = (listed + prepared.values.map(\.photo), scan.photos)
        let result = await Self.merge(catalog: catalog, scanned: scanned)
        photos = result.photos
        unread = result.unread
        unreadCount = unread.count
    }

    @concurrent
    private nonisolated static func merge(
        catalog: [RemotePhoto], scanned: [RemotePhoto]
    ) async -> (photos: [RemotePhoto], unread: [RemotePhoto]) {
        ExistingPhotos.merge(catalog: catalog, scanned: scanned)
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

    private func reset() {
        stop()
        store = nil
        catalog = nil
        (listed, unread, photos) = ([], [], [])
        scan = CachedScan(folders: [], photos: [])
        lastScan = .distantPast
        prepared = [:]
        unreadCount = 0
        message = nil
        images.removeAllObjects()
    }

    private func loadLocalState() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: localFile("scan.json")),
           let saved = try? decoder.decode(CachedScan.self, from: data), saved.folders == sourceFolders()
        {
            scan = saved
        }
        if let data = try? Data(contentsOf: localFile("prepared.json")),
           let saved = try? decoder.decode([RemoteCatalog.NewPhoto].self, from: data)
        {
            prepared = Dictionary(saved.map { ($0.photo.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// Keeps the thumbnails that are not on the server yet. To call when the app leaves the screen.
    func saveLocalState() {
        guard store != nil else { return }
        try? JSONEncoder().encode(Array(prepared.values)).write(to: localFile("prepared.json"), options: .atomic)
    }

    private func localFile(_ name: String) -> URL {
        let folder = directory.appending(path: "Remote/\(store.map(Self.folderName) ?? "none")")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: name)
    }

    private static func folderName(for store: any RemoteStore) -> String {
        SHA256.hash(data: Data(store.destinationID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Thumbnails

    /// A thumbnail that is already in memory, to show it without a flash.
    func cachedThumbnail(for photo: RemotePhoto) -> UIImage? {
        images.object(forKey: photo.id as NSString)
    }

    /// Nil when the photo has no thumbnail or when the server cannot be reached.
    /// - Parameter reads: downloads the photo to make its thumbnail, if nobody has done it yet.
    ///   Cancel the task when the photo leaves the screen.
    func thumbnail(for photo: RemotePhoto, reads: Bool = true) async -> UIImage? {
        if let image = cachedThumbnail(for: photo) { return image }
        var data = prepared[photo.id]?.thumbnail
        if data == nil, prepared[photo.id] == nil, let catalog {
            if await catalog.contains(photo.id) {
                data = try? await catalog.thumbnail(for: photo.id)
            } else if reads, photo.isExisting {
                // Photos that only fly past during a fast scroll are not worth a download.
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return nil }
                data = try? await prepare(photo).thumbnail
                await storePrepared(atLeast: RemoteCatalog.segmentSize)
            }
        }
        guard let data, let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        images.setObject(image, forKey: photo.id as NSString)
        return image
    }

    /// Runs of photos that have a thumbnail, spread over the whole library. Neighbours are read from the
    /// server together, so this costs few requests.
    func thumbnailSample(runs: Int = 10, of length: Int = 32) -> [RemotePhoto] {
        let unread = Set(unread.map(\.id))
        let photos = photos.filter { $0.kind != .video && !unread.contains($0.id) }
        guard photos.count > runs * length else { return photos }
        return (0..<runs).flatMap { run in
            let start = run * (photos.count - length) / max(runs - 1, 1)
            return photos[start..<(start + length)]
        }
    }

    /// The encoded thumbnail, if it has already been made.
    func thumbnailData(for photo: RemotePhoto) async throws -> Data? {
        if let photo = prepared[photo.id] { return photo.thumbnail }
        return try await catalog?.thumbnail(for: photo.id)
    }

    /// Reads a photo for the first time.
    private func prepare(_ photo: RemotePhoto) async throws -> RemoteCatalog.NewPhoto {
        if let result = prepared[photo.id] { return result }
        if let task = preparing[photo.id] { return try await task.value }
        guard let store, let file = photo.displayFile else { throw CocoaError(.fileNoSuchFile) }
        let task = Task {
            if photo.kind == .video {
                // Without partial reads, a thumbnail would cost the whole video.
                guard try await store.supportsPartialReads(of: file.path) else {
                    return RemoteCatalog.NewPhoto(photo: photo, thumbnail: nil)
                }
                let video = RemoteVideo(file: file, store: store)
                defer { withExtendedLifetime(video) {} }
                do {
                    return try await PhotoReader.read(video: video.asset, for: photo)
                } catch let error as AVError where error.code != .unknown {
                    // A format that iOS cannot play.
                    return RemoteCatalog.NewPhoto(photo: photo, thumbnail: nil)
                }
            }
            let url = URL.temporaryDirectory.appending(path: "read-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: url) }
            try await store.download(file.path, to: url)
            return await PhotoReader.read(image: url, for: photo)
        }
        preparing[photo.id] = task
        defer { preparing[photo.id] = nil }
        let result = try await task.value
        // The account may have changed in the meantime.
        if store.destinationID == self.store?.destinationID { prepared[photo.id] = result }
        return result
    }

    /// Moves the new thumbnails to the server once there are enough of them to fill a file.
    private func storePrepared(atLeast count: Int) async {
        guard prepared.count >= max(count, 1), let store, let catalog else { return }
        let batch = prepared.values
            .sorted { ($0.photo.date ?? .distantPast) > ($1.photo.date ?? .distantPast) }
            .prefix(RemoteCatalog.segmentSize)
        for item in batch { prepared[item.photo.id] = nil }
        do {
            try await RemoteCatalog.publish(Array(batch), to: store)
            listed = try await catalog.sync()
        } catch {
            // Kept for the next time. Storing one twice is harmless.
            for item in batch { prepared[item.photo.id] = item }
        }
        saveLocalState()
    }

    // MARK: - Reading everything in advance

    var isRunning: Bool { run != nil }

    var progress: Double {
        pendingCount == 0 ? 0 : Double(completedCount) / Double(pendingCount)
    }

    /// Reads every photo that has no thumbnail yet, newest first.
    func start() {
        guard run == nil else { return }
        message = nil
        isSuccessful = false
        (pendingCount, completedCount) = (unread.count, 0)
        run = Task {
            await refresh()
            pendingCount = unread.count
            do {
                try await readAll(unread)
                isSuccessful = true
            } catch is CancellationError {
                message = nil
            } catch {
                message = error.localizedDescription
            }
            // A new task, because this one may have been cancelled.
            await Task { while !prepared.isEmpty, await storedOneMore() {} }.value
            await merge()
            run = nil
        }
    }

    func stop() { run?.cancel() }

    func waitUntilFinished() async { await run?.value }

    /// False when nothing could be stored, for example without a network.
    private func storedOneMore() async -> Bool {
        let before = prepared.count
        await storePrepared(atLeast: 1)
        return prepared.count < before
    }

    private func readAll(_ photos: [RemotePhoto]) async throws {
        var remaining = photos.makeIterator()
        var consecutiveFailures = 0
        try await withThrowingTaskGroup(of: (any Error)?.self) { group in
            @MainActor func startNext() throws {
                guard let photo = remaining.next() else { return }
                try Task.checkCancellation()
                if !allowsCellular(), NetworkStatus.isCellular { throw PreparationError.cellular }
                group.addTask {
                    do {
                        _ = try await self.prepare(photo)
                        return nil
                    } catch {
                        return error
                    }
                }
            }
            for _ in 0..<Self.parallelPreparations { try startNext() }
            while let error = try await group.next() {
                if let error {
                    if (error as? RemoteStoreError)?.stopsBackup == true { throw error }
                    consecutiveFailures += 1
                    if consecutiveFailures >= Self.maximumConsecutiveFailures {
                        throw PreparationError.tooManyFailures(error.localizedDescription)
                    }
                } else {
                    consecutiveFailures = 0
                }
                completedCount += 1
                await storePrepared(atLeast: RemoteCatalog.segmentSize)
                try startNext()
            }
        }
    }

    // MARK: - Originals

    /// Downloads the file to show, unless it is still in the cache.
    func original(of photo: RemotePhoto) async throws -> URL {
        guard let file = photo.displayFile, let store else { throw CocoaError(.fileNoSuchFile) }
        // Files from different folders often share a name, and one may be replaced by another.
        let key = SHA256.hash(data: Data("\(file.path.base.rawValue)/\(photo.id)/\(file.size)".utf8))
            .prefix(8).map { String(format: "%02x", $0) }.joined()
        let folder = cacheDirectory.appending(path: "Originals/\(Self.folderName(for: store))/\(key)")
        let url = folder.appending(path: file.path.name)
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { return url }

        if let download = downloads[key] { return try await download.value }
        let download = Task {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await store.download(file.path, to: url)
            return url
        }
        downloads[key] = download
        defer { downloads[key] = nil }
        return try await download.value
    }

    /// Downloads the file to show, without keeping it in the cache.
    func download(_ photo: RemotePhoto, to url: URL) async throws {
        guard let file = photo.displayFile, let store else { throw CocoaError(.fileNoSuchFile) }
        try await store.download(file.path, to: url)
    }

    /// Streams the video when the server allows it, or downloads it first. The second value has to
    /// be kept during playback.
    func video(for photo: RemotePhoto) async throws -> (AVURLAsset, RemoteVideo?) {
        guard let file = photo.displayFile, let store else { throw CocoaError(.fileNoSuchFile) }
        if try await store.supportsPartialReads(of: file.path) {
            let video = RemoteVideo(file: file, store: store)
            return (video.asset, video)
        }
        return (AVURLAsset(url: try await original(of: photo)), nil)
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
}
