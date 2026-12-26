// Writes photos with dates and places for the simulator, whose library may be empty.
// Usage: swift Scripts/make-sample-photos.swift <folder>
import AppKit
import ImageIO
import UniformTypeIdentifiers

let folder = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

/// Latitude and longitude, all north and east.
let places = [(48.857, 2.352), (45.764, 4.836), (46.204, 6.143), (43.296, 5.370)]

/// All the places share this time zone. The photos only say so through the time of the satellites.
func formatter(_ format: String, zone: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: zone)
    formatter.dateFormat = format
    return formatter
}
let localTime = formatter("yyyy:MM:dd HH:mm:ss", zone: "Europe/Paris")
let satelliteDate = formatter("yyyy:MM:dd", zone: "GMT")
let satelliteTime = formatter("HH:mm:ss", zone: "GMT")

for number in 0..<24 {
    let isPortrait = number % 3 == 0
    let (width, height) = isPortrait ? (1200, 1600) : (1600, 1200)
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let hue = CGFloat(number) / 24
    let colors = [
        NSColor(hue: hue, saturation: 0.7, brightness: 0.9, alpha: 1).cgColor,
        NSColor(hue: (hue + 0.15).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.5, alpha: 1).cgColor,
    ]
    let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
    context.setFillColor(NSColor(white: 1, alpha: 0.85).cgColor)
    context.fillEllipse(in: CGRect(x: width / 2 - 200, y: height / 2 - 200, width: 400, height: 400))

    let date = String(format: "2026:%02d:%02d 1%d:30:00", 12 - number / 6, 25 - number % 6 * 3, number % 10)
    let place = places[number % places.count]
    let properties: [CFString: Any] = [
        kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifDateTimeOriginal: date, kCGImagePropertyExifFNumber: 1.8,
            kCGImagePropertyExifExposureTime: 0.008, kCGImagePropertyExifISOSpeedRatings: [100],
        ],
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "iPhone 17"],
        kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitude: place.0 + Double(number) / 1000, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: place.1, kCGImagePropertyGPSLongitudeRef: "E",
            kCGImagePropertyGPSDateStamp: satelliteDate.string(from: localTime.date(from: date)!),
            kCGImagePropertyGPSTimeStamp: satelliteTime.string(from: localTime.date(from: date)!),
        ],
    ]
    let url = folder.appending(path: String(format: "IMG_%04d.JPG", number + 1))
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
    precondition(CGImageDestinationFinalize(destination))
}
