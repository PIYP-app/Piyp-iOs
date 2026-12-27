import PiypCore
import SwiftUI

/// The photos of a collection. An album can also be changed from here.
struct CollectionDetailView: View {
    let source: CollectionStore.Source
    @Environment(CollectionStore.self) private var collections
    @Environment(RemoteLibrary.self) private var remote
    @Environment(BackupEngine.self) private var backup
    @Environment(PlaceNames.self) private var places
    @Environment(\.dismiss) private var dismiss
    @State private var timeline: PhotoTimeline?
    @State private var version = 0
    @State private var selection: [PhotoReference]?
    @State private var isAddingPhotos = false
    @State private var isChoosingAlbum = false
    @State private var isRenaming = false
    @State private var isConfirmingDeletion = false

    var body: some View {
        Group {
            if let timeline {
                if timeline.count == 0 {
                    empty
                } else {
                    PhotoGrid(
                        timeline: timeline, version: version, backedUp: backup.backedUp, remote: remote,
                        selection: $selection)
                        .ignoresSafeArea()
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(selection?.selectionTitle ?? title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(selection != nil)
        .toolbar {
            if let timeline, timeline.count > 0 {
                SelectionToolbar(selection: $selection) { selectionAction }
            }
            if let album, selection == nil {
                ToolbarItem(placement: .primaryAction) { menu(album) }
            }
        }
        .task(id: collections.version) {
            let timeline = await collections.photos(of: source)
            guard !Task.isCancelled else { return }
            self.timeline = timeline
            version += 1
            if timeline.count == 0 { selection = nil }
        }
        .sheet(isPresented: $isAddingPhotos) {
            PhotoPicker { photos in
                if let album { collections.add(photos, to: album.id) }
            }
        }
        .sheet(isPresented: $isChoosingAlbum, onDismiss: { selection = nil }) {
            AlbumPicker(photos: selection ?? [])
        }
        .albumNameAlert("Renommer l'album", action: "Renommer", name: title, isPresented: $isRenaming) { name in
            if let album { collections.renameAlbum(album.id, to: name) }
        }
        .alert("Supprimer l'album « \(title) » ?", isPresented: $isConfirmingDeletion) {
            Button("Supprimer l'album", role: .destructive) {
                if let album { collections.deleteAlbum(album.id) }
                dismiss()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Ses photos restent dans ta photothèque.")
        }
    }

    private var album: CollectionStore.Album? {
        if case .album(let id) = source { collections.album(id) } else { nil }
    }

    private var title: String {
        switch source {
        case .album: album?.name ?? ""
        case .favorites: "Favoris"
        case .category(let category): category.title
        case .trip(let id): collections.trip(id).flatMap { places.name(at: $0.coordinate) } ?? "Voyage"
        case .phoneAlbum(let id): collections.phoneAlbum(id)?.name ?? ""
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Aucune photo", systemImage: "photo.on.rectangle")
        } actions: {
            if album != nil {
                Button("Ajouter des photos") { isAddingPhotos = true }.buttonStyle(.glassProminent)
            }
        }
    }

    private func menu(_ album: CollectionStore.Album) -> some View {
        Menu("Options de l'album", systemImage: "ellipsis") {
            Button("Ajouter des photos", systemImage: "plus") { isAddingPhotos = true }
            Button("Renommer", systemImage: "pencil") { isRenaming = true }
            Button("Supprimer l'album", systemImage: "trash", role: .destructive) { isConfirmingDeletion = true }
        }
    }

    @ViewBuilder
    private var selectionAction: some View {
        if let album {
            Button("Retirer de l'album") {
                collections.remove(selection ?? [], from: album.id)
                selection = nil
            }
            .disabled(selection?.isEmpty ?? true)
        } else {
            Button("Ajouter à un album", systemImage: "rectangle.stack.badge.plus") { isChoosingAlbum = true }
                .disabled(selection?.isEmpty ?? true)
        }
    }
}

/// The whole library, to choose what goes in an album.
private struct PhotoPicker: View {
    let onPick: ([PhotoReference]) -> Void
    @Environment(PhotoLibrary.self) private var library
    @Environment(RemoteLibrary.self) private var remote
    @Environment(BackupEngine.self) private var backup
    @Environment(\.dismiss) private var dismiss
    @State private var selection: [PhotoReference]? = []

    var body: some View {
        NavigationStack {
            PhotoGrid(
                timeline: library.timeline, version: library.version, backedUp: backup.backedUp, remote: remote,
                selection: $selection)
                .ignoresSafeArea()
                .navigationTitle((selection ?? []).selectionTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annuler", role: .cancel) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Ajouter") {
                            onPick(selection ?? [])
                            dismiss()
                        }
                        .disabled(selection?.isEmpty ?? true)
                    }
                }
        }
    }
}
