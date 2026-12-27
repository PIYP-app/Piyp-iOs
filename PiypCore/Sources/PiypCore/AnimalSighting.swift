import CoreGraphics
import Foundation

/// A cat or a dog found in a photo.
public struct AnimalSighting: Codable, Sendable, Hashable {
    /// The animals that iOS can recognise.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case cat, dog
    }

    public let kind: Kind
    /// Between 0 and 1 on both axes, from the top left corner.
    public let bounds: CGRect
    /// What the animal looks like. Two pictures of the same one have close prints.
    public let print: AnimalPrint

    public init(kind: Kind, bounds: CGRect, print: AnimalPrint) {
        self.kind = kind
        self.bounds = bounds
        self.print = print
    }
}

/// The feature print made by the Vision framework, in one byte per number instead of four.
public struct AnimalPrint: Codable, Sendable, Hashable {
    private let bytes: Data
    private let length: Float

    public init(_ values: [Float]) {
        let largest = values.reduce(0) { max($0, abs($1)) }
        let scale = largest > 0 ? 127 / largest : 0
        self.init(bytes: Data(values.map { UInt8(bitPattern: Int8(($0 * scale).rounded())) }))
    }

    private init(bytes: Data) {
        self.bytes = bytes
        length = Float(bytes.reduce(0) { $0 + Int(Int8(bitPattern: $1)) * Int(Int8(bitPattern: $1)) }).squareRoot()
    }

    public init(from decoder: any Decoder) throws {
        self.init(bytes: try decoder.singleValueContainer().decode(Data.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(bytes)
    }

    /// The print without what it shares with any animal of that kind.
    func distinctive(among kind: AnimalSighting.Kind) -> AnimalPrint {
        let average = AnimalAverage.of(kind)
        guard average.direction.count == bytes.count, length > 0 else { return self }
        return AnimalPrint(zip(bytes, average.direction).map { byte, common in
            Float(Int8(bitPattern: byte)) / length - common * average.weight
        })
    }

    /// 1 for the same picture, around 0 for pictures that have nothing in common.
    public func similarity(to other: AnimalPrint) -> Float {
        // Prints made by two versions of iOS cannot be compared.
        guard bytes.count == other.bytes.count, length > 0, other.length > 0 else { return 0 }
        let sum = bytes.withUnsafeBytes { (first: UnsafeRawBufferPointer) in
            other.bytes.withUnsafeBytes { (second: UnsafeRawBufferPointer) -> Int32 in
                var sum: Int32 = 0
                for index in 0..<first.count {
                    sum &+= Int32(Int8(bitPattern: first[index])) &* Int32(Int8(bitPattern: second[index]))
                }
                return sum
            }
        }
        return Float(sum) / (length * other.length)
    }
}
