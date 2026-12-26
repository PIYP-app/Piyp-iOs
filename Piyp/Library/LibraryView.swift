import SwiftUI

struct LibraryView: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(RemoteLibrary.self) private var remote
    @Environment(BackupEngine.self) private var backup

    var body: some View {
        NavigationStack {
            Group {
                if library.access == .denied {
                    PhotoAccessView()
                } else if library.isLoading {
                    ProgressView()
                } else if library.timeline.months.isEmpty {
                    ContentUnavailableView("Aucune photo", systemImage: "photo.on.rectangle.angled")
                } else {
                    PhotoGrid(
                        timeline: library.timeline, version: library.version, backedUp: backup.backedUp,
                        remote: remote)
                        .ignoresSafeArea()
                }
            }
            .navigationTitle("Photos")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// `UICollectionView` rather than `LazyVGrid`: it recycles its cells and prefetches thumbnails,
/// which is what keeps scrolling smooth with tens of thousands of photos.
struct PhotoGrid: UIViewControllerRepresentable {
    let timeline: PhotoTimeline
    let version: Int
    let backedUp: [String: Double]
    let remote: RemoteLibrary

    func makeUIViewController(context: Context) -> PhotoGridViewController {
        PhotoGridViewController(remote: remote)
    }

    func updateUIViewController(_ controller: PhotoGridViewController, context: Context) {
        controller.update(timeline: timeline, version: version, backedUp: backedUp)
    }
}
