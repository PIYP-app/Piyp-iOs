import CoreGraphics
import PiypCore
import Vision

/// Looks for cats and dogs, the only animals that iOS can place in a picture.
enum AnimalFinder {
    /// On photos of the COCO dataset, reduced to thumbnails, the labels find a third of the animals that the
    /// request misses. From this confidence on, they are hardly ever wrong.
    private static let minimumConfidence: Float = 0.2

    /// - Parameters:
    ///   - image: upright.
    ///   - labels: what the picture shows as a whole, with a confidence between 0 and 1.
    static func animals(in image: CGImage, labels: [String: Float] = [:]) async throws -> [AnimalSighting] {
        var places: [(kind: AnimalSighting.Kind, bounds: CGRect)] = []
        for found in try await RecognizeAnimalsRequest().perform(on: image) {
            guard let label = found.labels.first, let kind = AnimalSighting.Kind(label.identifier) else { continue }
            var bounds = found.boundingBox.cgRect
            // Vision counts from the bottom.
            bounds.origin.y = 1 - bounds.maxY
            places.append((kind, bounds))
        }
        if places.isEmpty {
            // Somewhere in the picture, but iOS does not say where.
            for kind in AnimalSighting.Kind.allCases where labels[kind.rawValue, default: 0] >= minimumConfidence {
                places.append((kind, CGRect(x: 0, y: 0, width: 1, height: 1)))
            }
        }

        var animals: [AnimalSighting] = []
        for (kind, bounds) in places {
            guard let part = image.square(around: bounds, margin: 1, maximumSide: 400) else { continue }
            // Always the same one: prints of two revisions cannot be compared, nor with `AnimalAverage`.
            var request = GenerateImageFeaturePrintRequest(.revision2)
            request.cropAndScaleAction = .scaleToFit
            let print = try await request.perform(on: part)
            guard print.elementType == .float else { continue }
            let values = print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            animals.append(AnimalSighting(kind: kind, bounds: bounds, print: AnimalPrint(values)))
        }
        return animals
    }
}

extension AnimalSighting.Kind {
    fileprivate init?(_ identifier: String) {
        switch identifier.lowercased() {
        case "cat": self = .cat
        case "dog": self = .dog
        default: return nil
        }
    }

    /// « Chat », or « Chats » for several.
    var title: String { self == .cat ? "Chat" : "Chien" }
    var pluralTitle: String { title + "s" }
    var symbol: String { self == .cat ? "cat" : "dog" }
}
