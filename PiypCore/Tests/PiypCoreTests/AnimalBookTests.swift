import CoreGraphics
import Foundation
import Testing

@testable import PiypCore

struct AnimalBookTests {
    /// Two animals with the same `look` have close prints.
    private func animal(
        _ photo: Int, look: Int, kind: AnimalSighting.Kind = .cat, shift: Double = 0
    ) -> SeenAnimal {
        var values = [Float](repeating: 0, count: 16)
        values[look] = 1
        values[15] = Float(photo % 5) * 0.1
        return SeenAnimal(
            photoID: "photo-\(photo)",
            sighting: AnimalSighting(
                kind: kind, bounds: CGRect(x: 0.2 + shift, y: 0.3, width: 0.4, height: 0.4), print: AnimalPrint(values)))
    }

    private func animals(_ photos: ClosedRange<Int>, look: Int, kind: AnimalSighting.Kind = .cat) -> [SeenAnimal] {
        photos.map { animal($0, look: look, kind: kind) }
    }

    /// `#require` cannot hold a call that changes the book.
    private func named(_ id: NamedAnimal.ID?) throws -> NamedAnimal.ID { try #require(id) }

    @Test func aPrintKeepsItsLikenessOnceSaved() throws {
        let first = AnimalPrint([0.1, -0.5, 0.3]), second = AnimalPrint([-0.5, 0.1, 0.2])
        #expect(abs(first.similarity(to: AnimalPrint([0.2, -1, 0.6])) - 1) < 0.001)
        #expect(first.similarity(to: second) < 0.1)
        #expect(first.similarity(to: AnimalPrint([1])) == 0)
        #expect(AnimalPrint([0, 0, 0]).similarity(to: first) == 0)
        let saved = try JSONDecoder().decode(AnimalPrint.self, from: JSONEncoder().encode(first))
        #expect(saved == first)
        #expect(saved.similarity(to: second) == first.similarity(to: second))
    }

    @Test func nothingGetsANameByItself() throws {
        var book = AnimalBook()
        let seen = animals(1...6, look: 0) + animals(7...9, look: 1)
        #expect(book.content(of: seen).unnamed == seen)
        #expect(book.content(of: seen).suggestions.isEmpty)

        let id = try named(book.name(Array(seen[0...1]), " Minou ", kind: .cat))
        let content = book.content(of: seen)
        #expect(content.animals.map(\.name) == ["Minou"])
        #expect(content.animals[0].photoIDs == ["photo-1", "photo-2"])
        #expect(content.unnamed.count == 7)
        #expect(Set(content.suggestions[id]?.map(\.photoID) ?? []) == ["photo-3", "photo-4", "photo-5", "photo-6"])
    }

    @Test func aRefusalIsRemembered() throws {
        var book = AnimalBook()
        let seen = animals(1...6, look: 0)
        let id = try named(book.name([seen[0]], "Minou", kind: .cat))
        book.refuse([seen[1]], as: id)
        book.confirm([seen[2]], as: id)
        book = try JSONDecoder().decode(AnimalBook.self, from: JSONEncoder().encode(book))
        let content = book.content(of: seen)
        #expect(content.animals[0].seen == [seen[0], seen[2]])
        #expect(Set(content.suggestions[id]?.map(\.photoID) ?? []) == ["photo-4", "photo-5", "photo-6"])

        // Changing one's mind works both ways.
        book.confirm([seen[1]], as: id)
        book.refuse([seen[0]], as: id)
        #expect(book.content(of: seen).animals[0].seen == [seen[1], seen[2]])
    }

    @Test func whatLooksLikeARefusedPictureIsNotSuggested() throws {
        func cat(_ photo: Int, _ values: [Float]) -> SeenAnimal {
            SeenAnimal(
                photoID: "photo-\(photo)",
                sighting: AnimalSighting(
                    kind: .cat, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), print: AnimalPrint(values)))
        }
        let seen = [cat(1, [1, 0]), cat(2, [0.5, 1]), cat(3, [0.45, 1]), cat(4, [1, 0.2])]
        var book = AnimalBook()
        let id = try named(book.name([seen[0]], "Minou", kind: .cat))
        #expect(book.content(of: seen).suggestions[id] == [seen[3], seen[1], seen[2]])
        book.refuse([seen[1]], as: id)
        #expect(book.content(of: seen).suggestions[id] == [seen[3]])
    }

    @Test func whatAllCatsShareDoesNotCount() {
        let common = AnimalAverage.of(.cat)
        #expect(common.direction.count == 768)
        #expect(AnimalAverage.of(.dog).direction.count == 768)
        func print(_ index: Int) -> AnimalPrint {
            var values = common.direction.map { $0 * common.weight }
            values[index] += 0.5
            return AnimalPrint(values)
        }
        #expect(print(3).similarity(to: print(400)) > 0.5)
        #expect(print(3).distinctive(among: .cat).similarity(to: print(400).distinctive(among: .cat)) < 0.2)
        #expect(print(3).distinctive(among: .cat).similarity(to: print(3).distinctive(among: .cat)) > 0.99)
    }

    @Test func eachAnimalIsSuggestedForTheClosestName() throws {
        var book = AnimalBook()
        let seen = animals(1...4, look: 0) + animals(5...8, look: 1) + animals(9...10, look: 0, kind: .dog)
        let minou = try named(book.name([seen[0]], "Minou", kind: .cat))
        let felix = try named(book.name([seen[4]], "Félix", kind: .cat))
        let content = book.content(of: seen)
        #expect(Set(content.suggestions[minou]?.map(\.photoID) ?? []) == ["photo-2", "photo-3", "photo-4"])
        #expect(Set(content.suggestions[felix]?.map(\.photoID) ?? []) == ["photo-6", "photo-7", "photo-8"])
    }

    @Test func theSameNameIsTheSameAnimal() throws {
        var book = AnimalBook()
        let seen = animals(1...3, look: 0) + animals(4...5, look: 0, kind: .dog)
        let id = book.name([seen[0]], "Minou", kind: .cat)
        let same = book.name([seen[1]], "minou", kind: .cat)
        let dog = book.name([seen[3]], "Minou", kind: .dog)
        let nameless = book.name([seen[2]], "  ", kind: .cat)
        #expect(same == id)
        #expect(dog != id)
        #expect(nameless == nil)
        #expect(book.content(of: seen).animals.map(\.seen.count) == [2, 1])
    }

    @Test func anAnimalHasOneNameAndLosesItWhenForgotten() throws {
        var book = AnimalBook()
        let seen = animals(1...2, look: 0)
        let minou = try named(book.name(seen, "Minou", kind: .cat))
        let felix = try named(book.name([seen[1]], "Félix", kind: .cat))
        #expect(Set(book.content(of: seen).animals.map(\.seen)) == [[seen[0]], [seen[1]]])
        book.rename(felix, to: "Gribouille")
        book.rename(felix, to: " ")
        book.delete(minou)
        let content = book.content(of: seen)
        #expect(content.animals.map(\.name) == ["Gribouille"])
        #expect(content.unnamed == [seen[0]])
    }

    @Test func aNameSurvivesAnotherAnalysisAndComesBackWithThePhoto() {
        var book = AnimalBook()
        book.name([animal(1, look: 0)], "Minou", kind: .cat)
        #expect(book.content(of: []).animals.map(\.seen.count) == [0])
        #expect(book.content(of: [animal(1, look: 0, shift: 0.03)]).animals.map(\.seen.count) == [1])
        // Another animal, elsewhere in the same photo.
        #expect(book.content(of: [animal(1, look: 0, shift: 0.3)]).animals.map(\.seen.count) == [0])
    }

    @Test func findingsFromBeforeTheAnimalsCanStillBeRead() throws {
        let old = try JSONDecoder().decode(PhotoFindings.self, from: Data(#"{"version":1,"labels":["cat"]}"#.utf8))
        #expect(old.animals == nil)
        #expect(!old.isCurrent)
    }
}
