import Observation
import Photos

/// A list of assets, newest first, with the position of each month in it.
struct PhotoTimeline: @unchecked Sendable {
    struct Month {
        let date: Date
        var range: Range<Int>
    }

    static let empty = PhotoTimeline(assets: PHFetchResult<PHAsset>(), months: [])

    /// `PHFetchResult` is immutable and loads its objects on demand, which keeps very large
    /// libraries cheap.
    let assets: PHFetchResult<PHAsset>
    let months: [Month]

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

    /// Reads the date of every asset, so it runs off the main thread.
    @concurrent
    static func make(from assets: PHFetchResult<PHAsset>) async -> PhotoTimeline {
        let calendar = Calendar.current
        var months: [Month] = []
        var current: DateInterval?
        assets.enumerateObjects { asset, index, _ in
            let date = asset.creationDate ?? .distantPast
            // `DateInterval` includes its end, which belongs to the next month.
            if let interval = current, date >= interval.start, date < interval.end {
                months[months.count - 1].range = months[months.count - 1].range.lowerBound..<(index + 1)
            } else {
                current = calendar.dateInterval(of: .month, for: date)
                months.append(Month(date: date, range: index..<(index + 1)))
            }
        }
        return PhotoTimeline(assets: assets, months: months)
    }

    @concurrent
    static func make(withIdentifiers identifiers: [String]) async -> PhotoTimeline {
        await make(from: PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: fetchOptions))
    }
}

/// The photo library of the iPhone, kept up to date with changes made by the camera or other apps.
@MainActor
@Observable
final class PhotoLibrary: NSObject, PHPhotoLibraryChangeObserver {
    enum Access { case unknown, granted, denied }

    private(set) var access = Access.unknown
    private(set) var timeline = PhotoTimeline.empty
    private(set) var isLoading = true
    /// Counts the reloads, so that views can compare timelines cheaply.
    private(set) var version = 0

    func start() async {
        guard access != .granted else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            access = .denied
            return
        }
        access = .granted
        PHPhotoLibrary.shared().register(self)
        await show(PHAsset.fetchAssets(with: PhotoTimeline.fetchOptions))
    }

    nonisolated func photoLibraryDidChange(_ change: PHChange) {
        Task { @MainActor in
            guard let details = change.changeDetails(for: timeline.assets) else { return }
            await show(details.fetchResultAfterChanges)
        }
    }

    private func show(_ assets: PHFetchResult<PHAsset>) async {
        timeline = await PhotoTimeline.make(from: assets)
        version += 1
        isLoading = false
    }
}
