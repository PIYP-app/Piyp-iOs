import PiypCore
import SwiftUI

struct LibraryView: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(RemoteLibrary.self) private var remote
    @Environment(BackupEngine.self) private var backup
    @Environment(BackupSettings.self) private var settings
    @State private var isConnecting = false
    @State private var isAddingFolder = false
    /// The selected photos, or nil outside of a selection.
    @State private var selection: [PhotoReference]?
    @State private var isChoosingAlbum = false

    var body: some View {
        NavigationStack {
            Group {
                if library.isLoading {
                    ProgressView()
                } else if library.timeline.months.isEmpty {
                    empty
                } else {
                    PhotoGrid(
                        timeline: library.timeline, version: library.version, backedUp: backup.backedUp,
                        remote: remote, selection: $selection)
                        .ignoresSafeArea()
                        .toolbar { SelectionToolbar(selection: $selection) { addButton } }
                }
            }
            .navigationTitle(selection?.selectionTitle ?? "Photos")
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $isConnecting) { ConnectionView() }
        .sheet(isPresented: $isAddingFolder) { SourceFolderView() }
        .sheet(isPresented: $isChoosingAlbum, onDismiss: { selection = nil }) {
            AlbumPicker(photos: selection ?? [])
        }
    }

    private var addButton: some View {
        Button("Ajouter à un album", systemImage: "rectangle.stack.badge.plus") { isChoosingAlbum = true }
            .disabled(selection?.isEmpty ?? true)
    }

    /// Offers what would bring photos here.
    @ViewBuilder
    private var empty: some View {
        if remote.isSyncing, settings.isConfigured {
            ProgressView("Lecture du stockage…")
        } else {
            ContentUnavailableView {
                Label("Aucune photo", systemImage: "photo.on.rectangle.angled")
            } description: {
                if let message = remote.message {
                    Text(message)
                } else if !settings.isConfigured {
                    Text("Connecte ton kDrive, affiche les photos de cet iPhone, ou les deux.")
                } else if settings.sourceFolders.isEmpty {
                    Text("Choisis le dossier de ton stockage qui contient tes photos.")
                }
            } actions: {
                if settings.isConfigured {
                    Button("Ajouter un dossier") { isAddingFolder = true }
                        .buttonStyle(.glassProminent)
                } else {
                    Button("Connecter un stockage") { isConnecting = true }
                        .buttonStyle(.glassProminent)
                }
                PhotoAccessButton()
            }
        }
    }
}

/// Shown only while the app cannot read the photos of the iPhone.
struct PhotoAccessButton: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.openURL) private var openURL

    var body: some View {
        if library.access != .granted {
            Button("Afficher les photos de cet iPhone") {
                if library.access == .denied {
                    // iOS only asks once.
                    openURL(URL(string: UIApplication.openSettingsURLString)!)
                } else {
                    Task { await library.requestAccess() }
                }
            }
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
    /// Nil opens the photos, anything else selects them.
    var selection: Binding<[PhotoReference]?> = .constant(nil)
    @Environment(CollectionStore.self) private var collections

    func makeUIViewController(context: Context) -> PhotoGridViewController {
        PhotoGridViewController(remote: remote, collections: collections)
    }

    func updateUIViewController(_ controller: PhotoGridViewController, context: Context) {
        controller.onSelectionChange = { photos in
            // The last taps may arrive after the end of the selection.
            if selection.wrappedValue != nil { selection.wrappedValue = photos }
        }
        controller.update(
            timeline: timeline, version: version, backedUp: backedUp, favorites: collections.favoriteIdentifiers,
            isSelecting: selection.wrappedValue != nil)
    }
}
