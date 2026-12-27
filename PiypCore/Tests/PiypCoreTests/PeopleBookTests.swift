import CoreGraphics
import Foundation
import Testing

@testable import PiypCore

struct PeopleBookTests {
    /// One face in the middle of each photo.
    private func faces(_ photos: ClosedRange<Int>, group: String) -> [GroupedFace] {
        photos.map {
            GroupedFace(
                photoID: "photo-\($0)", bounds: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), groupID: group)
        }
    }

    @Test func withoutNamesTheLargestGroupComesFirst() {
        var book = PeopleBook()
        let people = book.people(in: faces(1...2, group: "a") + faces(3...7, group: "b"))
        #expect(people.map(\.photoIDs.count) == [5, 2])
        #expect(people.allSatisfy { $0.name == nil })
    }

    @Test func aNameSurvivesNewGroupIdentifiersAndNewPhotos() throws {
        var book = PeopleBook()
        let before = book.people(in: faces(1...5, group: "a") + faces(6...8, group: "b"))
        let id = book.rename(before[1], to: "  Monique ")
        // Saved and read again, with other identifiers and many more photos.
        book = try JSONDecoder().decode(PeopleBook.self, from: JSONEncoder().encode(book))
        let after = book.people(in: faces(1...5, group: "x") + faces(6...40, group: "y"))
        #expect(after.count == 2)
        #expect(after[0].id == id)
        #expect(after[0].name == "Monique")
        #expect(after[0].photoIDs.count == 35)
        #expect(after[1].name == nil)
    }

    @Test func mergedGroupsStayTogetherAndCanBeSplit() throws {
        var book = PeopleBook()
        let all = faces(1...5, group: "a") + faces(6...8, group: "b") + faces(9...10, group: "c")
        var people = book.people(in: all)
        book.rename(people[1], to: "Monique")
        people = book.people(in: all)
        let named = try #require(people.first { $0.name != nil })
        let largest = try #require(people.first { $0.photoIDs.count == 5 })

        // The one without a name takes the name of the other.
        let id = book.merge(largest, with: named)
        people = book.people(in: all)
        #expect(people.count == 2)
        #expect(people[0].id == id)
        #expect(people[0].name == "Monique")
        #expect(people[0].photoIDs.count == 8)
        #expect(people[0].groups.map(\.count) == [5, 3])

        book.split(people[0])
        people = book.people(in: all)
        #expect(people.count == 3)
        #expect(people[0].name == "Monique")
        #expect(people[0].photoIDs.count == 5)
    }

    @Test func aStrayFaceDoesNotTakeAWholeGroup() {
        var book = PeopleBook()
        book.rename(book.people(in: faces(1...10, group: "a"))[0], to: "Monique")
        // One of the ten faces is now with twenty faces of someone else.
        let people = book.people(in: faces(1...9, group: "a") + faces(10...30, group: "b"))
        #expect(people.map(\.name) == ["Monique", nil])
        #expect(people[0].photoIDs.count == 9)
    }

    @Test func aPersonComesBackWithTheirPhotos() {
        var book = PeopleBook()
        let all = faces(1...3, group: "a")
        book.rename(book.people(in: all)[0], to: "Monique")
        #expect(book.people(in: []).isEmpty)
        #expect(book.people(in: all)[0].name == "Monique")
    }

    @Test func aMergeSurvivesAnAnalysisMadeAgainLittleByLittle() {
        var book = PeopleBook()
        let (first, second) = (faces(1...10, group: "a"), faces(11...15, group: "b"))
        let people = book.people(in: first + second)
        book.merge(people[0], with: people[1])
        #expect(book.people(in: first + second).count == 1)
        #expect(book.people(in: faces(1...2, group: "x")).count == 1)
        #expect(book.people(in: faces(1...10, group: "x") + faces(11...15, group: "y")).count == 1)
    }

    @Test func anEmptyNameRemovesTheName() {
        var book = PeopleBook()
        let all = faces(1...3, group: "a")
        book.rename(book.people(in: all)[0], to: "Monique")
        book.rename(book.people(in: all)[0], to: " ")
        #expect(book.people(in: all)[0].name == nil)
    }
}
