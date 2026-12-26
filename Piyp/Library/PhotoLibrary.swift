import Observation
import Photos
import PiypCore

/// Everything the app shows: the photos of the iPhone, kept up to date with changes made by the
/// camera or other apps, and the ones that are only on the server.
@MainActor
@Observable
final class PhotoLibrary: NSObject, PHPhotoLibraryChangeObserver {
    enum Access { case unknown, granted, denied }

    private(set) var access = Access.unknown
    private(set) var timeline = PhotoTimeline.empty
    private(set) var isLoading = true
    /// Counts the reloads, so that views can compare timelines cheaply.
    private(set) var version = 0

    private var assets = PHFetchResult<PHAsset>()
    private var remote: [RemotePhoto] = []
    private var lastRequest = 0

    func start() async {
        guard access != .granted else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            access = .denied
            return
        }
        access = .granted
        PHPhotoLibrary.shared().register(self)
        assets = PHAsset.fetchAssets(with: PhotoTimeline.fetchOptions)
        await rebuild()
    }

    func show(remote photos: [RemotePhoto]) async {
        guard photos != remote else { return }
        remote = photos
        if access == .granted { await rebuild() }
    }

    nonisolated func photoLibraryDidChange(_ change: PHChange) {
        Task { @MainActor in
            guard let details = change.changeDetails(for: assets) else { return }
            assets = details.fetchResultAfterChanges
            await rebuild()
        }
    }

    private func rebuild() async {
        lastRequest += 1
        let request = lastRequest
        let timeline = await PhotoTimeline.make(assets: assets, remote: remote)
        // Several changes may overlap. Only the last one counts.
        guard request == lastRequest else { return }
        self.timeline = timeline
        version += 1
        isLoading = false
    }
}
