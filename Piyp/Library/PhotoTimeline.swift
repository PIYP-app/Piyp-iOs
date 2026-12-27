import Photos
import PiypCore

/// A photo on this iPhone, or one that is only on the server.
enum PhotoItem: Identifiable {
    case local(PHAsset)
    case remote(RemotePhoto)

    var id: String {
        switch self {
        case .local(let asset): asset.localIdentifier
        case .remote(let photo): photo.id
        }
    }

    var date: Date? {
        switch self {
        case .local(let asset): asset.creationDate
        case .remote(let photo): photo.date
        }
    }

    var isVideo: Bool {
        switch self {
        case .local(let asset): asset.mediaType == .video
        case .remote(let photo): photo.kind == .video
        }
    }

    var duration: TimeInterval {
        switch self {
        case .local(let asset): asset.duration
        case .remote(let photo): photo.duration
        }
    }

    var pixelSize: CGSize {
        switch self {
        case .local(let asset): CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
        case .remote(let photo): CGSize(width: photo.width, height: photo.height)
        }
    }

    /// What an album keeps to find this photo again.
    var reference: PhotoReference {
        PhotoReference(id: id, date: date, width: Int(pixelSize.width), height: Int(pixelSize.height))
    }

    var coordinate: CLLocationCoordinate2D? {
        switch self {
        case .local(let asset):
            asset.location?.coordinate
        case .remote(let photo):
            if let latitude = photo.latitude, let longitude = photo.longitude {
                CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            } else {
                nil
            }
        }
    }
}

/// Every photo once, newest first, grouped by month. Photos that are both on the iPhone and on the
/// server appear as local ones.
struct PhotoTimeline: @unchecked Sendable {
    struct Month {
        let date: Date
        var range: Range<Int>
    }

    /// Two photos with the same time and dimensions are the same one, which recognises a photo that
    /// was given a new identifier by a new iPhone.
    struct Fingerprint: Hashable {
        let milliseconds: Int
        let width: Int
        let height: Int

        init?(date: Date?, width: Int, height: Int) {
            // The dimensions are unknown until the photo has been read once.
            guard let date, width > 0 else { return nil }
            milliseconds = Int((date.timeIntervalSince1970 * 1000).rounded())
            self.width = width
            self.height = height
        }
    }

    static let empty = PhotoTimeline(assets: PHFetchResult<PHAsset>(), remote: [], slots: [], months: [])

    /// `PHFetchResult` is immutable and loads its objects on demand, which keeps very large
    /// libraries cheap.
    let assets: PHFetchResult<PHAsset>
    /// Everything on the server, including the photos hidden behind their local version.
    let remote: [RemotePhoto]
    /// One number per displayed photo: an index in `assets`, or `-1 - index` in `remote`.
    private let slots: [Int]
    let months: [Month]

    var count: Int { slots.count }

    func item(at index: Int) -> PhotoItem {
        let slot = slots[index]
        return slot >= 0 ? .local(assets.object(at: slot)) : .remote(remote[-1 - slot])
    }

    /// Finds a photo again, even if it has since been removed from the iPhone and is now remote.
    func index(of item: PhotoItem) -> Int? {
        if case .local(let asset) = item {
            let index = assets.index(of: asset)
            if index != NSNotFound { return slots.firstIndex(of: index) }
        }
        guard let index = remote.firstIndex(where: { $0.id == item.id }) else { return nil }
        return slots.firstIndex(of: -1 - index)
    }

    func index(at indexPath: IndexPath) -> Int {
        months[indexPath.section].range.lowerBound + indexPath.item
    }

    func indexPath(for index: Int) -> IndexPath? {
        guard let section = months.firstIndex(where: { $0.range.contains(index) }) else { return nil }
        return IndexPath(item: index - months[section].range.lowerBound, section: section)
    }

    static var fetchOptions: PHFetchOptions {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return options
    }

    /// Merges two lists that are both sorted, newest first. It reads every asset, so it runs off
    /// the main thread.
    @concurrent
    static func make(assets: PHFetchResult<PHAsset>, remote: [RemotePhoto]) async -> PhotoTimeline {
        var dates: [Date] = []
        dates.reserveCapacity(assets.count)
        var identifiers: Set<String> = []
        var fingerprints: Set<Fingerprint> = []
        assets.enumerateObjects { asset, _, _ in
            dates.append(asset.creationDate ?? .distantPast)
            guard !remote.isEmpty else { return }
            identifiers.insert(asset.localIdentifier)
            if let fingerprint = Fingerprint(
                date: asset.creationDate, width: asset.pixelWidth, height: asset.pixelHeight)
            {
                fingerprints.insert(fingerprint)
            }
        }

        var slots: [Int] = []
        slots.reserveCapacity(dates.count)
        var months: [Month] = []
        var current: DateInterval?
        let calendar = Calendar.current
        func append(_ slot: Int, _ date: Date) {
            // `DateInterval` includes its end, which belongs to the next month.
            if let interval = current, date >= interval.start, date < interval.end {
                months[months.count - 1].range = months[months.count - 1].range.lowerBound..<(slots.count + 1)
            } else {
                current = calendar.dateInterval(of: .month, for: date)
                months.append(Month(date: date, range: slots.count..<(slots.count + 1)))
            }
            slots.append(slot)
        }

        var next = 0
        for (index, photo) in remote.enumerated() {
            if identifiers.contains(photo.id) { continue }
            if let fingerprint = Fingerprint(date: photo.date, width: photo.width, height: photo.height) {
                // Also skips a photo saved from two iPhones.
                guard fingerprints.insert(fingerprint).inserted else { continue }
            }
            let date = photo.date ?? .distantPast
            while next < dates.count, dates[next] >= date {
                append(next, dates[next])
                next += 1
            }
            append(-1 - index, date)
        }
        while next < dates.count {
            append(next, dates[next])
            next += 1
        }
        return PhotoTimeline(assets: assets, remote: remote, slots: slots, months: months)
    }

    /// The part of this timeline made of the given photos.
    func subset(withIdentifiers identifiers: [String]) async -> PhotoTimeline {
        let identifiers = Set(identifiers)
        return await Self.make(
            assets: PhotoLibrary.isReadable
                ? PHAsset.fetchAssets(withLocalIdentifiers: Array(identifiers), options: Self.fetchOptions)
                : PHFetchResult<PHAsset>(),
            remote: remote.filter { identifiers.contains($0.id) })
    }
}
