import AVFoundation
import PiypCore
import UniformTypeIdentifiers

/// A video on the server, read in pieces while it plays. AVFoundation cannot sign in to a WebDAV
/// server by itself, so it asks this object for the bytes.
final class RemoteVideo: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private static let pieceSize: Int64 = 2 << 20

    /// Keep the `RemoteVideo` for as long as the asset is used: the asset does not retain it.
    let asset: AVURLAsset
    private let file: RemotePhoto.File
    private let store: any RemoteStore
    /// Only touched on `queue`.
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private let queue = DispatchQueue(label: "app.piyp.ios.remote-video")

    init(file: RemotePhoto.File, store: any RemoteStore) {
        self.file = file
        self.store = store
        // A scheme that AVFoundation does not know, so that it calls the delegate.
        var components = URLComponents()
        components.scheme = "piyp-remote"
        components.host = "video"
        components.path = "/" + file.path.name
        asset = AVURLAsset(url: components.url!)
        super.init()
        asset.resourceLoader.setDelegate(self, queue: queue)
    }

    func resourceLoader(
        _ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
    ) -> Bool {
        if let information = request.contentInformationRequest {
            let pathExtension = (file.path.name as NSString).pathExtension
            information.contentType = (UTType(filenameExtension: pathExtension) ?? .movie).identifier
            information.contentLength = file.size
            information.isByteRangeAccessSupported = true
        }
        guard let data = request.dataRequest else {
            request.finishLoading()
            return true
        }

        let end = data.requestsAllDataToEndOfResource
            ? file.size : min(file.size, data.requestedOffset + Int64(data.requestedLength))
        nonisolated(unsafe) let pending = request
        nonisolated(unsafe) let output = data
        let key = ObjectIdentifier(request)
        tasks[key] = Task { [file, store, queue] in
            do {
                var offset = output.requestedOffset
                while offset < end {
                    let piece = offset..<min(end, offset + Self.pieceSize)
                    let bytes = try await store.read(file.path, range: piece)
                    try Task.checkCancellation()
                    output.respond(with: bytes)
                    offset = piece.upperBound
                }
                pending.finishLoading()
            } catch {
                if !Task.isCancelled { pending.finishLoading(with: error) }
            }
            queue.async { self.tasks[key] = nil }
        }
        return true
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        tasks.removeValue(forKey: ObjectIdentifier(request))?.cancel()
    }
}
