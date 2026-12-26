import AVFoundation
import ImageIO
import PiypCore
import UniformTypeIdentifiers

/// Learns from the file itself what a folder listing does not say, and makes its thumbnail.
enum PhotoReader {
    @concurrent
    static func read(image url: URL, for photo: RemotePhoto) async -> RemoteCatalog.NewPhoto {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else {
            // Not readable as an image. Listing it anyway avoids downloading it again each time.
            return RemoteCatalog.NewPhoto(photo: photo, thumbnail: nil)
        }
        // Orientations 5 to 8 are turned by a quarter.
        let isTurned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        let date = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap {
            CaptureDate.fromEXIF(
                $0, fraction: exif?[kCGImagePropertyExifSubsecTimeOriginal] as? String,
                offset: exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String,
                satelliteDate: gps?[kCGImagePropertyGPSDateStamp] as? String,
                satelliteTime: gps?[kCGImagePropertyGPSTimeStamp] as? String)
        }
        func degrees(_ value: CFString, _ reference: CFString, negative: String) -> Double? {
            guard let degrees = gps?[value] as? Double else { return nil }
            return gps?[reference] as? String == negative ? -degrees : degrees
        }

        let described = RemotePhoto(
            id: photo.id, date: date ?? photo.date, kind: photo.kind,
            width: isTurned ? height : width, height: isTurned ? width : height, duration: 0,
            latitude: degrees(kCGImagePropertyGPSLatitude, kCGImagePropertyGPSLatitudeRef, negative: "S"),
            longitude: degrees(kCGImagePropertyGPSLongitude, kCGImagePropertyGPSLongitudeRef, negative: "W"),
            files: photo.files)

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Thumbnail.longSide(width: width, height: height),
        ]
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        return RemoteCatalog.NewPhoto(photo: described, thumbnail: await Thumbnail.encode(image))
    }

    @concurrent
    static func read(video asset: AVURLAsset, for photo: RemotePhoto) async throws -> RemoteCatalog.NewPhoto {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            return RemoteCatalog.NewPhoto(photo: photo, thumbnail: nil)
        }
        let (naturalSize, transform) = try await track.load(.naturalSize, .preferredTransform)
        let size = naturalSize.applying(transform)
        let (width, height) = (Int(abs(size.width)), Int(abs(size.height)))
        let (duration, metadata) = try await asset.load(.duration, .metadata)

        let dateItem = AVMetadataItem.metadataItems(
            from: metadata, filteredByIdentifier: .quickTimeMetadataCreationDate).first
        let date = try await dateItem?.load(.dateValue)
        let place = AVMetadataItem.metadataItems(
            from: metadata, filteredByIdentifier: .quickTimeMetadataLocationISO6709).first
        // For example "+48.8570+002.3520+035.000/".
        let numbers = try await place?.load(.stringValue)?
            .matches(of: #/[+-][0-9]+(?:\.[0-9]+)?/#).compactMap { Double($0.output) } ?? []

        let described = RemotePhoto(
            id: photo.id, date: date ?? photo.date, kind: .video, width: width, height: height,
            duration: duration.seconds.isFinite ? duration.seconds : 0,
            latitude: numbers.count >= 2 ? numbers[0] : nil, longitude: numbers.count >= 2 ? numbers[1] : nil,
            files: photo.files)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let side = Thumbnail.longSide(width: width, height: height)
        generator.maximumSize = CGSize(width: side, height: side)
        let image = try await generator.image(at: .zero).image
        return RemoteCatalog.NewPhoto(photo: described, thumbnail: await Thumbnail.encode(image))
    }
}

/// The small images kept next to the index of the server, about 20 KB each.
enum Thumbnail {
    /// Sharp on a grid of three columns.
    private static let shortSide = 400.0

    /// Length of the long side once the short one is reduced. Bounded for panoramas.
    static func longSide(width: Int, height: Int) -> Int {
        let (short, long) = (Double(max(min(width, height), 1)), Double(max(width, height, 1)))
        return Int(min(long, long * shortSide / short, shortSide * 4).rounded())
    }

    /// The HEIC encoder blocks its thread while other threads work for it. Several encodings on the
    /// threads of Swift concurrency can take all of them and wait forever, hence one at a time here.
    private static let queue = DispatchQueue(label: "app.piyp.ios.thumbnails", qos: .userInitiated)

    static func encode(_ image: CGImage?) async -> Data? {
        guard let image else { return nil }
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: encode(image, as: .heic) ?? encode(image, as: .jpeg))
            }
        }
    }

    private static func encode(_ image: CGImage, as type: UTType) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
