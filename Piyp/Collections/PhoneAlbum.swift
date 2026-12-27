import Photos

/// An album made in the Photos app of Apple.
struct PhoneAlbum: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// Of its photos in the library, newest first.
    let positions: [Int]

    /// The ones that have photos, by name.
    @concurrent
    static func all(in index: CollectionIndex) async -> [PhoneAlbum] {
        guard PhotoLibrary.isReadable else { return [] }
        var albums: [PhoneAlbum] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            .enumerateObjects { collection, _, _ in
                var positions: [Int] = []
                PHAsset.fetchAssets(in: collection, options: nil).enumerateObjects { asset, _, _ in
                    if let position = index.position(ofIdentifier: asset.localIdentifier) { positions.append(position) }
                }
                guard !positions.isEmpty else { return }
                albums.append(
                    PhoneAlbum(
                        id: collection.localIdentifier, name: collection.localizedTitle ?? "Sans titre",
                        positions: positions.sorted()))
            }
        return albums.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
