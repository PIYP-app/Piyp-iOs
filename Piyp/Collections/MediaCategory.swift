import Photos
import PiypCore

/// Kinds of photos and videos that the app sorts by itself.
enum MediaCategory: String, CaseIterable, Identifiable {
    case videos, selfies, livePhotos, portraits, panoramas, slowMotion, timelapses, screenshots, raw

    var id: Self { self }

    var title: String {
        switch self {
        case .videos: "Vidéos"
        case .selfies: "Selfies"
        case .livePhotos: "Live Photos"
        case .portraits: "Portraits"
        case .panoramas: "Panoramas"
        case .slowMotion: "Ralentis"
        case .timelapses: "Accélérés"
        case .screenshots: "Captures d'écran"
        case .raw: "RAW"
        }
    }

    var symbol: String {
        switch self {
        case .videos: "video"
        case .selfies: "person.crop.square"
        case .livePhotos: "livephoto"
        case .portraits: "cube"
        case .panoramas: "pano"
        case .slowMotion: "slowmo"
        case .timelapses: "timelapse"
        case .screenshots: "camera.viewfinder"
        case .raw: "r.square"
        }
    }

    /// The trait that a photo of the server has, for the ones its index does not say otherwise.
    private var trait: RemotePhoto.Trait? {
        switch self {
        case .selfies: .selfie
        case .portraits: .portrait
        case .panoramas: .panorama
        case .slowMotion: .slowMotion
        case .timelapses: .timelapse
        case .screenshots: .screenshot
        case .videos, .livePhotos, .raw: nil
        }
    }

    func contains(_ photo: RemotePhoto) -> Bool {
        switch self {
        case .videos: photo.kind == .video
        case .livePhotos: photo.kind == .livePhoto
        case .raw: photo.files.contains { $0.role == .raw }
        default: trait.map(photo.has) ?? false
        }
    }

    /// Selfies and RAW files are not a property of the asset, but the content of an album of iOS.
    func contains(_ asset: PHAsset) -> Bool {
        switch self {
        case .videos: asset.mediaType == .video
        case .livePhotos: asset.mediaSubtypes.contains(.photoLive)
        case .portraits: asset.mediaSubtypes.contains(.photoDepthEffect)
        case .panoramas: asset.mediaSubtypes.contains(.photoPanorama)
        case .slowMotion: asset.mediaSubtypes.contains(.videoHighFrameRate)
        case .timelapses: asset.mediaSubtypes.contains(.videoTimelapse)
        case .screenshots: asset.mediaSubtypes.contains(.photoScreenshot)
        case .selfies, .raw: false
        }
    }

    var systemAlbum: PHAssetCollectionSubtype? {
        switch self {
        case .selfies: .smartAlbumSelfPortraits
        case .raw: .smartAlbumRAW
        default: nil
        }
    }

    /// Only call it with access to the photos of the iPhone.
    static func assets(
        in album: PHAssetCollectionSubtype, options: PHFetchOptions? = nil
    ) -> PHFetchResult<PHAsset>? {
        PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: album, options: nil).firstObject
            .map { PHAsset.fetchAssets(in: $0, options: options) }
    }
}

extension PHAsset {
    /// What the index of the server keeps, to sort the photo once it has left the iPhone.
    var traits: Set<RemotePhoto.Trait> {
        var traits: Set<RemotePhoto.Trait> = []
        if mediaSubtypes.contains(.photoDepthEffect) { traits.insert(.portrait) }
        if mediaSubtypes.contains(.photoPanorama) { traits.insert(.panorama) }
        if mediaSubtypes.contains(.photoScreenshot) { traits.insert(.screenshot) }
        if mediaSubtypes.contains(.videoHighFrameRate) { traits.insert(.slowMotion) }
        if mediaSubtypes.contains(.videoTimelapse) { traits.insert(.timelapse) }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localIdentifier == %@", localIdentifier)
        if let selfies = MediaCategory.assets(in: .smartAlbumSelfPortraits, options: options), selfies.count > 0 {
            traits.insert(.selfie)
        }
        return traits
    }
}
