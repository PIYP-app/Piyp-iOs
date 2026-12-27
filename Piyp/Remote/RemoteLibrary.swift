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

    enum DeletionError: LocalizedError {
        case backupRunning
        case disconnected

        var errorDescription: String? {
            switch self {
            case .backupRunning: "Une sauvegarde est en cours. Attends la fin, ou arrête-la, pour supprimer du stockage."
            case .disconnected: "Aucun stockage n'est connecté."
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

    /// Photos deleted from the server that can still be restored, as of the last `loadTrash()`.
    private(set) var trash: [RemoteTrash.Item] = []
    /// Has to know which photos leave the server.
    weak var backup: BackupEngine?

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
    /// Being deleted, and so already hidden.
    private var deleting: Set<String> = []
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
                saveScan()
            }
            await merge()
            if !isRunning { message = nil }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Files that were on the server before Piyp, by size, to avoid sending a photo again.
    func existingFiles() async throws -> [Int64: [RemotePath]] {
        // One of them may be on its way to the trash.
        while let syncing { await syncing.value }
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
        photos = result.photos.filter { !deleting.contains($0.id) }
        unread = result.unread.filter { !deleting.contains($0.id) }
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
        (deleting, trash) = ([], [])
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

    private func saveScan() {
        try? JSONEncoder().encode(scan).write(to: localFile("scan.json"), options: .atomic)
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
        let photos = readPhotos.filter { $0.kind != .video }
        guard photos.count > runs * length else { return photos }
        return (0..<runs).flatMap { run in
            let start = run * (photos.count - length) / max(runs - 1, 1)
            return photos[start..<(start + length)]
        }
    }

    /// Photos whose thumbnail has been made, or could not be.
    var readPhotos: [RemotePhoto] {
        let unread = Set(unread.map(\.id))
        return photos.filter { !unread.contains($0.id) }
    }

    /// Tells one storage from another. Nil when none is connected.
    var storageName: String? { store.map(Self.folderName) }

    /// The encoded thumbnail, if it has already been made.
    /// - Parameter usesNetwork: when false, only looks on this iPhone.
    func thumbnailData(for photo: RemotePhoto, usesNetwork: Bool = true) async throws -> Data? {
        if let photo = prepared[photo.id] { return photo.thumbnail }
        return try await catalog?.thumbnail(for: photo.id, usesNetwork: usesNetwork)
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

    // MARK: - Trash

    /// Moves a photo to the trash of the server. It disappears at once, and comes back if that fails.
    func delete(_ photo: RemotePhoto) async throws {
        guard let backup else { return try await moveToTrash(photo) }
        guard !backup.isRunning || backup.isRunningByItself else { throw DeletionError.backupRunning }
        // Hidden first, because the backup may take a moment to stop.
        deleting.insert(photo.id)
        photos.removeAll { $0.id == photo.id }
        try await backup.interrupted { try await moveToTrash(photo) }
    }

    private func moveToTrash(_ photo: RemotePhoto) async throws {
        deleting.insert(photo.id)
        photos.removeAll { $0.id == photo.id }
        do {
            try await exclusively { store, catalog in
                let entries = try await self.entries(deletedWith: photo, in: catalog)
                let ids = Set(entries.map(\.photo.id))
                try await self.backup?.forget(Array(ids), destination: store.destinationID)
                try await RemoteTrash(store: store).add(entries)

                guard store.destinationID == self.store?.destinationID else { return }
                self.scan = CachedScan(
                    folders: self.scan.folders, photos: self.scan.photos.filter { !$0.sharesFile(with: photo) })
                self.saveScan()
                for id in ids { self.prepared[id] = nil }
                self.saveLocalState()
                self.listed.removeAll { ids.contains($0.id) }
                if let listed = try? await catalog.sync() { self.listed = listed }
            }
        } catch {
            deleting.remove(photo.id)
            await merge()
            throw error
        }
        deleting.remove(photo.id)
        await merge()
    }

    /// The photo, and the other entries that use the same files, for example from an older iPhone.
    private func entries(
        deletedWith photo: RemotePhoto, in catalog: RemoteCatalog
    ) async throws -> [RemoteCatalog.NewPhoto] {
        var entries: [RemoteCatalog.NewPhoto] = []
        // The viewer may hold a version from before the photo was read.
        let current = listed.first { $0.id == photo.id } ?? photo
        for entry in [current] + listed.filter({ $0.id != photo.id && $0.sharesFile(with: photo) }) {
            if let prepared = prepared[entry.id] {
                entries.append(prepared)
                continue
            }
            var thumbnail: Data?
            do {
                thumbnail = try await catalog.thumbnail(for: entry.id)
            } catch RemoteStoreError.server(status: 404) {
                // Lost, which is no reason to keep the photo.
            }
            entries.append(RemoteCatalog.NewPhoto(photo: entry, thumbnail: thumbnail))
        }
        return entries
    }

    func loadTrash() async throws {
        trash = try await exclusively { store, _ in
            try await RemoteTrash(store: store).items(known: self.trash)
        }
    }

    func restore(_ item: RemoteTrash.Item) async throws {
        try await exclusively { store, _ in try await RemoteTrash(store: store).restore(item) }
        trash.removeAll { $0.id == item.id }
        await refresh(rescans: true)
    }

    /// Cannot be undone.
    func deleteForGood(_ item: RemoteTrash.Item) async throws {
        try await exclusively { store, _ in try await RemoteTrash(store: store).delete(item) }
        trash.removeAll { $0.id == item.id }
    }

    /// Runs outside of any sync, whose result would otherwise be out of date, and goes on for a
    /// moment if the person leaves the app.
    private func exclusively<Value: Sendable>(
        _ work: @escaping @MainActor (any RemoteStore, RemoteCatalog) async throws -> Value
    ) async throws -> Value {
        while let syncing { await syncing.value }
        let task = Task {
            guard let catalog = try openCatalog(), let store else { throw DeletionError.disconnected }
            let time = BackgroundTime()
            defer { time.end() }
            return try await work(store, catalog)
        }
        syncing = Task {
            _ = await task.result
            syncing = nil
        }
        return try await task.value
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
