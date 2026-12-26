import Observation
import Photos
import PiypCore

/// Everything the app shows: the photos of the iPhone, kept up to date with changes made by the
/// camera or other apps, and the ones that are only on the server.
@MainActor
@Observable
final class PhotoLibrary: NSObject, PHPhotoLibraryChangeObserver {
    enum Access { case unknown, notAsked, granted, denied }

    private(set) var access = Access.unknown
    private(set) var timeline = PhotoTimeline.empty
    private(set) var isLoading = true
    /// Counts the reloads, so that views can compare timelines cheaply.
    private(set) var version = 0

    private let status: @MainActor () -> PHAuthorizationStatus
    private var assets = PHFetchResult<PHAsset>()
    private var remote: [RemotePhoto] = []
    private var lastRequest = 0

    init(status: @escaping @MainActor () -> PHAuthorizationStatus = { PhotoLibrary.systemStatus }) {
        self.status = status
    }

    /// Whether the app may read the photos of the iPhone. Without this check, most calls to PhotoKit
    /// make iOS ask for the access by itself.
    nonisolated static var isReadable: Bool { allowsReading(systemStatus) }

    nonisolated static var systemStatus: PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    private nonisolated static func allowsReading(_ status: PHAuthorizationStatus) -> Bool {
        status == .authorized || status == .limited
    }

    /// Never asks for the access: the app also works with the photos of the server alone.
    func start() async {
        guard access != .granted else { return }
        let status = status()
        if Self.allowsReading(status) {
            access = .granted
            PHPhotoLibrary.shared().register(self)
            assets = PHAsset.fetchAssets(with: PhotoTimeline.fetchOptions)
        } else {
            access = status == .notDetermined ? .notAsked : .denied
        }
        await rebuild()
    }

    func requestAccess() async {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        await start()
    }

    func show(remote photos: [RemotePhoto]) async {
        guard photos != remote else { return }
        remote = photos
        if access != .unknown { await rebuild() }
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
