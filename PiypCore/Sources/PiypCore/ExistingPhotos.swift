import Foundation

/// Photos that were on the server before Piyp. They are found by listing folders, which gives no
/// more than names, sizes and modification dates. The rest is learned when each one is first read,
/// and then kept in the `RemoteCatalog` like for any other photo.
public enum ExistingPhotos {
    static let identifierPrefix = "file:"

    static func identifier(for path: RemotePath) -> String {
        identifierPrefix + path.components.joined(separator: "/")
    }

    private static let imageExtensions: Set = [
        "jpg", "jpeg", "heic", "heif", "png", "gif", "webp", "avif", "tif", "tiff", "dng",
    ]
    private static let videoExtensions: Set = ["mov", "mp4", "m4v"]
    private static let parallelListings = 6
    /// The video of a Live Photo lasts three seconds. A larger one next to a photo of the same
    /// name is a video of its own.
    private static let maximumPairedVideoSize: Int64 = 12_000_000

    // MARK: - Listing

    /// Lists the photos in these folders and everything below them, newest first.
    public static func scan(_ folders: [RemotePath], on store: any RemoteStore) async throws -> [RemotePhoto] {
        var photos: [RemotePhoto] = []
        var seen: Set<RemotePath> = [.server(store.backupFolder)]
        var waiting = folders.filter { seen.insert($0).inserted }

        try await withThrowingTaskGroup(of: (RemotePath, [RemoteEntry]).self) { group in
            func startNext() {
                guard let folder = waiting.popLast() else { return }
                group.addTask {
                    do {
                        return (folder, try await store.contents(of: folder))
                    } catch RemoteStoreError.accessDenied {
                        // One private subfolder must not hide all the others.
                        return (folder, [])
                    }
                }
            }
            var running = min(parallelListings, waiting.count)
            for _ in 0..<running { startNext() }
            while let (folder, entries) = try await group.next() {
                running -= 1
                photos += Self.photos(in: folder, entries: entries)
                for entry in entries where entry.isFolder && !entry.name.hasPrefix(".") {
                    let subfolder = folder.appending(entry.name)
                    if seen.insert(subfolder).inserted { waiting.append(subfolder) }
                }
                while running < parallelListings, !waiting.isEmpty {
                    startNext()
                    running += 1
                }
            }
        }
        return sorted(photos)
    }

    static func photos(
        in folder: RemotePath, entries: [RemoteEntry], timeZone: TimeZone = .current
    ) -> [RemotePhoto] {
        let files = entries.filter { !$0.isFolder && !$0.name.hasPrefix(".") && ($0.size ?? 0) > 0 }
        func stem(_ name: String) -> String { (name as NSString).deletingPathExtension }
        func pathExtension(_ name: String) -> String { (name as NSString).pathExtension.lowercased() }

        let pairedVideos = Dictionary(
            files.filter { pathExtension($0.name) == "mov" && $0.size! <= maximumPairedVideoSize }
                .map { (stem($0.name), $0) },
            uniquingKeysWith: { first, _ in first })
        var used: Set<String> = []
        var photos: [RemotePhoto] = []

        func add(_ file: RemoteEntry, kind: RemotePhoto.Kind, pairedVideo: RemoteEntry? = nil) {
            let path = folder.appending(file.name)
            var parts = [RemotePhoto.File(role: .original, path: path, size: file.size!)]
            if let pairedVideo {
                parts.append(.init(role: .pairedVideo, path: folder.appending(pairedVideo.name), size: pairedVideo.size!))
            }
            photos.append(
                RemotePhoto(
                    id: identifier(for: path),
                    date: CaptureDate.fromFileName(file.name, timeZone: timeZone) ?? file.modified,
                    kind: kind, width: 0, height: 0, duration: 0, latitude: nil, longitude: nil, files: parts))
        }

        for file in files where imageExtensions.contains(pathExtension(file.name)) {
            let video = ["heic", "jpg", "jpeg"].contains(pathExtension(file.name)) ? pairedVideos[stem(file.name)] : nil
            // A HEIC and its JPEG copy can share a name. Only one of them gets the video.
            let isFree = video.map { used.insert($0.name).inserted } ?? false
            add(file, kind: isFree ? .livePhoto : .photo, pairedVideo: isFree ? video : nil)
        }
        for file in files where videoExtensions.contains(pathExtension(file.name)) && !used.contains(file.name) {
            add(file, kind: .video)
        }
        return photos
    }

    // MARK: - Merging

    /// Combines what the index knows with what the folders contain.
    /// - Returns: every photo, newest first, and the ones that still have to be read once.
    public static func merge(
        catalog: [RemotePhoto], scanned: [RemotePhoto]
    ) -> (photos: [RemotePhoto], unread: [RemotePhoto]) {
        var photos: [RemotePhoto] = []
        var known: [String: RemotePhoto] = [:]
        var savedPaths: Set<RemotePath> = []
        for photo in catalog {
            if photo.isExisting {
                known[photo.id] = photo
            } else {
                photos.append(photo)
                savedPaths.formUnion(photo.files.map(\.path))
            }
        }
        var unread: [RemotePhoto] = []
        for photo in scanned {
            // A photo of the iPhone that was found here, and so was not sent a second time.
            if let path = photo.displayFile?.path, savedPaths.contains(path) { continue }
            // Another size means that the file was replaced.
            if let known = known[photo.id], known.displayFile?.size == photo.displayFile?.size {
                photos.append(known)
            } else {
                photos.append(photo)
                unread.append(photo)
            }
        }
        return (sorted(photos), unread)
    }

    static func sorted(_ photos: [RemotePhoto]) -> [RemotePhoto] {
        photos.sorted { ($0.date ?? .distantPast, $0.id) > ($1.date ?? .distantPast, $1.id) }
    }

    // MARK: - Duplicates

    /// Files by size, to look for copies.
    public static func filesBySize(_ photos: [RemotePhoto]) -> [Int64: [RemotePath]] {
        var result: [Int64: [RemotePath]] = [:]
        for file in photos.flatMap(\.files) { result[file.size, default: []].append(file.path) }
        return result
    }

    /// Finds an exact copy of a local file. WebDAV gives no checksum, so the few files that have
    /// the same size are downloaded and compared.
    public static func copy(
        of file: URL, size: Int64, among files: [Int64: [RemotePath]], on store: any RemoteStore
    ) async throws -> RemotePath? {
        guard let candidates = files[size] else { return nil }
        let hash = try ContentHash.sha256(of: file)
        for candidate in candidates {
            let copy = URL.temporaryDirectory.appending(path: "compare-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: copy) }
            do {
                try await store.download(candidate, to: copy)
            } catch RemoteStoreError.server(status: 404) {
                // Deleted since the folder was listed.
                continue
            }
            if try ContentHash.sha256(of: copy) == hash { return candidate }
        }
        return nil
    }
}
