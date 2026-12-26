import ImageIO
import MapKit
import Photos
import PiypCore
import SwiftUI

struct PhotoInformationView: View {
    /// What the camera recorded, read from the file itself.
    private struct Camera {
        var model: String?
        var settings: String
    }

    let item: PhotoItem
    let remote: RemoteLibrary
    @State private var camera: Camera?

    var body: some View {
        List {
            Section {
                if let date = item.date {
                    LabeledContent("Date", value: date.formatted(date: .long, time: .shortened))
                }
                if let name = fileName {
                    LabeledContent("Fichier", value: name)
                }
                LabeledContent("Dimensions", value: "\(Int(item.pixelSize.width)) × \(Int(item.pixelSize.height))")
                if case .remote = item { LabeledContent("Emplacement", value: "Serveur uniquement") }
            }
            if let camera {
                Section("Appareil") {
                    if let model = camera.model { Text(model) }
                    if !camera.settings.isEmpty { Text(camera.settings).foregroundStyle(.secondary) }
                }
            }
            if let coordinate = item.coordinate {
                Section("Lieu") {
                    Map(
                        initialPosition: .region(
                            MKCoordinateRegion(
                                center: coordinate, latitudinalMeters: 2000, longitudinalMeters: 2000))
                    ) {
                        Marker("", coordinate: coordinate)
                    }
                    .frame(height: 200)
                    .listRowInsets(EdgeInsets())
                }
            }
        }
        .task { camera = await loadCamera() }
    }

    private var fileName: String? {
        switch item {
        case .local(let asset): return PHAssetResource.assetResources(for: asset).first?.originalFilename
        case .remote(let photo): return photo.displayFile?.path.last
        }
    }

    private func imageSource() async -> CGImageSource? {
        switch item {
        case .local(let asset):
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            let data = await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
                PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                    continuation.resume(returning: data)
                }
            }
            return data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
        case .remote(let photo):
            guard let url = try? await remote.original(of: photo) else { return nil }
            return CGImageSourceCreateWithURL(url as CFURL, nil)
        }
    }

    private func loadCamera() async -> Camera? {
        guard !item.isVideo, let source = await imageSource(),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]

        var settings: [String] = []
        if let focal = exif?[kCGImagePropertyExifFocalLenIn35mmFilm] as? Int { settings.append("\(focal) mm") }
        if let aperture = exif?[kCGImagePropertyExifFNumber] as? Double {
            settings.append("ƒ/\(aperture.formatted(.number.precision(.fractionLength(0...1))))")
        }
        if let exposure = exif?[kCGImagePropertyExifExposureTime] as? Double, exposure > 0 {
            settings.append(exposure < 1 ? "1/\(Int((1 / exposure).rounded())) s" : "\(exposure.formatted()) s")
        }
        if let iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { settings.append("ISO \(iso)") }

        let model = tiff?[kCGImagePropertyTIFFModel] as? String
        guard model != nil || !settings.isEmpty else { return nil }
        return Camera(model: model, settings: settings.joined(separator: "  "))
    }
}
