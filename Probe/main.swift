// Temporary: runs the gallery of the app on public photos.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
setvbuf(stdout, nil, _IOLBF, 0)
let root = URL(filePath: CommandLine.arguments[1])
let fm = FileManager.default
let folders = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).map { folder in
    ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension == "jpg" }.sorted { $0.path < $1.path }
}.filter { $0.count >= 14 }.sorted { $0[0].path < $1[0].path }.prefix(12)

/// The face goes to the upper left part, to check where iOS says it is.
func thumbnail(_ url: URL) -> Data {
    let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!
    let c = CGContext(data: nil, width: 400, height: 533, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(CGColor(srgbRed: 0.45, green: 0.5, blue: 0.5, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 400, height: 533))
    c.draw(image, in: CGRect(x: 10, y: 533 - 10 - 200, width: 200, height: 200))
    let data = NSMutableData()
    let d = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
    precondition(CGImageDestinationFinalize(d)); return data as Data
}
func pictures(_ range: Range<Int>) -> [FaceGallery.Picture] {
    folders.flatMap { $0[range].map { FaceGallery.Picture(photoID: $0.lastPathComponent, thumbnail: thumbnail($0)) } }
}
func summary(_ people: [Person]) -> String {
    people.filter { $0.photoIDs.count > 2 }.map { person in
        let owners = Set(person.photoIDs.map { $0.dropLast(9) })
        return "\(person.name ?? "-"):\(person.photoIDs.count)/\(owners.count)"
    }.joined(separator: " ")
}
let directory = URL.temporaryDirectory.appending(path: "gallery-\(UUID().uuidString)")
try fm.createDirectory(at: directory, withIntermediateDirectories: true)
var gallery = try FaceGallery(directory: directory)
func step(_ name: String, _ work: () async throws -> Void) async {
    do { try await work(); print("RESULT ok", name) } catch { print("RESULT FAILED", name, error, (error as NSError).userInfo) }
}
var book = PeopleBook()
await step("empty gallery") { print("RESULT faces", try await gallery.faces().count) }
await step("first photos") {
    try await gallery.add(pictures(0..<7))
    let faces = try await gallery.faces()
    let main = faces.filter { $0.bounds.width * 400 > 40 }
    print("RESULT faces", faces.count, "center y", main.map(\.bounds.midY).sorted()[main.count / 2], "expected", 110.0 / 533)
    var people = book.people(in: faces)
    print("RESULT", summary(people))
    book.rename(people[0], to: "Un")
    people = book.people(in: faces)
    book.rename(people[1], to: "Deux")
    print("RESULT", summary(book.people(in: faces)))
}
await step("photo without thumbnail or face, unreadable photo") {
    let blank = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    let data = NSMutableData()
    let d = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, blank, nil); CGImageDestinationFinalize(d)
    try await gallery.add([.init(photoID: "none", thumbnail: nil), .init(photoID: "blank", thumbnail: data as Data),
        .init(photoID: "broken", thumbnail: Data("no".utf8))] + pictures(7..<8))
    print("RESULT analyzed", await gallery.analyzed.isSuperset(of: ["none", "blank", "broken"]), await gallery.analyzed.count)
}
await step("reopen and add") {
    gallery = try FaceGallery(directory: directory)
    print("RESULT analyzed", await gallery.analyzed.count)
    try await gallery.add(pictures(8..<14))
    print("RESULT", summary(book.people(in: try await gallery.faces())))
}
await step("remove") {
    try await gallery.remove(["none", "blank", "broken", "never seen"])
    let gone = Set(pictures(0..<3).map(\.photoID))
    try await gallery.remove(gone)
    let faces = try await gallery.faces()
    print("RESULT still there", faces.contains { gone.contains($0.photoID) }, summary(book.people(in: faces)))
}
