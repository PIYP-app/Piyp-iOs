import PiypCore
import SwiftUI

/// Puts photos in albums, or takes them out. A tick shows the albums that have all of them.
struct AlbumPicker: View {
    let photos: [PhotoReference]
    @Environment(CollectionStore.self) private var collections
    @Environment(\.dismiss) private var dismiss
    @State private var isNaming = false

    var body: some View {
        NavigationStack {
            List {
                Button("Nouvel album", systemImage: "plus") { isNaming = true }
                ForEach(collections.albums) { album in row(album) }
            }
            .navigationTitle(photos.count == 1 ? "Ajouter à un album" : "Ajouter \(photos.count.formatted()) photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Terminé") { dismiss() } }
            }
            .albumNameAlert("Nouvel album", action: "Créer", isPresented: $isNaming) { name in
                collections.createAlbum(named: name, with: photos)
            }
        }
    }

    private func row(_ album: CollectionStore.Album) -> some View {
        let isInside = collections.contains(photos, in: album)
        return Button {
            if isInside {
                collections.remove(photos, from: album.id)
            } else {
                collections.add(photos, to: album.id)
            }
        } label: {
            HStack(spacing: 12) {
                CoverImage(item: collections.cover(of: .album(album.id))).frame(width: 48)
                VStack(alignment: .leading) {
                    Text(album.name)
                    Text(album.positions.count.formatted()).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if isInside { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isInside ? .isSelected : [])
    }
}

extension View {
    /// Asks for the name of an album.
    func albumNameAlert(
        _ title: String, action: String, name: String = "", isPresented: Binding<Bool>,
        onConfirm: @escaping (String) -> Void
    ) -> some View {
        modifier(AlbumNameAlert(title: title, action: action, initialName: name, isPresented: isPresented, onConfirm: onConfirm))
    }
}

private struct AlbumNameAlert: ViewModifier {
    let title: String
    let action: String
    let initialName: String
    @Binding var isPresented: Bool
    let onConfirm: (String) -> Void
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { if isPresented { name = initialName } }
            .alert(title, isPresented: $isPresented) {
                TextField("Nom de l'album", text: $name)
                Button(action) { onConfirm(name) }
                Button("Annuler", role: .cancel) {}
            }
    }
}
