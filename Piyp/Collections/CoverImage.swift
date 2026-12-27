import Photos
import SwiftUI

/// The square picture of a collection. Never downloads an original.
struct CoverImage: View {
    let item: PhotoItem?
    var symbol = "photo.on.rectangle"
    @Environment(RemoteLibrary.self) private var remote
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: symbol).font(.title2).foregroundStyle(.secondary)
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .accessibilityHidden(true)
            .task(id: item?.id) {
                let image = await load()
                if !Task.isCancelled { self.image = image }
            }
    }

    private func load() async -> UIImage? {
        switch item {
        case nil: return nil
        case .remote(let photo): return await remote.thumbnail(for: photo, reads: false)
        case .local(let asset):
            let options = PHImageRequestOptions()
            // Calls back only once.
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            return await withCheckedContinuation { continuation in
                PHImageManager.default().requestImage(
                    for: asset, targetSize: CGSize(width: 480, height: 480), contentMode: .aspectFill, options: options
                ) { image, _ in continuation.resume(returning: image) }
            }
        }
    }
}
