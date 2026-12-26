import ImageIO
import MapKit
import Photos
import SwiftUI

struct PhotoInformationView: View {
    /// What the camera recorded, read from the file itself.
    private struct Camera {
        var model: String?
        var settings: String
    }

    let asset: PHAsset
    @State private var camera: Camera?

    var body: some View {
        List {
            Section {
                if let date = asset.creationDate {
                    LabeledContent("Date", value: date.formatted(date: .long, time: .shortened))
                }
                if let name = PHAssetResource.assetResources(for: asset).first?.originalFilename {
                    LabeledContent("Fichier", value: name)
                }
                LabeledContent("Dimensions", value: "\(asset.pixelWidth) × \(asset.pixelHeight)")
            }
            if let camera {
                Section("Appareil") {
                    if let model = camera.model { Text(model) }
                    if !camera.settings.isEmpty { Text(camera.settings).foregroundStyle(.secondary) }
                }
            }
            if let coordinate = asset.location?.coordinate {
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

    private func loadCamera() async -> Camera? {
        guard asset.mediaType == .image else { return nil }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        let data = await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
        guard let data,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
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
