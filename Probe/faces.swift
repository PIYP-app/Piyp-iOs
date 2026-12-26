// Temporary: how small can a face get before FaceGroupAnalyzer misses it or mixes people up?
import Foundation
import ImageIO
import MediaIntelligence
import UniformTypeIdentifiers

let root = URL(filePath: CommandLine.arguments[1])
let work = URL.temporaryDirectory.appending(path: "faces-\(UUID().uuidString)")
let fm = FileManager.default
let (people, perPerson) = (25, 10)
setvbuf(stdout, nil, _IOLBF, 0)
let wanted = Int(CommandLine.arguments[2])!

func load(_ url: URL) -> CGImage {
    CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!
}
/// Puts the picture in the middle of a thumbnail as Piyp makes them, `side` pixels wide.
func write(_ image: CGImage, side: Int, to url: URL, type: UTType, quality: Double) {
    let c = CGContext(data: nil, width: 533, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(CGColor(srgbRed: 0.45, green: 0.5, blue: 0.5, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: 533, height: 400))
    c.interpolationQuality = .high
    c.draw(image, in: CGRect(x: (533 - side) / 2, y: (400 - side) / 2, width: side, height: side))
    let d = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    precondition(CGImageDestinationFinalize(d))
}

let folders = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).map { folder in
    (folder.lastPathComponent, ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension == "jpg" }.sorted { $0.path < $1.path })
}.filter { $0.1.count >= perPerson }.sorted { $0.0 < $1.0 }.prefix(people)
print("people", folders.count, "photos", folders.count * perPerson)

print("side quality | face px | found | groups(>=2) | mixed | precision | recall | seconds")
for (side, type, quality) in [(250, UTType.png, 1.0), (250, .heic, 0.6), (180, .heic, 0.6), (135, .heic, 0.6),
                              (90, .heic, 0.6), (70, .heic, 0.6), (45, .heic, 0.6)] where side == wanted {
    let folder = work.appending(path: "\(side)-\(quality)")
    let gallery = folder.appending(path: "gallery")
    try fm.createDirectory(at: gallery, withIntermediateDirectories: true)
    var owner: [String: String] = [:]
    var assets: [MediaIntelligenceImageAsset] = []
    for (name, files) in folders {
        for file in files.prefix(perPerson) {
            let id = file.lastPathComponent
            let url = folder.appending(path: "\(id).\(type.preferredFilenameExtension!)")
            write(load(file), side: side, to: url, type: type, quality: quality)
            owner[id] = name
            assets.append(MediaIntelligenceImageAsset(id: .init(id), kind: .url(url)))
        }
    }
    do {
        let start = Date.now
        let analyzer = try FaceGroupAnalyzer(workingDirectory: gallery)
        var done = 0
        for try await _ in try await analyzer.insertOrUpdateAssets(assets) {
            done += 1
            if done % 50 == 1 { print("  ", done, Int(Date.now.timeIntervalSince(start)), "s") }
        }
        try await analyzer.update()
        let seconds = Date.now.timeIntervalSince(start)
        // One face per photo: the one in the middle. The others are people in the background.
        var best: [String: (Double, String, Double)] = [:]
        for try await (entity, faces) in analyzer.allFacesByEntityID {
            for face in faces {
                let distance = hypot((face.bounds.midX - 0.5) * 533, (face.bounds.midY - 0.5) * 400)
                let id = face.assetID.rawValue
                if distance < Double(side) / 4, distance < best[id]?.0 ?? .infinity {
                    best[id] = (distance, "\(entity)", face.bounds.width * 533)
                }
            }
        }
        let widths = best.values.map(\.2).sorted()
        var groups: [String: [String: Int]] = [:]
        for (id, face) in best { groups[face.1, default: [:]][owner[id]!, default: 0] += 1 }
        func pairs(_ n: Int) -> Int { n * (n - 1) / 2 }
        let together = groups.values.reduce(0) { $0 + pairs($1.values.reduce(0, +)) }
        let right = groups.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + pairs($1) } }
        let possible = folders.count * pairs(perPerson)
        let large = groups.values.filter { $0.values.reduce(0, +) >= 2 }
        print(side, quality, "|", widths.isEmpty ? 0 : Int(widths[widths.count / 2]), "|", "\(best.count)/\(assets.count)", "|",
              large.count, "|", large.filter { $0.count > 1 }.count, "|",
              String(format: "%.3f | %.3f | %.1f", Double(right) / Double(max(together, 1)), Double(right) / Double(possible), seconds))
    } catch {
        print(side, quality, "| failed:", error, String(reflecting: error), (error as NSError).userInfo)
    }
}
