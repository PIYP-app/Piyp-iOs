// Temporary: measures what Vision finds in thumbnails. Never merged.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

struct Sighting: Codable { let kind: String; let confidence: Float; let box: [Double]; let print: String?; let tight: String? }
struct Row: Codable { let set: String; let id: String; let file: String; let width: Int; let height: Int; let sightings: [Sighting]; let labels: [String: Float] }

let shortSide = Double(CommandLine.arguments[1])!
let list = CommandLine.arguments[2]  // set \t id \t path
let output = CommandLine.arguments[3]

func thumbnail(_ url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let (w, h) = (Double(image.width), Double(image.height))
    let long = min(max(w, h), max(w, h) * shortSide / min(w, h))
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: Int(long)]
    guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, small, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
    CGImageDestinationFinalize(destination)
    return CGImageSourceCreateWithData(data, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
}

func crop(_ image: CGImage, _ b: CGRect, square: Bool) -> CGImage? {
    let (w, h) = (Double(image.width), Double(image.height))
    var r = CGRect(x: b.minX * w, y: b.minY * h, width: b.width * w, height: b.height * h)
    if square { let s = max(r.width, r.height); r = CGRect(x: r.midX - s / 2, y: r.midY - s / 2, width: s, height: s) }
    return image.cropping(to: r.integral)
}

func featurePrint(_ image: CGImage?) async -> String? {
    guard let image else { return nil }
    var request = GenerateImageFeaturePrintRequest()
    request.cropAndScaleAction = .scaleToFit
    return try? await request.perform(on: image).data.base64EncodedString()
}

FileManager.default.createFile(atPath: output, contents: nil)
let handle = FileHandle(forWritingAtPath: output)!
let start = Date()
var count = 0
print(GenerateImageFeaturePrintRequest().revision, RecognizeAnimalsRequest().revision, RecognizeAnimalsRequest().supportedAnimals)
for line in try String(contentsOfFile: list, encoding: .utf8).split(separator: "\n") {
    let parts = line.split(separator: "\t").map(String.init)
    guard let image = thumbnail(URL(filePath: parts[2])) else { continue }
    var sightings: [Sighting] = []
    do {
        for found in try await RecognizeAnimalsRequest().perform(on: image) {
            let c = found.boundingBox.cgRect
            let b = CGRect(x: c.minX, y: 1 - c.maxY, width: c.width, height: c.height)
            sightings.append(Sighting(
                kind: found.labels.first?.identifier ?? "?", confidence: found.labels.first?.confidence ?? 0,
                box: [b.minX, b.minY, b.width, b.height],
                print: parts[0] == "coco" ? nil : await featurePrint(crop(image, b, square: true)),
                tight: parts[0] == "coco" ? nil : await featurePrint(crop(image, b, square: false))))
        }
    } catch { print("failed", parts[2], error) }
    var labels: [String: Float] = [:]
    if parts[0] == "coco", let all = try? await ClassifyImageRequest().perform(on: image) {
        for l in all where l.confidence > 0.1 { labels[l.identifier] = l.confidence }
    }
    let row = Row(set: parts[0], id: parts[1], file: URL(filePath: parts[2]).lastPathComponent, width: image.width, height: image.height, sightings: sightings, labels: labels)
    handle.write(try JSONEncoder().encode(row)); handle.write(Data("\n".utf8))
    count += 1
    if count % 250 == 0 { print(count, Date().timeIntervalSince(start)) }
}
print("done", count, Date().timeIntervalSince(start))
