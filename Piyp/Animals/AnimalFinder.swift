import CoreGraphics
import PiypCore
import Vision

/// Looks for cats and dogs, the only animals that iOS can place in a picture.
enum AnimalFinder {
    /// - Parameter image: upright.
    static func animals(in image: CGImage) async throws -> [AnimalSighting] {
        var animals: [AnimalSighting] = []
        for found in try await RecognizeAnimalsRequest().perform(on: image) {
            guard let label = found.labels.first, let kind = AnimalSighting.Kind(label.identifier) else { continue }
            var bounds = found.boundingBox.cgRect
            // Vision counts from the bottom.
            bounds.origin.y = 1 - bounds.maxY
            guard let part = image.square(around: bounds, margin: 1, maximumSide: 400) else { continue }
            var request = GenerateImageFeaturePrintRequest()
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
